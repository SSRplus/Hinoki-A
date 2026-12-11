// Vita3K emulator project
// Copyright (C) 2026 Vita3K team
// SPDX-License-Identifier: GPL-2.0-or-later

#pragma once

// Recompile mode (experimental, per game): a CPU backend. The game's own ARM code was translated to C ahead of time
// (the Nativ recompiler, on CI, from the player's own copy) and compiled into Frameworks/libnativ_recomp.dylib. When the
// player turns the mode on for that game, those functions run natively instead of through dynarmic; everything else
// (graphics, sound, input, saves, files, threads, menus) is Hinoki's, served through the same HLE as always. Code
// that was not recompiled, or that the installed game does not match, keeps running in the normal emulation.
//
// See DESIGN.md next to this file. Plain C for Swift; the C++ side is in namespace ios::recomp.

#include <stdbool.h>

#ifdef __cplusplus
extern "C" {
#endif

// The library is in the app, loads, and matches this build of Hinoki
bool v3k_nrc_available(void);
// Why not, or what it holds. Free with v3k_free_string
char *v3k_nrc_status(void);
// The library holds a recompiled build of this game (and its data is in the app)
bool v3k_nrc_has_game(const char *title_id);

#ifdef __cplusplus
}

#include <string>

struct EmuEnvState;

namespace ios::recomp {

// The game the player asked to run in recompile mode for this launch (the library sets HINOKI_RECOMP_GAME
// before launching), empty for none
bool wanted(const std::string &title_id);

// Called at every launch before the game starts: turns the native backend on for this game when the player chose
// recompile mode (and the recompiled build has it), off otherwise. The game itself starts as always.
void begin_session(EmuEnvState &emuenv, const std::string &title_id);

// True while recompiled code may be running: a save state cannot be made then (native C frames are not part of the
// emulated CPU state)
bool blocks_save_states();

} // namespace ios::recomp
#endif
