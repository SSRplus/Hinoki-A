#!/usr/bin/env bash
# Hinoki's recompile mode (experimental): builds one game as libnativ_recomp.dylib plus its small data, from the
# player's own copy, with the Nativ recompiler (SSRplus/nativ-SP-GE2RBiOS) patched into a library by
# vita3k/ios/recomp/nativ/apply.py. build-ios.sh then embeds the result in the IPA (RECOMP_CORE_DIR).
#
# Usage: .ci/build-recomp-ios.sh <out-dir>
# Environment:
#   RECOMP_DL_DIR        folder with firmware.zip.aria2in and game.zip.aria2in (aria2 input files holding the two direct
#                        links, made by the workflow, which masks them in the log)
#   RECOMP_NATIV_REPO    owner/name of the Nativ checkout   (default SSRplus/nativ-SP-GE2RBiOS)
#   RECOMP_NATIV_REF     commit, tag or branch of it        (default: its default branch)
#   RECOMP_TITLE         the game's title id                (default PCSE00789)
#   ATIV_IOS_TOOLCHAIN   where SDL3, SPIRV-Cross and FFmpeg for iOS are built (cached by the workflow)
set -euo pipefail

mkdir -p "${1:?usage: build-recomp-ios.sh <out-dir>}"
out="$(cd "$1" && pwd)"
repo_root="$(cd "$(dirname "$0")/.." && pwd)"
dl="${RECOMP_DL_DIR:?RECOMP_DL_DIR is not set}"
title="${RECOMP_TITLE:-PCSE00789}"
work="${RECOMP_WORK_DIR:-${RUNNER_TEMP:-/tmp}/recomp}"
nativ="$work/nativ"
export ATIV_IOS_TOOLCHAIN="${ATIV_IOS_TOOLCHAIN:-$HOME/toolchains/ativ-ios}"
export ATIV_DUMP="$work/library"

mkdir -p "$work" "$ATIV_DUMP"

echo "::group::Nativ checkout"
rm -rf "$nativ"; mkdir -p "$nativ"
git -C "$nativ" init --quiet
git -C "$nativ" fetch --quiet --depth 1 "https://github.com/${RECOMP_NATIV_REPO:-SSRplus/nativ-SP-GE2RBiOS}" "${RECOMP_NATIV_REF:-HEAD}"
git -C "$nativ" checkout --quiet FETCH_HEAD
echo "Nativ at $(git -C "$nativ" rev-parse HEAD)"
python3 "$repo_root/vita3k/ios/recomp/nativ/apply.py" "$nativ" "$title"
echo "::endgroup::"

echo "::group::tools"
command -v aria2c > /dev/null || brew install aria2
command -v ninja > /dev/null || brew install ninja
python3 -m venv "$nativ/.venv"
"$nativ/.venv/bin/pip" install -q -r "$nativ/requirements.txt"
"$nativ/.venv/bin/python" -c "import sys, tomllib; print(sys.version)"
echo "::endgroup::"

echo "::group::download firmware.zip and game.zip (first: a bad link fails in a minute, not after the toolchain)"
for n in firmware game; do
    if [[ -f "$dl/$n.zip" && ! -f "$dl/$n.zip.aria2" ]]; then echo "$n.zip already downloaded by the workflow"
    elif ! aria2c -i "$dl/$n.zip.aria2in" -x 16 -s 16 -k 4M --file-allocation=none --max-tries=5 --retry-wait=5 \
        --allow-overwrite=true --auto-file-renaming=false --console-log-level=warn --summary-interval=30 --download-result=hide; then
        echo "::error::the link for $n.zip could not be downloaded (an HTTP 403/404 means the link expired, needs a sign-in, or blocks GitHub's servers: use a fresh direct link that downloads the file with no page in between)"; exit 1
    fi
    if [[ $(head -c 2 "$dl/$n.zip") != PK ]]; then
        echo "::error::$n.zip is not a zip file: the link must download the file itself (not a web page)"; exit 1
    fi
    mkdir -p "$work/in/$n"
    bsdtar -xf "$dl/$n.zip" -C "$work/in/$n"
    rm -f "$dl/$n.zip" "$dl/$n.zip.aria2in"
done
df -h / | tail -1
echo "::endgroup::"

echo "::group::toolchain (SDL3 with renamed Objective-C classes, SPIRV-Cross, FFmpeg)"
( cd "$nativ" && bash runtime/platform/ios/setup-toolchain.sh )
[[ -f "$ATIV_IOS_TOOLCHAIN/sdl-rename.h" ]] || { echo "::error::the SDL class rename header was not made (cached SDL from another build?)"; exit 1; }
echo "::endgroup::"

set +e
"$nativ/.venv/bin/python" -u "$nativ/dev/ios/build_recomp.py" --firmware "$work/in/firmware" --game "$work/in/game" --out "$out" 2>&1 | tee "$out/build.log"
status=${PIPESTATUS[0]}
set -e
rm -rf "$work/in" "$ATIV_DUMP"
[[ $status -eq 0 ]] || exit "$status"
[[ -f "$out/libnativ_recomp.dylib" && -f "$out/Recomp/$title/launch.txt" ]] || { echo "::error::the library or its data is missing"; exit 1; }
rm -f "$out/build.log"
echo "Recompiled build of $title ready in $out"
