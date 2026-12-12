// Vita3K emulator project
// Copyright (C) 2026 Vita3K team
// SPDX-License-Identifier: GPL-2.0-or-later

#include "recomp.h"

#include "nrc_abi.h"

#include <cpu/functions.h>
#include <cpu/state.h>
#include <emuenv/state.h>
#include <kernel/load_self.h>
#include <kernel/state.h>
#include <kernel/thread/thread_state.h>
#include <mem/functions.h>
#include <mem/state.h>
#include <util/log.h>

#include "../bridge/vita3k_bridge.h"

#include <fmt/format.h>

#include <dlfcn.h>

#include <algorithm>
#include <atomic>
#include <cctype>
#include <cstdlib>
#include <cstring>
#include <filesystem>
#include <mutex>
#include <string>
#include <vector>

namespace stdfs = std::filesystem;

// Recompile mode: the game's own code, translated ahead of time to C and built into libnativ_recomp.dylib (see
// DESIGN.md), runs natively where the emulator would otherwise interpret it. The library has no kernel, graphics,
// sound, input or save system: every system call goes through Hinoki's own (the HLE modules, the renderer,
// the audio, the file system and the saves of every other game), by running the call on the thread's emulated CPU.
// Code that is not in the library (firmware libraries, import stubs, anything the recompiler missed) is emulated
// as always.

