#!/usr/bin/env python3
"""Hinoki's recompile mode: builds a game as libnativ_recomp.dylib plus the small data it needs, on a Mac runner.
Placed in the patched Nativ checkout (dev/ios/) by apply.py; reuses build_ge2rb.py's steps (firmware, decrypting the
game, analysis, recompilation) and differs where it counts: the result is a library for Hinoki, not an app.

  build_recomp.py --firmware <folder with PSVUPDAT.PUP, PSP2UPDAT.PUP> --game <folder with app/<title id>[, patch/<title id>]>
                  --out <folder>

Output:
  <out>/libnativ_recomp.dylib      the recompiled game and Nativ's runtime (no game files: its code, made from the copy)
  <out>/Recomp/<title id>/         launch.txt, build_id.txt, shaders.txt and the memory images (.img): what Hinoki embeds in the app

The game's files (app0) and the system fonts are not exported: Hinoki already holds both, installed by the player."""
import argparse
import glob
import hashlib
import os
import shutil
import subprocess
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import build_ge2rb as b   # noqa: E402  (the same steps, the same checkout)

ROOT = b.ROOT
TITLE = b.TITLE


def build_library(v):
    g = v.Game(TITLE, "build")
    out = os.path.join(g.OUT, "ios", "libnativ_recomp.dylib")
    os.makedirs(os.path.dirname(out), exist_ok=True)
    srcs = sorted(glob.glob(os.path.join(glob.escape(os.path.join(v.PACKS, g.PACK)), "*.c")))
    exports = os.path.join(ROOT, "runtime", "platform", "ios", "nrc_exports.txt")
    ld = f"-dynamiclib -install_name @rpath/libnativ_recomp.dylib -Wl,-exported_symbols_list,{exports}"
    env = dict(os.environ, TARGET="ios", RECOMP_GAME_ADDRS=g.GAME_ADDRS, RECOMP_PACK_SOURCES=os.pathsep.join(srcs), RECOMP_LDFLAGS=ld)
    env.pop("RECOMP_RUN_ENV", None)   # (the settings travel in launch.txt)
    b.say("::group::compile the library for iOS")
    r = subprocess.run([sys.executable, os.path.join(ROOT, "runtime", "build.py"), os.path.join(g.OUT, g.BASE), out]
                       + [os.path.join(g.OUT, "mod_" + m) for m in g.ALL], env=env)
    b.say("::endgroup::")
    if r.returncode or not os.path.isfile(out):
        b.die("the iOS library did not build")
    subprocess.run(["xcrun", "strip", "-S", "-x", out], check=True)   # (debug info and local symbols: the exports stay)
    # only nrc_* may be visible: anything else would be a second SDL in Hinoki's process
    nm = subprocess.run(["nm", "-gU", out], capture_output=True, text=True).stdout.split()
    leaked = [s for s in nm if s.startswith("_") and not s.startswith(("_nrc_",)) and s[1:2].isalpha() and not s.startswith(("_$", "__"))]
    allowed = {"_nrc_api_version", "_nrc_title_id", "_nrc_run"}
    extra = sorted(set(s for s in leaked if s not in allowed))
    if extra:
        b.say(f"::warning::the library exports more than nrc_*: {', '.join(extra[:10])}")
    return g, out


def export_data(v, g, lib, out):
    names = b.images_of(g)
    h = hashlib.sha256()
    for f in [lib] + [os.path.join(g.OUT, n) for n in names]:
        with open(f, "rb") as fh:
            for chunk in iter(lambda: fh.read(1 << 20), b""):
                h.update(chunk)
    bid = h.hexdigest()[:20]
    data = os.path.join(out, "Recomp", TITLE)
    shutil.rmtree(data, ignore_errors=True)
    os.makedirs(data)
    for n in names:
        shutil.copyfile(os.path.join(g.OUT, n), os.path.join(data, n))
    shipped = os.path.join(v.PACKS, g.PACK, "shaders.txt")
    if os.path.isfile(shipped):
        shutil.copyfile(shipped, os.path.join(data, "shaders.txt"))
    with open(os.path.join(data, "launch.txt"), "w", encoding="utf-8") as f:
        f.write(b.launch_text(v, g))
    with open(os.path.join(data, "build_id.txt"), "w") as f:
        f.write(bid + "\n")
    return bid


def main():
    a = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    a.add_argument("--firmware", required=True)
    a.add_argument("--game", required=True)
    a.add_argument("--out", required=True)
    a.add_argument("--force", action="store_true")
    o = a.parse_args()
    if not os.environ.get("ATIV_DUMP"):
        b.die("set ATIV_DUMP (the library folder, outside the repository)")
    if o.force:
        os.environ["FORCE"] = "1"
    out = os.path.abspath(o.out)
    os.makedirs(out, exist_ok=True)
    b.firmware(os.path.abspath(o.firmware))
    shutil.rmtree(o.firmware, ignore_errors=True)
    b.add_game(os.path.abspath(o.game), os.environ["ATIV_DUMP"])
    shutil.rmtree(o.game, ignore_errors=True)
    for step in ("import", "analyze", "recompile"):
        b.vita(step, TITLE)
    import vitarecomp as v
    g, lib = build_library(v)
    bid = export_data(v, g, lib, out)
    shutil.copyfile(lib, os.path.join(out, "libnativ_recomp.dylib"))
    b.say(f"library: {os.path.join(out, 'libnativ_recomp.dylib')} ({os.path.getsize(lib) / 1e6:.0f} MB), build id {bid}")


if __name__ == "__main__":
    main()
