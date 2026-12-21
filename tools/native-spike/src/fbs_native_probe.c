/*
 * FreeBattleSize Task 1 feasibility probe (diagnostic only).
 *
 * This DLL never touches a file. It only changes one aligned eight-byte slot
 * in the current process image, after checking the complete original qword.
 * The slot is the six-byte getter (mov eax, imm32; ret) followed by two 0xCC
 * padding bytes; all eight bytes are compared and written, including padding.
 * The managed SubModule supplies the address and checks the loaded module
 * hash first.
 */
#include <windows.h>
#include <stdint.h>
#include <stdio.h>

#define PROBE_OK 0
#define PROBE_EINVAL 1
#define PROBE_EPROTECT 2
#define PROBE_EMISMATCH 3
#define PROBE_ESTATE 4
#define PROBE_EWRITE 5

static volatile LONG64 g_original_qword = 0;
static uint32_t g_installed = 0;
static uint32_t g_expected = 0;
static uint32_t g_requested = 0;
static void *g_target = NULL;

static void set_detail(char *detail, uint32_t n, const char *text)
{
    if (detail != NULL && n > 0) {
        _snprintf_s(detail, n, _TRUNCATE, "%s", text);
    }
}

/*
 * Little-endian bytes of the locked getter:
 *   B8 <imm0> <imm1> <imm2> <imm3> C3 CC CC
 * The high two padding bytes (offset 6 and 7) are part of the qword compared
 * by InterlockedCompareExchange64. Omitting the byte at offset 7 makes the
 * expected value disagree with the real bytes B8 F8 07 00 00 C3 CC CC.
 */
static uint64_t make_getter_qword(uint32_t imm)
{
    return (uint64_t)0xB8u
         | ((uint64_t)imm << 8)
         | ((uint64_t)0xC3u << 40)
         | ((uint64_t)0xCCu << 48)
         | ((uint64_t)0xCCu << 56);
}

/* Read-only layout oracle for the host-side test; it never writes memory. */
__declspec(dllexport) uint64_t __cdecl fbs_probe_getter_qword(uint32_t imm)
{
    return make_getter_qword(imm);
}

__declspec(dllexport) uint32_t __cdecl fbs_probe_install(
    void *target, uint32_t expected, uint32_t requested,
    char *detail, uint32_t detail_n)
{
    uint64_t want, replacement;
    DWORD old_protect = 0, ignored = 0;
    LONG64 old_value;

    if (detail != NULL && detail_n > 0) detail[0] = '\0';
    if (target == NULL || (requested < expected) || ((uintptr_t)target & 7u) != 0) {
        set_detail(detail, detail_n, "invalid target/current/new capacity or alignment");
        return PROBE_EINVAL;
    }
    if (g_installed && g_target != NULL) {
        set_detail(detail, detail_n, "probe already has an installed patch in this process");
        return PROBE_ESTATE;
    }

    want = make_getter_qword(expected);
    old_value = *(volatile LONG64 *)target;
    if ((uint64_t)old_value != want) {
        set_detail(detail, detail_n, "original getter bytes/imm do not match the locked build");
        return PROBE_EMISMATCH;
    }
    if (!VirtualProtect(target, 8, PAGE_EXECUTE_READWRITE, &old_protect)) {
        set_detail(detail, detail_n, "VirtualProtect(RWX) failed");
        return PROBE_EPROTECT;
    }
    replacement = make_getter_qword(requested);
    if ((uint64_t)InterlockedCompareExchange64((volatile LONG64 *)target,
                                               (LONG64)replacement,
                                               (LONG64)want) != want) {
        VirtualProtect(target, 8, old_protect, &ignored);
        set_detail(detail, detail_n, "atomic compare-exchange saw different original bytes");
        return PROBE_EMISMATCH;
    }
    FlushInstructionCache(GetCurrentProcess(), target, 8);
    if (!VirtualProtect(target, 8, old_protect, &ignored)) {
        set_detail(detail, detail_n, "install succeeded but restoring page protection failed");
        return PROBE_EPROTECT;
    }
    if ((uint64_t)(*(volatile LONG64 *)target) != replacement) {
        set_detail(detail, detail_n, "post-install raw qword readback mismatch");
        return PROBE_EWRITE;
    }
    g_original_qword = (LONG64)want;
    g_target = target;
    g_expected = expected;
    g_requested = requested;
    g_installed = 1;
    _snprintf_s(detail, detail_n, _TRUNCATE,
                "installed_getter_mov_eax_imm32_ret target=%p old_imm=%u new_imm=%u qword_le=0x%016llX->0x%016llX",
                target, expected, requested,
                (unsigned long long)want, (unsigned long long)replacement);
    return PROBE_OK;
}

__declspec(dllexport) uint32_t __cdecl fbs_probe_rollback(
    void *target, uint32_t expected, uint32_t restore, char *detail, uint32_t detail_n)
{
    DWORD old_protect = 0, ignored = 0;
    uint64_t replacement, current;

    if (detail != NULL && detail_n > 0) detail[0] = '\0';
    if (!g_installed || g_target == NULL || target != g_target || g_expected != expected ||
        g_requested != restore) {
        set_detail(detail, detail_n, "rollback refused: no matching installed patch");
        return PROBE_ESTATE;
    }
    replacement = (uint64_t)g_original_qword;
    current = (uint64_t)(*(volatile LONG64 *)target);
    if (current != make_getter_qword(restore)) {
        set_detail(detail, detail_n, "rollback refused: current bytes are not the probe's patched bytes");
        return PROBE_EMISMATCH;
    }
    if (!VirtualProtect(target, 8, PAGE_EXECUTE_READWRITE, &old_protect)) {
        set_detail(detail, detail_n, "rollback VirtualProtect(RWX) failed");
        return PROBE_EPROTECT;
    }
    if ((uint64_t)InterlockedCompareExchange64((volatile LONG64 *)target,
                                               (LONG64)replacement, (LONG64)current) != current) {
        VirtualProtect(target, 8, old_protect, &ignored);
        set_detail(detail, detail_n, "rollback compare-exchange saw concurrent modification");
        return PROBE_EMISMATCH;
    }
    FlushInstructionCache(GetCurrentProcess(), target, 8);
    if (!VirtualProtect(target, 8, old_protect, &ignored)) {
        set_detail(detail, detail_n, "rollback restored bytes but restoring protection failed");
        return PROBE_EPROTECT;
    }
    if ((uint64_t)(*(volatile LONG64 *)target) != replacement) {
        set_detail(detail, detail_n, "post-rollback raw qword readback mismatch");
        return PROBE_EWRITE;
    }
    g_installed = 0;
    _snprintf_s(detail, detail_n, _TRUNCATE,
                "restored_original_getter old_imm=%u patched_imm=%u qword_le=0x%016llX",
                expected, restore, (unsigned long long)replacement);
    return PROBE_OK;
}

__declspec(dllexport) uint32_t __cdecl fbs_probe_state(void)
{
    return g_installed;
}
