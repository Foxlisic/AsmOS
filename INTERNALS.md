# Карта ядра и работа с большими файлами

## Ориентирование в исходниках (главное)

Контекст агента ≈128K токенов (рабочих ~80%). Почти любой исходник AsmOS в него
влезает; не влезает только `kernel/selftest.inc.asm` (3119 строк / 108 КБ).

Инструменты (добавлены в проект):

| команда | что даёт |
|---|---|
| `tools/kmap.sh --list` | размеры всех 81 `.asm` (строки, КБ) |
| `tools/kmap.sh --ranges` | то же + число глобальных меток в файле |
| `tools/kmap.sh --short <файл\|папка>` | карта: номер строки → метка → комментарий |
| `tools/kmap.sh --grep <подстрока> <папки>` | `файл:строка:метка` по всем меткам |
| `tools/kmap.sh --range файл:нач-кон` | печать диапазона строк с номерами |
| `tools/genmap.sh [файл]` | перегенерировать `doc/kernel_map.md` |

- `tools/kmap.awk` — основа карты (глобальные метки + первый содержательный
  комментарий; `-v all=1` добавляет локальные `.метки`; печатает `%include` и
  заголовки разделов `; ===`).
- `doc/kernel_map.md` — автогенерируемая карта всего дерева (1415 строк / 75 КБ):
  таблица размеров + метки по всем `boot/ kernel/ include/ user/`. **Читается
  частями через `doc_outline` + `doc_section`.**
- `doc/schema.txt` (1956 строк / 134 КБ) — 197 процедур, 1161 узлов: смысловые карты
  MBR → VBR → loader → protected mode → PMM/paging/heap → ATA → FAT (чтение и
  запись) → sched/exec → syscall → VGA/mouse/keyboard → WM → терминал. Формат:
  `proc ID ФАЙЛ МЕТКА "заголовок"` / `step|loop|call|check(fail=|else=)|next|ret|halt` /
  `end`, `|` — описание. `make schema` проверяет, что каждая метка схемы есть в
  коде (иначе ошибка с номером строки), и перегенерирует `doc/schema.html`
  (`build/labels.txt` → `tools/schema/schema.awk` → `build/schema_data.js`).

Порядок работы с нечитаемым целиком файлом: `--ranges` (размер) → `--short`
(карта меток) → `--range файл:A-B` (нужный кусок) → `doc_section` по `schema.txt`
или `doc/kernel_map.md`.

## Слои и файлы (строк / КБ)

- **Загрузка**: `boot/mbr.asm` 305/14 → `boot/vbr.asm` 366/18 → `boot/loader.asm` 447/16 +
  `boot/loader/{a20 272, fat 329, memory 269, pmode 132, disk 129, print 112, cpu 43, macros 15}`.
- **Ядро, точка входа**: `kernel/kernel.asm` 473/19 — `kernel_hdr` (magic `KRN1`),
  `kernel_entry`, `copy_boot_info`, `print_system_info` (DBG `K:CONSOLE/CPU/A20/MEM/
  ENTRY/TYPE/KERNEL`), `exception_test`, стек 1 МиБ, `%include` всех модулей;
  при `-DSELFTEST` включает тестовые блоки.
- **Память**: `pmm.inc` 541/20 (`pmm_init/alloc_page/free_page/mark_range`),
  `paging.inc` 392/14 (`paging_init`, `vmm_map_page/unmap_page/translate/find_pte/flush_tlb`),
  `heap.inc` 648/23 (`kheap_init/kmalloc/kzalloc/kfree/kheap_grow/heap_trim/kheap_check`).
