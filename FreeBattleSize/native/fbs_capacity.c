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

    DWORD process_handle_ok = 1;
    (void)process_handle_ok;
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
