# Your MacBook model. Supported: macbookair5_2, macbookair4_2
MODEL=macbookair5_2

# Payload for the final (stage2) ROM: edk2 (UEFI, with a setup menu), grub
# or seabios.
PAYLOAD=edk2

# Payload for the small temporary stage1 ROM: seabios or grub. It must be
# able to boot the Linux system you'll use to run stage2: SeaBIOS boots live
# USB drives most reliably, GRUB boots an installed Linux directly. edk2
# doesn't fit.
STAGE1_PAYLOAD=seabios

# Boot logo for the edk2 payload: an uncompressed 24-bit BMP. Unset (the
# default) uses logo/bootsplash.bmp; empty ("") uses coreboot's hare.
#BOOTSPLASH=/path/to/logo.bmp

# If empty, default grub.cfg (from this repo) will be used. Skip if you don't use GRUB.
GRUB_CFG_PATH=

# Path to cloned coreboot repo. Leave empty with the prebuilt release kit
# (it has a prebuilt/ directory): then nothing is compiled.
COREBOOT_PATH=

# coreboot release the board patches in patches/$MODEL are made for.
# "./mmga fetch" checks out this tag and applies the patches on top.
COREBOOT_TAG=26.09

# Path to flashrom binary. Minimal required flashrom version is 1.3.
# Distribution packages are fine if they are recent; otherwise build it:
#
# git clone https://review.coreboot.org/flashrom.git
# cd flashrom
# meson setup builddir && meson compile -C builddir
# sudo meson install -C builddir
#
# Empty: use the installed one ("./mmga deps" installs it).
FLASHROM=

# In case if flashrom detects multiple chips, put "-c CHIP_MODEL" here.
FLASHROM_ARGS=

# If you want to use original Intel ME image in the final (stage2) ROM, set to 1
STAGE2_USE_FULL_ME=0

# Utilities from the coreboot tree. Build them with "./mmga build-utils".
# If COREBOOT_PATH is set correctly, you don't need to edit these values.
IFDTOOL=${COREBOOT_PATH}/util/ifdtool/ifdtool
CBFSTOOL=${COREBOOT_PATH}/util/cbfstool/cbfstool
INTELTOOL=${COREBOOT_PATH}/util/inteltool/inteltool
ME_CLEANER=${COREBOOT_PATH}/util/me_cleaner/me_cleaner.py
