#!/bin/bash
#
# End-to-end test of the whole mmga procedure against a simulated flash chip.
#
# It runs the real ./mmga with real coreboot builds, ifdtool and cbfstool, and
# mocks only what needs the hardware: flashrom (a stateful chip simulator),
# inteltool, me_cleaner, sudo and /sys. After every step it checks the
# simulated chip byte by byte.
#
# Usage: COREBOOT_PATH=/path/to/coreboot.git tests/run-e2e.sh [payload [stage1_payload]]
#
# COREBOOT_PATH must be a git clone of coreboot with "origin" pointing to
# coreboot; "./mmga fetch" is run on it.
#
# Kit mode: MMGA_E2E_KIT=/path/to/kit tests/run-e2e.sh ... tests a prebuilt
# release kit (tests/make-kit.sh) instead: nothing is built. With
# MMGA_E2E_REFERENCE=/path/to/work of a normal run, the assembled ROMs are
# compared with the ones coreboot built.

set -eo pipefail

TESTS="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
KIT="${MMGA_E2E_KIT:-}"
MMGA_DIR="${KIT:-$(dirname "$TESTS")}"
PAYLOAD="${1:-grub}"
STAGE1_PAYLOAD="${2:-grub}"
if [ -n "$KIT" ]; then
    COREBOOT_PATH=
    IFDTOOL="$KIT/tools/ifdtool"
    CBFSTOOL="$KIT/tools/cbfstool"
else
    : "${COREBOOT_PATH:?set COREBOOT_PATH}"
    IFDTOOL="$COREBOOT_PATH/util/ifdtool/ifdtool"
    CBFSTOOL="$COREBOOT_PATH/util/cbfstool/cbfstool"
fi
T="${MMGA_TEST_DIR:-$(mktemp -d)}"
mkdir -p "$T"

PASS=0
FAIL=0
pass() { echo "PASS: $*"; PASS=$((PASS + 1)); }
fail() { echo "FAIL: $*"; FAIL=$((FAIL + 1)); }
section() { echo; echo "===== $* ====="; }
# Report and stop on failures that make the rest meaningless.
fatal() { fail "$*"; summary; exit 1; }
summary() { echo; echo "passed: $PASS, failed: $FAIL"; }

# ---------------------------------------------------------------- setup ----

export MMGA_CONFIG="$T/config.inc"
export MMGA_WORK_DIR="$T/work"
export MMGA_TEST_ROOT="$T/root"
export MMGA_I_HAVE_A_PROGRAMMER=1
export MOCK_CHIP="$T/chip.bin"
export MOCK_PROTECT="$T/protect.txt"
export MOCK_LOG="$T/flashrom.log"
export PATH="$TESTS/mock:$PATH"

cat > "$MMGA_CONFIG" <<CFG
MODEL=macbookair5_2
PAYLOAD=$PAYLOAD
STAGE1_PAYLOAD=$STAGE1_PAYLOAD
GRUB_CFG_PATH=
COREBOOT_PATH=$COREBOOT_PATH
COREBOOT_TAG=$(. "$MMGA_DIR/config.inc"; echo "$COREBOOT_TAG")
FLASHROM=$TESTS/mock/flashrom
FLASHROM_ARGS=
STAGE2_USE_FULL_ME=${STAGE2_USE_FULL_ME:-0}
IFDTOOL=$IFDTOOL
CBFSTOOL=$CBFSTOOL
INTELTOOL=$TESTS/mock/inteltool
ME_CLEANER=$TESTS/mock/me_cleaner.py
CFG
. "$MMGA_CONFIG"

set_machine() { # product bios_vendor ac_online [battery% [resumes [lockdown]]]
    mkdir -p "$MMGA_TEST_ROOT/sys/class/dmi/id" "$MMGA_TEST_ROOT/proc" \
        "$MMGA_TEST_ROOT/sys/class/power_supply/ADP1" \
        "$MMGA_TEST_ROOT/sys/class/power_supply/BAT0" \
        "$MMGA_TEST_ROOT/sys/power/suspend_stats" "$MMGA_TEST_ROOT/sys/kernel/security"
    echo Battery > "$MMGA_TEST_ROOT/sys/class/power_supply/BAT0/type"
    echo "${4:-80}" > "$MMGA_TEST_ROOT/sys/class/power_supply/BAT0/capacity"
    echo "${5:-0}" > "$MMGA_TEST_ROOT/sys/power/suspend_stats/success"
    echo "${6:-[none] integrity confidentiality}" > "$MMGA_TEST_ROOT/sys/kernel/security/lockdown"
    echo "$1" > "$MMGA_TEST_ROOT/sys/class/dmi/id/product_name"
    echo "$2" > "$MMGA_TEST_ROOT/sys/class/dmi/id/bios_vendor"
    echo "$3" > "$MMGA_TEST_ROOT/sys/class/power_supply/ADP1/online"
    echo "BOOT_IMAGE=/vmlinuz root=/dev/sda2 ro iomem=relaxed" > "$MMGA_TEST_ROOT/proc/cmdline"
    echo "MemTotal:        3916276 kB" > "$MMGA_TEST_ROOT/proc/meminfo"
}

