#!/usr/bin/env python3
"""Hinoki's recompile mode: turns a game's own code into libnativ_recomp.dylib, on a Mac runner.

  build_recomp.py --nativ <Nativ checkout> --firmware <folder with PSVUPDAT.PUP> --game <folder with app/<title id>[, patch/<title id>]> --out <folder>

Uses the Nativ recompiler (SSRplus/nativ-SP-GE2RBiOS: decrypt, analysis, ARM/Thumb to C) and nothing else of Nativ: no kernel,
graphics, sound, input, window or save system, no SDL, FFmpeg or SPIRV-Cross. Whatever the game asks of the console goes back to
Hinoki, which serves it for every other game too (vita3k/ios/recomp/nativ/nrc_shim.c is the whole glue).

What is recompiled is everything of the game's that runs: its executable, the modules it ships (LOAD_MODULES) and the system
libraries it links (libc, libfios2, ...), exactly as Nativ's pack lists them, except the graphics driver libraries (libgxm,
libgpu), which are Hinoki's renderer's business: Hinoki draws with its own. Hinoki loads each module at the address it was
recompiled for.

Output:
  <out>/libnativ_recomp.dylib   the recompiled code. No game file, no data: code made from the player's copy
"""
import argparse
import concurrent.futures as cf
import glob
import hashlib
import os
import re
import shutil
import struct
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ABI_DIR = os.path.dirname(HERE)          # vita3k/ios/recomp: nrc_abi.h
CHECKS = 512                             # samples of the game's code the library carries
SDK_MIN = "15.0"
# the graphics driver: Hinoki draws with its own renderer, not with the console's libraries
SKIP_MODULES = ("libgxm_es4", "libgpu_es4")
SAMPLES_PER_MODULE = 96
CORE_MODULES = ("libc",)


def say(s):
    print(s, flush=True)


def die(s):
    print(f"::error::{s}", flush=True)
    sys.exit(1)


def run(cmd, **kw):
    r = subprocess.run(cmd, **kw)
    if r.returncode:
        die(f"failed ({r.returncode}): {' '.join(str(c) for c in cmd[:6])} ...")


def trim_pack(root, title):
    """The pack for Hinoki: Nativ's, without the graphics driver libraries. The modules after them move up in the list, and a
    module's address is its place in the list, so the pack's seeds (function addresses in the modules) move with them."""
    path = os.path.join(root, "packs", title, "pack.toml")
    text = open(path, encoding="utf-8").read()
    m = re.search(r'^MODULES = "(.*)"$', text, re.M)
    s = re.search(r'^FUNCTION_SEEDS = "(.*)"$', text, re.M)
    if not m:
        die(f"{path} is not the pack this script was written for (no MODULES): update build_recomp.py")
    mods = m.group(1).split()
    dropped = [i for i, name in enumerate(mods) if name in SKIP_MODULES]
    keep = [name for name in mods if name not in SKIP_MODULES]
    text = text.replace(m.group(0), 'MODULES = "%s"' % " ".join(keep))
    if s and dropped:
        out = []
        for seed in s.group(1).split():
            addr = int(seed.split(":")[0], 16)
            slot = (addr - 0x88000000) >> 24 if 0x88000000 <= addr < 0xFFE00000 else -1
            if slot in dropped:
                continue
            if slot >= 0:
                slot2 = slot - sum(1 for d in dropped if d < slot)
                addr = (addr & 0xFFFFFF) + 0x88000000 + (slot2 << 24)
                seed = "0x%x:%s" % (addr, seed.split(":", 1)[1]) if ":" in seed else "0x%x" % addr
            out.append(seed)
        text = text.replace(s.group(0), 'FUNCTION_SEEDS = "%s"' % " ".join(out))
    open(path, "w", encoding="utf-8", newline="\n").write(text)
    say(f"modules: {' '.join(keep)} (and the game's own, from LOAD_MODULES); not recompiled: {' '.join(SKIP_MODULES)}")


