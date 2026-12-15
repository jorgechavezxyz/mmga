# mmga: Make MacBook Great Again (2026 refresh)

> [!CAUTION]
> **The first hardware test of this fork bricked the machine.** On
> 2026-12-14 a MacBookAir5,2 flashed with v0.5-rc1 (stage 1, GRUB) did not
> boot: no display, no backlight. The flash itself verified correctly; the
> image fails at power-on. The cause is unknown. Details:
> [field report](docs/reports/2026-12-14-macbookair5_2-no-boot/README.md).
> **Do not flash any release of this fork unless an SPI programmer is
> connected and you have verified you can read the chip with it.**

> **Read this first.** This is an unofficial fork of
> [gch1p/mmga](https://github.com/gch1p/mmga). The original author asks people
> [not to use mmga](https://ch1p.io/coreboot-macbook-support/). The MacBook
> Air 5,2 coreboot port it relies on has **never been merged upstream**. This
> fork carries it as a patch set on top of a pinned coreboot release. The
> refreshed patches build-check their devicetree, but **nobody has flashed
> this exact combination on real hardware yet**. Before you start, have a way
> to recover with an external SPI programmer. See [Warning](#warning).

**mmga** is a script to help flashing coreboot on some MacBook Air models
without using external SPI programmer. See
[this blog post](https://ch1p.io/coreboot-macbook-internal-flashing/) on how to
do the same manually.

### What changed in this fork

- **coreboot 26.09.** `./mmga fetch` checks out the `COREBOOT_TAG` release
  and applies `patches/$MODEL/*.patch`. It no longer fetches a 2019 Gerrit
  patch set from `master`, a branch that no longer exists.
- **MacBook Air 5,2 port refreshed.** This is
  [CB:32604](https://review.coreboot.org/c/coreboot/+/32604) patch set 42,
  plus a follow-up patch that ports it to current coreboot APIs:
  - `get_gpios()` was removed; it now uses `gpio_base2_value()`.
  - It uses the new HDA verb table format.
  - `xhci_overcurrent_mapping` was dropped.
  - It uses devicetree refs and `LPC_IO()`, and puts the iGPU registers in
    the igd scope.
  - The duplicated AC/LID ACPI includes are gone.
  - It adds the `hyper_threading` CMOS option.
  - It applies the open review feedback on RAMCFG handling.
  - It selects `NO_UART_ON_SUPERIO` like the other Apple ports, so no
    time is wasted on a serial port that doesn't exist.
- **RAM check before flashing.** If the soldered RAM is unsupported, coreboot
  halts during RAM init and the laptop won't boot. `flash-stage1` and
  `flash-stage2` now read the RAMCFG straps with `inteltool` and refuse to
  flash an unsupported configuration. You can also run `./mmga check-ram` on
  its own.
- **Automatic write-protection check.** The script parses `flashrom` output
  for PRx/FREG protections that overlap the regions about to be written. It
  no longer relies on you reading the output yourself. Stage 2 is checked
  too.
- **Safer flashing order.** The flash descriptor is written last. If an
  earlier write fails, the script stops instead of moving on.
- **Other sanity checks.** The DMI product name must match `MODEL`. ROM sizes
  are verified. The OEM dump is read twice and compared, and a sha256 is
  saved and checked before `flash-oem`. You get warnings without
  `iomem=relaxed` or on battery.
- **Every ROM is verified before it is flashed.** The descriptor layout, the
  ME region contents, the reset vector at the top of the BIOS region, the
  FMAP/CBFS placement, the required CBFS files (romstage, ramstage, payload,
  SPDs, CPU microcode, CMOS defaults) and the build configuration (right
  board, flash regions left unlocked, no flash locking) are all checked.
- **Every flash is read back and compared.** After writing, the whole chip is
  read again; each written region must match the ROM, and everything that was
  not supposed to be written must still match the OEM dump.
- **Both ROMs are built before anything is flashed.** `flash-stage1` refuses
  to run until stage 2 is built and verified, so that stage 2 can be flashed
  from any Linux that stage 1 boots, without building anything there.
- **Tested end to end in CI.** `tests/run-e2e.sh` runs the whole procedure
  (fetch, dump, both builds, both flashes, restoring the OEM firmware) with
  real coreboot builds against a simulated flash chip, and checks the chip
  byte by byte after every step. It also injects failures: unsupported RAM,
  S3 locks, battery power, a damaged backup, a failed write, a silently
  corrupted write, flaky reads. See `.github/workflows/test.yml`.
- **A verified backup is required.** `./mmga backup /path/to/usb` copies the
  OEM dump, both ROMs, the recovery kit and the script to a USB drive and
  compares every file. Neither flash action runs until a verified backup
  of the current dump exists.
- **Recovery kit.** `dump` writes `work/recovery/`: the OEM dump, its
  checksum and layout, `recover.sh` (plain `sh`, needs only flashrom, works
  from any live USB, picks the right regions for the running firmware and
  verifies the result) and `RECOVERY.txt` with exact external-programmer
  commands.
- **More pre-flight checks.** mmga refuses to flash with a battery below 30%,
  under kernel lockdown (Secure Boot), with flashrom older than 1.3, or
  (for stage 1) after a resume from suspend since boot. It warns when
  `work/` is on a filesystem that disappears at power off (live USB).
- **Protected writes.** While flashing, mmga blocks suspend, shutdown, the
  lid switch and the power key through `systemd-inhibit`, and ignores
  Ctrl-C and terminal hang-ups between region writes.
- **`status` and `prepare-all`.** `./mmga status` shows what is done and the
  next step. `./mmga prepare-all` runs the RAM check, dump and both builds
  in one go; nothing is flashed.
- **Bigger stage 1.** Stage 1 uses a custom flash map (`fmd/stage1.fmd`)
  that covers the whole 892 KiB bios region; the default map wasted 60 KiB,
  and GRUB didn't fit.
- **GRUB 2.12.** GRUB 2.14 doesn't build with coreboot's toolchain
  ([ticket #663](https://ticket.coreboot.org/issues/663)), so mmga builds
  GRUB 2.12, the version coreboot used before.
- **`collect-info`.** `dump` also saves `lspci`, `dmidecode`, codec dumps,
  the VBT and ACPI tables from the Apple firmware into `work/oem/info`, which
  helps if something doesn't work under coreboot later.
- **edk2 (UEFI) payload** for stage 2 (`PAYLOAD=edk2`, MrChromebox's tree).
  Stage 1 must still use GRUB or SeaBIOS (`STAGE1_PAYLOAD`), because edk2
  doesn't fit in the stage 1 space.
- **Firmware setup menu (edk2).** The MacBook Air 5,2 port now has a setup
  menu (coreboot's CFR options), shown by edk2's graphical setup screen.
  Settings are saved in flash (SMMSTORE). See
  [The edk2 setup menu](#the-edk2-setup-menu).
- **Boot logo.** edk2 shows `logo/bootsplash.bmp` instead of coreboot's
  hare. Use your own with `BOOTSPLASH` in `config.inc`.
- **Stricter coreboot tree check.** `fetch` records which patches it applied;
  builds refuse a tree fetched by another mmga version. After updating mmga,
  run `./mmga fetch` again.
- **No spaces in paths.** coreboot's build can't handle spaces in the mmga,
  work or coreboot directory, so mmga refuses them up front.
- **grub.cfg fixes.** It loads `usb_keyboard`, because the MacBook Air
  keyboard is USB, not PS/2. It also loads the LUKS2/LVM/GPT modules and
  searches `EFI/<distro>/grub.cfg`.
- **Script bugs fixed:**
  - `get_layout_region` had a bare `1` where it meant `exit 1`.
  - The `BOARD_REFS` check had broken syntax.
  - `git branch --list` was tested without quotes.
  - `strrepeat` ignored its count argument.
  - Unknown options were ignored.
  - It used `make` without `-j`.
  - It printed no hint when utilities weren't built (new `build-utils` action).
  - `me_cleaner.py` was run directly, which fails on distributions without a
    `python` command (most of them now); it's run with `python3`.
  - A failed re-dump could replace the existing OEM backup.
  - `flash-oem` could not work from the Apple firmware (its BIOS region is
    write-protected), so there was no internal way back after a failed
    stage 1. From the Apple firmware it now restores only the fd and me
    regions, the only ones stage 1 writes.
  - If flashrom can't enable flash writes at all (BIOS lock / SMM
    protection), mmga now stops before trying.
  - The RAM table labelled RAMCFG 11 and 13 as Elpida. A real 4 GB Elpida
    machine reads RAMCFG 1 (supported, shares the Micron/Hynix SPD), so the
    labels now only name what has been confirmed.
  - grub.cfg no longer sets up a serial console the MacBook doesn't have,
    and doesn't fail on a missing background image or font.
- **MacBook Pro 8,1 and 10,1 removed.** Their Gerrit changes haven't been
  ported to current coreboot. Use the original mmga with an old coreboot tree
  for those.

### Related work worth following

- [CB:32604](https://review.coreboot.org/c/coreboot/+/32604), the MacBook Air
  5,2 port. In November 2026 Zhaoming Luo, who runs this port on an MBA 5,2,
  offered to take it over from Evgeny Zinoviev.
- [CB:97974](https://review.coreboot.org/c/coreboot/+/97974), by Zhaoming
  Luo: revives Evgeny's manual internal-flashing tutorial as coreboot
  documentation, with review fixes. It describes the same procedure mmga
  automates, and the author confirms it works on an MBA 5,2.
- [CB:95387](https://review.coreboot.org/c/coreboot/+/95387), by Walter
  Sonius: turns `macbookair4_2` into a shared `snb_ivb_macs` variant base.
  If it's merged, the MBA 5,2 port will probably need to become a variant of
  it, and these patches will need reworking.
- [CB:88242](https://review.coreboot.org/c/coreboot/+/88242) (MacBook Pro
  9,2) and [CB:88777](https://review.coreboot.org/c/coreboot/+/88777) (Mac
  mini 6,1): other Ivy Bridge Mac ports under review.

### Supported devices

* MacBook Air 5,2 (13'' Mid 2012, A1466, board 820-3209) (`macbookair5_2`):
  patched port, see above. According to the original author, Linux, Wi-Fi,
  S3 suspend, both USB ports, the trackpad, graphics (libgfxinit), the
  camera, the SD reader and usbdebug work. Thunderbolt doesn't work (the
  controller is disabled in the port; external displays on that port are
  untested), and headphone audio is known to sound bad.
* MacBook Air 4,2 (13'' Mid 2011) (`macbookair4_2`): upstream coreboot, no
  patches needed.

  **Attention!** Not all memory configurations are supported, see
  [RAM configurations](#ram-configurations).

### RAM configurations

The RAM is soldered, and Apple used chips from several vendors. Each
configuration is identified by four GPIO straps (RAMCFG). The coreboot port
needs a matching SPD for yours.

Check yours on the target machine, after `./mmga fetch` and
`./mmga build-utils`:

```console
$ ./mmga check-ram
```

#### MacBook Air 5,2

| RAMCFG | Memory                     | Supported |
|--------|----------------------------|-----------|
| 0      | 4 GiB Hynix                | ✅ Yes    |
| 1      | 4 GiB Micron               | ✅ Yes    |
| 2      | 4 GiB Samsung / 8 GiB Hynix | ✅ Yes   |
| 4      | 4 GiB Samsung / 8 GiB Hynix | ✅ Yes   |
| 6      | 8 GiB Samsung              | 🚫 No     |
| 3/12   | 4 GiB Elpida               | 🚫 No     |
| 7/14   | 8 GiB Elpida               | 🚫 No     |

Sources disagree on which of RAMCFG 2 and 4 is 4 GiB Samsung and which is
8 GiB Hynix. Both use the same SPD, so this doesn't matter in practice. The
8 GiB Hynix configuration was
[reported working](https://review.coreboot.org/c/coreboot/+/32604) with that
SPD.

#### MacBook Air 4,2

| RAMCFG | Memory        | Supported |
|--------|---------------|-----------|
| 0      | 2 GiB Hynix   | 🚫 No     |
| 2      | 4 GiB Hynix   | 🚫 No     |
| 4      | 2 GiB Samsung | 🚫 No     |
| 6      | 4 GiB Samsung | ✅ Yes    |
| 8      | 2 GiB Micron  | 🚫 No     |
| 14     | 4 GiB Elpida  | 🚫 No     |

If your memory isn't supported, collect the output of
`sudo inteltool -g`, `sudo inteltool -m` and `sudo dmidecode --type 17`, and
share it on [CB:32604](https://review.coreboot.org/c/coreboot/+/32604) or the
coreboot mailing list. That's how 4 GiB Micron support was added in 2023.

`MMGA_FORCE_RAMCFG=1` skips the RAM check. It is only useful if you have
added support for your RAMCFG to the board patch yourself: the unmodified
port halts during RAM init on any other value, so forcing it guarantees a
laptop that doesn't boot.

### System requirements

* A recent Linux distribution, booted with the `iomem=relaxed` kernel
  parameter. The internal programmer needs it.
* Build dependencies. For Debian-based distros:
    ```
    # apt install bison build-essential curl flex git gnat libncurses-dev m4 zlib1g-dev make libpci-dev libusb-1.0-0-dev python3 meson ninja-build pkg-config
    ```

    If you plan to use GRUB2 as a payload:
    ```
    # apt install libfreetype-dev unifont autoconf automake autoconf-archive autopoint gettext
    ```

    If you plan to use edk2 as a payload:
    ```
    # apt install nasm uuid-dev
    ```

    Package names differ on other distros. Be sure to install **gnat** before
    building the coreboot toolchain: libgfxinit (graphics init) is written in
    Ada.

### Building flashrom

flashrom 1.3 or newer is required. Recent distribution packages are fine.
Otherwise:
```
$ git clone https://review.coreboot.org/flashrom.git && cd flashrom
$ meson setup builddir && meson compile -C builddir
$ sudo meson install -C builddir
```

## How it works

The firmware of the devices covered by this project is stored on SPI chip. It
consists of various regions: `fd` (Flash Descriptor), `me` (Intel ME) and `bios`
(BIOS, or Apple EFI). Sometimes there are more regions, for example there may be
`gbe` region for Gigabit Ethernet or `ec` region with EC firmware, but for now,
let's focus on our MacBooks.

The most important region in context of this story is `fd`, the Intel Flash
Descriptor.

The Intel Flash Descriptor is a data structure of fixed size (4KB) stored on
the flash chip (resides in `0x0000-0x0fff`), that contains various information
such as space allocated for each region on the flash, access permissions, some
chipset configuration and more. In particular, it contains access permissions
for `fd` and `me` regions.

This is the flash chip layout used in MacBook Air 5,2 (which has 8 MiB flash chip).
It can be extracted from stock ROM image with `ifdtool`:
```
00000000:00000fff fd
00190000:007fffff bios
00001000:0018ffff me
```

Normally, the `fd` and `me` regions should be read-only in production, but this
is not the case with MacBooks. Apparently, Apple's "Think Different" thing
applies to firmware security as well.

Instead, they decided to use SPI Protected Range Registers (PR0-PR4) to set
protection over `fd`, but here they failed again. Due to a bug (I hope),
`0x0000-0x0fff` is not write-protected after cold boot and becomes read-only
only after resuming from S3.

You can dump PRx protections on your device by running `flashrom -p internal`.
If it doesn't work, make sure to boot with `iomem=relaxed` or try
`-p internal:laptop=force_I_want_a_brick`.

This is what you should see after a cold boot (and, if so, mmga should work on
your device):
```
PR0: Warning: 0x00190000-0x0066ffff is read-only.
PR1: Warning: 0x00692000-0x01ffffff is read-only.
```

And this is after resuming from S3:
```
PR0: Warning: 0x00000000-0x00000fff is read-only.
PR1: Warning: 0x00190000-0x0066ffff is read-only.
PR2: Warning: 0x00692000-0x01ffffff is read-only.
```

So, after cold boot flash descriptor is protected neither by PRx registers nor
by access permission bits on the flash descriptor itself. Under certain
circumstances, **writable flash descriptor allows flashing whole SPI flash** by
using a couple of neat tricks, and that is what mmga script does.

Writable `me` region gives us around 1.5 MiB of writable space. The idea is that
we can shrink ME firmware image with me_cleaner to about ~128 KiB and use the
freed space for a small temporary coreboot image. Writable `fd` gives us ability
to change flash layout and move reset vector. We combine all this, flash modified
regions, then power off (new flash descriptor becomes active on cold boot, so
reboot won't work). Then boot our small temporary coreboot and flash the whole
SPI chip, as there will be no more PRx protections set. So this is a two-stage
process.

Let's write a new layout:
```
00000000:00000fff fd
00001000:00020fff me
00021000:000fffff bios
00100000:007fffff pd
```

In this layout, we allocate 128 KiB for `me` and 892 KiB for `bios`. To fit the
original 1.5 MiB ME image into the 128 KiB region, it has to be truncated with
[me_cleaner](https://github.com/corna/me_cleaner) with `-t` and `-r` arguments,
the size of resulting image is ~92 KiB. We also have to allocate the remaining
`0x100000-0x7fffff` region for *something*, to be able to address and flash it
in future. So we just mark it as `pd`, which is commonly used for "Platform Data".

After the new layout is ready, we build small coreboot ROM that fits into the
allocated 892 KiB bios region. Then we flash **`me`** (`0x1000-0x20fff`), **`bios`** (`0x21000-0xfffff`) and,
last, **`fd`** (`0x0000-0x0fff`) according to the new layout. The descriptor goes
last so that the old layout stays in effect if writing one of the other regions
fails. On the next cold boot, coreboot will be loaded from the
`0x21000-0xfffff` region, and the old firmware, which still resides in
`0x190000-0x7fffff`, will be ignored. This is **stage1**.

After we boot with small temporary coreboot ROM, we're able to flash the whole
8 MiB chip, because there are no more PRx protections set. We repartition the
chip again, and the new layout looks like this:
```
00000000:00000fff fd
00001000:00020fff me
00021000:007fffff bios
```

It's almost the same, except that `bios` fills all the remaining space. Then we
build coreboot again, flash `me`, `bios` and `fd` and power off again. On the
next cold boot we will have completely corebooted MacBook. This is **stage2**.

## Quick install (prebuilt kit)

Each [release](https://github.com/jorgechavezxyz/mmga/releases) has a kit
with the coreboot images and tools already built (for Debian 13), so nothing
is compiled on the MacBook. mmga adds your machine's own flash descriptor and
Intel ME to the images; it's the same result as building from source, and CI
checks that it is.

You need a Debian 13 live USB and a second USB drive (256 MB or more).

1. Boot the live USB. At its boot menu, edit the entry ("e"), add
   `iomem=relaxed` to the line that starts with `linux`, and boot it
   (Ctrl-X or F10).
2. Download the kit and unpack it:
   `tar xzf mmga-*-macbookair5_2.tar.gz && cd mmga-*/`
3. Plug in the second USB drive and run `./mmga setup-usb`. It lists USB
   drives (never the live USB or the internal SSD), formats the one you name
   as ext4 (label MMGA) and copies mmga onto it. Your firmware backup and all
   of mmga's files live there from then on, so a power-off doesn't lose them.
4. `cd` into the copy, as `setup-usb` shows, and run `./mmga install`. It
   installs flashrom from the kit, checks the machine and the RAM, backs up
   the Apple firmware, makes both images, writes a verified backup, and
   flashes stage 1 after you type `YES`.
5. Shut down (don't reboot), power on and boot the live USB again (SeaBIOS
   starts it; Esc shows its boot menu), with `iomem=relaxed` as in step 1.
   Mount the MMGA drive (click it in the file manager), and run
   `./mmga install` from it again. It checks that RAM, the SSD, keyboard and
   screen work, saves hardware information for bug reports, and flashes
   stage 2.
6. Shut down, power on. Press F2 at the logo for the boot menu and setup.

`./mmga install` can be run at any time: it picks up where you left off.
When something fails, it stops before writing anything.

**No battery?** Flashing then depends entirely on the charger: if it's
disconnected, even for a moment, while the chip is written (1-2 minutes per
stage), the laptop won't start again. mmga refuses to flash without a battery
unless you confirm that (`install` asks; otherwise set
`MMGA_ALLOW_NO_BATTERY=1`). Tape the charger cable down and don't touch the
laptop while it writes.

The kit's defaults are SeaBIOS for stage 1 (it boots live USB drives most
reliably) and edk2 for stage 2. A custom boot logo and `STAGE2_USE_FULL_ME=1`
need a build from source (below).

## Usage instructions

The **mmga** script automates the steps described above.

### Usage:

```
./mmga <options> ACTION
```

```
the easy way:
           install: guided install: checks, dump, build, backup, flash; run it
                    again after each power cycle until it says it's done
         setup-usb: format a USB drive (ext4) and copy mmga onto it, so your
                    backups survive a live USB session
              deps: install flashrom (from the kit if it has packages)

setup actions:
             fetch: check out coreboot $COREBOOT_TAG and apply board patches
       build-utils: build ifdtool, cbfstool and inteltool
         check-ram: check that the soldered RAM is supported
      collect-info: save hardware information (lspci, dmidecode, ...)
            status: show progress and the next step

preparation (all of it before flashing anything):
              dump: back up the flash chip (read twice and compared)
    prepare-stage1: patch IFD, neutralize and truncate ME
      build-stage1: build the small temporary ROM
    prepare-stage2: patch IFD for the final layout
      build-stage2: build the final ROM
     config-stage1,
     config-stage2: only write the coreboot config (for manual builds)
       prepare-all: all of the above in one go (dump only if not done yet)
        backup DIR: copy backups and ROMs to DIR (a USB drive) and verify them

flashing:
      flash-stage1: flash the temporary ROM (from the Apple firmware)
      flash-stage2: flash the final ROM (from stage1 coreboot)
         flash-oem: flash the OEM firmware back (from coreboot)
```

### Warning

You **should** have an external way to flash, **just in case**. The procedure
is delicate, and any mistake can brick the laptop. Keep a copy of your
original ROM (`work/oem/`) **on an external drive**.

On the MacBook Air 5,2 the flash chip is a WSON-8 package with no SOIC clip
option. External flashing needs a soldered or pogo-pin connection; see
[this post](https://ch1p.io/coreboot-mba52-flashing/) and
`Documentation/mainboard/apple/macbookair5_2.md` in the patched coreboot tree.
The original author recommends an FT2232H-based programmer or a Raspberry Pi
over a CH341A, and advises against in-system programming (ISP) on these
boards.

### Choosing the payload

Defaults: SeaBIOS for stage 1, edk2 for stage 2.

* **GRUB** boots Linux directly from coreboot, including encrypted `/boot`.
  As stage 1 payload it's the better choice if you run stage 2 from an
  installed Linux rather than a live USB.
* **SeaBIOS** provides legacy BIOS boot (MBR, or GPT with a BIOS boot
  partition), which is how it boots live USB drives; that makes it the
  default stage 1 payload. The internal-keyboard bug in older SeaBIOS
  versions is fixed: the keyboard was confirmed working with SeaBIOS 1.17.0
  on a MacBook Air 5,2.
* **edk2** (default, stage 2 only) gives you UEFI, so existing EFI
  installs keep booting. It's built from MrChromebox's edk2 tree, with a
  graphical setup menu, a boot menu and Secure Boot support. Before flashing
  stage 2, make sure your EFI partition has the fallback boot file
  (`EFI/BOOT/BOOTX64.EFI`; on Debian/Ubuntu `sudo grub-install --removable`
  creates it), so edk2 finds your system on its first boot.

#### The edk2 setup menu

Press F2 during the boot logo for the boot manager, which also leads to the setup pages. Besides edk2's own pages (boot
order, Secure Boot), the MacBook Air 5,2 has:

| Page | Option | Default | What it does |
|---|---|---|---|
| Processor | Hyper-Threading | on | Turns off the second thread of each core. |
| Processor | Bi-directional PROCHOT# | on | Off: the CPU ignores the SMC's "slow down" signal, which the SMC sends when there's no battery (the CPU then stays at 800 MHz). Without a battery, the charger may then cut out under load and the laptop turns off. The CPU's own thermal protection always stays on. |
| Graphics | IGD UMA Size | 64M | RAM reserved for the GPU before the OS starts. Linux and Windows allocate more themselves. |
| Power | Restore AC Power Loss | off | With no battery: whether plugging in the charger turns the laptop on. |

- **Secure Boot** is supported but off. edk2's default keys (PK, KEK, db,
  dbx) are enrolled on first boot. Turn it on only if your system boots with
  Secure Boot (signed shim and kernel); otherwise turn it off again in the
  same menu.
- Settings, boot entries and Secure Boot keys are stored in flash. Flashing
  stage 2 again, or anything else, resets them.
- If a setting stops the laptop from booting, the same menu can undo it.
  Nothing in this menu can lock or brick the flash.

The stage 1 payload has to boot a Linux system on which you can run stage 2.
Prepare a live USB drive, and back up the whole mmga directory after stage 1
but **before** powering off.

### Configuration

Before you start, update the variables in `config.inc`:
- **`MODEL`**: your MacBook model, for example `macbookair5_2`
- **`PAYLOAD`**: the stage 2 payload: `grub`, `seabios` or `edk2`
- **`STAGE1_PAYLOAD`**: the stage 1 payload: `grub` or `seabios`
- **`GRUB_CFG_PATH`**: GRUB only; if empty, the default `grub.cfg` is used
- **`COREBOOT_PATH`**: path to the cloned coreboot repository (see below)
- **`COREBOOT_TAG`**: the coreboot release the patches target. Don't change
  it unless you've updated the patches.
- **`FLASHROM`**: path to the flashrom binary
- **`FLASHROM_ARGS`**: if flashrom detects multiple flash chips, put
  `"-c CHIP_MODEL"` here
- **`STAGE2_USE_FULL_ME`**: set to `1` if you want the original Intel ME
  image in the final ROM
- **`BOOTSPLASH`**: edk2 only; the boot logo, an uncompressed 24-bit BMP.
  Unset uses `logo/bootsplash.bmp`, `BOOTSPLASH=""` uses coreboot's logo

#### stage1

Get coreboot, check out the right release with the board patches, and build
the utilities and toolchain. You must have gnat installed:
```
$ git clone https://review.coreboot.org/coreboot.git
$ # set COREBOOT_PATH in config.inc to that directory, then:
$ ./mmga fetch
$ ./mmga build-utils
$ cd $COREBOOT_PATH && make crossgcc-i386 CPUS=$(nproc) && make iasl
```

Check the memory:
```
$ ./mmga check-ram
```

Dump the flash chip:
```
$ ./mmga dump
```

**Copy `work/oem` to an external drive!**

Create a patched FD and neutralize the ME:
```
$ ./mmga prepare-stage1
```

Create the coreboot config and build the ROM:
```
$ ./mmga build-stage1
```

(If you're an experienced coreboot user, run `config-stage1` instead of
`build-stage1`. It writes `work/config`, which you can copy to
`$COREBOOT_PATH/.config`, adjust and build yourself.)

Now prepare and build stage 2 as well, **before flashing anything**:
```
$ ./mmga prepare-stage2
$ ./mmga build-stage2
```

Back everything up to a USB drive. mmga won't flash without this:
```
$ ./mmga backup /media/$USER/USBDRIVE
```
It also contains `recovery/recover.sh`, which restores the original
firmware from any Linux live system with flashrom. Copying the coreboot
tree there as well lets you flash stage 2 from a live system if your usual
Linux doesn't boot with stage 1.

(`./mmga prepare-all` does the RAM check, dump and both builds in one go,
and `./mmga status` tells you where you are at any time.)

Make sure you did a **cold boot**, not a resume from suspend. Then flash it:
```
$ ./mmga flash-stage1
```

If there were no errors, **shut down** the laptop. Don't reboot: the new flash
descriptor only takes effect after a cold boot. Wait a few seconds and power
it back on.

#### stage2

Booted into stage 1 coreboot (with `iomem=relaxed` on the kernel command
line again), flash the stage 2 ROM you built earlier:
```
$ ./mmga flash-stage2
```

This may take a while. Don't interrupt it.

If there were no errors, power off the machine again, wait a few seconds and
power it on.

#### Checks after flashing

After stage 1 boots, before flashing stage 2:
- `cat /sys/class/dmi/id/bios_vendor` says `coreboot`.
- `free -h` shows all of your RAM (4 or 8 GiB).
- The keyboard, trackpad and screen work, and Linux sees the SSD.

If any of these fail, don't flash stage 2. Run `./mmga flash-oem` to go back.

After stage 2, check (and please report the results on
[CB:32604](https://review.coreboot.org/c/coreboot/+/32604)):
- Suspend and resume (close and open the lid), several times.
- Battery and AC status, screen brightness keys, Wi-Fi, Bluetooth, camera,
  SD reader, speakers, mic and headphones.
- Fans and keyboard backlight (`applesmc`: `sensors`,
  `/sys/class/leds/smc::kbd_backlight`).
- Save the coreboot log with `sudo cbmem -1 > coreboot.log` (build `cbmem`
  from `util/cbmem` in the coreboot tree).

## FAQ

**Can I run Windows?**

Probably, but nobody has reported it on a MacBook Air 5,2 yet. What is known:

- Use `PAYLOAD=edk2` (UEFI). On the ThinkPad W530 (same Ivy Bridge
  platform), Windows 10/11 boots with edk2 and libgfxinit at default
  settings, while Windows on SeaBIOS crashes with "ACPI BIOS ERROR"
  ([ticket #549](https://ticket.coreboot.org/issues/549)).
- Write the installer USB with Microsoft's Media Creation Tool, or an
  older Rufus (4.5's UEFI-NTFS driver broke booting on edk2 at the time).
- Windows 11 officially needs TPM 2.0 and a newer CPU. This MacBook has no
  TPM, so the checks have to be bypassed (Rufus can do that); Windows 10
  installs without that.
- coreboot reports the machine as "Apple Inc." / "MacBookAir5,2" and keeps
  Apple's PCI and codec subsystem IDs, so Apple's Boot Camp drivers
  (trackpad, keyboard backlight, Wi-Fi, audio) should install and bind.
- The Intel graphics driver uses the VBT. `dump` tries to save the Apple
  firmware's VBT (`work/oem/info/i915_vbt.bin`, needs the i915 driver and
  debugfs), and `build-stage2` adds it to the ROM if it was found.
- Headphone audio has the same known problem as on Linux.

**My device is not listed, will it work?**

No, but it might be possible to support it.

**Will macOS continue to work with coreboot?**

No. In theory you could turn a corebooted MacBook into a hackintosh with the
edk2 payload and OpenCore. In practice, if you want macOS, don't install
coreboot.

## TODO

- Port MacBook Pro 8,1 / 10,1 and iMac 13,1 patches to current coreboot

## Misc

The original script was tested on MacBook Air 5,2, MacBook Pro 8,1 and
MacBook Pro 10,1. This fork's coreboot 26.09 patches have not been
hardware-tested yet. If you use it, please report the result.

## License

GPLv2
