## 2025-12-07 — самодокументация схемы: `make docs` / `schema-check` / `schema-coverage` / `schema-draft` / `map`

- Исследован контур `make schema`: `ALL_ASM` → `grep -nH` меток → `build/labels.txt` → `tools/schema/schema.awk` (валидатор, 266 стр.) → `build/schema_data.js` → `doc/schema.html`. `doc/schema.txt` рукописный: 197 `proc`, 1352 шага (441 step, 233 check, 185 call, 164 ret, 120 loop, 12 halt) — полностью автогенерировать нельзя, человеческие формулировки не выводятся из кода.
- **Проверено на живом примере:** переименование `wm_post` → `wm_post2` в `kernel/wm.inc.asm` ломает `make schema`: `doc/schema.txt:1794/1795: метка wm_post не найдена в kernel/wm.inc.asm`, Error 1. То же для метки в `include/keys.inc.asm` после расширения `ALL_ASM`. Файлы восстановлены (сверено diff).
- **Найдено и закрыто:** `ALL_ASM` (Makefile:341) не включал `include/*.inc.asm` — теперь включает (Makefile:348-351). Шаги, ссылающиеся на метки в `include/`, стали валидироваться (проверено на временной метке `probe_marker_here`).
- **Найдено:** `doc/kernel_map.md` был устаревшим (1415 строк против 1434 свежих: не было `user/welcome.asm`, `win.inc.asm` 193→203 строк) и вообще не был в Makefile. Добавлена цель `map` (Makefile:395), карта пересобрана и актуальна.
- Добавлены `tools/schema/coverage.awk` (67 стр., переносимый POSIX awk): покрытие схемой по файлам + список непокрытых меток. ИТОГО по проекту: **718 глобальных меток, 192 в схеме — 26.7%**. Нулевое покрытие: `kernel/canvas.inc.asm`, `boot/loader/print.inc.asm`, тестовые блоки.
- Добавлен `tools/schema/draft.awk` (заготовки `proc`-блоков для непокрытых меток: id/файл/метка + подсказка из комментария над меткой, `| (дописать…)` + каркас `step`); пропускает уже описанные (`-v skip=doc/schema.txt`). Проверено: вставленный в `schema.txt` черновик `make schema` принимает.
- Новые цели Makefile: `schema-check` (быстрая проверка без HTML, ~0.1 с), `schema-coverage`, `schema-draft [SRC=файл]`, `map`, `docs` (= `schema-check` + `map`, ~1 с — рабочий цикл после правки `.asm`). `.PHONY` и список целей в шапке обновлены.
- Проверено: `make docs` падает при расхождении схемы и проходит после отката; `make` (exit 0) и `make test` (SELFTEST PASSED) не затронуты; `make schema` после `make docs` работает. Переменная Makefile для файла черновика названа `DRAFT_SRC`, а не `F`: `F` — встроенная суффиксная переменная GNU Make (по умолчанию `f`), поэтому `F ?= …` не присваивается.
- `doc/schema.md` дополнен разделом «Что можно пересобирать из кода, а что нет» (таблица новых целей + объяснение предела автогенерации).
- Песочница `e29643`.

## 2025-12-07 — xxd добавлен в образ песочницы: тулчейн полон

Пользователь пересобрал образ с пакетом `xxd`. Проверка без прогонов (песочница `01a75e`): `/usr/bin/xxd` (xxd 2024-12-07); `dpkg -l` → `xxd 2:9.1.1230-2+deb13u2` установлен вместе с `vim-common` той же версии. Полный AsmOS-тулчейна проверен одним `command -v`: nasm 2.16.03, qemu-system-i386/qemu-img 10.0.13, mkfs.fat/fsck.fat 4.2, mtools 4.0.48 (mmd/mcopy/mdel/mdir/mshowfat), sfdisk 2.41.5, seabios 1.16.3, gawk 5.2.1, make/cmp/stat/timeout/dd/od/rg/pandoc/weasyprint, `LC_ALL=C.UTF-8`, `MTOOLS_SKIP_CHECK=1`. Задача по xxd закрыта (перенесена в «Закрытые / решённые»); `make dump` более не должен падать. Песочница оставлена запущенной для следующего шага (первое приложение).

## 2025-12-07 — тулчейн AsmOS в песочнице: проверен, работает

- Пользователь пересобрал образ песочницы с тулчейном (nasm, qemu-system-x86, qemu-utils, seabios, dosfstools, mtools, fdisk, gawk, vim-common). Проверено в живом контейнере (PHP 8.3, сеть none): nasm 2.16.03, qemu-system-i386/qemu-img 10.0.13 (TCG, /dev/kvm нет), mkfs.fat/fsck.fat 4.2, mtools 4.0.48, sfdisk 2.41.5, gawk 5.2.1, seabios 1.16.3 (bios.bin + vgabios-*.bin в /usr/share/seabios), ENV MTOOLS_SKIP_CHECK=1 и LC_ALL=C.UTF-8 на месте.
- **Найдено:** `xxd` НЕ ставится вместе с `vim-common` в Debian trixie — вынесен в отдельный пакет `xxd`. Из-за этого `make dump` падает (Makefile:380,382). Исправление: в Dockerfile заменить `vim-common` на `xxd`.
- Прогнано: `make` (ok), `make test` → **SELFTEST PASSED, 399 passed / 0 failed**, `make fsck` (fsck.fat 4.2: 132 files, 176/8007 clusters), `make ls`, `make info` (sfdisk + file). `tools/qrun.sh` headless: скриншот 640×480 + текстовый экран получаются — цикл «написал → собрал → увидел» замкнут.
- Синтаксис qrun.sh: ключи (-o png, -t txt, -l log, -w сек, -d, -T сек) строго ПЕРЕД действий (type:, key:, sleep:, mouseto:, mouse:, click, down/up, shot:, mon:). Десктоп вызывается командой монитора `wm` (не пунктом меню), выход из wm — F12.

## 2025-12-07 — карта ядра и инструменты ориентирования

- Добавлены `tools/kmap.awk` (карта меток .asm), `tools/kmap.sh` (`--list`, `--ranges`,
  `--short`, `--grep`, `--range`) и `tools/genmap.sh` (генератор карты).
- Сгенерирован `doc/kernel_map.md` (1415 строк / 75 КБ): таблица размеров всех 81 `.asm`
  + метки с номерами строк по `boot/ kernel/ include/ user/`.
- Измерены размеры: не читается целиком только `kernel/selftest.inc.asm` (3119 строк / 108 КБ);
  крупнейшие — `wm.inc` 2299, `fat.inc` 1839, `fatw.inc` 1774, `syscall.inc` 1207,
  `monitor.inc` 1010, `sched.inc` 1000.
- Изучен `doc/schema.txt` (197 процедур / 1161 узлов) и связка `make schema` →
  `build/labels.txt` → `schema.awk` → `doc/schema.html`.
- В `INTERNALS.md` создан раздел «Карта ядра и работа с большими файлами».
