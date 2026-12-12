/*
 * The little that statically recompiled code needs from its host (recompiler/rt.h's extern declarations), for
 * Hinoki's recompile mode. This is all that is linked with the game's recompiled code: no kernel, graphics,
 * sound, input, window or save system. Whatever the game asks of the console (an import) goes back to Hinoki,
 * through NrcHost.call, to the system calls Hinoki's CPU emulation serves for every other game.
 *
 * Built by vita3k/ios/recomp/nativ/build_recomp.py with the generated code and nrc_tables.c (the functions the
 * recompiler made, and 16 bytes of the game's code at some of them, to check the installed game against).
 */
#include <stdarg.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

#include "nrc_abi.h"
#include "rt.h"

_Static_assert(sizeof(Cpu) == sizeof(NrcCpu), "Cpu and NrcCpu differ");
_Static_assert(offsetof(Cpu, n) == offsetof(NrcCpu, n), "Cpu flags");
_Static_assert(offsetof(Cpu, q) == offsetof(NrcCpu, q), "Cpu q");
_Static_assert(offsetof(Cpu, vfp) == offsetof(NrcCpu, vfp), "Cpu vfp");
_Static_assert(offsetof(Cpu, fpscr) == offsetof(NrcCpu, fpscr), "Cpu fpscr");
_Static_assert(offsetof(Cpu, stop) == offsetof(NrcCpu, stop), "Cpu stop");

#ifndef NRC_TITLE_ID
#error "NRC_TITLE_ID"
#endif
#ifndef NRC_BUILD_ID
#define NRC_BUILD_ID "unknown"
#endif

/* generated: nrc_tables.c */
extern const uint32_t nrc_fn_entries[]; /* the recompiled functions' entry addresses, ascending */
extern const uint8_t nrc_fn_arm[]; /* 1 for an ARM function, 0 for Thumb, one per entry */
extern const uint32_t nrc_fn_count;
extern const NrcModInfo nrc_mods[];
extern const uint32_t nrc_mod_count;
/* generated: the code itself */
extern int recomp_is_arm(uint32_t a);
extern const char *recomp_import_name(uint32_t a);

/* ---- what rt.h declares extern ---- */
uint8_t *recomp_mem;
uint32_t recomp_watch_lo, recomp_watch_hi; /* (no write trace here: lo = hi = 0 turns it off) */
void recomp_watch_write(uint32_t a, uint32_t v, int width) {
    (void)a;
    (void)v;
    (void)width;
}
__thread uint32_t recomp_excl_addr, recomp_excl_val;
__thread int recomp_excl_valid;
__thread uint32_t recomp_switch_seq, recomp_excl_seq;
__thread int recomp_excl_drop_reason;
__thread uint64_t recomp_excl_val64;
__thread uint32_t recomp_tpidruro;
void recomp_trace(Cpu *c, uint32_t addr) {
    (void)c;
    (void)addr;
}
void recomp_enter(Cpu *c, uint32_t addr) {
    (void)c;
    (void)addr;
}

static const NrcHost *host;
static __thread void *this_thread; /* what NrcHost.call gets back: Hinoki's thread of the guest code running */

static void say(int level, const char *fmt, ...) __attribute__((format(printf, 2, 3)));
static void say(int level, const char *fmt, ...) {
    char text[300];
    va_list ap;
    va_start(ap, fmt);
    vsnprintf(text, sizeof text, fmt, ap);
    va_end(ap);
    if (host && host->log)
        host->log(level, text);
}

/* An instruction the recompiler could not translate (rare): the native frames unwind (every call checks stop), and
 * Hinoki's CPU emulation carries on from this very instruction with the registers as they are. Not an error. */
void recomp_unimplemented(Cpu *c, uint32_t addr) {
    static volatile int said;
    if (__atomic_fetch_add(&said, 1, __ATOMIC_RELAXED) < 16)
        say(1, "recompile mode: the instruction at %#x was not translated; going on in the emulator from there", addr);
    c->r[15] = addr;
    c->stop = 2;
}

/* a guest setjmp (the generated code asks for a buffer to keep the host's frame in). A longjmp back into native
 * frames is not supported: it goes to the emulator's own longjmp, which knows nothing of them */
