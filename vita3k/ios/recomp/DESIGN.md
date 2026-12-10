# Recompile mode (experimental, per game)

Hinoki normally emulates a PS Vita game: Vita3K's CPU emulator (dynarmic, needs JIT) runs the game's ARM code.
Recompile mode runs a game another way: its ARM code was **translated to C ahead of time** (the
[Nativ](https://github.com/SSRplus/nativ-SP-GE2RBiOS) approach) and compiled into a native library, so nothing is
emulated and no JIT is needed. It is a switch on a game's page (Game settings › Recompile mode), shown only for a game
this build of Hinoki carries a recompiled version of. First target: God Eater 2 Rage Burst (PCSE00789).

## What comes over from Nativ, and what does not

Only the recompiled game and the runtime it needs underneath (kernel, memory, files, GXM→Metal, NGS audio, input):
the part Nativ calls the runtime. Nativ's launcher, library, settings screens and packaging are not brought over:
Hinoki is the launcher.

| | Where it comes from |
|---|---|
| The game's code | recompiled on CI from the player's own copy → `Frameworks/libnativ_recomp.dylib` |
| Memory images, launch settings | the same CI run → `Recomp/<title id>/` inside the app (code-derived, small) |
| The game's files (`app0`) | Hinoki's own install: `ux0/app/<id>`, with `ux0/patch/<id>` over it. Linked, not copied |
| System fonts (`sa0`) | Hinoki's own firmware install. Linked |
| Saves, settings, log | `Documents/Recomp/<id>/` (the game's working folder) |

No game file and no recompiled code is in the repository, in a public artifact or in a release: the IPA of a run that
recompiles a game goes to a **draft release** only.

## Shape (the same as the 3DS core)

```
Hinoki.app/
  Vita3K                            Hinoki. Settings toggle → HINOKI_RECOMP_GAME=<id> → session loop (main_ios.cpp)
  Frameworks/libnativ_recomp.dylib  exports nrc_api_version, nrc_title_id, nrc_run. Nothing else.
  Recomp/<id>/                      launch.txt, build_id.txt, shaders.txt, *.img
```

* `vita3k/ios/recomp/recomp.{h,cpp}`: loads the library with `dlopen` (as `n3ds.cpp` does for Azahar), prepares the
  game's working folder (`fs/app0`, `fs/sa0` as links), and calls `nrc_run(<folder>)` on the main thread.
* `main_ios.cpp`: when `ios::recomp::wanted(id)`, the session loop runs the game that way instead of
  `sdl_frontend::run`. It sits before the emulator's own set-up (guest memory reservation, crash session, watchdog)
  because the library reserves its own 4 GiB and has its own window, audio and input.
* The library carries its **own** SDL3, FFmpeg and SPIRV-Cross, private to it (`-exported_symbols_list`). C symbols
  cannot clash. Objective-C classes are global to a process, so the library's SDL is compiled with every class it
  defines renamed (`Nrc_SDL_uikitview`…, `sdl_class_rename.py`): two SDLs would otherwise share one set of classes.

## Building (CI only)

`ios.yml`, manual run, with `recomp_firmware_url` and `recomp_game_url` (direct links, hidden in the log, the same two
zips Nativ's own workflow takes):

1. `.ci/build-recomp-ios.sh` checks out Nativ (`recomp_nativ_ref`), runs `nativ/apply.py` on it, builds its iOS toolchain,
   downloads the two zips and runs `dev/ios/build_recomp.py`: decrypt → analyse → recompile → compile as a dylib.
2. `.ci/build-ios.sh` embeds `libnativ_recomp.dylib` and `Recomp/<id>/` (`RECOMP_CORE_DIR`) into the IPA as it does the 3DS core.
3. The IPA is uploaded to a draft release.

`apply.py` is the whole difference between Nativ's app and this library, kept as anchored edits so an update of Nativ
that moves them fails loudly: `main()` → `nrc_main()`, the launcher replaced by `nativ_ios_start_embedded()`, the exports,
and SDL's class renaming. Nativ itself is not forked.

## Known limits of this first version

* **Closing the game closes Hinoki.** Nativ's window code ends the process (`_exit`) when the game is closed. Returning
  to the library needs the runtime to unwind its threads: a later step.
* The game uses Nativ's own touch overlay, menu and controller handling, not Hinoki's (touch controls, HUD, save states,
  frame generation, themes). Bridging them is the next step; the C API grows for it (`nrc_set_buttons` and so on, as the
  3DS core has).
* Hinoki's pre-reserved guest memory is still held when the library reserves its 4 GiB. If the reservation fails the log says so.
* Hinoki and the library each run an SDL in one process. If the second SDL's window or audio misbehaves, the
  `session.log` in `Documents/Recomp/<id>/` and Hinoki's log say where.
* Not run on a device yet.

## Trying it

1. Install the game in Hinoki as usual (and firmware).
2. Actions › iOS › Run workflow on `claude/recomp-mode`, with the two links (and `recomp_title` PCSE00789).
3. Install the IPA from the draft release, open the game's page › Game settings › turn on Recompile mode, launch it.
4. Send `Documents/Recomp/PCSE00789/session.log`, `gaps.json` and `missed_functions.txt` (the Nativ way of finding code the
   analysis missed; seeds go in `packs/PCSE00789/pack.toml` of Nativ).
