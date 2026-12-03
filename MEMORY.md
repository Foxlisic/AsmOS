# MEMORY

Long-term notes for the AsmOS project. Keep this file short and factual: decisions that must
not be re-litigated, numbers that must stay consistent, and gotchas that cost time to find.

## What this project is

Teaching operating system for the Intel 80386, written in 32-bit x86 assembly (NASM only),
booted from a real MBR + FAT16 volume. Step 01 (MBR + VBR stub) is done; steps 02-18 are planned.

- `boot/mbr.asm` — real MBR: relocation to `0x0600`, partition-table validation, LBA (EDD) with
  CHS fallback, signature check, jumps to VBR.
- `boot/vbr.asm` — stub volume boot record: prints volume label / boot drive / partition LBA /
  BPB hidden sectors, then `cli; hlt`. Proves the boot chain and that the BPB survived.
- `Makefile` — builds `disk/asmos.img` with nasm, dd, sfdisk, mkfs.fat; runs it in QEMU.
- `doc/00_overview.md` — rules, architecture, disk layout, memory map, 18-step plan.
- `doc/01_mbr.md` — step 01 write-up and line-by-line review of `boot/mbr.asm`.

## Hard rules (do not break)

- Instructions only up to 80386. `cpu 386` directive in every NASM source makes NASM reject
  486+ instructions — keep it at the top of every file.
- `nasm -f bin -w+all` must stay clean: zero warnings.
- Only standard tools: nasm, dd, sfdisk, mkfs.fat, qemu-system-i386 (+ mtools for inspection).
  No cross-compilers, no "ready-made OS" frameworks, no external libraries.
- Flat memory model, protected mode, no virtual 8086 mode, no Unreal mode.
- Multitasking is programmed by hand (swap CR3 + ESP); no hardware task switching via TSS
  links. A single TSS is still required to provide `SS0:ESP0` for ring 3 → ring 0 transitions.
- No `cpuid` on 386 → CPU detection is done by probing instructions and catching the #UD.
- No `invlpg` on 386 → TLB flush by reloading CR3. No `CR0.WP` → read-only pages are enforced
  by the page-fault handler checking the faulting instruction. No `CR4/PDE` → no PCD/PWT caching
  control, MMIO needs page-size alignment. No `bswap`, `xadd`, `cmpxchg`, `xchg` with memory
  (only `lock` + `xchg`/`inc`/`dec`/`bts`/`btc`/`btr` and interrupt masking).
- 386 has no cache: MMIO ordering is safe, but self-modifying code needs a code-fetch after the
  write, and DMA needs cache-flush considerations later.

## Numbers that must stay consistent

Disk geometry (CHS must match the partition table, otherwise the CHS fallback path breaks):

- 32 cylinders × 16 heads × 63 sectors/track = 32256 sectors = 15.75 MiB image.
- Sector 0 = MBR; sectors 1..62 unused; partition starts at LBA 63 (track boundary),
  32130 sectors, type 0x04 (FAT16 ≤ 32 MiB), bootable; sectors 32193..32255 unused.
- Disk signature (MBR offset 448) = `0x41534D4F` ("ASMO"); partition count = 1.
- FAT16: 1 reserved sector, 2 FAT copies, 4 sectors per cluster (cluster = 2 KiB),
  hidden sectors = 63, media descriptor 0xF8, label `ASMOS`, 16 root entries → 1 sector.
  `sectors = 32130`, `huge_sectors = 0`, `drive_number = 0x80`, `ext_boot_sign = 0x29`.
- Partition size 32130 is a multiple of 126 sectors. This is deliberate: mkfs.fat measures size
  in KiB and rounds reserved sectors to a whole track; any other size gives a different
  reserved-sector count than the value written into the partition table.
  `make info` checks this consistency.
- Real-mode memory map: IVT 0x00000, BDA 0x00400, MBR after relocation 0x00600,
  loader stack 0x0800..0x7BFF, VBR 0x7C00, free 0x7E00..0x9FFF, video 0xA0000 (A0000 graphics /
  B8000 text), BIOS ROM from 0xC0000.

## VBR layout rule (easy to break)

`boot/vbr.asm` is `org 0x7C00`, code starts at `CODE_START = 0x3E` — right after the 62-byte
FAT16 EBPB. The Makefile splices only bytes 0..2 (`jmp short` + `nop`) and 62..511 of
`vbr.bin` into the mkfs.fat sector, so the whole BPB/EBPB stays from mkfs.fat. If the EBPB
layout ever changes, update `CODE_START` and both `dd` commands together. Signature `0xAA55`
lives at sector offset 510 in both MBR and VBR.

## Boot handoff contract (VBR must assume this)

- `CS:IP = 0000:7C00`, `DS = 0`, `DL` = BIOS boot drive (0x80), `DS:SI` = pointer to the active
  partition table entry (valid because the MBR stayed resident at 0x0600).
- MBR error strings (printed to 0xB8000, then `cli; hlt`): `MBR: bad table`, `MBR: no active`,
  `MBR: read error`, `MBR: no OS`.

## Gotchas that cost time

- QEMU cannot emulate a real 386; the oldest model is `-cpu 486`. CPU-level correctness is
  enforced by `cpu 386` at build time. For real 386 behaviour, use Bochs built with
  `--enable-cpu-level=3`.
- QEMU's CHS fallback only works if `-drive` geometry (`cyls=32,heads=16,secs=63`) matches the
  partition table — check `make info` before trusting `make run-chs`.
- `/bin/sh` on Ubuntu is dash: `printf` needs octal escapes (`\000`), not `\xNN`.
- `make info`'s BPB output depends on `file`'s `DOS FAT` text; verify manually if it disappears.
- The image is read with standard tools at a byte offset: `mdir -i disk/asmos.img@@32256 ::`
  (63 × 512 = 32256). Next steps will copy `LOADER.SYS` / `KERNEL.SYS` with `mcopy`.
- `disk/asmos.img` is a build artifact but is currently committed; it is 16.5 MB and is
  regenerated by `make`.

## Decisions worth remembering

- MBR relocates itself to 0x0600 (a stock 440-byte MBR does not) so the VBR can overwrite 0x7C00
  and so the partition table entry remains reachable through `DS:SI`.
- Partition table is created by `sfdisk`, not hardcoded in assembly → the MBR is generic and the
  table can be changed without touching it.
- Disk access now goes through BIOS INT 13h (EDD LBA with CHS fallback); from step 11 the kernel
  switches to its own ATA PIO driver (ports 0x1F0..0x1F7, `0x1F1` error register must be read
  before status) so the OS no longer depends on BIOS.
- Video: text mode 80×25 at 0xB8000 first (step 05), VGA mode 0x12 (640×480, 16 colors, planar
  memory, 1 byte per pixel, Mode 13h's chained mode is not used) from step 15.
- Kernel file format is custom (step 14), not ELF/PE — no external format parsers.
- Old draft `_reference/` was removed; current sources are canonical. Differences are listed in
  `doc/01_mbr.md` ("Отличия от макета `_reference`") so the same mistakes are not reintroduced.

## Next step (02)

Write the real VBR: read the root directory from FAT16, find `LOADER.SYS`, load it, keep the BPB
intact. Before that: split the MBR's disk-reading code into a reusable unit, since step 02 will
need the same INT 13h code (and step 03 will need it again for `KERNEL.SYS`).