namespace {

struct Library {
    void *handle = nullptr;
    const NrcModule *mod = nullptr;
    std::string error;
};

Library g_lib;
std::once_flag g_load_once;

stdfs::path app_folder() {
    Dl_info info{};
    if (!dladdr(reinterpret_cast<const void *>(&app_folder), &info) || !info.dli_fname)
        return {};
    return stdfs::path(info.dli_fname).parent_path();
}

void load_library() {
    std::call_once(g_load_once, [] {
        const stdfs::path folder = app_folder();
        if (folder.empty()) {
            g_lib.error = "Hinoki could not find its own folder.";
            return;
        }
        const stdfs::path library = folder / "Frameworks" / "libnativ_recomp.dylib";
        std::error_code ec;
        if (!stdfs::exists(library, ec)) {
            g_lib.error = "This build of Hinoki has no recompiled game in it.";
            return;
        }
        void *handle = dlopen(library.c_str(), RTLD_NOW | RTLD_LOCAL);
        if (!handle) {
            const char *why = dlerror();
            g_lib.error = std::string("The recompiled game could not be loaded: ") + (why ? why : "unknown error");
            return;
        }
        using ModuleFn = const NrcModule *(*)();
        const auto get = reinterpret_cast<ModuleFn>(dlsym(handle, "nrc_module"));
        const NrcModule *mod = get ? get() : nullptr;
        if (!mod || mod->abi != NRC_ABI || mod->cpu_size != sizeof(NrcCpu)) {
            g_lib.error = "The recompiled game was built for another version of Hinoki.";
            dlclose(handle);
            return;
        }
        g_lib.handle = handle;
        g_lib.mod = mod;
    });
}

// ---- the native backend ----

// 0 not in this session, 1 waiting for the first recompiled function, 2 checked and running, 3 off for this session
std::atomic<int> g_state{ 0 };
std::mutex g_check_mutex;
EmuEnvState *g_env = nullptr;
bool g_initialized = false;

// What the library gets back with each call into the emulator
struct ThreadContext {
    CPUState *state;
    ThreadState *thread;
};

constexpr uint32_t APSR_FLAGS = 0xF8000000u;

// The library's registers into the emulated CPU
void store_registers(CPUState &state, const NrcCpu &c) {
    for (size_t i = 0; i < 13; i++)
        write_reg(state, i, c.r[i]);
    write_sp(state, c.r[13]);
    write_lr(state, c.r[14]);
    const uint32_t flags = (c.n << 31) | (c.z << 30) | (c.c << 29) | (c.v << 28) | (c.q << 27);
    write_cpsr(state, (read_cpsr(state) & ~APSR_FLAGS) | flags);
    write_fpscr(state, c.fpscr);
    for (size_t i = 0; i < 64; i++) {
        float f;
        std::memcpy(&f, &c.vfp.s[i], sizeof f);
        write_float_reg(state, i, f);
    }
}

// The emulated CPU's registers into the library's
void load_registers(CPUState &state, NrcCpu &c) {
    for (size_t i = 0; i < 13; i++)
        c.r[i] = read_reg(state, i);
    c.r[13] = read_sp(state);
    c.r[14] = read_lr(state);
    c.r[15] = read_pc(state);
    const uint32_t cpsr = read_cpsr(state);
    c.n = (cpsr >> 31) & 1;
    c.z = (cpsr >> 30) & 1;
    c.c = (cpsr >> 29) & 1;
    c.v = (cpsr >> 28) & 1;
    c.q = (cpsr >> 27) & 1;
    c.fpscr = read_fpscr(state);
    for (size_t i = 0; i < 64; i++) {
        const float f = read_float_reg(state, i);
        std::memcpy(&c.vfp.s[i], &f, sizeof f);
    }
}

int host_call(void *thread, NrcCpu *c, uint32_t addr) {
    auto *context = static_cast<ThreadContext *>(thread);
    store_registers(*context->state, *c);
    const bool alive = context->thread->run_native_call(addr);
    load_registers(*context->state, *c);
    return alive ? 0 : 1;
}

void host_log(int level, const char *text) {
    if (level >= 2)
        LOG_ERROR("Recomp: {}", text);
    else if (level == 1)
        LOG_WARN("Recomp: {}", text);
    else
        LOG_INFO("Recomp: {}", text);
}

const NrcHost g_host = { NRC_ABI, &host_call, &host_log };

void switch_off(const std::string &why) {
    LOG_ERROR("Recomp: {}. The game runs in the normal emulation.", why);
    v3k_set_session_message(("Recompile mode is off for this launch: " + why + ". The game runs normally.").c_str());
    g_state.store(3, std::memory_order_release);
}

// Per piece of recompiled code (the executable, each module): 0 not checked yet, 1 matches the installed game, 2 does not
constexpr uint32_t MAX_MODS = 160;
std::atomic<int> g_mod_state[MAX_MODS];

// Where the recompiled build wants each module loaded (the load hook below): lower-case file name -> base
uint32_t module_base_for(const std::string &path) {
    if (g_state.load(std::memory_order_acquire) == 0 || !g_lib.mod)
        return 0;
    std::string p = path;
    std::transform(p.begin(), p.end(), p.begin(), [](unsigned char ch) { return ch == '\\' ? '/' : static_cast<char>(std::tolower(ch)); });
    const auto ends_with = [&](const std::string &tail) {
        return p.size() >= tail.size() && p.compare(p.size() - tail.size(), tail.size(), tail) == 0;
    };
    for (uint32_t i = 0; i < g_lib.mod->mod_count; i++) {
        const NrcModInfo &mi = g_lib.mod->mods[i];
        if (!mi.file[0])
            continue;
        const std::string file = mi.file;
        if (p == file || ends_with("/" + file) || ends_with(":" + file))
            return mi.base;
    }
    return 0;
}

// Is what Hinoki has loaded for this module the one the code was made from? (16 bytes of its code at some functions.)
// Returns 1 yes, 2 no, 0 it is not loaded (yet)
int check_module(const MemState &mem, const NrcModInfo &mi) {
    if (!mi.check_count || !is_valid_addr_range_size(mem, mi.base, mi.size ? mi.size : 1))
        return 0;
    const uint8_t *const base = mem.memory.get();
    uint32_t bad = 0, first_bad = 0;
    for (uint32_t i = 0; i < mi.check_count; i++) {
        if (std::memcmp(base + mi.checks[i].addr, mi.checks[i].bytes, sizeof mi.checks[i].bytes) != 0) {
            if (!bad)
                first_bad = mi.checks[i].addr;
            bad++;
        }
    }
    // (a handful of samples can hold a word the loader rewrote: a relocation. A different build differs everywhere)
    if (bad * 10 > mi.check_count) {
        LOG_ERROR("Recomp: {} is not the build the recompiled code was made from ({} of {} samples differ, first at {:#x})", mi.name, bad, mi.check_count, first_bad);
        return 2;
    }
    LOG_INFO("Recomp: {} matches ({} of {} code samples)", mi.name, mi.check_count - bad, mi.check_count);
    return 1;
}

// The modules everything depends on (the executable, libc) must be loaded and right before anything runs natively
// (their variables are used by address): wrong, and the whole mode is off; not loaded yet, not yet. 1 ready
bool core_ready(const MemState &mem) {
    const NrcModule &m = *g_lib.mod;
    bool ready = true;
    for (uint32_t i = 0; i < m.mod_count; i++) {
        if (!m.mods[i].core || g_mod_state[i].load(std::memory_order_acquire) == 1)
            continue;
        const int r = check_module(mem, m.mods[i]);
        if (r == 2) {
            g_mod_state[i].store(2, std::memory_order_release);
            switch_off(fmt::format("{} is not the one the recompiled build was made from (build {})", m.mods[i].name, m.build_id));
            return false;
        }
        if (r == 1)
            g_mod_state[i].store(1, std::memory_order_release);
        else
            ready = false;
    }
    return ready;
}

bool native_run(CPUState &state, CPUStop &stop) {
    const int mode = g_state.load(std::memory_order_acquire);
    if (mode == 0 || mode == 3 || !g_lib.mod)
        return false;

    const NrcModule &m = *g_lib.mod;
    const uint32_t cpsr = read_cpsr(state);
    const bool thumb = (cpsr & 0x20) != 0;
    const uint32_t addr = read_pc(state) & ~1u;

    if (mode == 1) {
        std::lock_guard<std::mutex> lock(g_check_mutex);
        if (!g_initialized) {
            g_initialized = true;
            if (m.init(&g_host, state.mem->memory.get()) != 0) {
                switch_off("the recompiled build did not start");
                return false;
            }
        }
    }
    int arm = 0;
    const NrcGuestFn fn = m.lookup(addr, &arm);
    if (!fn || (arm != 0) == thumb)
        return false;

    // which piece of the build it belongs to
    uint32_t idx = m.mod_count;
    for (uint32_t i = 0; i < m.mod_count; i++) {
        if (addr >= m.mods[i].base && addr - m.mods[i].base < m.mods[i].size) {
            idx = i;
            break;
        }
    }
    if (idx >= m.mod_count || idx >= MAX_MODS)
        return false;

    if (mode == 1) {
        std::lock_guard<std::mutex> lock(g_check_mutex);
        if (g_state.load(std::memory_order_acquire) == 1 && core_ready(*state.mem)) {
            LOG_INFO("Recomp: running natively (build {})", m.build_id);
            g_state.store(2, std::memory_order_release);
        }
        if (g_state.load(std::memory_order_acquire) != 2)
            return false;
    }
    if (g_mod_state[idx].load(std::memory_order_acquire) != 1) {
        std::lock_guard<std::mutex> lock(g_check_mutex);
        if (g_mod_state[idx].load(std::memory_order_acquire) == 0) {
            const int r = check_module(*state.mem, m.mods[idx]);
            if (r)
                g_mod_state[idx].store(r, std::memory_order_release);
        }
        if (g_mod_state[idx].load(std::memory_order_acquire) != 1)
            return false;
    }

    const ThreadStatePtr thread = g_env->kernel.get_thread(state.thread_id);
    if (!thread)
        return false;
    ThreadContext context{ &state, thread.get() };

    NrcCpu c{};
    load_registers(state, c);
    m.run(&context, read_tpidruro(state), fn, &c);
    store_registers(state, c);

    stop = CPUStop{};
    if (c.stop == 1) {
        // the thread is ending: the loop that called us sees it
        return true;
    }
    if (c.stop == 2) {
        // an instruction the recompiler could not translate: the emulation goes on from it, in the mode of its function
        const int where = m.mode_of(c.r[15]);
        const bool in_thumb = where < 0 ? thumb : where == 0;
        write_pc(state, in_thumb ? (c.r[15] | 1u) : c.r[15]);
        return false;
    }
    // the function returned to its caller
    write_pc(state, c.r[14]);
    if ((c.r[14] & ~1u) == (state.return_pc & ~1u)) {
        stop.returned = true;
        return true;
    }
    return false;
}

} // namespace

