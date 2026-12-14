# AsmOS — programming guide for AI agents

Target reader: an LLM agent that writes, builds and tests AsmOS programs on its own.
Everything needed is here; source files are the final authority
(`include/syscall.inc.asm`, `include/keys.inc.asm`, `user/lib.inc.asm`,
`user/win.inc.asm`). Comments in the sources are in Russian; identifiers are English.

## 1. System facts

- CPU: Intel 80386, 32-bit protected mode, paging. **Only 386 instructions**
  (`cpu 386` is set; NASM rejects `bswap`, `cmpxchg`, `xadd`, `cpuid`, `pause`, `cmov*`).
- **FPU (x87, 387 level) is available** (step 27). Every process has its own FPU state;
  the kernel switches it lazily (`CR0.TS` + `#NM`, `FNSAVE`/`FRSTOR`), so a program that
  never touches the FPU pays nothing. The first FPU instruction of a process starts from
  a clean `FNINIT` state: control word `037Fh` — all exceptions **masked**, 64-bit
  precision, round to nearest. Masked errors give infinities/NaN and set status flags.
  If a program **unmasks** an exception and it happens, the kernel kills the program
  with exit code **0x90** (`#MF`, delivered via IRQ 13). Machine without FPU: any x87
  instruction kills the program (`#NM`, exit 0x87). No SSE. Example: `user/fpu.asm`.
- Programs run in ring 3, one process per program, preemptive scheduler (50 ms quantum).
- Executable format: PE32, image base `0x40000000`, no relocations. Imports from DLLs
  are supported (step 31): the kernel loads DLLs at spawn — search order: disk root
  (system DLLs) → the program's directory → the caller's current directory — places them
  in `0x80000000..0xBF000000` (own base, or elsewhere with `.reloc` HIGHLOW fixups) and
  fills the IAT by name or ordinal. No DllMain call, no forwarders, ≤ 16 DLLs per process.
  Step 32: run-time loading — `SYS_DLL_OPEN/SYM/CLOSE` (refcounted; dependencies are
  loaded/unloaded with the DLL; DLLs loaded at start stay). C runtime: `/LIBC.DLL`.
  System library **USER** (GUI controls) is `/USER.DLL` (base `0xA0000000`); a NASM
  program imports it with `%define USE_USER` before `%include "lib.inc.asm"` and calls
  `call [ui_create]` (IAT cells, section 5.2).
  `user/lib.inc.asm` generates the headers — you never write them by hand.
- Display: VGA 640×480, 16 colours. Text console 80×25 in the kernel monitor.
- Disk: FAT16, long names supported, case-insensitive. Programs live in `/BIN`.
- Assembler: NASM, flat binary output (`-f bin`), no linker. One `.asm` file = one program.
- **C** (step 29): disk-only programs may be written in C — `c/progs/<name>.c` becomes
  `/BIN/<NAME>.EXE` (gcc `-march=i386`, own libc in `c/lib`). See section 6.1.

## 2. Repository layout (what matters for programs)

```
user/lib.inc.asm      PE headers + sections + SYSCALL/PRINT/EXIT macros + print routines
user/win.inc.asm      window wrappers (win_create, wd_*, win_wait) + string builder
user/<name>.asm       one program each; built to build/user/<name>.exe, copied to /BIN/<NAME>.EXE
include/syscall.inc.asm   syscall numbers, error codes, structs (dirent, datetime, wdraw, wevent)
include/keys.inc.asm      key codes KEY_*, modifier bits KMOD_* (%include it if you need keys)
include/ui.inc.asm        USER library: UI_FUNCS list, uidesc, UI_*, WE_COMMAND/WE_CHANGED (included by lib.inc.asm)
ulib/user.asm, user.def   USER library source and export list -> /USER.DLL (nasm -f win32 + ld --dll)
files/MENU.TXT        desktop Start menu: "Label=program" lines
files/*               copied to the disk root as is
tools/qrun.sh         headless QEMU runner (keys, mouse, screenshots, console log)
tools/docker/Dockerfile   build/test environment
```

`make` builds every `user/*.asm` (except `*.inc.asm`) and puts it on the disk image.
No Makefile edit is needed for a new program.

## 3. Program structure

Rules:

1. `%include "lib.inc.asm"` is the **first line** (it opens sections and emits headers).
2. Entry point is the label **`start`** (in `.text`).
3. Mutable data in `section .data`, zeroed data in `section .bss` (`resb/resd`).
   `.text` is **read-only** at run time (writing to it → `#PF`, exit 0x8E).
4. **`PE_END` is the last line** of the file. Forgetting it → NASM errors about `pe_*_end`.
5. Exit with `EXIT code` (never `ret` from `start` — there is nothing to return to).
6. Do not name labels with NASM directive names (`dt`, `db`, `section`, `align`, ...).

### 3.1. Console program template

```nasm
; user/sum.asm — prints 1+2+...+10
%include "lib.inc.asm"

start:
        PRINT   `sum = `
        xor     eax, eax
        mov     ecx, 10
.add:   add     eax, ecx
        loop    .add
        call    print_uint              ; EAX as decimal
        mov     al, 10                  ; newline
        call    print_char
        EXIT    0

        section .data
counter dd      0

        section .bss
buffer  resb    256

        PE_END
```

Library in `lib.inc.asm` (all preserve registers):

| Name | Input | Effect |
|---|---|---|
| `SYSCALL n` (macro) | args in EBX, ECX, EDX, ESI, EDI | `mov eax, n` + `int 80h`; result in EAX |
| `PRINT \`text\`` (macro) | backquoted NASM string (`\n` allowed) | write to STDOUT |
| `EXIT code` (macro) | immediate or register | `SYS_EXIT` |
| `print` | ESI → ASCIIZ | write to STDOUT |
| `print_char` | AL | write one char |
| `print_uint` / `print_int` | EAX | unsigned / signed decimal |
| `arg_next` | ESI → position in the argument string, EDI → buffer, ECX = buffer size | next word: CF=0, EAX = length, ESI advanced; CF=1 — no more words |
| `parse_uint` | ESI → ASCIIZ | CF=0, EAX = decimal value; CF=1 — not a number |

### 3.2. How the PE file is produced (from scratch)

`lib.inc.asm` declares four NASM sections with explicit file/memory layout:

```
section  file offset           memory (RVA from 0x40000000)   rights
.pehdr   0                     0                              read
.text    512-aligned, follows  next 4 KiB page                read+exec
.data    512-aligned, follows  next 4 KiB page                read+write
.bss     not in file           next 4 KiB page                read+write, zero
```

