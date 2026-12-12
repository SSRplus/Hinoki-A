// Vita3K emulator project
// Copyright (C) 2026 Vita3K team
//
// This program is free software; you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation; either version 2 of the License, or
// (at your option) any later version.
//
// This program is distributed in the hope that it will be useful,
// but WITHOUT ANY WARRANTY; without even the implied warranty of
// MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
// GNU General Public License for more details.
//
// You should have received a copy of the GNU General Public License along
// with this program; if not, write to the Free Software Foundation, Inc.,
// 51 Franklin Street, Fifth Floor, Boston, MA 02110-1301 USA.

#pragma once

// The one interface between Hinoki and a game's statically recompiled code (libnativ_recomp.dylib).
// Shared by both sides: Hinoki includes it from vita3k/ios/recomp, the library's build copies it next to
// the recompiled code (vita3k/ios/recomp/nativ/build_recomp.py).
//
// What the library holds is the game's own code, translated from ARM/Thumb to C, and nothing else. It has
// no kernel, no graphics, no sound, no input, no window and no save system: everything the game asks of the
// console goes back to Hinoki through `call`, to the same system calls Hinoki's CPU emulation serves.

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define NRC_ABI 3

// The guest's registers while recompiled code runs: the layout of recompiler/rt.h's Cpu (the library checks it)
typedef struct NrcCpu {
    uint32_t r[16];
    uint32_t n, z, c, v; // APSR flags, 0 or 1
    uint32_t q; // sticky saturation
    uint32_t pad;
    union {
        uint32_t s[64];
        uint64_t d[32];
        float f[64];
        double fd[32];
    } vfp;
    uint32_t fpscr;
    // 0: running. Set by the library to unwind the native frames: 1 the thread is ending, 2 go on in the
    // emulator at r[15] (an instruction the recompiler could not translate)
    uint32_t stop;
} NrcCpu;

typedef void (*NrcGuestFn)(NrcCpu *);

// What Hinoki gives the library
typedef struct NrcHost {
    uint32_t abi;
    // Calls the guest code at addr (bit 0: Thumb) that is not recompiled (an import's stub, a firmware
    // library, code the analysis missed) with the registers in *c, on the thread `thread`, and leaves the
    // registers as the call ends in *c. Returns 0, or 1 when the thread is ending
    int (*call)(void *thread, NrcCpu *c, uint32_t addr);
    // text for Hinoki's log: level 0 info, 1 warning, 2 error
    void (*log)(int level, const char *text);
} NrcHost;

// 16 bytes of the game's code as the recompiler saw them, to find out whether the game installed in Hinoki is
// the one the code was made from
typedef struct NrcCheck {
    uint32_t addr;
    uint8_t bytes[16];
} NrcCheck;

// One piece of recompiled code: the game's executable, or one of the modules it runs with (the system libraries it
// links, its own modules). The library was made for each at a fixed load address: Hinoki loads the module there.
typedef struct NrcModInfo {
    const char *name; // "eboot", or the module's name
    const char *file; // lower-case file name Hinoki's loader sees ("libc.suprx", "god.self"); "" for the executable
    uint32_t base; // address of its p_vaddr 0 (the executable: where it is linked)
    uint32_t size; // bytes from base to the end of its last segment
    uint32_t core; // 1: the rest depends on it being the right one (the executable, libc): if it is not, nothing runs natively
    uint32_t check_count;
    const NrcCheck *checks;
} NrcModInfo;

typedef struct NrcModule {
    uint32_t abi;
    uint32_t cpu_size; // sizeof(NrcCpu) as the library sees it
    const char *title_id;
    const char *build_id;
    // Once, before any code runs; `mem` is the guest's memory (guest address a is mem + a). 0: ready
    int (*init)(const NrcHost *host, uint8_t *mem);
    // The recompiled function that starts at addr (bit 0 cleared), or NULL. arm: 1 when it is ARM code
    NrcGuestFn (*lookup)(uint32_t addr, int *arm);
    // The mode (1 ARM, 0 Thumb) of the code at addr, from the function it lies in; -1 when unknown
    int (*mode_of)(uint32_t addr);
    // Runs fn on this host thread: `thread` is what `call` gets back, tpidruro the guest thread's TLS pointer
    void (*run)(void *thread, uint32_t tpidruro, NrcGuestFn fn, NrcCpu *c);
    const NrcModInfo *mods;
    uint32_t mod_count;
    uint32_t function_count;
} NrcModule;

// The library's only export
const NrcModule *nrc_module(void);

#ifdef __cplusplus
}
#endif
