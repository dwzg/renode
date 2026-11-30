#!/usr/bin/env bash
#
# Copyright (c) 2026 Antmicro
#
# This file is licensed under the MIT License.
# Full license text is available in 'licenses/MIT.txt'.
#
# Copies the built binaries of a Renode tree into a small, runnable snapshot directory,
# so several builds can be benchmarked side by side without keeping full source trees.
#
#   tools/perf/snapshot.sh <renode-tree> <snapshot-dir>
#
# The snapshot shares platforms/, scripts/, tests/ and lib/ with the tree (symlinks);
# only output/bin/Release is copied.

set -euo pipefail

SRC="$(cd "$1" && pwd)"
DST="$2"

rm -rf "$DST"
mkdir -p "$DST/output/bin" "$DST/tools"
cp -Rp "$SRC/output/bin/Release" "$DST/output/bin/Release"
cp -p "$SRC/renode" "$SRC/.renode-root" "$DST/"
cp -p "$SRC/tools/common.sh" "$DST/tools/"
for d in platforms scripts tests lib; do
    ln -s "$SRC/$d" "$DST/$d"
done
for repo in . src/Infrastructure src/Infrastructure/src/Emulator/Cores/tlib; do
    printf '%s %s\n' "$repo" "$(git -C "$SRC/$repo" describe --always --dirty)"
done > "$DST/SNAPSHOT_REVISIONS"
cat "$DST/SNAPSHOT_REVISIONS"