def support_update(root, title, library):
    """The update the player's copy came with (patch/<title id> in game.zip). Nativ's pack knows the builds it was made on
    (by the hash of the executable): the update's is added here, from the copy itself, so that the code is recompiled from
    the updated game, the one Hinoki runs when the update is installed. Its modules, where it changes them, replace the
    originals for the analysis. An update that leaves the executable as it was needs nothing."""
    W = os.path.join(library, "decrypted", title)
    patch, app0 = os.path.join(W, "patch0"), os.path.join(W, "app0")
    pack = os.path.join(root, "packs", title, "pack.toml")
    text = open(pack, encoding="utf-8").read()
    m = re.search(r'^ELF = "(.*)"$', text, re.M)
    elf = os.path.join(patch, m.group(1) if m else "eboot.bin.elf")
    if not os.path.isdir(patch):
        say("no update in game.zip: the game is recompiled as it is (version 1.00)")
        return
    if os.path.isfile(elf):
        digest = hashlib.sha256(open(elf, "rb").read()).hexdigest()
        if digest in text:
            say(f"the update's executable is a version the pack knows ({digest[:12]})")
        else:
            text = text.rstrip("\n") + '\n\n[versions."update"]\nsha256 = "%s"\nstatus = "supported"\n' % digest
            # (the pack's seeds name functions of the original executable: in another build they are other addresses, and
            # a function the analysis does not find simply stays emulated)
            s = re.search(r'^FUNCTION_SEEDS = "(.*)"$', text, re.M)
            if s:
                keep = [x for x in s.group(1).split() if not 0x81000000 <= int(x.split(":")[0], 16) < 0x88000000]
                text = text.replace(s.group(0), 'FUNCTION_SEEDS = "%s"' % " ".join(keep))
            open(pack, "w", encoding="utf-8", newline="\n").write(text)
            say(f"the update changes the executable: recompiling the updated game (sha256 {digest[:12]})")
    else:
        say("the update does not change the executable")
    n = 0
    for d, _sub, names in os.walk(patch):
        for name in names:
            if name.endswith(".elf"):
                rel = os.path.relpath(os.path.join(d, name), patch)
                if os.path.isfile(os.path.join(app0, rel)):
                    shutil.copyfile(os.path.join(d, name), os.path.join(app0, rel))
                    n += 1
    if n:
        say(f"{n} of the game's module(s) are the update's")


def elf_segments(path):
    """(bytes, [(vaddr, file offset, filesz, memsz)]) of a 32-bit ELF's loadable segments"""
    d = open(path, "rb").read()
    if d[:4] != b"\x7fELF" or d[4] != 1:
        die(f"{path} is not a 32-bit ELF")
    phoff, = struct.unpack_from("<I", d, 28)
    phentsize, phnum = struct.unpack_from("<HH", d, 42)
    segs = []
    for i in range(phnum):
        p_type, off, vaddr, _paddr, filesz, memsz, _flags, _align = struct.unpack_from("<8I", d, phoff + i * phentsize)
        if p_type == 1 and memsz:
            segs.append((vaddr, off, filesz, memsz))
    if not segs:
        die(f"{path} has no loadable segment")
    return d, segs


ARM_RE = re.compile(r"int recomp_is_arm(?:_\w+)?\(uint32_t a\) \{(.*?)default:", re.S)
CASE_RE = re.compile(r"case 0x([0-9a-f]+)u:")
FN_RE = re.compile(r"case 0x([0-9a-f]+)u: return fn_[0-9a-f]+;")


def c_string(s):
    return '"' + s.replace("\\", "\\\\").replace('"', '\\"') + '"'


