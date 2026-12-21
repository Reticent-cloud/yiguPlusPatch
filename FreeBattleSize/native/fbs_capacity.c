/*
 * FreeBattleSize native capacity core.
 *
 * This DLL is self-contained: it reads no external module code and has no
 * dependency on Limitless. It verifies every original instruction byte in
 * the running TaleWorlds.Native.dll image before changing anything, then
 * applies the checked-in fixed-capacity (8160 agent slots) instruction set.
 * The write is transactional: a failure restores every already-written site.
 */
#include <windows.h>
#include <stdint.h>
#include <string.h>

typedef struct FbsPatch {
    uint32_t rva;
    uint8_t length;
    uint8_t old_bytes[12];
    uint8_t new_bytes[12];
} FbsPatch;

#include "fbs_patch_table.inc"

#define FBS_STATE_IDLE 0
#define FBS_STATE_BUSY 1
#define FBS_STATE_ACTIVE 2

static volatile LONG g_state = FBS_STATE_IDLE;
static volatile LONG g_failed_index = -1;
static volatile LONG g_failed_stage = 0;
static uintptr_t g_base = 0;

/*
 * The patcher's raw 1702-site template set is only part of its default
 * (agent limit 8160, unlimited-corpses disabled) capacity install.  Before
 * applying code patches it also replaces three renderer block pools.  The
 * original constructs descriptors and calls ReadProcessMemory while setting
 * them up; we already run in the same process, so use checked direct reads,
 * allocate replacements from the engine allocator, and commit only after
 * every allocation succeeded.
 *
 * Slot layout for each bank: int32 in-use marker at +0 (must be zero),
 * uint64_t pointers[num_blocks] at +8, uint8_t empty flags[num_blocks] at
 * +flag_offset (1 means no block, 0 means allocated).  The two banks are
 * stride bytes apart.  Pool A replaces every entry; pools B and C replace
 * only entries whose old pointer is non-null.
 */
typedef struct FbsPoolSpec {
    uint32_t offset;
    uint32_t stride;
    uint32_t flag_offset;
    uint32_t num_blocks;
    uint32_t block_size;
    uint8_t only_nonempty;
    uint8_t mark_chain;
} FbsPoolSpec;

static const FbsPoolSpec kFbsPools[] = {
    { 0x9d0u, 0x128u, 0x108u, 0x20u, 0x8000u, 0u, 0u },
    { 0xc28u, 0x128u, 0x108u, 0x20u, 0x200000u, 1u, 0u },
    { 0xd6b8u, 0x908u, 0x808u, 0x100u, 0x18000u, 1u, 1u },
};
#define FBS_POOL_COUNT (sizeof(kFbsPools) / sizeof(kFbsPools[0]))
#define FBS_POOL_MAX_BLOCKS 640u

typedef void *(*FbsEngineAllocFn)(void *context, size_t size, uint64_t flags);

typedef struct FbsPoolState {
    void *renderer;
    FbsEngineAllocFn alloc;
    void *alloc_context;
} FbsPoolState;

static int pool_renderer_available(const FbsPoolState *state)
{
    return state->renderer != NULL && state->alloc != NULL && state->alloc_context != NULL;
}

static void *pool_slot(const FbsPoolState *state, const FbsPoolSpec *spec, unsigned bank)
{
    return (uint8_t *)state->renderer + spec->offset + (size_t)bank * spec->stride;
}

/* Check the idle-main-menu invariants before allocating or writing anything. */
static int pools_preflight(const FbsPoolState *state)
{
    if (!pool_renderer_available(state)) return 0;
    for (size_t p = 0; p < FBS_POOL_COUNT; ++p) {
        const FbsPoolSpec *spec = &kFbsPools[p];
        for (unsigned bank = 0; bank < 2u; ++bank) {
            const uint8_t *slot = (const uint8_t *)pool_slot(state, spec, bank);
            const int32_t marker = *(const int32_t *)slot;
            if (marker != 0) return 0;
            const void *const *ptrs = (const void *const *)(slot + 8u);
            const uint8_t *flags = slot + spec->flag_offset;
            for (uint32_t i = 0; i < spec->num_blocks; ++i) {
                /* Match the original post-allocation check: a live pointer
                 * requires a clear flag; empty entries are unspecified. */
                if (ptrs[i] != NULL && flags[i] != 0u) return 0;
            }
        }
    }
    return 1;
}