`.pehdr` contains: MZ header (`e_lfanew = 0x80`), a DOS stub, `PE\0\0`, COFF header
(i386, 3 sections, `RELOCS_STRIPPED|EXECUTABLE_IMAGE|32BIT_MACHINE`), PE32 optional
header (entry = `start - 0x40000000`, ImageBase `0x40000000`, SectionAlignment 4096,
FileAlignment 512, subsystem NATIVE (1), data directories zero except the import table
when `USE_USER` is defined) and three section
headers. NASM cannot subtract labels of different sections, so each section has
`pe_X_begin` (set by lib) and `pe_X_end` (set by `PE_END`); RVAs are computed from sizes.

The kernel loader (`pe_check` in `kernel/exec.inc.asm`) rejects a file unless: MZ and PE
signatures, i386, executable, not DLL, PE32, ImageBase `0x40000000`,
SectionAlignment 4096, FileAlignment power of two 512..4096, subsystem NATIVE,
headers ≤ 4 KiB, SizeOfImage page-aligned and ≤ 16 MiB, file ≤ 1 MiB, sections page-aligned, ascending, inside the image and the file.
The reason is printed by the monitor: `Not an AsmOS program: <reason>`.

Memory map of a process: image at `0x40000000`; heap (`SYS_SBRK`) right after the image;
stack 1 MiB below `0xC0000000`, grown on demand. Everything below `0x40000000` is the
kernel (not accessible: `#PF`, exit 0x8E).

## 4. System calls

`EAX` = number, args in `EBX ECX EDX ESI EDI`, `int 80h`. Result in `EAX`:
**`≥ 0` success, `< 0` = minus error code**. All other registers preserved.
Always `test eax, eax / js error` after calls that can fail.

| # | Name | Args | Returns |
|---|---|---|---|
| 0 | `SYS_EXIT` | EBX = code | — |
| 1 | `SYS_WRITE` | EBX = fd, ECX → data, EDX = len | bytes written |
| 2 | `SYS_READ` | EBX = fd, ECX → buf, EDX = len | bytes read (0 = EOF / pipe empty) |
| 3 | `SYS_OPEN` | EBX → path, ECX = `O_READ` 0 / `O_WRITE` 1 (create/truncate) / `O_APPEND` 2 | fd |
| 4 | `SYS_CLOSE` | EBX = fd | 0 |
| 5 | `SYS_GETPID` | — | pid |
| 6 | `SYS_SLEEP` | EBX = ms | 0 |
| 7 | `SYS_YIELD` | — | 0 |
| 8 | `SYS_TIME` | — | ms since boot |
| 9 | `SYS_SBRK` | EBX = delta (signed; 0 = query) | old heap end |
| 10 | `SYS_SPAWN` | EBX → name or path; ECX = mode (see below); EDX → argument string or 0 | child pid |
| 11 | `SYS_WAIT` | EBX = pid; ECX = 0 (block) / `WAIT_NOHANG` 1 | child exit code; `-E_AGAIN` if running (NOHANG) |
| 12 | `SYS_KILL` | EBX = pid | 0 |
| 13 | `SYS_MKDIR` | EBX → path | 0 |
| 14 | `SYS_REMOVE` | EBX → path (file or empty dir) | 0 |
| 15 | `SYS_SEEK` | EBX = fd, ECX = absolute position | position |
| 16 | `SYS_WIN_CREATE` | EBX = x \| y<<16, ECX = w \| h<<16 (client area), EDX → title | window id |
| 17 | `SYS_WIN_DESTROY` | EBX = id | 0 |
| 18 | `SYS_WIN_DRAW` | EBX = id, ECX → `wdraw` | 0 |
| 19 | `SYS_WIN_EVENT` | EBX = id (0 = any own window), ECX → `wevent`, EDX = timeout ms (0 = poll, -1 = forever) | 1 = event, 0 = timeout |
| 20 | `SYS_PIPE` | — | fd (read end) |
| 21 | `SYS_DIR_READ` | EBX = dir fd, ECX = index (0,1,2…), EDX → `dirent` | 1 = entry, 0 = end |
| 22 | `SYS_DATETIME` | EBX → `datetime` | 0 |
| 23 | `SYS_WIN_POPUP` | EBX = owner window id, ECX = x \| y << 16 (owner client coords), EDX = w \| h << 16, ESI = anchor height | popup window id (no frame, on top, never takes focus, not on the taskbar; placed above the anchor if it does not fit below) |
| 24 | `SYS_WIN_TIMER` | EBX = window id, ECX = timer 0..7, EDX = period ms (0 = stop) | 0; window gets `WE_TIMER` (data = timer); not re-queued while one is unread. Timer 7 belongs to the USER library |
| 25 | `SYS_FSTAT` | EBX = fd, ECX → `fstat` | 0 |
| 26 | `SYS_CHDIR` | EBX → path (absolute or relative) | 0; `-FS_E_NOTFOUND`; `-FS_E_NOTDIR` (4) |
| 27 | `SYS_GETCWD` | EBX → buffer, ECX = size | length (buffer gets ASCIIZ); `-E_INVAL` if too small (`CWD_MAX` 256 is always enough) |
| 28 | `SYS_DLL_OPEN` | EBX → DLL name (root, then current dir) or path | base (= handle); `-FS_E_NOTFOUND`, `-E_NOEXEC`, `-E_NOSYM` (114), `-E_NOMEM`. Already loaded (by name, case-insensitive) → same base, refcount + 1 |
| 29 | `SYS_DLL_SYM` | EBX = base, ECX → function name or ordinal (< 10000h) | address; `-E_INVAL` (no such DLL), `-E_NOSYM` |
| 30 | `SYS_DLL_CLOSE` | EBX = base | 0 / `-E_INVAL`; last reference → unloaded with its dependencies (not DLLs loaded at start) |

Details:

- **fds**: 0 = keyboard (`STDIN`), 1 = `STDOUT`, 2 = `STDERR` (console, or a pipe if the
  parent spawned you with one). Max 16 fds per process.
- **STDIN** works only for the foreground process (`run prog` without `&` in the monitor);
  otherwise `-E_DENIED`. It blocks until ≥ 1 char. **Window programs never use STDIN** —
  they get `WE_KEY` events.
