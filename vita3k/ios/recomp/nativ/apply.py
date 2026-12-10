#!/usr/bin/env python3
"""apply.py <nativ checkout> <title id>

Turns a checkout of the Nativ recompiler (SSRplus/nativ-SP-GE2RBiOS) into the library Hinoki's recompile mode loads,
by patching it in place. Only what is needed is changed, each edit anchored on text that must occur exactly once (a
Nativ update that moves it fails here, loudly, not in the middle of a build):

  runtime/core/main.c                   main() becomes nrc_main(); the launcher is not started (Hinoki is the launcher)
  runtime/platform/ios/ios_app.m/.h     the data folder can be given; nativ_ios_start_embedded() replaces the launcher
  runtime/platform/ios/nrc_entry.c      new: nrc_api_version / nrc_title_id / nrc_run, the library's only exports
  runtime/build.py                      compiles nrc_entry.c into the iOS build
  runtime/platform/ios/setup-toolchain.sh   SDL3's Objective-C classes renamed (see sdl_class_rename.py)
  dev/ios/build_recomp.py               new: the driver that builds the library and the data (replaces build_ge2rb.py's)
"""
import os
import shutil
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
root, title = os.path.abspath(sys.argv[1]), sys.argv[2]


def edit(rel, old, new):
    path = os.path.join(root, rel)
    text = open(path, encoding="utf-8").read()
    n = text.count(old)
    if n != 1:
        sys.exit(f"apply.py: {rel}: expected the anchor once, found {n} times:\n{old}")
    open(path, "w", encoding="utf-8").write(text.replace(old, new))


def add(src, rel, text=None):
    dst = os.path.join(root, rel)
    os.makedirs(os.path.dirname(dst), exist_ok=True)
    if text is None:
        shutil.copyfile(os.path.join(HERE, src), dst)
    else:
        open(dst, "w", encoding="utf-8").write(text)


# ---- runtime/core/main.c
edit("runtime/core/main.c",
     "#include <SDL3/SDL_main.h>   /* (UIKit's application first, then this main) */",
     "#define SDL_MAIN_HANDLED   /* (Hinoki's recompile mode: a library, not the app's main) */\n"
     "#include <SDL3/SDL_main.h>   /* (UIKit's application first, then this main) */")
edit("runtime/core/main.c", "int main(int argc, char **argv) {", "int nrc_main(int argc, char **argv) {")
edit("runtime/core/main.c",
     "nativ_ios_start(&argc, &argv);   /* the launcher: the data folder, session.log, launch.txt's arguments and settings */",
     "/* (the launcher's part is nrc_run's: nativ_ios_start_embedded) */")

# ---- runtime/platform/ios/ios_app.h / ios_app.m
edit("runtime/platform/ios/ios_app.h", "void nativ_ios_ime_hide(void);",
     "void nativ_ios_ime_hide(void);\n"
     "/* Hinoki's recompile mode: no launcher. The data folder is given; same working directory, session.log, launch.txt\n"
     " * arguments and settings as nativ_ios_start leaves behind */\n"
     "void nativ_ios_start_embedded(const char *data_dir, int *argc, char ***argv);")
edit("runtime/platform/ios/ios_app.m",
     "static NSString *dataDir(void) { return [docsDir() stringByAppendingPathComponent:appPrefix()]; }",
     "static NSString *g_embeddedDir;   /* (Hinoki's recompile mode: the folder it prepared) */\n"
     "static NSString *dataDir(void) { if (g_embeddedDir.length) return g_embeddedDir; return [docsDir() stringByAppendingPathComponent:appPrefix()]; }")
with open(os.path.join(root, "runtime/platform/ios/ios_app.m"), "a", encoding="utf-8") as f:
    f.write('''
/* ---- Hinoki's recompile mode (vita3k/ios/recomp/nativ/apply.py): the data folder is prepared by Hinoki, no launcher ---- */
void nativ_ios_start_embedded(const char *dir, int *argc, char ***argv) {
	@autoreleasepool {
		g_embeddedDir = [NSString stringWithUTF8String:dir];
		if (chdir(dataDir().fileSystemRepresentation)) perror("chdir");
		rename("session.log", "session.prev.log");
		if (freopen("session.log", "w", stderr)) { setvbuf(stderr, 0, _IOLBF, 0); dup2(fileno(stderr), 1); }
		applyLaunch(argc, argv, NO);
	}
}
''')

# ---- the entry points
text = open(os.path.join(HERE, "nrc_entry.c.in"), encoding="utf-8").read().replace("@TITLE@", title)
add(None, "runtime/platform/ios/nrc_entry.c", text)
edit("runtime/build.py",
     'PLATFORM = PLATFORM + [os.path.join(RT, "platform", "ios", "ios_app.m")]',
     'PLATFORM = PLATFORM + [os.path.join(RT, "platform", "ios", "ios_app.m"), os.path.join(RT, "platform", "ios", "nrc_entry.c")]')

# ---- SDL3 with renamed Objective-C classes
add("sdl_class_rename.py", "runtime/platform/ios/sdl_class_rename.py")
edit("runtime/platform/ios/setup-toolchain.sh",
     '  cmake -S sdl-src -B sdl-build "${CM[@]}" -DCMAKE_INSTALL_PREFIX="$D/SDL3" \\',
     '  python3 "$HERE/sdl_class_rename.py" sdl-src "$D/sdl-rename.h"\n'
     '  cmake -S sdl-src -B sdl-build "${CM[@]}" -DCMAKE_INSTALL_PREFIX="$D/SDL3" \\\n'
     '    -DCMAKE_C_FLAGS="-include $D/sdl-rename.h" -DCMAKE_OBJC_FLAGS="-include $D/sdl-rename.h" \\')

# ---- the build driver and the exports list
add("build_recomp.py", "dev/ios/build_recomp.py")
add("exports.txt", "runtime/platform/ios/nrc_exports.txt")
print(f"patched {root} for {title}")
