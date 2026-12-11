#!/usr/bin/env python3
"""Hinoki's recompile mode: turns a game's own code into libnativ_recomp.dylib, on a Mac runner.

  build_recomp.py --nativ <Nativ checkout> --game <folder with app/<title id>[, patch/<title id>]> --out <folder>

Uses the Nativ recompiler (SSRplus/nativ-SP-GE2RBiOS: decrypt, analysis, ARM/Thumb to C) and nothing else of Nativ: no kernel,
graphics, sound, input, window or save system, no SDL, FFmpeg or SPIRV-Cross. Whatever the game asks of the console goes back to
Hinoki, which serves it for every other game too (vita3k/ios/recomp/nativ/nrc_shim.c is the whole glue). The firmware libraries
(libc, libgxm, ...) are not recompiled either: Hinoki runs them as it always does.

Output:
  <out>/libnativ_recomp.dylib   the game's recompiled functions. No game file, no data: its code, made from the player's copy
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
    """The pack, for Hinoki: only the game's own code. The firmware libraries (MODULES) and the modules the game loads
    (LOAD_MODULES) run in Hinoki's emulation, so they are not recompiled; their seeds go with them."""
    path = os.path.join(root, "packs", title, "pack.toml")
    text = open(path, encoding="utf-8").read()
    changed = 0

    def sub(pattern, repl):
        nonlocal text, changed
        text, n = re.subn(pattern, repl, text, flags=re.M)
        changed += n

    sub(r'^MODULES = ".*"$', 'MODULES = ""')
    sub(r'^LOAD_MODULES = ".*"$', 'LOAD_MODULES = ""')
    m = re.search(r'^FUNCTION_SEEDS = "(.*)"$', text, re.M)
    if m:
        keep = [s for s in m.group(1).split() if 0x81000000 <= int(s.split(":")[0], 16) < 0x88000000]
        sub(r'^FUNCTION_SEEDS = ".*"$', 'FUNCTION_SEEDS = "%s"' % " ".join(keep))
    if changed < 2:
        die(f"{path} is not the pack this script was written for (MODULES/LOAD_MODULES not found): update build_recomp.py")
    open(path, "w", encoding="utf-8", newline="\n").write(text)


def elf_segments(path):
    d = open(path, "rb").read()
    if d[:4] != b"\x7fELF" or d[4] != 1:
        die(f"{path} is not a 32-bit ELF")
    phoff, = struct.unpack_from("<I", d, 28)
    phentsize, phnum = struct.unpack_from("<HH", d, 42)
    segs = []
    for i in range(phnum):
        p_type, off, vaddr, _paddr, filesz, _memsz, _flags, _align = struct.unpack_from("<8I", d, phoff + i * phentsize)
        if p_type == 1 and filesz:
            segs.append((vaddr, off, filesz))
    if not segs:
        die(f"{path} has no loadable segment")
    return d, segs


def make_tables(g, elf, out_c):
    """nrc_tables.c: the functions the recompiler made (address order, ARM or Thumb) and 16 bytes of the game's code at some
    of them, which Hinoki compares with the installed game's before it runs any of the code"""
    sources = sorted(glob.glob(os.path.join(g.OUT, g.BASE + ".c")) + glob.glob(os.path.join(glob.escape(g.OUT), g.BASE + "_part*.c")))
    if not sources:
        die(f"no generated code in {g.OUT}")
    entries, arm = set(), set()
    fn_re = re.compile(r"case 0x([0-9a-f]+)u: return fn_[0-9a-f]+;")
    arm_re = re.compile(r"int recomp_is_arm\(uint32_t a\) \{(.*?)default:", re.S)
    case_re = re.compile(r"case 0x([0-9a-f]+)u:")
    for f in sources:
        text = open(f, encoding="utf-8", errors="replace").read()
        entries.update(int(x, 16) for x in fn_re.findall(text))
        for blk in arm_re.findall(text):
            arm.update(int(x, 16) for x in case_re.findall(blk))
    if not entries:
        die("the generated code has no function table (recomp_lookup): the recompiler's output changed; build_recomp.py needs updating")
    entries = sorted(entries)
    data, segs = elf_segments(elf)

    def sample(addr):
        for vaddr, off, filesz in segs:
            if vaddr <= addr and addr + 16 <= vaddr + filesz:
                return data[off + addr - vaddr: off + addr - vaddr + 16]
        return None

    readable = [(a, s) for a in entries for s in [sample(a)] if s is not None]
    if len(readable) < 16:
        die("the game's code could not be read at its functions' addresses")
    step = max(1, len(readable) // CHECKS)
    chosen = readable[::step][:CHECKS]
    if chosen[-1] != readable[-1] and len(chosen) < CHECKS:
        chosen.append(readable[-1])
    with open(out_c, "w", newline="\n") as f:
        f.write('#include "nrc_abi.h"\n')
        f.write("const uint32_t nrc_fn_entries[] = {%s};\n" % ",".join("0x%xu" % a for a in entries))
        f.write("const uint8_t nrc_fn_arm[] = {%s};\n" % ",".join("1" if a in arm else "0" for a in entries))
        f.write("const uint32_t nrc_fn_count = %d;\n" % len(entries))
        f.write("const NrcCheck nrc_checks[] = {\n%s};\n" % "".join("{0x%xu,{%s}},\n" % (a, ",".join(str(x) for x in s)) for a, s in chosen))
        f.write("const uint32_t nrc_check_count = %d;\n" % len(chosen))
    say(f"{len(entries)} recompiled functions ({sum(1 for a in entries if a in arm)} ARM), {len(chosen)} code samples")
    return sources


def memory_gb():
    try:
        return os.sysconf("SC_PHYS_PAGES") * os.sysconf("SC_PAGE_SIZE") / 1e9
    except (ValueError, OSError):
        return 7


def main():
    a = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    a.add_argument("--nativ", required=True)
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

    say("::group::the game")
    trim_pack(root, title)
    b.add_game(os.path.abspath(o.game), os.environ["ATIV_DUMP"])
    shutil.rmtree(o.game, ignore_errors=True)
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
    generated = make_tables(g, elf, tables)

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
