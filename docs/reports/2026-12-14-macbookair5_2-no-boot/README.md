# Field report: MacBookAir5,2 does not boot after stage 1 (v0.5-rc1)

**Result: bricked.** The first and only hardware test of mmga v0.5-rc1
(coreboot 26.09 + this fork's patches) left the machine with no display
and no sign of booting. The owner has no SPI programmer, so the machine
could not be recovered or debugged further. **Do not run v0.4-rc1,
v0.5-rc1 or v0.5-rc2 on hardware without an SPI programmer attached and a
verified backup.**

## Hardware

| | |
|---|---|
| Model | MacBookAir5,2 (13", mid-2012), Apple ROM family `MBA51`, BIOS version `255.0.0.0.0` (2019-02-14, the final Apple update) |
| CPU | i5-3427U, CPUID 0x306a9 |
| PCH | QS77 (8086:1e56) |
| RAM | 4 GiB, GP_LVL3 = `0x00000f80` → RAMCFG 1 (`4g_micron_or_4g_elpida`) |
| Flash | Micron N25Q064..3E, 8 MiB |
| ME | 8.0.4.1441 |
| Battery | **none fitted.** Linux still reports `BAT0`: `present=1`, `status=Full`, `capacity=0`. Running on MagSafe only. |

## What was flashed

- mmga v0.5-rc1 (tag commit `82ff58b`), prebuilt kit,
  `STAGE1_PAYLOAD=grub`, `PAYLOAD=edk2`.
- coreboot 26.09-4-gaac3a0b5d3 plus `patches/macbookair5_2/0001`–`0004`
  (CB:32604 PS42 and our forward-port to 26.09). The stage 1 image does not
  use CFR or edk2, but it does include the CB:32604 board code as ported to
  26.09.
- Stage 1 layout: fd `0x0–0xfff`, me `0x1000–0x20fff` (me_cleaner: partitions
  and modules removed, FTPR relocated, truncated to 0x17000; FTPR RSA
  signature reported VALID), bios
  `0x21000–0xfffff` with `fmd/stage1.fmd` (RW_MRC_CACHE 64K, FMAP, COREBOOT).
- Flashed with flashrom 1.4.0 (Debian 13) from the installed Debian system,
  booted with `iomem=relaxed`. The no-battery check was overridden with
  `MMGA_ALLOW_LOW_BATTERY=1` (mmga mistook the empty battery slot for a
  battery at 0%).

## Flash log (summary)

- Both OEM dumps matched; the backup and recovery kit were verified and
  copied off the machine.
- me `1000–20fff`, bios `21000–fffff`, fd `0–fff`: each was erased and
  written, then reported `VERIFIED`.
- A full readback afterwards: me, bios and fd OK, and
  `untouched 0x100000+0x700000: OK`. The chip held exactly the intended image.

So the write itself succeeded. The failure is in what the image does at
power-on.

## Symptoms

- Shut down cleanly (`sudo poweroff`), waited, then pressed power once.
- A USB drive's power LED lit for about 1 second, then went out. Power rails come up
  at least briefly.
- No backlight, no display, no fan, nothing more after 2+ minutes.
- The same after a 10 s forced off and a second power-on.
- The same after an SMC reset (Shift+Ctrl+Option+Power). The MagSafe LED stays
  amber and does not react to anything.
- Not on the network: Debian did not start with a dark screen.

The USB LED going off after about 1 s suggests the platform shuts down or resets
very early rather than hanging with power on. That is a guess: there is no
console output (this board has no serial port, and no programmer was available
to read a flash console).

## Suspects (none confirmed)

Most likely first:

1. **The 26.09 forward-port** (`0002`). CB:32604 was tested on hardware on
   older coreboot. Two years of changes to Sandy/Ivy Bridge native raminit,
   bd82x6x and the early bootblock code were never booted on this board.
   Native raminit (romstage) is the usual cause of a no-display failure.
2. **RAMCFG 1 SPD data:** backed by one other machine's report.
3. **No battery:** coreboot on this board has, as far as known, only run
   with a battery fitted. Apple firmware boots fine without one. It is not
   known whether something in early coreboot (e.g. the SMC/EC or power
   management setup) behaves differently.
4. **`fmd/stage1.fmd`:** new in this fork. It was checked in CI (cbfstool
   layout, FMAP present) but never run on hardware.
5. **Stage 1 descriptor/ME handling:** unchanged from upstream mmga, which
   has booted on this model. Less likely.

## What a next tester should do

- Have an SPI programmer and clip on the chip **before** the first flash (a
  Raspberry Pi Pico with pico-serprog, or a 3.3 V CH341A), and verify you
  can read it.
- Build with `CONFIG_CONSOLE_SPI_FLASH=y` (and a FMAP `CONSOLE` region) so
  the boot log can be read back with the programmer after a failed boot.
- Try the unmodified CB:32604 PS42 tree first. If that boots and our 26.09
  port doesn't, bisect the port.
- Test with a battery fitted if possible, to rule out suspect 3.

## Files here

Hardware data from the OEM firmware, collected by `mmga dump` before
flashing: `inteltool-gpio.txt`, `inteltool-mem.txt`, `lspci.txt` (device
serial numbers removed), HDA codec dumps `card0_codec_0.txt` and
`card0_codec_3.txt` (for the headphone jack work), and `flashrom-probe.txt`.
The firmware dump itself is not published, as it contains machine-specific
data.
