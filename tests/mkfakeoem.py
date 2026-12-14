#!/usr/bin/env python3
"""Create a fake 8 MiB MacBook Air flash image with Apple's IFDv1 layout:
fd 0x0-0xfff, me 0x1000-0x18ffff, bios 0x190000-0x7fffff.
Region contents are pseudo-random so that misplaced writes are detected."""
import random, struct, sys

SIZE = 8 << 20
out = sys.argv[1]
rng = random.Random(0x4d4241)  # deterministic
img = bytearray(rng.getrandbits(8) for _ in range(SIZE))

fd = bytearray(b"\xff" * 0x1000)
def w32(off, val):
    fd[off:off + 4] = struct.pack("<I", val)

w32(0x10, 0x0FF0A55A)                 # FLVALSIG
w32(0x14, (4 << 24) | (0x04 << 16) | (1 << 8) | 0x03)    # FLMAP0: NR, FRBA=0x40, NC, FCBA=0x30
w32(0x18, (0x12 << 24) | (0x10 << 16) | (2 << 8) | 0x06) # FLMAP1: ISL, FPSBA=0x100, NM, FMBA=0x60
w32(0x1c, (1 << 8) | 0x20)            # FLMAP2: MSL, FMSBA=0x200
w32(0x30, 0x4)                        # FLCOMP: 8 MiB, 20 MHz read (IFDv1)
w32(0x34, 0)                          # FLILL
w32(0x38, 0)                          # FLPB
w32(0x40, 0x00000000)                 # FLREG0 fd
w32(0x44, 0x07ff0190)                 # FLREG1 bios
w32(0x48, 0x018f0001)                 # FLREG2 me
w32(0x4c, 0x00001fff)                 # FLREG3 gbe (unused)
w32(0x50, 0x00001fff)                 # FLREG4 pd (unused)
# FLMSTR1-3 with typical locked OEM values (coreboot's build unlocks them)
w32(0x60, 0x0b0a0000)                 # host: read fd/bios/gbe, write bios/gbe
w32(0x64, 0x0c0d0000)                 # ME
w32(0x68, 0x08080118)                 # GbE
for i in range(0x12):
    w32(0x100 + 4 * i, 0)             # PCH straps
w32(0x200, 0)
img[0:0x1000] = fd

# Something that looks like an ME image header ($FPT at 0x10 of the ME region)
img[0x1010:0x1014] = b"$FPT"
# A recognisable reset vector at the end of the OEM bios region.
img[SIZE - 16:SIZE - 11] = b"\xe9\x00\x00\x00\x00"
with open(out, "wb") as f:
    f.write(img)