# RAMCFG -> GP_LVL3 (GPIO71 = bit 0 ... GPIO68 = bit 3), with unrelated
# GPIOs set to catch decoding mistakes.
set_ramcfg() {
    local r=$1
    export MOCK_GP_LVL3=$(( 0xf00f | (((r >> 0) & 1) << 7) | (((r >> 1) & 1) << 6) |
                                     (((r >> 2) & 1) << 5) | (((r >> 3) & 1) << 4) ))
}

# Apple firmware after a cold boot: the BIOS region is protected by PR0.
protect_apple_cold() { echo "0x00190000-0x007fffff read-only" > "$MOCK_PROTECT"; }
# ... and after an S3 resume the descriptor is protected too.
protect_apple_s3() {
    protect_apple_cold
    echo "0x00000000-0x00000fff read-only" >> "$MOCK_PROTECT"
}
protect_none() { : > "$MOCK_PROTECT"; }

mmga() { "$MMGA_DIR/mmga" "$@"; }
mmga_yes() { echo YES | "$MMGA_DIR/mmga" "$@"; }

# expect_fail "description" cmd...: the command must fail and leave the chip
# untouched.
expect_fail() {
    local desc="$1"; shift
    local before
    before=$(sha256sum < "$MOCK_CHIP")
    if "$@" > "$T/out.txt" 2>&1; then
        cat "$T/out.txt"
        fail "$desc: command succeeded"
    elif [[ "$(sha256sum < "$MOCK_CHIP")" != "$before" ]]; then
        cat "$T/out.txt"
        fail "$desc: chip was modified"
    else
        pass "$desc ($(grep -m1 -E 'ERROR|error' "$T/out.txt" | sed 's/\x1b\[[0-9;]*m//g' | cut -c1-100))"
    fi
}

expect_ok() {
    local desc="$1"; shift
    if "$@" > "$T/out.txt" 2>&1; then
        pass "$desc"
    else
        cat "$T/out.txt"
        fatal "$desc"
    fi
}

same_range() { # desc file offset length
    if cmp -s -n "$4" -i "$3:$3" "$MOCK_CHIP" "$2"; then pass "$1"; else fail "$1"; fi
}

