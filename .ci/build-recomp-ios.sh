#!/usr/bin/env bash
# Hinoki's recompile mode (experimental): turns one game's code (its executable, its modules, the system libraries it links) into libnativ_recomp.dylib, from the player's
# copy, with the Nativ recompiler (SSRplus/nativ-SP-GE2RBiOS). Only the recompiler is used: no Nativ runtime, window,
# graphics, sound, input, SDL, FFmpeg or firmware. build-ios.sh embeds the library in the IPA (RECOMP_CORE_DIR).
#
# Usage: .ci/build-recomp-ios.sh <out-dir>
# Environment:
#   RECOMP_DL_DIR        folder with firmware.zip and game.zip (downloaded by the workflow's first step)
#   RECOMP_NATIV_REPO    owner/name of the Nativ checkout   (default SSRplus/nativ-SP-GE2RBiOS)
#   RECOMP_NATIV_REF     commit, tag or branch of it        (default: its default branch)
#   RECOMP_TITLE         the game's title id                (default PCSE00789)
set -euo pipefail

mkdir -p "${1:?usage: build-recomp-ios.sh <out-dir>}"
out="$(cd "$1" && pwd)"
repo_root="$(cd "$(dirname "$0")/.." && pwd)"
dl="${RECOMP_DL_DIR:?RECOMP_DL_DIR is not set}"
title="${RECOMP_TITLE:-PCSE00789}"
work="${RECOMP_WORK_DIR:-${RUNNER_TEMP:-/tmp}/recomp}"
nativ="$work/nativ"
export ATIV_DUMP="$work/library"

mkdir -p "$work" "$ATIV_DUMP"

echo "::group::firmware.zip and game.zip"
for n in firmware game; do
    [[ -f "$dl/$n.zip" ]] || { echo "::error::$n.zip was not downloaded"; exit 1; }
    [[ $(head -c 2 "$dl/$n.zip") == PK ]] || { echo "::error::$n.zip is not a zip file: the link must download the file itself (not a web page)"; exit 1; }
    mkdir -p "$work/in/$n"
    bsdtar -xf "$dl/$n.zip" -C "$work/in/$n"
    rm -f "$dl/$n.zip"
done
[[ -d "$work/in/game/app/$title" ]] || { echo "::error::game.zip has no app/$title folder (is recomp_title right?)"; ls "$work/in/game"; exit 1; }
echo "::endgroup::"

echo "::group::Nativ checkout"
rm -rf "$nativ"; mkdir -p "$nativ"
git -C "$nativ" init --quiet
git -C "$nativ" fetch --quiet --depth 1 "https://github.com/${RECOMP_NATIV_REPO:-SSRplus/nativ-SP-GE2RBiOS}" "${RECOMP_NATIV_REF:-HEAD}"
git -C "$nativ" checkout --quiet FETCH_HEAD
echo "Nativ at $(git -C "$nativ" rev-parse HEAD)"
echo "::endgroup::"

echo "::group::tools"
python3 -m venv "$nativ/.venv"
"$nativ/.venv/bin/pip" install -q -r "$nativ/requirements.txt"
"$nativ/.venv/bin/python" -c "import sys, tomllib; print(sys.version)"
echo "::endgroup::"

set +e
"$nativ/.venv/bin/python" -u "$repo_root/vita3k/ios/recomp/nativ/build_recomp.py" --nativ "$nativ" --firmware "$work/in/firmware" --game "$work/in/game" --out "$out" 2>&1 | tee "$out/build.log"
status=${PIPESTATUS[0]}
set -e
rm -rf "$work/in" "$ATIV_DUMP"
[[ $status -eq 0 ]] || exit "$status"
[[ -f "$out/libnativ_recomp.dylib" ]] || { echo "::error::the library is missing"; exit 1; }
rm -f "$out/build.log"
echo "Recompiled core of $title ready in $out"