RecompJmp *recomp_setjmp_begin(Cpu *c) {
    static __thread RecompJmp slot;
    static volatile int said;
    if (!__atomic_exchange_n(&said, 1, __ATOMIC_RELAXED))
        say(1, "recompile mode: the game calls setjmp; a longjmp is not supported here");
    slot.guest = c->r[0];
    return &slot;
}

/* ---- imports a game calls thousands of times a frame, answered here instead of going through the emulator ---- */
enum { F_NONE = 0,
    F_MEMMOVE,
    F_MEMSET,
    F_MEMCMP,
    F_STRLEN,
    F_STRNLEN,
    F_STRCMP,
    F_STRNCMP };
/* ---- the modules: each registers itself (generated code, a constructor) when the library loads ---- */
#define MAX_REG 160
static struct {
    const char *name;
    GuestFn (*lookup)(uint32_t);
    const char *(*import_name)(uint32_t);
    int (*is_arm)(uint32_t);
} reg[MAX_REG];
static unsigned reg_count;
static int mod_reg[MAX_REG]; /* nrc_mods[i] -> reg[], -1: the executable's own tables */
static int bound;
void recomp_register_module(const char *name, GuestFn (*lookup)(uint32_t), const char *(*import_name)(uint32_t), int (*is_arm)(uint32_t)) {
    if (reg_count < MAX_REG) {
        reg[reg_count].name = name;
        reg[reg_count].lookup = lookup;
        reg[reg_count].import_name = import_name;
        reg[reg_count].is_arm = is_arm;
        reg_count++;
    }
}
/* the piece of the build that holds addr, or -1 */
static int mod_at(uint32_t addr) {
    if (!bound) { /* (the registrations are all done before the first lookup: they run when the library loads) */
        for (uint32_t i = 0; i < nrc_mod_count && i < MAX_REG; i++) {
            mod_reg[i] = -1;
            for (unsigned j = 0; j < reg_count; j++)
                if (!strcmp(reg[j].name, nrc_mods[i].name))
                    mod_reg[i] = (int)j;
        }
        bound = 1;
    }
    for (uint32_t i = 0; i < nrc_mod_count && i < MAX_REG; i++)
        if (addr - nrc_mods[i].base < nrc_mods[i].size)
            return (int)i;
    return -1;
}

static int fast_kind(const char *n) {
    static const struct {
        const char *name;
        int kind;
    } t[] = {
        { "memcpy", F_MEMMOVE },
        { "memmove", F_MEMMOVE },
        { "sceClibMemcpy", F_MEMMOVE },
        { "sceClibMemmove", F_MEMMOVE },
        { "memset", F_MEMSET },
        { "sceClibMemset", F_MEMSET },
        { "memcmp", F_MEMCMP },
        { "sceClibMemcmp", F_MEMCMP },
        { "strlen", F_STRLEN },
        { "sceClibStrnlen", F_STRNLEN },
        { "strnlen", F_STRNLEN },
        { "strcmp", F_STRCMP },
        { "sceClibStrcmp", F_STRCMP },
        { "strncmp", F_STRNCMP },
        { "sceClibStrncmp", F_STRNCMP },
    };
    for (size_t i = 0; i < sizeof t / sizeof t[0]; i++)
        if (!strcmp(n, t[i].name))
            return t[i].kind;
    return F_NONE;
}
static int fast_external(Cpu *c, uint32_t addr) {
    static struct {
        uint32_t addr;
        int kind;
    } cache[512]; /* by stub address; kind -1: not one of them */
    const uint32_t a = addr & ~1u;
    unsigned h = (a >> 2) & 511;
    int kind;
    if (__atomic_load_n(&cache[h].addr, __ATOMIC_ACQUIRE) == a)
        kind = cache[h].kind;
    else {
        const int mi = mod_at(a);
        const char *n = mi < 0 ? 0 : mod_reg[mi] < 0 ? recomp_import_name(a)
                                                     : reg[mod_reg[mi]].import_name(a);
        kind = n ? fast_kind(n) : F_NONE;
        cache[h].kind = kind; /* (a racing thread writes the same answer) */
        __atomic_store_n(&cache[h].addr, a, __ATOMIC_RELEASE);
    }
    const uint32_t r0 = c->r[0], r1 = c->r[1], r2 = c->r[2];
    switch (kind) {
    case F_MEMMOVE: memmove(G(r0), G(r1), r2); return 1;
    case F_MEMSET: memset(G(r0), (int)r1, r2); return 1;
    case F_MEMCMP: c->r[0] = (uint32_t)memcmp(G(r0), G(r1), r2); return 1;
    case F_STRLEN: c->r[0] = (uint32_t)strlen((const char *)G(r0)); return 1;
    case F_STRNLEN: c->r[0] = (uint32_t)strnlen((const char *)G(r0), r1); return 1;
    case F_STRCMP: c->r[0] = (uint32_t)strcmp((const char *)G(r0), (const char *)G(r1)); return 1;
    case F_STRNCMP: c->r[0] = (uint32_t)strncmp((const char *)G(r0), (const char *)G(r1), r2); return 1;
    }
    return 0;
}

