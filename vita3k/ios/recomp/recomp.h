// Vita3K emulator project
// Copyright (C) 2026 Vita3K team
// SPDX-License-Identifier: GPL-2.0-or-later

#pragma once

// Recompile mode (experimental, per game): instead of emulating a game, Hinoki can run a build of it
// that was recompiled ahead of time (the Nativ approach: the game's ARM code translated to C and
// compiled into a native library on CI, from the player's own copy). Only that one game comes over: the
// library is built by .ci/build-recomp-ios.sh and sits in Frameworks/libnativ_recomp.dylib, its small
// data (memory images, launch settings) in Recomp/<title id>/ inside the app. Everything else the game
// needs comes from Hinoki's own install: its game files (ux0/app, ux0/patch) and the system fonts (sa0).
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

namespace ios::recomp {

// The game the player asked to run in recompile mode for this launch (the library sets HINOKI_RECOMP_GAME
// before launching), empty for none
bool wanted(const std::string &title_id);

// Runs the game in the recompiled build, on the calling (main) thread. Returns only if it could not start
// (the reason goes to the session message); once running, closing the game ends the app.
int run(const std::string &title_id);

} // namespace ios::recomp
#endif