extern "C" {

bool v3k_nrc_available(void) {
    load_library();
    return g_lib.mod != nullptr;
}

char *v3k_nrc_status(void) {
    load_library();
    if (g_lib.mod)
        return strdup(fmt::format("Recompiled build of {} ({} functions)", g_lib.mod->title_id, g_lib.mod->function_count).c_str());
    return strdup(g_lib.error.c_str());
}

bool v3k_nrc_has_game(const char *title_id) {
    if (!title_id || !*title_id || !v3k_nrc_available())
        return false;
    return std::strcmp(g_lib.mod->title_id, title_id) == 0;
}

} // extern "C"

namespace ios::recomp {

bool wanted(const std::string &title_id) {
    const char *selected = std::getenv("HINOKI_RECOMP_GAME");
    return selected && title_id == selected && v3k_nrc_has_game(title_id.c_str());
}

void begin_session(EmuEnvState &emuenv, const std::string &title_id) {
    // every launch starts as a normal one
    set_native_run_hook(nullptr);
    g_state.store(0, std::memory_order_release);
    g_initialized = false;
    for (auto &s : g_mod_state)
        s.store(0, std::memory_order_relaxed);
    set_module_base_hook(nullptr);
    g_host_thread_stack_size.store(0, std::memory_order_relaxed);
    if (!wanted(title_id))
        return;

    load_library();
    if (!g_lib.mod || g_lib.mod->mod_count == 0 || g_lib.mod->mod_count > MAX_MODS) {
        LOG_ERROR("Recomp: {}", g_lib.error.empty() ? std::string("the recompiled build has no code") : g_lib.error);
        return;
    }

    g_env = &emuenv;
    // recompiled functions are C functions with big frames, on the host thread of the guest thread
    g_host_thread_stack_size.store(32u * 1024 * 1024, std::memory_order_relaxed);
    g_state.store(1, std::memory_order_release);
    set_native_run_hook(&native_run);
    set_module_base_hook(&module_base_for);
    LOG_INFO("Recomp: recompile mode for {} (the game, its saves and its settings are Hinoki's own)", title_id);
}

bool blocks_save_states() {
    const int mode = g_state.load(std::memory_order_acquire);
    return mode == 1 || mode == 2;
}

} // namespace ios::recomp
