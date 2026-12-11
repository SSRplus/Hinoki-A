# Recompile mode (experimental, per game)

Recompile mode is a **CPU backend**, not a second emulator. A game's own ARM/Thumb code is translated to C ahead of time
(the Nativ recompiler, SSRplus/nativ-SP-GE2RBiOS, on CI, from the player's own copy) and compiled into
`Frameworks/libnativ_recomp.dylib`. With the mode on, those functions run natively instead of through dynarmic.
**Everything else is Hinoki's**: rendering and resolution scale, shader fixes, sound, touch/controller input, HUD, menus,
settings, files, threads, library, and the save data (the same Vita3K `ux0`/`savedata0` files as normal mode).
Nothing of the Nativ runtime (window, UI, SDL, audio, kernel, GPU, saves) is in the app.

## How a run works

- The game loads exactly as always (Hinoki's loader puts the eboot and the firmware modules in guest memory, at the same
  addresses Nativ recompiled for). The original code stays in guest memory.
- `cpu::run()` (vita3k/cpu/src/cpu.cpp) asks an optional hook first. `ios/recomp/recomp.cpp` looks the thread's PC up in the
  library's function table. Found (and ARM/Thumb mode matches): the recompiled function runs on the thread's own host
  stack. Not found: dynarmic runs as usual, so un-recompiled code, firmware libraries and anything missed just work.
- A recompiled function that calls out of the game (an import stub, a firmware function) goes back through the shim
  (`nativ/nrc_shim.c`): registers are copied into the emulated CPU, `ThreadState::run_native_call()` runs the callee in
  dynarmic (the SVC, HLE and kernel path are the normal ones), and the registers come back. Hot libc imports
  (memcpy, memset, strlen, ...) are done natively in the shim.
- An instruction the recompiler could not translate stops the native frames; dynarmic continues from that instruction.
- Guest memory is the same block (`recomp_mem + addr` is Vita3K's `mem.memory + addr`).

## Safety nets

- The library carries 16-byte samples of the game's code; at the first recompiled function they are compared with the
  installed game. Another version (an update patch, cheats, mods) switches the mode off for the session: normal emulation
  and a message, never a crash.
- Every launch resets the backend; closing a game returns to the library as for any game (nothing calls `exit()`).

## Limits

- Save states are unavailable while the mode is on (native C frames cannot be snapshotted). Normal saves are untouched.
- A guest `longjmp` into native frames is not supported (logged once).
- Pausing takes effect at the next call out of the game.
- Thread host stacks are 32 MiB in this mode (recompiled frames are large).
- Experimental: tried on PCSE00789 only.

## Building

`.ci/build-recomp-ios.sh` (called by the iOS workflow when `recomp_game_url` is given): downloads happen first in the job;
`nativ/build_recomp.py` trims Nativ's pack to the game's own code (no firmware libraries are recompiled), runs Nativ's
import/analyze/recompile, compiles the generated C with `nrc_shim.c` and the function/sample tables, and links
`libnativ_recomp.dylib` exporting only `nrc_module` (`nrc_abi.h` is the contract). The IPA holds code made from the player's
copy, so the workflow uploads it to a draft release, never to a public artifact.
