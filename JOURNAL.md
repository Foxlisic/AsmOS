### 2025-12-07 — первое приложение: `user/welcome.asm` (надпись HELLO глифами)

[Убрано из контекста: 1659 симв., уже выполнено]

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