- **Прерывания/таймер/ввод**: `idt.inc` 383/13 (`int_dispatch`, `int_set_handler`,
  `irq_set_handler`, таблицы exception), `pic.inc` 234/8, `timer.inc` 318/11
  (`timer_get_us/sleep/uptime_ms/add_hook`), `keyboard.inc` 725/27 (`kbd_decode`,
  `kbd_irq`, `kbd_getchar/readline`, `kbd_update_leds`, keymap'ы), `mouse.inc` 838/29
  (`mouse_irq/byte/packet_done`, `cursor_show/hide`), `event.inc` 297/10
  (`event_alloc/find/signal/test/wait/free`).
- **Диск и ФС**: `ata.inc` 910/36 (`ata_read/write`, `ata_submit`, `ata_irq`, `ata_tick`),
  `fat.inc` 1839/69 — чтение (`fs_init/open/open_at/open_root/read/seek/dir_*`, LFN:
  `fs_read_lfn/fs_format_short/fs_short_checksum`), `fatw.inc` 1774/65 — запись
  (`fs_create/fs_mkdir/fs_write/fs_truncate/fs_remove`, генерация имён
  `fs_make_names/fs_try_83/fs_unique_tail`, `fat_alloc/fat_free_chain`,
  `fs_grow_dir/fs_refresh_dirs/fs_sync_handles`), `fsck.inc` 326/12, `fscmd.inc` 905/33.
- **Процессы и запуск программ**: `sched.inc` 1000/36 (`schedule`, `sched_switch/
  sleep/wakeup/tick/user_return`, `proc_spawn/exit/wait/kill/find`, `page_fault`,
  `user_grow_stack`, `fs_lock_acquire/release`), `exec.inc` 652/25 (`exec_find_file`,
  `exec_read_file`, `pe_check`, `pe_map`, `pe_section_vsize`), `pipe.inc` 218/8.
- **Экран и окна**: `console.inc` 412/16, `vga.inc` 899/31 (`vga_set_mode`, `gfx_pixel/
  get_pixel/fill/clear/frame/line/char/text`), `canvas.inc` 367/11, `wm.inc` 2299/88
  (`wm_start/stop/create/get/destroy/raise/set_focus/resize`, `wm_draw/post/take/hit/
  dirty*/flush/compose/draw_window/blit`, `wm_mouse/minimize/restore`), `syscall.inc` 1207/45
  (`syscall_entry`, `user_check`, `fd_get`, `sys_*` по 23 syscall + `sys_path_op`, `sys_sbrk`).
- **Отладка/монитор**: `monitor.inc` 1010/37, `panic.inc` 170/6, `macros.inc` 89/3,
  `printf.inc` 350/13.
- **Тесты ядра** (`-DSELFTEST`): `selftest.inc.asm` 3119/108 (14 блоков: printf,
  interrupts, timer, keyboard, pmm, paging, heap, events, ata, fs, fsw, + хелперы
  `st_*`), `proctest` 530/20, `exectest` 267/10, `heaptest` 274/10, `disktest` 502/16,
  `membench` 342/13, `vgatest` 291/11, `mousetest` 466/17, `wmtest` 640/22;
  командные модули `wmcmd 209`, `mousecmd 124`, `vgacmd 189`, `proccmd 158`.
- **Общие заголовки**: `include/x86.inc.asm` 316/12, `syscall.inc.asm` 246/9 (коды),
  `pe.inc.asm` 220/7, `boot_proto.inc.asm` 118/7, `fat16.inc.asm` 116/4, `keys.inc.asm` 117/4.
- **Приложения**: `user/lib.inc.asm` 277/11, `user/win.inc.asm` 193/5
  (`win_create/destroy`, `wd_fill/frame/line/rect/pixel/text`, `win_wait`, `utoa`,
  `str_begin/add/num`), `user/term.asm` 891/22, `clock` 286/7, `systest` 283/9,
  `files` 154/4, `wpaint` 155/3, `winhello` 165/4, `stack` 35/1, `keys` 34/1, прочее < 100.

## Приложения кольца 3 (user/)

Каждый `user/<имя>.asm` — самостоятельная программа (Makefile:150-158: wildcard,
кроме `*.inc.asm`) → `build/user/<имя>.exe` → `/BIN/<ИМЯ>.EXE`; правок Makefile не нужно.
Каркас: `%include "lib.inc.asm"` (первым), `%include "win.inc.asm"`, `start:`, `PE_END` в конце.
Обёртки `user/win.inc.asm`: `win_create` (EAX=x, EDX=y, ECX=ширина, ESI=высота, EDI->заголовок
→ EAX=win_id), `win_destroy`, `wd_fill/wd_frame/wd_line/wd_pixel/wd_text/wd_blit`,
`win_wait` (EDX = мс, -1 — сколько угодно → EAX=1 событие в `wev`), `utoa`,
`str_begin/str_add/str_num/str_num2` (буфер `sbuf`).
`wd_blit` (EAX=x, EDX=y, ECX=ширина, ESI=высота, EDI->картинка ширина×высота байт,
байт = цвет 0..15) — добавлена ассистентом (в ядре `WD_BLIT` был, обёртки не было).
Размер клиента: от 64×16 (`WM_MIN_W/H`), до 632×430 (`WM_MAX_W/H`, GFX 640×480,
`WM_TASKBAR` 24, `WM_BORDER` 4, `WM_TITLE` 18). События `WE_MOUSE_MOVE/DOWN/UP/KEY/CLOSE/RESIZE`
(`struc wevent`: .type, .win, .x/.y resw, .data resd).
Запуск: `run <program> [&]` (монитор) или `wm <program> ...` (десктоп + окна; F12 — в монитор);
пункты меню — `files/MENU.TXT` (`Label=program`).

## Сборка и проверка

`make` (all) → образ; `make run` / `run-debug` / `run-chs`; `make check` (NASM-синтаксис);
`make test` — ядро с `-DSELFTEST -DDEBUGCON`, QEMU без окна, **успех = код выхода 1**
(`SELFTEST PASSED`); `make fsck ls fat frag info dump schema clean`.
Headless-сценарии: `tools/qrun.sh` (`-o png -t txt -l log -w сек -T сек -d`; действия
`type: key: sleep: mouseto:x,y mouse:dx,dy click down up shot: mon:` — ключи строго до действий;
запускать `bash tools/qrun.sh`, не `sh`). Снимок для разбора пикселей:
`mon:screendump \"/tmp/workspace/build/shot.ppm\"` (P6 640×480).
Тулчейн (`nasm 2.16`, `qemu-system-i386 10.0`, mtools, dosfstools, xxd, gawk) в песочнице
ассистента **есть** — образ `tools/docker` (`asmos-dev`); QEMU на TCG (без `/dev/kvm`).