/*
 * Allocate all replacements first without touching the renderer.  new_ptrs is
 * laid out pool by pool, bank 0 then bank 1.  On an allocation failure the
 * renderer and all live objects remain untouched; already allocated blocks
 * are leaked only inside the dying process, because calling the engine
 * allocator's matching free routine is outside this checked install path.
 */
static int pools_allocate(const FbsPoolState *state, void **new_ptrs)
{
    size_t cursor = 0;
    for (size_t p = 0; p < FBS_POOL_COUNT; ++p) {
        const FbsPoolSpec *spec = &kFbsPools[p];
        for (unsigned bank = 0; bank < 2u; ++bank) {
            const uint8_t *slot = (const uint8_t *)pool_slot(state, spec, bank);
            const void *const *old_ptrs = (const void *const *)(slot + 8u);
            for (uint32_t i = 0; i < spec->num_blocks; ++i) {
                void *fresh = NULL;
                if (!spec->only_nonempty || old_ptrs[i] != NULL) {
                    fresh = state->alloc(state->alloc_context, spec->block_size, 0x25u);
                    if (fresh == NULL) return 0;
                    memset(fresh, 0, spec->block_size);
                    if (spec->mark_chain) {
                        for (size_t off = 0; off < spec->block_size; off += 0x60u) {
                            *(uint32_t *)((uint8_t *)fresh + off + 0x34u) = 0xffffffffu;
                        }
                    }
                }
                new_ptrs[cursor++] = fresh;
            }
        }
    }
    return 1;
}

/* Publish the fully prepared pointer tables and their empty flags. */
static void pools_commit(const FbsPoolState *state, void *const *new_ptrs)
{
    size_t cursor = 0;
    for (size_t p = 0; p < FBS_POOL_COUNT; ++p) {
        const FbsPoolSpec *spec = &kFbsPools[p];
        for (unsigned bank = 0; bank < 2u; ++bank) {
            uint8_t *slot = (uint8_t *)pool_slot(state, spec, bank);
            uint8_t *flags = slot + spec->flag_offset;
            void **dst = (void **)(slot + 8u);
            for (uint32_t i = 0; i < spec->num_blocks; ++i) {
                void *fresh = new_ptrs[cursor++];
                dst[i] = fresh;
                flags[i] = (fresh == NULL) ? 1u : 0u;
            }
        }
    }
}

__declspec(dllexport) unsigned __stdcall fbs_capacity_abi(void) { return 1u; }
__declspec(dllexport) unsigned __stdcall fbs_capacity_patch_count(void) { return FBS_PATCH_COUNT; }
__declspec(dllexport) unsigned __stdcall fbs_capacity_agents(void) { return 8160u; }
__declspec(dllexport) int __stdcall fbs_capacity_failed_index(void) { return (int)g_failed_index; }
__declspec(dllexport) int __stdcall fbs_capacity_failed_stage(void) { return (int)g_failed_stage; }

static int restore_sites(size_t count)
{
    int all_ok = 1;
    while (count > 0) {
        const FbsPatch *p = &kFbsPatches[--count];
        void *target = (void *)(g_base + (uintptr_t)p->rva);
        DWORD old_protect = 0;
        if (!VirtualProtect(target, p->length, PAGE_EXECUTE_READWRITE, &old_protect)) {
            g_failed_index = (LONG)count;
            g_failed_stage = 5;
            all_ok = 0;
            continue;
        }
        memcpy(target, p->old_bytes, p->length);
        FlushInstructionCache(GetCurrentProcess(), target, p->length);
        DWORD ignored = 0;
        if (!VirtualProtect(target, p->length, old_protect, &ignored)) all_ok = 0;
    }
    return all_ok;
}

