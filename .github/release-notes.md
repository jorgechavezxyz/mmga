> [!CAUTION]
> **Do not flash this without an SPI programmer.** The first hardware test
> (MacBookAir5,2, v0.5-rc1) did not boot after stage 1 and could not be
> recovered without one. See the
> [field report](https://github.com/jorgechavezxyz/mmga/blob/coreboot-26.09/docs/reports/2026-12-14-macbookair5_2-no-boot/README.md).

> **Pre-release: not tested on real hardware yet.** Every step is tested in CI against a simulated flash chip, but nobody has booted this build on a MacBook Air 5,2. If coreboot doesn't start on the first power-on, only an external SPI programmer can recover the laptop. Read the README's Warning section first.

### Quick start (Debian 13 live USB)
1. Download `mmga-*-macbookair5_2.tar.gz` and unpack it (`tar xzf ...`).
2. Plug in a second USB drive (256 MB or more), open a terminal in the unpacked folder and run `./mmga setup-usb`. It formats the drive you choose as ext4 and copies mmga onto it.
3. Run `./mmga install` from the drive, as `setup-usb` shows. It installs flashrom from the kit, backs up the Apple firmware, makes both images, and flashes stage 1.
4. Shut down, power on, boot the live USB again, and run `./mmga install` once more. It checks stage 1 and flashes stage 2.

Nothing is compiled on the MacBook: the kit has the coreboot images (SeaBIOS or GRUB for stage 1; edk2, GRUB or SeaBIOS for stage 2) and the tools, built for Debian 13. mmga adds your machine's own descriptor and ME to the images and verifies the result before writing.

Building from source (`COREBOOT_PATH` in `config.inc`) still works and is needed for a custom boot logo or `STAGE2_USE_FULL_ME=1`.

### Source
coreboot 26.09 plus the patches in `patches/macbookair5_2`; `prebuilt/BUILDINFO` names the exact commit. GPL-2.0, like coreboot.
