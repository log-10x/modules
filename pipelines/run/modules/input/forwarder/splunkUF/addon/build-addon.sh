#!/bin/sh
# Assembles the add-on TA-tenx-pipe with the Log10x engine inside it.
#
# usage: build-addon.sh <engine> <tenx> <out>
#   engine  a folder with config, modules and symbols
#   tenx    the native engine for the Linux hosts the add-on is for, x86_64 or aarch64
#   out     the folder to write TA-tenx-pipe to; an earlier TA-tenx-pipe there is replaced
set -eu

[ $# -eq 3 ] || { sed -n '4,7s/^# \{0,1\}//p' "$0" >&2; exit 2; }
HERE=$(cd "$(dirname "$0")" && pwd)
ENGINE=$(cd "$1" && pwd)
TENX=$2
[ -f "$TENX" ] || { echo "no file $TENX" >&2; exit 1; }
for f in config modules symbols; do
	[ -e "$ENGINE/$f" ] || { echo "no $f in $ENGINE" >&2; exit 1; }
done
mkdir -p "$3"
OUT=$(cd "$3" && pwd)/TA-tenx-pipe

rm -rf "$OUT"
cp -R "$HERE/TA-tenx-pipe" "$OUT"
rm -rf "$OUT/engine"

mkdir "$OUT/engine" "$OUT/engine/symbols"
cp "$TENX" "$OUT/engine/tenx"
chmod 755 "$OUT/engine/tenx"
cp "$ENGINE"/symbols/*.10x.tar "$OUT/engine/symbols/"
# The add-on itself, the tests and the documentation are not part of what the engine reads.
(cd "$ENGINE" && tar -cf - --exclude .git --exclude .github --exclude '*.md' --exclude 'splunkUF/addon' \
	--exclude 'modules/tests' --exclude 'modules/attic' --exclude 'config/tests' config modules) |
	(cd "$OUT/engine" && tar -xf -)

echo "$OUT"
