#!/bin/bash
#
# Makes a prebuilt release kit: mmga plus coreboot images (made by
# "./mmga export-prebuilt") and the tools, so nothing is compiled on the
# MacBook.
#
# Usage: tests/make-kit.sh OUT_DIR PREBUILT_DIR COREBOOT_PATH [DEBS_DIR]
#
# COREBOOT_PATH must hold the built ifdtool, cbfstool and inteltool. DEBS_DIR
# (optional) holds flashrom's Debian packages and a DEBIAN_VERSION file.

set -eo pipefail

MMGA_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT="${1:?out dir}"
PRE="${2:?prebuilt dir}"
CB="${3:?coreboot path}"
DEBS="${4:-}"

rm -rf "$OUT"
mkdir -p "$OUT/prebuilt" "$OUT/tools"
(cd "$MMGA_DIR" && git ls-files -z | xargs -0 cp -a --parents -t "$OUT")
cp "$PRE"/*.rom "$OUT/prebuilt/"
for t in util/ifdtool/ifdtool util/cbfstool/cbfstool util/inteltool/inteltool; do
    [ -x "$CB/$t" ] || { echo "missing $CB/$t"; exit 1; }
    cp "$CB/$t" "$OUT/tools/"
done
cp "$CB/util/me_cleaner/me_cleaner.py" "$OUT/tools/"
if [ -n "$DEBS" ]; then
    mkdir -p "$OUT/debs"
    cp "$DEBS"/*.deb "$DEBS/DEBIAN_VERSION" "$OUT/debs/"
fi

{
    echo "mmga:      $(git -C "$MMGA_DIR" describe --tags --always --dirty 2>/dev/null || echo unknown)"
    echo "coreboot:  $(git -C "$CB" describe --tags --always 2>/dev/null) ($(git -C "$CB" rev-parse HEAD 2>/dev/null))"
    echo "built:     $(date -u +%Y-%m-%dT%H:%M:%SZ)"
    echo
    echo "The descriptor and ME regions of the images are empty: mmga fills them"
    echo "with your machine's own when you run build-stage1/build-stage2."
    echo "Source: coreboot at the commit above plus patches/, payload versions as"
    echo "pinned in mmga (GRUB 2.12, SeaBIOS and edk2 as coreboot 26.09 selects)."
} > "$OUT/prebuilt/BUILDINFO"

dirs=(prebuilt tools)
[ -d "$OUT/debs" ] && dirs+=(debs)
(cd "$OUT" && find "${dirs[@]}" -type f ! -name SHA256SUMS | sort |
    xargs sha256sum > prebuilt/SHA256SUMS)
echo "Kit written to $OUT:"
ls -l "$OUT/prebuilt" "$OUT/tools"