- **Paths**: absolute from `/`, or relative to the process current directory (step 31;
  inherited from the parent; programs run from the monitor get the monitor's `cd`).
  `/hd0/x` = `/x`.
- **Directories**: `SYS_OPEN(dir, O_READ)`, then `SYS_DIR_READ` with index 0,1,2… until it
  returns 0; `SYS_READ` on a directory fails.
- **`SYS_SPAWN` lookup**: built-in program → path → path + `.EXE` → `/BIN/name(.EXE)`.
  Modes in ECX: `0` = output to console, parent must `SYS_WAIT`;
  a pipe read-fd = child's STDOUT and STDERR go into that pipe;
  `SPAWN_DETACHED` (-1) = fire and forget (kernel reaps it; output to console).
  **EDX → argument string** (ASCIIZ, ≤ 1023 bytes, else `-E_INVAL`) **or 0 — always set
  EDX** (garbage in EDX = a bad pointer = `-E_FAULT`).
- **Arguments (step 28)**: at entry **EBX → program name** (as it was started) and
  **ECX → argument string** (everything after the name; empty string if none), both
  ASCIIZ at the top of the stack; ESP is below them, 16-byte aligned. Save EBX/ECX if you
  need them. Split into words with `arg_next` (lib.inc.asm): blanks separate, `"..."` keeps
  spaces, `\"` is a literal quote. Monitor/terminal: `run prog a "b c" &` passes `a "b c"`.
  Example: `user/args.asm`.
- **`SYS_FSTAT`**: file → size, attr, date, position; dir → `DT_DIR`; console/keyboard →
  `DT_CHAR` (3); pipe → `DT_PIPE` (4).
- **Pipes**: 4 KiB buffer. Read never blocks (0 = empty). Write blocks while full; data is
  dropped if no reader. Detect end of output by `SYS_WAIT(pid, WAIT_NOHANG) != -E_AGAIN`,
  then drain the pipe once more. Pattern: `user/term.asm`, `cmd_run`.
- **Heap**: `SYS_SBRK(n)` returns the old end = start of your new block.

Structures (`include/syscall.inc.asm`):

```nasm
struc fstat:    .size dd, .type db (DT_FILE 1 / DT_DIR 2 / DT_CHAR 3 / DT_PIPE 4), .attr db, .mdate dw, .mtime dw, .pad dw, .position dd
struc dirent:   .size dd, .type db (DT_FILE 1 / DT_DIR 2), .attr db, .mdate dw, .mtime dw, .pad dw, .name 256 bytes ASCIIZ
struc datetime: .year dw, .month db, .day db, .hour db, .minute db, .second db, .pad db
```

(Real syntax: `struc dirent` / `.size resd 1` / … / `endstruc`; use `dirent_size`,
`entry + dirent.name` etc.)

Error codes (returned negated):

| Code | Name | Code | Name |
|---|---|---|---|
| 3 | FS not found | 100 | `E_BADCALL` |
| 4 | FS not a directory | 101 | `E_FAULT` (bad pointer) |
| 5 | FS is a directory | 102 | `E_BADFD` |
| 12 | FS already exists | 103 | `E_NOPROC` (no such process/program) |
| 13 | FS bad name | 104 | `E_DENIED` |
| 15 | FS disk full | 105 | `E_NOMEM` |
| 16 | FS dir not empty | 106 | `E_INVAL` |
| 17 | FS busy (open) | 107 | `E_MFILE` |
| 18 | FS denied | 108 | `E_NOTCHILD` |
| 19 | FS no such disk | 109 | `E_INTR` |
| | | 110 | `E_NOEXEC` (not a valid PE) |
| | | 111 | `E_NOWM` (desktop not running) |
| | | 112 | `E_BADWIN` |
| | | 113 | `E_AGAIN` |

Exit codes set by the kernel: `-1` killed (Ctrl+C, `kill`, `SYS_KILL`);
`0x80 + vector` on a CPU exception (`0x8E` page fault, `0x8D` GP fault, `0x80` divide,
`0x90` unmasked FPU error, `0x87` FPU instruction on a machine without FPU).
The kernel also prints `[pid name] killed: #PF at EIP 0x400010AC, address 0x00000000` —
the EIP maps to your code: offset in `.text` = EIP − `0x40001000`.

## 5. Windows

Windows exist only while the desktop runs (monitor command `wm`; otherwise `-E_NOWM`).
The program draws into its own off-screen buffer (client area, one byte per pixel, colour
0..15); the kernel composes the screen. You never redraw because of overlap — only after
`WE_RESIZE`. Client size: 64×16 … 632×430. Window outer frame adds 4 px border and an
18 px title: client origin on screen = (x + 4, y + 22). Desktop height is 456 (taskbar
below).

Colours: 0 black, 1 blue, 2 green, 3 cyan, 4 red, 5 magenta, 6 brown, 7 light grey,
8 dark grey, 9 light blue, 10 light green, 11 light cyan, 12 light red, 13 light magenta,
14 yellow, 15 white.

`wdraw` command (`SYS_WIN_DRAW`): `.op .x .y .w .h .color .color2 .ptr` (all dwords).

| op | Meaning |
|---|---|
| `WD_FILL` 0 | rectangle x,y,w,h |
| `WD_FRAME` 1 | 1-px rectangle outline |
| `WD_LINE` 2 | line (x,y)–(w,h) — w,h are the second END POINT |
| `WD_PIXEL` 3 | pixel |
| `WD_TEXT` 4 | ASCIIZ at .ptr, 8×16 font, fg .color, bg .color2 (`WD_TRANSPARENT` 0xFF = none) |
| `WD_BLIT` 5 | w×h bytes at .ptr, row by row (no transparency) |
| `WD_PTEXT` 6 | UTF-8 string at .ptr in the **proportional font** (11 px high, `WD_PTEXT_H`; ASCII + Russian А–я, Ё, ё; other chars → `?`), fg .color, bg .color2. **Returns the text width in pixels** in EAX |
| `WD_PTEXT_W` 7 | only measure: EAX = width of the UTF-8 string at .ptr, nothing drawn |
| `WD_BEVEL` 8 | Win98-style 3D border x,y,w,h; .color = kind: `WB_RAISED` 0 (button), `WB_PRESSED` 1, `WB_SUNKEN` 2 (input field), `WB_WINDOW` 3, `WB_THIN` 4 (1-px sunken). Draws the 2-px EDGES ONLY — fill the inside yourself first (light grey 7 for buttons, as the kernel does). Unknown kind: nothing drawn |
| `WD_FOCUS` 9 | dotted focus rectangle x,y,w,h (pixels with even x+y), colour .color |
| `WD_CLIP` 10 | window clip rectangle x,y,w,h for ALL following commands of this window (state, not per command); w or h ≤ 0 removes it |
| `WD_DITHER` 11 | checkerboard x,y,w,h: even x+y — .color, odd — .color2 |

Clipped to the client area. Text: 8 px per char, 16 px per line.

`wevent` (`SYS_WIN_EVENT`): `.type dd, .win dd, .x dw, .y dw, .data dd`. Full
reference (Russian): `doc/events.md` — every type, field layout, ordering, examples.

| type | Meaning | fields |
|---|---|---|
| `WE_MOUSE_MOVE` 1 | pointer moved over client (or anywhere while a button is held after a client press) | x, y (client coords, signed: may be negative when captured), data = mouse |
| `WE_MOUSE_DOWN` 2 / `WE_MOUSE_UP` 3 | button change | x, y, data = mouse + click count |
| `WE_KEY` 4 | key, focused window only | data = key event (below) |
| `WE_CLOSE` 5 | user pressed × | you must exit (or destroy the window) yourself |
| `WE_RESIZE` 6 | client resized (also maximize/restore) | x = new width, y = new height; buffer is white except old content in the top-left: redraw everything |
| `WE_FOCUS` 7 / `WE_BLUR` 8 | window got / lost keyboard focus; `WE_FOCUS` is the first event of every new window | — |
| `WE_WHEEL` 9 | wheel over the client (or captured) — goes to the window under the pointer, not the focused one | x, y, data = mouse + steps |
| `WE_MOUSE_ENTER` 10 / `WE_MOUSE_LEAVE` 11 | pointer entered / left the client area (not sent while a button is held) | x, y |
| `WE_STATE` 12 | minimized / maximized / restored | data = `WS_MIN` 1 \| `WS_MAX` 2 (0 = normal) |
| `WE_LOST` 13 | queue (31 events) overflowed; queued before the next event | data = number of lost events: reset drag/press state |
| `WE_POPUP_END` 14 | to the OWNER of a popup window: a mouse button was pressed outside the popup — close it | data = popup window id (USER library handles it itself) |
| `WE_TIMER` 15 | window timer fired (`SYS_WIN_TIMER`) | data = timer number 0..6 (7 is consumed by the USER library) |

Mouse `data` bytes: `[wev + WEV_BUTTONS]` buttons held now (1 left, 2 right, 4 middle;
on `WE_MOUSE_UP` the released button is already gone), `[wev + WEV_CLICKS]` click number
for DOWN/UP (1, 2 = double, 3…; same button, same window, ≤ 0.5 s and ≤ 4 px from the
previous press), `[wev + WEV_WHEEL]` signed wheel steps for `WE_WHEEL` (> 0 = towards the
user / down), `[wev + WEV_MODS]` keyboard modifiers `KMOD_*`.

Typical order: maximize → `WE_RESIZE`, `WE_STATE`; minimize → `WE_STATE`, `WE_BLUR`;
restore from taskbar → `WE_STATE`, `WE_FOCUS`; press, drag out, release → `DOWN`, `MOVE`,
`UP`, `WE_MOUSE_LEAVE`. Consecutive unread `WE_MOUSE_MOVE` are merged; a wheel-only
packet produces no `WE_MOUSE_MOVE`. Skip unknown event types.

Key event dword: bits 0–7 ASCII char (0 for keys without a char), bits 8–15 key code
`KEY_*` (scan code set 1, E0-prefixed keys have bit 7 set, e.g. `KEY_UP` = 0xC8),
bits 16–23 modifiers `KMOD_SHIFT 1, KMOD_CTRL 2, KMOD_ALT 4, KMOD_CAPS 8, KMOD_NUM 16`,
bit 31 = released. **Ignore events with bit 31 set** unless you need key-up. Enter = 10,
Backspace = 8, Tab = 9, Esc = 27, Ctrl+C = 3 (delivered as a normal key on the desktop),
F12 is taken by the desktop (exit).

Wrappers in `user/win.inc.asm` (preserve all registers except EAX = result):

| Routine | Input |
|---|---|
| `win_create` | EAX = x, EDX = y, ECX = width, ESI = height, EDI → title; id → `[win_id]` |
| `win_destroy` | window `[win_id]` |
| `wd_fill`, `wd_frame` | EAX = x, EDX = y, ECX = w, ESI = h, BL = colour |
| `wd_line` | EAX = x0, EDX = y0, ECX = x1, ESI = y1, BL = colour |
| `wd_pixel` | EAX = x, EDX = y, BL = colour |
| `wd_text` | EAX = x, EDX = y, ESI → ASCIIZ, BL = fg, BH = bg (`WD_TRANSPARENT`) |
| `wd_ptext` | same args, proportional font, UTF-8 (Russian works: NASM sources are UTF-8); EAX = width in px |
| `wd_bevel` | EAX = x, EDX = y, ECX = w, ESI = h, BL = kind `WB_*` |
| `ptext_width` | ESI → UTF-8 string; EAX = width in px (needs a window: `[win_id]`) |
| `win_wait` | EDX = timeout ms (-1 forever, 0 poll); event → `wev`; EAX = 1 / 0 / <0 |
| `str_begin`, `str_add` (ESI), `str_num` (EAX), `str_num2` (EAX, 2 digits) | build a string in `sbuf` |
| `utoa` | EAX → decimal ASCIIZ at EDI (EDI ends on the zero) |

All wrappers draw into the window in `[win_id]`. For several windows, set `[win_id]`
before drawing or use `SYS_WIN_DRAW` directly.

### 5.1. Window program template (main event loop)

```nasm
; user/counter.asm — click counter in a window
%include "lib.inc.asm"
%include "win.inc.asm"
%include "keys.inc.asm"                 ; only if you use KEY_* / KMOD_*

start:
        mov     eax, 100                ; x
        mov     edx, 80                 ; y
        mov     ecx, 240                ; client width
        mov     esi, 80                 ; client height
        mov     edi, title
        call    win_create
        test    eax, eax
        js      .fail                   ; -E_NOWM: desktop not running
        mov     dword [width], 240
        mov     dword [height], 80
        call    redraw
.loop:
        mov     edx, -1                 ; block until an event (use a timeout for animation)
        call    win_wait
        test    eax, eax
        js      .fail
        jz      .loop                   ; timeout (only with EDX >= 0): periodic work here
        mov     eax, [wev + wevent.type]
        cmp     eax, WE_CLOSE
        je      .close
        cmp     eax, WE_RESIZE
        je      .resize
        cmp     eax, WE_MOUSE_DOWN
        je      .click
        cmp     eax, WE_KEY
        jne     .loop
        mov     eax, [wev + wevent.data]
        test    eax, 0x80000000         ; key release — ignore
        jnz     .loop
        cmp     al, 27                  ; Esc
        je      .close
        cmp     al, 'r'
        jne     .loop
        mov     dword [clicks], 0
        call    redraw
        jmp     .loop
.click:
        inc     dword [clicks]
        call    redraw
        jmp     .loop
.resize:
        movzx   eax, word [wev + wevent.x]
        mov     [width], eax
        movzx   eax, word [wev + wevent.y]
        mov     [height], eax
        call    redraw
        jmp     .loop
.close:
        call    win_destroy             ; optional: exit removes windows anyway
        EXIT    0
.fail:
        EXIT    1

; redraw: whole client area
redraw:
        pushad
        xor     eax, eax
        xor     edx, edx
        mov     ecx, [width]
        mov     esi, [height]
        mov     bl, 15                  ; white background
        call    wd_fill
        call    str_begin
        mov     esi, str_clicks
        call    str_add
        mov     eax, [clicks]
        call    str_num
        mov     eax, 8
        mov     edx, 8
        mov     esi, sbuf
        mov     bx, (WD_TRANSPARENT << 8) | 1   ; BL = fg blue, BH = no bg
        call    wd_text
        popad
        ret

        section .data
title      db 'Counter', 0
str_clicks db 'Clicks: ', 0

        section .bss
        alignb  4
width   resd 1
height  resd 1
clicks  resd 1

        PE_END
```

Event-loop rules:

- Block in `win_wait` (`EDX = -1`) when idle. For animation/clocks use a timeout
  (e.g. `EDX = 250`) — **never busy-loop**; with `EAX = 0` do periodic work.
- Batch drawing: one `wd_fill` background, then content. Each `wd_*` is one syscall.
- Always handle `WE_CLOSE` (otherwise × does nothing) and `WE_RESIZE` (otherwise new
  areas stay white).
- The event queue holds 32 events per window; consecutive mouse moves are merged.
- A new window takes keyboard focus.

### 5.2. GUI controls: the USER library

Button, label, checkbox and keyboard focus (Tab / Shift+Tab, Space, Enter) — Win98 look.
Put `%define USE_USER` before `%include "lib.inc.asm"` (+ `win.inc.asm`): `PE_END`
then emits the import table for `/USER.DLL`. Fill the client with `UI_FACE` (grey 7) first.

```nasm
        UI_NEW  UI_BUTTON, 10, 10, 75, 23, s_ok, 0      ; type, x, y, w, h, text, value
        mov     [b_ok], eax                              ; element id 1..32 (< 0 = error)
        UI_NEW  UI_LABEL, 10, 40, 150, 16, s_text, 0
        UI_NEW  UI_CHECKBOX, 10, 60, 150, 17, s_opt, 1   ; initially checked
.loop:
        mov     edx, -1
        call    win_wait
        mov     esi, wev
        call    [ui_event]              ; ALWAYS first: EAX = 0 -> consumed by the library
        test    eax, eax
        jz      .loop
        cmp     dword [wev + wevent.type], WE_COMMAND   ; button: [wev + wevent.elem] = id
        cmp     dword [wev + wevent.type], WE_CHANGED   ; checkbox: id, data = new value 0/1
```

| Call | In | Out (EAX) |
|---|---|---|
| `call [ui_create]` | ESI → `uidesc` (.type .win .x .y .w .h .text .value, dwords) | id / `-E_INVAL` / `-E_NOMEM` / `-E_BADWIN` |
| `call [ui_destroy]` | EAX = id | 0 |
| `call [ui_event]` | ESI → wevent | 1 = for you (maybe rewritten), 0 = consumed |
| `call [ui_paint]` | EBX = window id | redraw its elements — after `WE_RESIZE`, after your own background |
| `call [ui_get]` / `[ui_set]` | EAX = id (/ EDX = value) | value / 0; `ui_set` sends no event |
| `call [ui_set_text]` | EAX = id, ESI → UTF-8 (≤ 47 bytes, cut at a char boundary) | 0 |
| `call [ui_focus]` | EAX = id (button/checkbox) | 0 / `-E_INVAL` |
| `call [ui_destroy_win]` | EBX = window id | call BEFORE `win_destroy` |
| `call [ui_enable]` | EAX = id, EDX = 1 / 0 | disabled: grey, ignores mouse/keys, skipped by Tab |
| `call [ui_set_default]` | EAX = button id | Enter presses it unless another button has focus |
| `call [ui_get_text]` | EAX = id, EDI → buffer, ECX = size (0 = just length) | length copied (cut at a UTF-8 char boundary) |
| `call [ui_list_add]` / `[ui_list_clear]` | EAX = list id (/ ESI → UTF-8, ≤ 39 bytes) | row index / 0; ≤ 128 rows per process |
| `call [ui_list_text]` | EAX = list, EDX = row, EDI → buffer, ECX = size | length / `-E_INVAL` |
| `call [ui_set_range]` | EAX = scrollbar id, EDX = max value, ECX = page (≥ 1) | 0 / `-E_INVAL`; default 100 / 10 |
| `call [ui_menu_popup]` | EBX = window, EAX, EDX = client x, y, ESI → items `'Copy=1\|-\|Paste=2'` | 0; choice arrives as `WE_COMMAND` with `.x` = 0, data = command |
| `call [ui_file_dialog]` | ESI → title, EDI → path buffer (initial path in, chosen path out), ECX = size, EDX = `UI_FILE_OPEN` / `UI_FILE_SAVE` | 1 = chosen, 0 = cancelled. MODAL: returns when done; other windows' events are dropped meanwhile |

Element types: `UI_BUTTON` 1, `UI_LABEL` 2, `UI_CHECKBOX` 3, `UI_EDIT` 4 (single line,
≤ 63 bytes, ASCII typing; `WE_CHANGED` data = length on every edit), `UI_LIST` 5
(`WE_CHANGED` data = selected row, `WE_COMMAND` on double click; value `UI_NONE` = -1 = no
selection), `UI_RADIO` 6 (value = `UI_GROUP(n) | checked`; one checked per group and
window; arrows move inside the group). `ui_get`: checkbox/radio 0/1, list = row, edit =
text length. Step 25: `UI_SCROLL` 7 (vertical if h > w; value 0..max; `WE_CHANGED` on
every move; not focusable), `UI_COMBO` 8 (dropdown list; rows via `ui_list_add`;
`WE_CHANGED` data = selected row; opens a popup window — its events come to your loop
too and the library consumes them, so ALWAYS pass every event to `ui_event`). Lists
show a scrollbar by themselves when there are more rows than fit. Step 26: `UI_MENU` 9 —
menu bar (put it at 0,0, height 19); `.text` → menus, each a zero-terminated string,
list ends with an empty string: `db 'File|Open...=1|-|Exit=9', 0, 'Help|About=20', 0, 0`
(NOT copied — keep it alive); choice → `WE_COMMAND`, `.x` = bar id, data = command. F10
or a lone Alt opens the bar. Edit carets blink and scrollbar arrows auto-repeat by
themselves (library timer 7). Events of all your windows arrive in the order they
happened.

All preserve registers except EAX. `WE_COMMAND` 32 / `WE_CHANGED` 33: `.x` (`wevent.elem`)
= element id, `.y` (`wevent.how`) = `UI_BY_MOUSE` 0 / `UI_BY_KEY` 1. The library consumes
left-button presses on buttons/checkboxes (and the moves/release that follow), Tab,
Space, Enter-on-button. Labels never take events. Full example: `user/controls.asm`.

### 5.3. Running other programs from a program

```nasm
        SYSCALL SYS_PIPE                ; EAX = read fd
        mov     [pfd], eax
        mov     ebx, prog_name          ; 'hello', 0
        mov     ecx, eax                ; child's STDOUT/STDERR -> pipe
        xor     edx, edx                ; no arguments (or EDX -> 'a b c', 0)
        SYSCALL SYS_SPAWN               ; EAX = pid (or <0)
        mov     [pid], eax
.poll:  mov     ebx, [pfd]
        mov     ecx, buf
        mov     edx, 256
        SYSCALL SYS_READ                ; EAX = bytes (0 = nothing now)
        ; ... show buf[0..EAX) ...
        mov     ebx, [pid]
        mov     ecx, WAIT_NOHANG
        SYSCALL SYS_WAIT
        cmp     eax, -E_AGAIN
        je      .poll                   ; (sleep or win_wait with a timeout between polls)
        ; EAX = exit code; read the pipe once more, then SYS_CLOSE it
```

## 6. Adding a program

1. Create `user/<name>.asm` (lowercase, ≤ 8 chars, letters/digits — it becomes the 8.3
   file `/BIN/<NAME>.EXE`).
2. `make` — builds `build/user/<name>.exe` and copies it to the disk image. NASM errors
   appear here (file:line).
3. Optional: add `Label=<name>` to `files/MENU.TXT` (Start menu, max 12 items, label ≤ 47 bytes of UTF-8,
   chars).
4. Optional: built into the kernel (works without disk) — add `<name>` to
   `PROGRAM_LIST` in `kernel/progs.inc.asm`. Not needed for normal programs.
5. Run `make test` if you touched anything outside `user/` (kernel self-test, 550 tests,
   must print `SELFTEST PASSED`).

### 6.1. A program in C (step 29)

Kernel and system libraries are NASM only; programs on disk may be in any language.
For C there is a host toolchain and a small libc:

1. Create `c/progs/<name>.c` (name ≤ 8 chars, must not clash with a `user/*.asm`
   program — both go to `/BIN`). `make` compiles it with
   `gcc -m32 -march=i386 -ffreestanding -nostdinc -isystem c/include -O2
   -mlong-double-64 -freg-struct-return` (TCC's PE conventions, step 32), links
   `crt0.o + <name>.o` with `ld -m elf_i386 -r`, then `ld -m i386pe -T c/asmos.ld` with the
   import library `build/c/libc.dll.a` into the same PE32 the loader accepts. libc itself
   is `/LIBC.DLL` (step 32; base `0xB0000000`, gcc + `ld --dll -T c/asmos_dll.ld`); and **fails the build if the disassembly has any
   post-386 instruction** (cmov, bswap, cmpxchg, fcomi, ...).
2. Standard `int main(int argc, char **argv)`. argv is split by crt0 with the `arg_next`
   rules (blanks separate, `"..."` keeps spaces, `\"` = quote); `argv[0]` = name as run.
   Return value / `exit()` = exit code; `exit` flushes stdio.
3. libc headers (`c/include`): `stdio.h` (FILE with buffers, `fopen` r/w/a/+, `fseek`
   incl. `SEEK_END`, `printf` family with `%f %e %g`, no `scanf`), `stdlib.h` (`malloc`
   K&R over `SYS_SBRK`, `strtol`/`strtod`, `qsort`, `bsearch`, `rand`, `system`,
   `atexit`; `getenv` → NULL), `string.h`, `ctype.h` (ASCII), `setjmp.h`, `time.h` (CMOS
   clock as if UTC; `clock()` = ms since boot), `errno.h` (errno = kernel code: `ENOENT` 3,
   `EBADF` 102...), `assert.h`, `stdint.h`, `stdarg.h`, `limits.h`, `stdbool.h`, and
   **`asmos.h`** — every syscall as `sys_*()` (returns the raw kernel result, negative =
   −code), structs `asmos_fstat`, `asmos_dirent`, `asmos_datetime`.
4. Floating point uses the x87 FPU (step 27). Since step 32 `long double` is 8 bytes
   (= `double`) in both gcc- and TCC-built code. libc DATA is behind functions: `errno`,
   `stdin/stdout/stderr`, `environ`, `__asmos_name` are macros (`*__errno()`,
   `__stdfile(1)`...) — never declare `extern int errno;` yourself.
5. Since step 30 libc also has `math.h` (x87), `fcntl.h`/`unistd.h` (`open`, `read`,
   `lseek`...), `sys/stat.h`, `sys/time.h`, `inttypes.h`, `realpath`; since step 32
   `dlfcn.h` (`dlopen`/`dlsym`/`dlclose`/`dlerror`: name = root then current dir, or a
   path; handle = DLL base; addresses ≥ 0x80000000). Not yet: `scanf`,
   `rename`, windows/USER from C (use `sys_*` directly).
   Example: `c/progs/chello.c`; full libc self-test: `c/progs/ctest.c`
   (`run ctest one "two three" \"q` must print `all ... checks passed`).

### 6.2. Compiling inside AsmOS (step 30)

`/BIN/TCC.EXE` is TinyCC (sources `c/tcc`, AsmOS patch `c/tcc/asmos.patch`). It reads
headers from `/TCC/INCLUDE`, links `/TCC/LIB/libcrt.a` (`crt0.o`, `dllstart.o`,
`runmain.o`), `libc.def` (imports from `/LIBC.DLL`, step 32) and `libtcc1.a` (built on the
host, `build/tccroot` = copy of `/TCC`), writes a PE32 the loader accepts (base
`0x40000000`, NATIVE, no relocs). Predefined: `__ASMOS__`,
`__TINYC__`, `__i386__` (not `_WIN32`). `long double` is `double` in TCC-built code.

```
run tcc -o /hello.exe /SRC/hello.c     # exit code 0; errors -> stderr, exit code 1
run /hello.exe
```

Step 31: relative paths work (`cd /SRC`, `run tcc hello.c` -> `/SRC/hello.exe`), and

```
run tcc -run hello.c args              # compile to memory and run; exit code = program's
run tcc -shared -o mylib.dll mylib.c   # DLL (base 0x90000000) + mylib.def; export with
                                       #   __attribute__((dllexport))
run tcc -o usedll.exe usedll.c mylib.def   # import: __attribute__((dllimport))
```

libc gained `chdir`, `getcwd`, `freopen`. Step 32: TCC programs and DLLs use `/LIBC.DLL`
(hello.exe = 1.5 KiB); `-run` code can use DLLs: `run tcc mylib.def -run usedll.c`
(the DLL is found via dlopen: root, then current directory).

### 6.3. GUI programs in C (step 33)

- `#include <asmoswin.h>` — windows/drawing/events: `struct wdraw`, `struct wevent`
  (`type, win, short x, y, unsigned data`), `WD_*`, `WE_*`, `WS_*`, `KEY_*`, `KMOD_*`,
  colours `C_*`, `FONT_W/H`; inline wrappers `win_create(x, y, w, h, title)`,
  `win_destroy`, `win_event(win /*0 = any own*/, &e, ms)`, `win_timer`, `wd_fill`,
  `wd_frame`, `wd_line`, `wd_text(win, x, y, s, fg, bg)`, `wd_ptext`, `wd_ptext_w`,
  `wd_bevel`, `wd_clip`. Key: `KEV_CHAR(d)`, `KEV_KEY(d)`, `KEV_MODS(d)`,
  `d & KEV_RELEASED`; mouse: `WEV_BUTTONS(&e)`, `WEV_CLICKS`, `WEV_WHEEL`.
- `#include <asmosui.h>` — USER controls: `ui_new(type, win, x, y, w, h, text, value)`,
  `ui_event(&e)` (ALWAYS first; 0 = consumed), `ui_paint(win)`, `ui_set_range`,
  `ui_file_dialog(title, buf, size, UI_FILE_OPEN/SAVE)` … — the 18 USER functions as
  normal C functions (libc loads USER.DLL with dlopen on first use; register calling
  convention handled in `c/lib/ui.c`). Commands: `e.type == WE_COMMAND`, `e.x` = element,
  `e.data` = menu command.
- USER elements cannot be moved: on `WE_RESIZE` destroy and recreate them.
- Example: the BASIC IDE `c/basic/` — `basic.c` (menu bar, scrollbar, mouse drag
  selection with auto-scroll on timer 1, context menu via `ui_menu_popup` → `WE_COMMAND`
  with `e.x == 0`), `dialog.c` (modal dialog windows with their own `win_event(dlg, …)`
  loop: yes/no/cancel, input, find, replace), `edit.c` (text model: every change is
  insert-text or delete-range, recorded in an undo journal with command groups),
  `hilite.c`. Built by gcc (`/BIN/BASIC.EXE`) and, in the OS, by TCC:
  `cd /SRC/BASIC; run tcc -o basic.exe basic.c dialog.c edit.c hilite.c` (steps 35–37: plus `interp.c lexer.c builtins.c outwin.c graph.c`).
  `edtest.c` = window-free tests of `edit.c` (also runs on the host).
- BASIC interpreter (step 35): `lexer.c` (tokens), `interp.c` (expressions, statements,
  `bas_run(I, n)` runs at most n statements and returns `BAS_RUNNING/INPUT/SLEEP/DONE/
  ERROR`; never blocks — feed input with `bas_input`), `builtins.c` (tables `bas_funcs[]`
  `{name, min, max, fn(I, args, n, ret)}` and `bas_stmts[]` `{name, fn(I)}`: add a builtin
  = one table row + one function; the lexer uses the same tables), `outwin.c` (output
  window implementing `BasScreen`: print/cls/color/locate/col/row/inkey/idle). Step 36:
  arrays, DATA/READ, SUB/FUNCTION. Variables live in scopes (module, one per call,
  STATIC per procedure); a by-reference parameter is a local Var whose Cell pointer
  points into the caller's cell. CALL pushes a frame (stepwise, like GOSUB); a
  FUNCTION inside an expression runs synchronously (`run_nested`) and calls
  `BasScreen.idle(scr, block)` so the host can process events / deliver INPUT.
  Step 37: `graph.c` — SCREEN 13 (BasScreen.mode/fb/set_mode/fb_dirty; drawing goes into
  the host's 320×200 byte buffer, colors 0..255 shown via `bas_vga16` as the nearest of 16;
  test graphics in basrun through POINT), PRINT USING and SELECT CASE in `interp.c`.
  Parser helpers for builtins: `bas_accept_kw`, `bas_peek_op`, `bas_accept_name`. IDE build:
  `run tcc -o basic.exe basic.c dialog.c edit.c hilite.c interp.c lexer.c builtins.c outwin.c`.
- `basrun` (`/BIN/BASRUN.EXE`): console interpreter. `basrun f.bas` runs it;
  `basrun -t a.bas b.bas` compares output with `a.out` (stdin from `a.in`, input lines
  echoed), exit code = number of failed programs; `basrun -g` writes `.out` files.
  A line `'@@` splits a test file into independent programs (one error each).
  Test programs: `c/basic/tests` → `/SRC/BASIC/TESTS` (15 since step 37). Host check:
  `gcc -fsanitize=address,undefined -o /tmp/basrun c/basic/{basrun,interp,lexer,builtins}.c -lm`.
- The 8×16 font (`WD_TEXT`) is ASCII; Russian text — `WD_PTEXT` (UTF-8).

## 7. Autonomous testing (QEMU, no display)

### 7.1. Environment

Docker image with all tools:

```bash
docker build -t asmos-dev tools/docker
alias asmos='docker run --rm -v "$PWD":/os -w /os asmos-dev'
asmos make                    # build
asmos make test               # kernel self-test
asmos tools/qrun.sh ...       # scripted run, see below
```

(Without Docker: Ubuntu 24.04 with `nasm make fdisk dosfstools mtools qemu-system-x86`.) Inside a container the CMOS clock is UTC unless you pass `-e TZ=...` and the
host zone files.

### 7.2. tools/qrun.sh

Builds the image, boots QEMU headless, feeds a script of actions to the QEMU monitor,
saves results. The system boots into the **kernel monitor** (text prompt `> `).

```
tools/qrun.sh [-d] [-o shot.png] [-t screen.txt] [-l console.log] [-w boot_wait_s] [-T limit_s] action...
```

| Option | Meaning |
|---|---|
| `-d` | build kernel with `-DDEBUGCON`: **everything printed on the console goes to the log** (`build/qrun.log`), including program output, exit codes, crash reports. Use it almost always. |
| `-o` | final screenshot PNG (default `build/qrun.png`) |
| `-t` | final text screen 80×25 (default `build/qrun.txt`; meaningful only in text mode) |
| `-w` | seconds before the first action (default 4 — boot time) |

| Action | Meaning |
|---|---|
| `type:TEXT` | type characters (letters, digits, space, `-/.,_&"!~=:;*+\`) |
| `key:NAME` | one key, QEMU names: `ret`, `esc`, `backspace`, `tab`, `f12`, `up`, `ctrl-c`, `shift-a`, `alt-f4` |
| `sleep:S` | wait S seconds (fractions allowed) |
| `mouseto:X,Y` | move pointer to absolute screen pixel (pixel-exact on the desktop) |
| `mouse:DX,DY` | relative move (while `down`, this draws/drags) |
| `click` / `click:2` / `click:4` | left / right / middle click |
| `down` / `up` | press / release left button |
| `shot:FILE.png` | screenshot now (several allowed) |
| `mon:CMD` | raw QEMU monitor command |

Output: paths of the files and the text screen. Look at PNGs with your image viewer
(a multimodal read of the file).

### 7.3. Recipes

Console program (output in the log):

```bash
tools/qrun.sh -d "type:run sum" key:ret sleep:1
grep -A3 'run sum' build/qrun.log
#   > run sum
#   sum = 55
#   [1] exited with code 0
```

Success criteria: expected output lines, then `[pid] exited with code 0`.
Failures look like `[2 sum] killed: #PF at EIP 0x400010AC, address 0x00000000` and
`[2] exited with code 142 (exception #PF)`; `No such program` = not in `/BIN` (build
failed?); `Not an AsmOS program: <reason>` = broken PE (did you forget `PE_END`?).

Window program (check by screenshot):

```bash
tools/qrun.sh -d -o build/counter.png \
    type:wm key:ret sleep:2 \
    "type:counter &" key:ret sleep:1.5 \
    mouseto:150,130 click click sleep:0.5
```

`wm` starts the desktop with a terminal (`term`) focused. In the terminal: `name &` starts
a window program in background (use this for window programs), `name` runs a console
program and shows its output in the terminal window, `ls /bin`, `cat`, `date`, `help`.
Your window appears at the x,y you passed; client area starts at (x+4, y+22). After
`counter &` the new window has focus, so following keys go to it.

Other useful checks:

- Program crashed on the desktop: the kernel report is in the log (`-d`).
- Exit the desktop: `key:f12` — afterwards the monitor prints
  `Window system stopped: N frames composed, M events lost`; then `type:ps key:ret` lists
  processes (leftover zombies/hung programs).
- `type:"run systest" key:ret` — syscall self-check, must exit with code 0.
- Monitor commands that help debugging: `ps`, `kill <pid>`, `ls /bin`, `heap`, `mem`,
  `progs`, `help`.

### 7.4. Agent workflow

1. Write `user/<name>.asm` from a template above.
2. `make` (or `asmos make`); fix NASM errors.
3. `tools/qrun.sh -d ...` with a scenario that exercises the program.
4. Read `build/qrun.log` (console programs) and the PNG (window programs).
5. Iterate. Keep `sleep` after actions that start programs (≥ 1 s) and after `wm`
   (≥ 2 s); QEMU boot needs ~4 s (`-w`).

## 8. Pitfalls

- `PE_END` missing → build error; `start` missing → build error (entry point).
- Writing to `.text` or a string defined in `.text` → `#PF`. Put mutable data in `.data`.
- `.bss` alignment: use `alignb 4` (works; `sectalign off` is set by lib).
- `PRINT` takes a **backquoted** string to allow `\n`: ``PRINT `text\n` ``.
- `win.inc.asm` wrappers clobber **EAX** (result). `print*` preserve everything.
- `SYS_WIN_EVENT` returns 0 on timeout — not an error. Negative = error.
- With USER controls: pass EVERY event to `call [ui_event]` (focus ring needs
  `WE_FOCUS`/`WE_BLUR`); `call [ui_paint]` after redrawing on `WE_RESIZE`;
  `call [ui_destroy_win]` before `win_destroy`. Forgetting `%define USE_USER` →
  `ui_create` undefined at build time. USER.DLL code/header pages are read-only.
- Coordinates in events are `word`s: load with `movzx` (or `movsx` for captured moves).
- `WD_LINE`'s `w,h` are the end point, not a size.
- x87 FPU only (387 level: `FSIN`, `FCOS`, `FPREM1` are fine); no 486 instructions, no SSE.
- 16 colours only; there is no palette syscall.
- A program spawned with `SPAWN_DETACHED` cannot be waited for.
- Keyboard: on the desktop STDIN is unavailable (`-E_DENIED`); use `WE_KEY`.
- Relative paths follow the process current directory (`SYS_CHDIR`); a child inherits it.
- Stack: up to 1 MiB, but deep recursion of big frames still costs page faults — fine.
- Big buffers: `.bss` (up to the 16 MiB image limit) or `SYS_SBRK`.
- Total RAM in QEMU is 64 MiB (step 28; the target board DE0-CV has 64 MiB too), about 62 MiB free for programs; no swapping; the screen buffer and each window buffer come from the
  kernel heap (a 600×400 window = 240 KB).

## 9. Execution schema anchors (`doc/schema.txt`)

`doc/schema.txt` describes the execution flow (boot stages, kernel procedures, user
programs) as flowcharts; `make schema` renders `doc/schema.html`. Every node points to
a place in the sources. The build checks those links, so **any change to control flow
must keep the schema in sync — otherwise `make` fails.**

A node points either at an existing label (`.scan`, `read_sector`) or at an **anchor**:
a zero-size label that exists only for the schema.

```nasm
        call    read_sector
..@mbr.read_ok:                         ; anchor of node "@read_ok" in proc "mbr"
        jc      error_read
```

```
proc mbr boot/mbr.asm start "MBR"
check @read_ok "Read OK?" fail=error_read "«MBR: read error»"
```

Facts:

- Syntax: own line, column 0, `..@PROC.POINT:` where `PROC` is the schema `proc` ID.
  In `schema.txt`: `@POINT` (current proc) or `@PROC.POINT`.
- `..@` labels do **not** break NASM local-label scope (`.done` after an anchor still
  belongs to the enclosing global label) and emit **no bytes**.
- The build fails, with file and line, when: a node names a missing anchor; an anchor
  exists in two files; an anchor exists but no node uses it; a local label referenced
  by a proc is only found inside the next proc of the same file.

Rules when you edit kernel, boot or user code:

1. Move anchors together with the code they mark.
2. Deleting a step: delete its anchor **and** its node in `schema.txt`.
3. New meaningful step (check, call, branch): add a node and an anchor
   `..@PROC.POINT:` right before the first instruction of the step (for a check —
   before the compare; for a `fail=`/`else=` branch — before its first instruction).
4. Never remove `..@` lines as "unused labels"; never rename them without the schema.
5. `-` instead of a label only for steps done by the CPU or BIOS (no code in the repo).
6. Run `make`; schema errors are build errors. See `doc/schema.md` («Якоря»).