def make_tables(g, out_c):
    """nrc_tables.c: what the recompiler made, piece by piece (the executable, then each module): where it is loaded, how far
    it reaches, its functions (address order, ARM or Thumb) and 16-byte samples of its code, which Hinoki compares with
    what it has loaded before it runs any of that code. Returns the generated sources."""
    sources = sorted(glob.glob(os.path.join(glob.escape(g.OUT), "*.c")))
    if not sources:
        die(f"no generated code in {g.OUT}")
    entries, arm = set(), set()
    for f in sources:
        text = open(f, encoding="utf-8", errors="replace").read()
        entries.update(int(x, 16) for x in FN_RE.findall(text))
        for blk in ARM_RE.findall(text):
            arm.update(int(x, 16) for x in CASE_RE.findall(blk))
    if not entries:
        die("the generated code has no function tables (recomp_lookup): the recompiler's output changed; build_recomp.py needs updating")
    entries = sorted(entries)

    # the pieces: (name, file Hinoki's loader sees, base, elf, core)
    pieces = [("eboot", "", None, os.path.join(g.W, "elf", g.ELF), True)]
    for i, m in enumerate(g.ALL):
        rel = g.LPATH[m] if m in g.LPATH else m + ".suprx"
        pieces.append((m, rel.replace("\\", "/").lower(), g.mod_base(i), g.modelf(m), m in CORE_MODULES))

    infos = []
    for name, rel, base, elf, core in pieces:
        if not os.path.isfile(elf):
            die(f"{elf} (the code of {name}) is missing")
        data, segs = elf_segments(elf)
        delta = 0 if base is None else base
        lo = min(v for v, _o, _f, _m in segs) + delta
        hi = max(v + m for v, _o, _f, m in segs) + delta
        if base is not None:
            lo = base
        def sample(addr):
            for vaddr, off, filesz, _m in segs:
                a0 = vaddr + delta
                if a0 <= addr and addr + 16 <= a0 + filesz:
                    return data[off + addr - a0: off + addr - a0 + 16]
            return None
        inside = [a for a in entries if lo <= a < hi]
        readable = [(a, s) for a in inside for s in [sample(a)] if s is not None]
        step = max(1, len(readable) // SAMPLES_PER_MODULE)
        chosen = readable[::step][:SAMPLES_PER_MODULE]
        infos.append((name, rel, lo, hi - lo, core, chosen, len(inside)))

    with open(out_c, "w", newline="\n") as f:
        f.write('#include "nrc_abi.h"\n')
        f.write("const uint32_t nrc_fn_entries[] = {%s};\n" % ",".join("0x%xu" % a for a in entries))
        f.write("const uint8_t nrc_fn_arm[] = {%s};\n" % ",".join("1" if a in arm else "0" for a in entries))
        f.write("const uint32_t nrc_fn_count = %d;\n" % len(entries))
        for i, (_n, _r, _b, _s, _c, chosen, _cnt) in enumerate(infos):
            f.write("static const NrcCheck checks_%d[] = {%s{0,{0}}};\n" % (i, "".join("{0x%xu,{%s}}," % (a, ",".join(str(x) for x in s)) for a, s in chosen)))
        f.write("const NrcModInfo nrc_mods[] = {\n")
        for i, (n, r, b, s, c, chosen, _cnt) in enumerate(infos):
            f.write("{%s,%s,0x%xu,0x%xu,%d,%d,checks_%d},\n" % (c_string(n), c_string(r), b, s, 1 if c else 0, len(chosen), i))
        f.write("};\n")
        f.write("const uint32_t nrc_mod_count = %d;\n" % len(infos))
    for n, r, b, s, c, chosen, cnt in infos:
        say(f"  {n:34} {b:#010x} +{s:#x}  {cnt:6} functions, {len(chosen)} samples{'  (core)' if c else ''}")
    say(f"{len(entries)} recompiled functions in {len(infos)} pieces ({sum(1 for a in entries if a in arm)} ARM)")
    return sources


def memory_gb():
    try:
        return os.sysconf("SC_PHYS_PAGES") * os.sysconf("SC_PAGE_SIZE") / 1e9
    except (ValueError, OSError):
        return 7


def main():
    a = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    a.add_argument("--nativ", required=True)
    a.add_argument("--firmware", required=True)
    a.add_argument("--game", required=True)
    a.add_argument("--out", required=True)
    o = a.parse_args()
    root = os.path.abspath(o.nativ)
    if not os.environ.get("ATIV_DUMP"):
        die("set ATIV_DUMP (the library folder, outside the repository)")
    sys.path.insert(0, os.path.join(root, "dev", "ios"))
    sys.path.insert(0, os.path.join(root, "pipeline"))
    import build_ge2rb as b   # noqa: E402  (its steps: decrypting the game, running the pipeline's stages)
    title = b.TITLE
    out = os.path.abspath(o.out)
    os.makedirs(out, exist_ok=True)

    say("::group::firmware (the system libraries the game links) and the game")
    b.firmware(os.path.abspath(o.firmware))
    shutil.rmtree(o.firmware, ignore_errors=True)
    trim_pack(root, title)
    b.add_game(os.path.abspath(o.game), os.environ["ATIV_DUMP"])
    shutil.rmtree(o.game, ignore_errors=True)
    support_update(root, title, os.environ["ATIV_DUMP"])
    say("::endgroup::")
    for step in ("import", "analyze", "recompile"):
        say(f"::group::{step}")
        b.vita(step, title)
        say("::endgroup::")

    import vitarecomp as v
    g = v.Game(title, "build")
    elf = os.path.join(g.W, "elf", g.ELF)
    bid = hashlib.sha256(open(elf, "rb").read()).hexdigest()[:16]
    commit = subprocess.run(["git", "-C", root, "rev-parse", "--short", "HEAD"], capture_output=True, text=True).stdout.strip()
    bid = f"{bid}.{commit or 'nativ'}"

    work = os.path.join(g.OUT, "ios_lib")
    shutil.rmtree(work, ignore_errors=True)
    os.makedirs(work)
    tables = os.path.join(work, "nrc_tables.c")
    generated = make_tables(g, tables)
    if len(generated) > 4000:
        die('unexpectedly many generated files')

    sdk = subprocess.run(["xcrun", "--sdk", "iphoneos", "--show-sdk-path"], capture_output=True, text=True).stdout.strip()
    cc = subprocess.run(["xcrun", "--sdk", "iphoneos", "-f", "clang"], capture_output=True, text=True).stdout.strip()
    if not sdk or not cc:
        die("no iPhoneOS SDK or clang (Xcode)")
    target = ["-target", f"arm64-apple-ios{SDK_MIN}", "-isysroot", sdk]
    flags = ["-O2", "-ffp-contract=off", "-w", "-fPIC", "-fvisibility=hidden"] + target
    incs = ["-I", os.path.join(root, "recompiler"), "-I", g.OUT, "-I", ABI_DIR]
    jobs = [(s, os.path.join(work, os.path.basename(s) + ".o"), ["-DRECOMP_GUEST_CODE"]) for s in generated]
    jobs.append((os.path.join(HERE, "nrc_shim.c"), os.path.join(work, "nrc_shim.o"),
                 [f'-DNRC_TITLE_ID="{title}"', f'-DNRC_BUILD_ID="{bid}"']))
    jobs.append((tables, os.path.join(work, "nrc_tables.o"), []))

    def compile_one(job):
        src, obj, extra = job
        r = subprocess.run([cc, "-c"] + flags + incs + extra + [src, "-o", obj], capture_output=True, text=True)
        return src, r

    n = max(1, min(int(memory_gb() // 2.5), os.cpu_count() or 1))
    say(f"::group::compile {len(jobs)} files, {n} at a time")
    failed = False
    with cf.ThreadPoolExecutor(n) as pool:
        for src, r in pool.map(compile_one, jobs):
            say(f"{os.path.basename(src)}: {'ok' if r.returncode == 0 else 'FAILED'}")
            if r.returncode:
                failed = True
                say((r.stdout + r.stderr)[-3000:])
    say("::endgroup::")
    if failed:
        die("the recompiled code did not compile")

    lib = os.path.join(out, "libnativ_recomp.dylib")
    exports = os.path.join(HERE, "exports.txt")
    run([cc, "-dynamiclib"] + target + ["-install_name", "@rpath/libnativ_recomp.dylib",
        f"-Wl,-exported_symbols_list,{exports}", "-Wl,-dead_strip", "-o", lib] + [j[1] for j in jobs])
    subprocess.run(["xcrun", "strip", "-S", "-x", lib], check=True)
    syms = subprocess.run(["nm", "-gU", lib], capture_output=True, text=True).stdout.split()
    extra = sorted(s for s in syms if s.startswith("_") and s != "_nrc_module" and len(s) > 2 and s[1].isalpha())
    if extra:
        say(f"::warning::the library exports more than nrc_module: {', '.join(extra[:10])}")
    say(f"library: {lib} ({os.path.getsize(lib) / 1e6:.1f} MB), build {bid}")


if __name__ == "__main__":
    main()