/* Return 0 on success. Non-zero is a fail-closed error with details exported. */
__declspec(dllexport) int __stdcall fbs_capacity_install(void)
{
    LONG prior = InterlockedCompareExchange(&g_state, FBS_STATE_BUSY, FBS_STATE_IDLE);
    if (prior == FBS_STATE_ACTIVE) return 0;
    if (prior != FBS_STATE_IDLE) {
        g_failed_stage = 1;
        return 10;
    }
    g_failed_index = -1;
    g_failed_stage = 0;
    HMODULE module = GetModuleHandleW(L"TaleWorlds.Native.dll");
    if (module == NULL) {
        g_failed_stage = 2;
        g_state = FBS_STATE_IDLE;
        return 11;
    }
    g_base = (uintptr_t)module;
    FbsPoolState pools;
    pools.renderer = *(void **)(g_base + 0xd96d18u);
    pools.alloc = (FbsEngineAllocFn)(g_base + 0x729b40u);
    pools.alloc_context = *(void **)(g_base + 0xda29a8u);
    const void *mission = *(const void **)(g_base + 0xda9d60u);
    if (mission != NULL || !pools_preflight(&pools)) {
        g_failed_stage = 7;
        g_state = FBS_STATE_IDLE;
        return 16;
    }

    /* Preflight every site before the first write. */
    for (size_t i = 0; i < FBS_PATCH_COUNT; ++i) {
        const FbsPatch *p = &kFbsPatches[i];
        const void *target = (const void *)(g_base + (uintptr_t)p->rva);
        if (memcmp(target, p->old_bytes, p->length) != 0) {
            g_failed_index = (LONG)i;
            g_failed_stage = 3;
            g_state = FBS_STATE_IDLE;
            return 12;
        }
    }

    void *new_pool_ptrs[FBS_POOL_MAX_BLOCKS];
    if (!pools_allocate(&pools, new_pool_ptrs)) {
        g_failed_stage = 9;
        g_state = FBS_STATE_IDLE;
        return 18;
    }
    for (size_t i = 0; i < FBS_PATCH_COUNT; ++i) {
        const FbsPatch *p = &kFbsPatches[i];
        void *target = (void *)(g_base + (uintptr_t)p->rva);
        DWORD old_protect = 0;
        if (!VirtualProtect(target, p->length, PAGE_EXECUTE_READWRITE, &old_protect)) {
            g_failed_index = (LONG)i;
            g_failed_stage = 4;
            restore_sites(i);
            g_state = FBS_STATE_IDLE;
            return 13;
        }
        /* Re-check under the temporary write permission. */
        if (memcmp(target, p->old_bytes, p->length) != 0) {
            DWORD ignored = 0;
            (void)VirtualProtect(target, p->length, old_protect, &ignored);
            g_failed_index = (LONG)i;
            g_failed_stage = 3;
            restore_sites(i);
            g_state = FBS_STATE_IDLE;
            return 12;
        }
        memcpy(target, p->new_bytes, p->length);
        FlushInstructionCache(GetCurrentProcess(), target, p->length);
        DWORD ignored = 0;
        if (!VirtualProtect(target, p->length, old_protect, &ignored)) {
            g_failed_index = (LONG)i;
            g_failed_stage = 5;
            restore_sites(i + 1);
            g_state = FBS_STATE_IDLE;
            return 14;
        }
    }

    /* Confirm all new bytes are present before declaring the core active. */
    for (size_t i = 0; i < FBS_PATCH_COUNT; ++i) {
        const FbsPatch *p = &kFbsPatches[i];
        const void *target = (const void *)(g_base + (uintptr_t)p->rva);
        if (memcmp(target, p->new_bytes, p->length) != 0) {
            g_failed_index = (LONG)i;
            g_failed_stage = 6;
            restore_sites(FBS_PATCH_COUNT);
            g_state = FBS_STATE_IDLE;
            return 15;
        }
    }
    /* The default patcher performs this replacement unconditionally for
     * agent capacity 8160.  Commit only after every code site is verified. */
    pools_commit(&pools, new_pool_ptrs);
    g_state = FBS_STATE_ACTIVE;
    return 0;
}

/* Diagnostic/test helper. Product shutdown leaves the core active; the game's
 * own process teardown is the rollback. Calling this requires no mission active. */
__declspec(dllexport) int __stdcall fbs_capacity_rollback(void)
{
    if (g_state != FBS_STATE_ACTIVE) return 0;
    g_state = FBS_STATE_BUSY;
    if (!restore_sites(FBS_PATCH_COUNT)) {
        g_state = FBS_STATE_IDLE;
        return 20;
    }
    g_state = FBS_STATE_IDLE;
    return 0;
}
