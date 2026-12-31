#!/bin/sh
# Assembles the add-on TA-tenx-pipe with the Log10x engine inside it.
#
# usage: build-addon.sh <engine> <tenx> <out>
#   engine  a folder with config, modules and symbols, and the engine's LICENSE
#   tenx    the native engine for the Linux hosts the add-on is for, x86_64 or aarch64
#   out     the folder to write TA-tenx-pipe to; an earlier TA-tenx-pipe there is replaced
# Writes the archive TA-tenx-pipe-<version>-linux-<x86_64|aarch64>.tar.gz beside the folder, with
# the version of the add-on's app.conf, which is the version of its engine.
set -eu

[ $# -eq 3 ] || { sed -n '4,7s/^# \{0,1\}//p' "$0" >&2; exit 2; }
HERE=$(cd "$(dirname "$0")" && pwd)
ENGINE=$(cd "$1" && pwd)
TENX=$2
[ -f "$TENX" ] || { echo "no file $TENX" >&2; exit 1; }
case "$(od -An -tx1 -N20 "$TENX" | tr -d ' \n')" in
7f454c46????????????????????????????3e00) ARCH=x86_64 ;;
7f454c46????????????????????????????b700) ARCH=aarch64 ;;
*) echo "$TENX is not a Linux executable for x86_64 or aarch64" >&2; exit 1 ;;
esac
VERSION=$(sed -n 's/^version *= *//p' "$HERE/TA-tenx-pipe/default/app.conf" | head -n 1)
for f in config modules symbols LICENSE; do
	[ -e "$ENGINE/$f" ] || { echo "no $f in $ENGINE" >&2; exit 1; }
done
mkdir -p "$3"
OUT=$(cd "$3" && pwd)/TA-tenx-pipe

rm -rf "$OUT"
cp -R "$HERE/TA-tenx-pipe" "$OUT"
rm -rf "$OUT/engine" "$OUT"/linux_*
# app.manifest and app.conf have the same version.
sed "s/^\( *\"version\": \)\"[^\"]*\"/\1\"$VERSION\"/" "$HERE/TA-tenx-pipe/app.manifest" > "$OUT/app.manifest"

mkdir -p "$OUT/engine/symbols" "$OUT/linux_$ARCH/bin"
cp "$TENX" "$OUT/linux_$ARCH/bin/tenx"
chmod 755 "$OUT/linux_$ARCH/bin/tenx"
cp "$ENGINE/LICENSE" "$OUT/linux_$ARCH/LICENSE-engine"
cp "$ENGINE"/symbols/*.10x.tar "$OUT/engine/symbols/"
# The add-on itself, the tests, the documentation and hidden files are not part of what the engine reads.
COPY="$OUT/engine/copy.tar"
(cd "$ENGINE" && tar -cf "$COPY" --exclude '.*' --exclude '*.md' --exclude 'splunkUF/addon' \
	--exclude 'modules/tests' --exclude 'modules/attic' --exclude 'config/tests' config modules)
(cd "$OUT/engine" && tar -xf "$COPY")
rm "$COPY"
# A deployment server leaves out empty folders, and the engine does not start without them.
find "$OUT/engine" -type d -empty -exec sh -c 'echo "The engine needs this folder." > "$1/folder.txt"' sh {} \;

ARCHIVE="$(dirname "$OUT")/TA-tenx-pipe-$VERSION-linux-$ARCH.tar.gz"
(cd "$(dirname "$OUT")" && COPYFILE_DISABLE=1 tar -czf "$ARCHIVE" TA-tenx-pipe)

echo "$OUT"
echo "$ARCHIVE"