# Used regions of an "ifdtool -f" layout, sorted (unused ones have base > limit).
used_regions() {
    local r n
    while read -r r n; do
        [ -n "$r" ] && (( 0x${r%%:*} <= 0x${r##*:} )) && echo "$r $n"
    done < "$1" | sort
}

filesize() { wc -c < "$1" | tr -d " "; }
byte_at() { od -An -tx1 -j "$2" -N1 "$1" | tr -d ' \n'; }

python3 "$TESTS/mkfakeoem.py" "$T/oem.bin"
cp "$T/oem.bin" "$MOCK_CHIP"
rm -rf "$MMGA_WORK_DIR"
set_machine "MacBookAir5,2" "Apple Inc." 1
set_ramcfg 2
protect_apple_cold
: > "$MOCK_LOG"

# ------------------------------------------------------------- fetching ----

if [ -n "$KIT" ]; then
    section "prebuilt kit"
    (cd "$KIT" && sha256sum --quiet -c prebuilt/SHA256SUMS) && pass "kit checksums" || fatal "kit checksums"
    for img in "$KIT"/prebuilt/*.rom; do
        [[ "$(head -c $((0x21000)) "$img" | tr -d '\377' | wc -c)" == "0" ]] &&
            pass "$(basename "$img"): no descriptor or ME data in the prebuilt image" ||
            fail "$(basename "$img") contains data below the bios region"
    done
    expect_fail "fetch isn't available in the kit" mmga fetch
else
    section "fetch and build utilities"
    expect_ok "mmga fetch" mmga fetch
    expect_ok "mmga build-utils" mmga build-utils
    [[ "$(git -C "$COREBOOT_PATH" rev-parse --abbrev-ref HEAD)" == "mmga/macbookair5_2-$COREBOOT_TAG" ]] &&
        pass "coreboot is on the mmga branch" || fail "coreboot branch"
    for f in "$MMGA_DIR"/patches/macbookair5_2/*.patch; do
        subj=$(sed -n 's/^Subject: \[PATCH[^]]*\] //p' "$f" | head -1)
        git -C "$COREBOOT_PATH" log --format=%s "$COREBOOT_TAG"..HEAD | grep -qF "$subj" &&
            pass "patch applied: $subj" || fail "patch not applied: $subj"
    done
fi

# ---------------------------------------------------------- environment ----

section "machine checks"
set_machine "MacBookPro9,2" "Apple Inc." 1
expect_fail "dump refuses on a different model" mmga dump
set_machine "MacBookAir5,2" "Apple Inc." 1

section "RAM detection"
for r in 0 1 2 4; do
    set_ramcfg $r
    expect_ok "RAMCFG=$r is accepted" mmga check-ram
    grep -q "^RAMCFG=$r " "$T/out.txt" && pass "RAMCFG=$r decoded" || fail "RAMCFG=$r decoded as $(grep RAMCFG "$T/out.txt")"
done
for r in 3 5 6 8 11 13 15; do
    set_ramcfg $r
    expect_fail "RAMCFG=$r is rejected" mmga check-ram
done
# Real data: a MacBook Air 5,2 with 4 GB Elpida RAM (coreboot mailing list,
# Nov 2025), from an inteltool that names the register GPIO_LVL3. Its straps
# read RAMCFG=1, which the port supports.
MOCK_LVL3_NAME=GPIO_LVL3 MOCK_GP_LVL3=$((0x00000f80)) expect_ok "real Elpida machine (GPIO_LVL3=0xf80) is accepted" mmga check-ram
grep -q "^RAMCFG=1 " "$T/out.txt" && pass "real Elpida machine decodes to RAMCFG=1" || fail "Elpida decode: $(grep RAMCFG "$T/out.txt")"
set_ramcfg 2

# --------------------------------------------------------------- dump ------

section "dump"
export MOCK_FLAKY_READ=1
expect_fail "dump detects unreliable reads" mmga dump
[ ! -e "$MMGA_WORK_DIR/oem" ] && pass "no oem dir after a failed dump" || fail "oem dir left after failed dump"
unset MOCK_FLAKY_READ
rm -f "$MOCK_CHIP.reads"
expect_ok "dump" mmga dump
cmp -s "$MMGA_WORK_DIR/oem/dump.bin" "$T/oem.bin" && pass "dump equals chip" || fatal "dump differs"
grep -q "00190000:007fffff bios" "$MMGA_WORK_DIR/oem/layout.txt" && pass "OEM layout parsed" || fatal "OEM layout"
expect_fail "second dump refuses to replace the backup" mmga dump
[ -x "$MMGA_WORK_DIR/recovery/recover.sh" ] && sh -n "$MMGA_WORK_DIR/recovery/recover.sh" &&
    pass "recovery kit written" || fail "recovery kit missing"
cmp -s "$MMGA_WORK_DIR/recovery/dump.bin" "$T/oem.bin" && pass "recovery kit holds the OEM dump" ||
    fail "recovery kit dump differs"
mmga status > "$T/out.txt" 2>&1 && grep -q "Next step:.*prepare-stage1" "$T/out.txt" &&
    pass "status points to prepare-stage1" || { cat "$T/out.txt"; fail "status after dump"; }

# ------------------------------------------------------------- builds ------

section "build stage 1 and stage 2"
expect_fail "build-stage1 before prepare-stage1" mmga build-stage1
if [ -z "$KIT" ]; then
    MMGA_WORK_DIR="$T/work dir" expect_fail "config-stage1 refuses a work directory with a space" mmga config-stage1
    rm -rf "$T/work dir"
fi
expect_ok "prepare-stage1" mmga prepare-stage1
expect_ok "build-stage1" mmga build-stage1
# A VBT saved from the Apple firmware must end up in stage 2.
mkdir -p "$MMGA_WORK_DIR/oem/info"
{ printf '$VBT IVYBRIDGE        '; head -c 6000 /dev/urandom; } > "$MMGA_WORK_DIR/oem/info/i915_vbt.bin"
expect_ok "prepare-stage2" mmga prepare-stage2
if [[ "$PAYLOAD" == "edk2" ]]; then
    BOOTSPLASH="$MMGA_DIR/grub.cfg" expect_fail "config-stage2 refuses a boot logo that isn't a BMP" mmga config-stage2
    BOOTSPLASH="$T/missing.bmp" expect_fail "config-stage2 refuses a missing boot logo" mmga config-stage2
fi
expect_ok "build-stage2" mmga build-stage2
"$CBFSTOOL" "$MMGA_WORK_DIR/stage2.rom" print | tee "$T/stage2-cbfs.txt"
if [ -z "$KIT" ]; then
    stamp="$(git -C "$COREBOOT_PATH" rev-parse --absolute-git-dir)/mmga-fetch"
    mv "$stamp" "$stamp.bak"
    cp "$MMGA_WORK_DIR/stage2.rom" "$T/stage2.rom.before"
    expect_fail "build-stage2 refuses a tree fetched by another mmga version" mmga build-stage2
    cmp -s "$T/stage2.rom.before" "$MMGA_WORK_DIR/stage2.rom" && pass "the refused build kept stage2.rom" ||
        fail "the refused build removed stage2.rom"
    mv "$stamp.bak" "$stamp"
else
    # A damaged kit must be refused.
    img="$KIT/prebuilt/stage2-$PAYLOAD.rom"
    cp "$img" "$T/img.bak"
    printf '\x00' | dd of="$img" bs=1 seek=$((0x400000)) conv=notrunc 2>/dev/null
    expect_fail "build-stage2 refuses a damaged prebuilt image" mmga build-stage2
    cp "$T/img.bak" "$img"
    expect_ok "build-stage2 again" mmga build-stage2
fi

# The assembled ROMs must be what coreboot's build makes: same descriptor and
# ME bytes, same CBFS files.
cbfs_files() {
    "$CBFSTOOL" "$1" print -r COREBOOT | awk 'NR > 2 && $1 != "(empty)" && $1 != "vbt.bin" { print $1, $3, $4 }' | sort
}
if [ -n "${MMGA_E2E_REFERENCE:-}" ]; then
    for r in stage1-coreboot.rom stage2.rom; do
        cmp -s -n $((0x21000)) "$MMGA_WORK_DIR/$r" "$MMGA_E2E_REFERENCE/$r" &&
            pass "$r: descriptor and ME as in the source build" || fail "$r: descriptor/ME differ from the source build"
        [[ "$(filesize "$MMGA_WORK_DIR/$r")" == "$(filesize "$MMGA_E2E_REFERENCE/$r")" ]] &&
            pass "$r: same size as the source build" || fail "$r: size differs"
        diff <(cbfs_files "$MMGA_WORK_DIR/$r") <(cbfs_files "$MMGA_E2E_REFERENCE/$r") > "$T/out.txt" &&
            pass "$r: same CBFS files as the source build" || { cat "$T/out.txt"; fail "$r: CBFS files differ"; }
    done
fi
"$CBFSTOOL" "$MMGA_WORK_DIR/stage1-coreboot.rom" print | tee "$T/stage1-cbfs.txt"

# ------------------------------------------------------- stage1 refusals ---

section "backup"
expect_fail "flash-stage1 refuses without a verified backup" mmga_yes flash-stage1
expect_fail "backup needs a directory" mmga backup
mkdir -p "$T/usb"
expect_ok "backup to a directory" mmga backup "$T/usb"
bdir=$(ls -d "$T"/usb/mmga-backup-* | head -1)
cmp -s "$bdir/oem/dump.bin" "$T/oem.bin" && cmp -s "$bdir/stage2.rom" "$MMGA_WORK_DIR/stage2.rom" &&
    [ -x "$bdir/recovery/recover.sh" ] && pass "backup holds the dump, ROMs and recovery kit" ||
    fail "backup contents"
mmga status > "$T/out.txt" 2>&1 && grep -q "Next step:.*flash-stage1" "$T/out.txt" &&
    pass "status points to flash-stage1" || { cat "$T/out.txt"; fail "status before flashing"; }

section "flash-stage1 safety checks"
expect_fail "flash-stage1 refuses without MMGA_I_HAVE_A_PROGRAMMER" \
    env MMGA_I_HAVE_A_PROGRAMMER=0 "$MMGA_DIR/mmga" flash-stage1
set_machine "MacBookAir5,2" "Apple Inc." 1 15
expect_fail "flash-stage1 refuses with a low battery" mmga_yes flash-stage1
set_machine "MacBookAir5,2" "Apple Inc." 1 80 2
expect_fail "flash-stage1 refuses after a resume from suspend" mmga_yes flash-stage1
set_machine "MacBookAir5,2" "Apple Inc." 1 80 0 "none [integrity] confidentiality"
expect_fail "flash-stage1 refuses under kernel lockdown" mmga_yes flash-stage1
set_machine "MacBookAir5,2" "Apple Inc." 1
MOCK_FLASHROM_VERSION=1.2.1 expect_fail "flash-stage1 refuses flashrom older than 1.3" mmga_yes flash-stage1
set_ramcfg 3
expect_fail "flash-stage1 refuses unsupported RAM" mmga_yes flash-stage1
set_ramcfg 2
protect_apple_s3
expect_fail "flash-stage1 refuses after S3 (descriptor locked)" mmga_yes flash-stage1
protect_apple_cold
set_machine "MacBookAir5,2" "Apple Inc." 0
expect_fail "flash-stage1 refuses on battery" mmga_yes flash-stage1
set_machine "MacBookAir5,2" "coreboot" 1
expect_fail "flash-stage1 refuses when already on coreboot" mmga_yes flash-stage1
set_machine "MacBookAir5,2" "Apple Inc." 1
echo "0x00080000-0x0008ffff locked" > "$MOCK_PROTECT"
expect_fail "flash-stage1 refuses a protected range inside stage1 bios" mmga_yes flash-stage1
protect_apple_cold
before=$(sha256sum < "$MOCK_CHIP")
echo no | mmga flash-stage1 > "$T/out.txt" 2>&1 || true
[[ "$(sha256sum < "$MOCK_CHIP")" == "$before" ]] && pass "answering no doesn't touch the chip" ||
    fatal "chip modified without confirmation"
cp "$MMGA_WORK_DIR/stage2.rom" "$T/stage2.rom.bak"
printf 'x' >> "$MMGA_WORK_DIR/stage2.rom"
expect_fail "flash-stage1 refuses if stage2.rom is broken" mmga_yes flash-stage1
cp "$T/stage2.rom.bak" "$MMGA_WORK_DIR/stage2.rom"
printf '\x00' | dd of="$MMGA_WORK_DIR/oem/dump.bin" bs=1 seek=4096 conv=notrunc 2>/dev/null
expect_fail "flash-stage1 refuses if the OEM backup is damaged" mmga_yes flash-stage1
cp "$T/oem.bin" "$MMGA_WORK_DIR/oem/dump.bin"

# ------------------------------------------------ stage1 failure paths -----

section "flash-stage1 failures"
: > "$MOCK_LOG"
export MOCK_FAIL_REGION=bios
if mmga_yes flash-stage1 > "$T/out.txt" 2>&1; then
    fail "flash-stage1 reported success despite a failed write"
else
    pass "flash-stage1 stops when a write fails"
fi
unset MOCK_FAIL_REGION
same_range "descriptor is still the OEM one after a failed bios write" "$T/oem.bin" 0 4096
grep -q "write fd" "$MOCK_LOG" && fail "fd was written after a failure" || pass "fd not written after a failure"

export MOCK_CORRUPT_REGION=bios
if mmga_yes flash-stage1 > "$T/out.txt" 2>&1; then
    fail "silent corruption not detected"
else
    grep -q "VERIFICATION FAILED" "$T/out.txt" && pass "read-back detects silent corruption" ||
        { cat "$T/out.txt"; fail "corruption failure without verification message"; }
fi
unset MOCK_CORRUPT_REGION

# Recovery while still on the Apple firmware (its BIOS region is protected).
: > "$MOCK_LOG"
expect_ok "flash-oem on the Apple firmware after a failed stage 1" mmga_yes flash-oem
cmp -s "$MOCK_CHIP" "$T/oem.bin" && pass "chip restored to the OEM firmware" || fail "OEM restore on Apple firmware"
[[ "$(grep '^write' "$MOCK_LOG" | tr '\n' ' ')" == "write me write fd " ]] &&
    pass "only me and fd rewritten" || fail "flash-oem wrote: $(tr '\n' ' ' < "$MOCK_LOG")"

# BIOS write enable can't be set (e.g. SMM BIOS write protection).
export MOCK_EXTRA_OUTPUT="Warning: Setting BIOS Control at 0xdc from 0x2a to 0x2b failed."
expect_fail "flash-stage1 refuses when flash writes can't be enabled" mmga_yes flash-stage1
unset MOCK_EXTRA_OUTPUT

# ------------------------------------------------------- stage1 flash ------

section "flash-stage1"
: > "$MOCK_LOG"
expect_ok "flash-stage1 (retry after failures)" mmga_yes flash-stage1
[[ "$(grep '^write' "$MOCK_LOG" | tr '\n' ' ')" == "write me write bios write fd " ]] &&
    pass "write order is me, bios, fd" || fail "write order: $(tr '\n' ' ' < "$MOCK_LOG")"
same_range "chip 0x0-0xfffff equals stage1 ROM" "$MMGA_WORK_DIR/stage1.rom" 0 $((0x100000))
cmp -s -n $((0x700000)) -i $((0x100000)):$((0x100000)) "$MOCK_CHIP" "$T/oem.bin" &&
    pass "0x100000-0x7fffff still holds the OEM firmware" || fail "OEM area above 1 MiB modified"

"$IFDTOOL" -f "$T/chip-layout.txt" "$MOCK_CHIP" > /dev/null
cmp -s <(used_regions "$T/chip-layout.txt") <(used_regions "$MMGA_DIR/layout-stage1.txt") &&
    pass "chip descriptor has the stage1 layout" || { cat "$T/chip-layout.txt"; fail "chip descriptor layout"; }
rv=$(byte_at "$MOCK_CHIP" $((0x100000 - 16)))
[[ "$rv" == "e9" || "$rv" == "eb" ]] && pass "reset vector at the top of the stage1 bios region (0x$rv)" ||
    fail "no reset vector at 0xffff0 (0x$rv)"
mmga status > "$T/out.txt" 2>&1 && grep -q "Next step:.*flash-stage2" "$T/out.txt" &&
    pass "status points to power-cycling and flash-stage2" || { cat "$T/out.txt"; fail "status after stage 1"; }

# What the PCH maps below 4 GiB with the new descriptor (bios region) must be
# a valid coreboot image: cbfstool reads it from the chip.
dd if="$MOCK_CHIP" of="$T/stage1-from-chip.rom" bs=1M count=1 2>/dev/null
"$CBFSTOOL" "$T/stage1-from-chip.rom" print > "$T/out.txt" 2>&1 &&
    pass "cbfstool can read CBFS from the flashed chip" || { cat "$T/out.txt"; fail "CBFS on chip"; }
if [[ "$STAGE1_PAYLOAD" == "grub" ]]; then
    "$CBFSTOOL" "$T/stage1-from-chip.rom" extract -n etc/grub.cfg -f "$T/grub.cfg" > /dev/null &&
        cmp -s "$T/grub.cfg" "$MMGA_DIR/grub.cfg" && pass "grub.cfg on the chip" || fail "grub.cfg on the chip"
fi
spd_size=$("$CBFSTOOL" "$T/stage1-from-chip.rom" print | awk '$1 == "spd.bin" { print $4 }')
[[ "$spd_size" == "512" ]] && pass "spd.bin has 2 SPDs" || fail "spd.bin size $spd_size"
mc_size=$("$CBFSTOOL" "$T/stage1-from-chip.rom" print | awk '$1 == "cpu_microcode_blob.bin" { print $4 }')
[[ "${mc_size:-0}" -gt 10000 ]] && pass "CPU microcode updates included ($mc_size bytes)" ||
    fail "CPU microcode missing"

# ------------------------------------------------------ stage2 refusals ----

section "flash-stage2 safety checks"
expect_fail "flash-stage2 refuses while still on the Apple firmware" mmga_yes flash-stage2
# Power off/on: now coreboot runs, it doesn't set PRs (UNLOCK_FLASH_REGIONS).
set_machine "MacBookAir5,2" "coreboot" 1
protect_none
set_ramcfg 13
expect_fail "flash-stage2 refuses unsupported RAM" mmga_yes flash-stage2
set_ramcfg 2
echo "0x00700000-0x007fffff read-only" > "$MOCK_PROTECT"
expect_fail "flash-stage2 refuses a protected range" mmga_yes flash-stage2
protect_none

section "flash-stage2"
: > "$MOCK_LOG"
expect_ok "flash-stage2" mmga_yes flash-stage2
cmp -s "$MOCK_CHIP" "$MMGA_WORK_DIR/stage2.rom" && pass "whole chip equals stage2 ROM" || fail "chip != stage2.rom"
"$IFDTOOL" -f "$T/chip-layout.txt" "$MOCK_CHIP" > /dev/null
if [[ "$STAGE2_USE_FULL_ME" == "1" ]]; then
    stage2_layout="$MMGA_WORK_DIR/oem/layout.txt"
else
    stage2_layout="$MMGA_DIR/layout-stage2.txt"
fi
cmp -s <(used_regions "$T/chip-layout.txt") <(used_regions "$stage2_layout") &&
    pass "chip descriptor has the stage2 layout" || { cat "$T/chip-layout.txt"; fail "stage2 layout"; }
rv=$(byte_at "$MOCK_CHIP" $((0x800000 - 16)))
[[ "$rv" == "e9" || "$rv" == "eb" ]] && pass "reset vector at 0x7ffff0 (0x$rv)" || fail "no reset vector (0x$rv)"
"$CBFSTOOL" "$MOCK_CHIP" print > /dev/null && pass "cbfstool can read the final chip" || fail "final CBFS"
"$CBFSTOOL" "$MOCK_CHIP" print | grep -q "^vbt.bin " && pass "final ROM has the Apple VBT" || fail "vbt.bin missing"
"$CBFSTOOL" "$MOCK_CHIP" extract -n config -f "$T/config" > /dev/null
for c in CONFIG_BOARD_APPLE_MACBOOKAIR5_2=y CONFIG_USE_NATIVE_RAMINIT=y CONFIG_UNLOCK_FLASH_REGIONS=y \
         CONFIG_NO_UART_ON_SUPERIO=y CONFIG_MAINBOARD_USE_LIBGFXINIT=y CONFIG_HAVE_ACPI_RESUME=y; do
    grep -qx "$c" "$T/config" && pass "final ROM: $c" || fail "final ROM lacks $c"
done
if [[ "$PAYLOAD" == "edk2" ]]; then
    for c in CONFIG_GENERIC_LINEAR_FRAMEBUFFER=y CONFIG_SMMSTORE=y CONFIG_EDK2_SECURE_BOOT_SUPPORT=y \
             CONFIG_DRIVERS_OPTION_CFR=y CONFIG_USE_UEFI_VARIABLE_STORE=y CONFIG_IGD_DEFAULT_UMA_SIZE_64MB=y; do
        grep -qxF "$c" "$T/config" && pass "final ROM: $c" || fail "final ROM lacks $c"
    done
    grep -qx 'CONFIG_EDK2_BOOTSPLASH_FILE=".*/logo/bootsplash.bmp"' "$T/config" &&
        pass "final ROM: mmga's boot logo" || fail "final ROM: boot logo"
    grep -q "^CONFIG_EDK2_SECURE_BOOT_DEFAULT_ENABLE=y" "$T/config" &&
        fail "Secure Boot enabled by default" || pass "final ROM: Secure Boot off until enabled in setup"
fi
for c in CONFIG_CONSOLE_SERIAL=y CONFIG_BOOTMEDIA_SMM_BWP=y CONFIG_LOCK_MANAGEMENT_ENGINE=y; do
    grep -qx "$c" "$T/config" && fail "final ROM has $c" || pass "final ROM: no $c"
done

# ------------------------------------------------------------ recovery -----

section "recovery kit"
echo YES | FLASHROM="$TESTS/mock/flashrom" sh "$MMGA_WORK_DIR/recovery/recover.sh" > "$T/out.txt" 2>&1 &&
    cmp -s "$MOCK_CHIP" "$T/oem.bin" && pass "recover.sh restores the OEM firmware from coreboot" ||
    { cat "$T/out.txt"; fail "recover.sh"; }
expect_ok "flash-stage2 again" mmga_yes flash-stage2

section "flash-oem"
expect_ok "flash-oem" mmga_yes flash-oem
cmp -s "$MOCK_CHIP" "$T/oem.bin" && pass "chip restored to the OEM firmware" || fail "OEM restore"

# -------------------------------------------------------------- no battery --

section "no battery"
set_machine "MacBookAir5,2" "Apple Inc." 1
protect_apple_cold
rm -rf "$MMGA_TEST_ROOT/sys/class/power_supply/BAT0"
expect_fail "flash-stage1 refuses without a battery" mmga_yes flash-stage1
grep -q "No battery found" "$T/out.txt" && pass "it explains the no-battery risk" || fail "no-battery message"
set_machine "MacBookAir5,2" "Apple Inc." 1

# --------------------------------------------------------------- setup-usb --

section "setup-usb"
export MOCK_DISKS="/dev/sda sata 120G APPLE_SSD hfsplus -;/dev/sdb usb 4G Live_USB iso9660 /run/live/medium;/dev/sdc usb 16G SanDisk vfat /media/user/STICK"
export MOCK_LIVE_SRC=/dev/sdb1 MOCK_MEDIA="$T/media" MOCK_DISK_LOG="$T/disk.log"
: > "$MOCK_DISK_LOG"
echo | mmga setup-usb > "$T/out.txt" 2>&1 && grep -q "sdc  16G" "$T/out.txt" &&
    ! grep -qE "^  sd[ab] " "$T/out.txt" && pass "setup-usb offers only the spare USB drive" ||
    { cat "$T/out.txt"; fail "setup-usb drive list"; }
echo sdb | mmga setup-usb > "$T/out.txt" 2>&1 && fail "setup-usb accepted the live USB" ||
    pass "setup-usb refuses the live USB"
echo sda | mmga setup-usb > "$T/out.txt" 2>&1 && fail "setup-usb accepted the internal SSD" ||
    pass "setup-usb refuses the internal SSD"
[ ! -s "$MOCK_DISK_LOG" ] && pass "nothing was formatted so far" || { cat "$MOCK_DISK_LOG"; fail "disk touched"; }
echo sdc | mmga setup-usb > "$T/out.txt" 2>&1 && pass "setup-usb formats the chosen drive" ||
    { cat "$T/out.txt"; fail "setup-usb"; }
grep -q "^wipefs -a -q /dev/sdc$" "$MOCK_DISK_LOG" && grep -q "^mkfs.ext4 -q -F -L MMGA /dev/sdc1$" "$MOCK_DISK_LOG" &&
    ! grep -q "/dev/sd[ab]" "$MOCK_DISK_LOG" && pass "only /dev/sdc was formatted" ||
    { cat "$MOCK_DISK_LOG"; fail "formatting calls"; }
[ -x "$T/media/MMGA/mmga/mmga" ] && cmp -s "$T/media/MMGA/mmga/mmga" "$MMGA_DIR/mmga" &&
    pass "mmga copied to the drive" || fail "mmga not copied"

# ---------------------------------------------------------- guided install --

if [ -n "$KIT" ]; then
    section "guided install"
    cp "$T/oem.bin" "$MOCK_CHIP"
    set_machine "MacBookAir5,2" "Apple Inc." 1
    protect_apple_cold
    export MMGA_WORK_DIR="$T/work-install"
    rm -rf "$MMGA_WORK_DIR" "$(dirname "$MMGA_DIR")/mmga-backups"
    printf 'YES\n' | mmga install > "$T/out.txt" 2>&1 && pass "install: everything up to stage 1" ||
        { cat "$T/out.txt"; fatal "install before stage 1"; }
    same_range "install flashed stage 1" "$MMGA_WORK_DIR/stage1.rom" 0 $((0x100000))
    grep -q "Shut down (don't reboot" "$T/out.txt" && pass "install explains the power cycle" || fail "power-cycle help"
    expect_fail "install refuses until the power cycle" mmga install
    set_machine "MacBookAir5,2" "coreboot" 1
    protect_none
    printf 'y\nYES\n' | mmga install > "$T/out.txt" 2>&1 && pass "install: checks and stage 2" ||
        { cat "$T/out.txt"; fail "install after stage 1"; }
    cmp -s "$MOCK_CHIP" "$MMGA_WORK_DIR/stage2.rom" && pass "install flashed stage 2" || fail "stage 2 via install"
    [ -f "$MMGA_WORK_DIR/coreboot-info/meminfo.txt" ] && pass "install saved hardware info under coreboot" ||
        fail "coreboot-info"
    mmga install > "$T/out.txt" 2>&1 && grep -q "Stage 2 is flashed" "$T/out.txt" &&
        pass "install says it's done" || fail "install after stage 2"

    cp "$T/oem.bin" "$MOCK_CHIP"
    set_machine "MacBookAir5,2" "Apple Inc." 1
    protect_apple_cold
    rm -rf "$MMGA_TEST_ROOT/sys/class/power_supply/BAT0"
    export MMGA_WORK_DIR="$T/work-install2"
    rm -rf "$MMGA_WORK_DIR"
    printf 'no\n' | mmga install > "$T/out.txt" 2>&1 && fail "install went on without a battery" ||
        pass "install stops without a battery unless the risk is accepted"
    cmp -s "$MOCK_CHIP" "$T/oem.bin" && pass "chip untouched" || fail "chip modified"
    set_machine "MacBookAir5,2" "Apple Inc." 1
fi

summary
[ "$FAIL" -eq 0 ]