/* a call to guest code that is not recompiled: an import stub, a firmware library's function, code the analysis
 * missed. Hinoki runs it, with the registers, on this thread */
void recomp_call_external(Cpu *c, uint32_t addr) {
    if (fast_external(c, addr))
        return;
    const uint32_t lr = c->r[14];
    /* a system call ends the exclusive monitor, as the console's context switch does */
    recomp_excl_valid = 0;
    recomp_excl_drop_reason = 1;
    recomp_switch_seq++;
    if (host->call(this_thread, (NrcCpu *)c, addr))
        c->stop = 1;
    c->r[14] = lr;
}

/* ---- the module Hinoki loads ---- */
static int mod_init(const NrcHost *h, uint8_t *mem) {
    if (!h || h->abi != NRC_ABI || !mem)
        return 1;
    host = h;
    recomp_mem = mem;
    return 0;
}
static NrcGuestFn mod_lookup(uint32_t addr, int *arm) {
    const int mi = mod_at(addr);
    if (mi < 0)
        return 0;
    GuestFn f;
    if (mod_reg[mi] < 0) {
        f = recomp_lookup(addr);
        if (f && arm)
            *arm = recomp_is_arm(addr);
    } else {
        f = reg[mod_reg[mi]].lookup(addr);
        if (f && arm)
            *arm = reg[mod_reg[mi]].is_arm(addr);
    }
    return (NrcGuestFn)f;
}
static int mod_mode_of(uint32_t addr) {
    uint32_t lo = 0, hi = nrc_fn_count; /* the last entry at or below addr */
    if (!hi || addr < nrc_fn_entries[0])
        return -1;
    while (hi - lo > 1) {
        uint32_t mid = (lo + hi) / 2;
        if (nrc_fn_entries[mid] <= addr)
            lo = mid;
        else
            hi = mid;
    }
    return nrc_fn_arm[lo];
}
static void mod_run(void *thread, uint32_t tpidruro, NrcGuestFn fn, NrcCpu *c) {
    /* (a callback can run recompiled code inside a call this code made: what was set is put back) */
    void *const prev_thread = this_thread;
    const uint32_t prev_tp = recomp_tpidruro;
    this_thread = thread;
    recomp_tpidruro = tpidruro;
    recomp_excl_valid = 0;
    fn(c);
    this_thread = prev_thread;
    recomp_tpidruro = prev_tp;
}

static const NrcModule module = {
    .abi = NRC_ABI,
    .cpu_size = sizeof(Cpu),
    .title_id = NRC_TITLE_ID,
    .build_id = NRC_BUILD_ID,
    .init = mod_init,
    .lookup = mod_lookup,
    .mode_of = mod_mode_of,
    .run = mod_run,
    .mods = nrc_mods,
    .mod_count = 0,
    .function_count = 0,
};
const NrcModule *nrc_module(void) {
    static NrcModule m;
    m = module;
    m.mod_count = nrc_mod_count;
    m.function_count = nrc_fn_count;
    return &m;
}
