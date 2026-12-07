## Тулчейн и проверка (важно)

Песочница (Docker: PHP CLI, composer, sqlite, Node.js/npm) собрана с тулчейном AsmOS: `nasm 2.16`, `qemu-system-i386 10.0` (TCG, `/dev/kvm` контейнеру не дан), `qemu-img`, `mkfs.fat`/`fsck.fat` 4.2, `mtools` 4.0.48, `sfdisk` 2.41, seabios 1.16.3, `xxd`, `gawk`. ENV `MTOOLS_SKIP_CHECK=1`, `LC_ALL=C.UTF-8`. Проверено сквозным прогоном: `make` (exit 0), `make test` (успех = код выхода QEMU 1; живой прогон: 399 passed / 0 failed, ~15 с), `make fsck` (том чистый), `make ls`, `make dump` (`xxd` в Debian trixie — отдельный пакет), `make info` (label-id 0x41534d4f «ASMO», раздел start=63 size=32130 type=4), `tools/qrun.sh` headless: PNG 640×480 + текстовый экран 80×25 + debugcon-лог `build/qrun.log`.

`tools/qrun.sh [ключи] действие...`: ключи `-o png -t txt -l log -w сек -d -T сек` строго **перед** действиями `type: key: sleep: mouseto:x,y mouse:dx,dy click down up shot: mon:`. Вызывать `bash tools/qrun.sh` (в `sh` падает «Bad for loop variable»); действие с пробелом — в кавычках: `"type:wm welcome"`. Десктоп и GUI-программы — командой монитора `wm [program ...]` (выход F12), не «пунктом меню»; `run <prog>` в текстовом мониторе окно не показывает. Снимок для разбора пикселей: `mon:screendump "/tmp/workspace/build/shot.ppm"` (PPM 640×480, палитра EGA: цвет 1 = 0,0,168; 15 = 255,255,255).

Карта проекта: `doc/kernel_map.md` (генерирует `tools/genmap.sh`), навигация по большому файлу — `tools/kmap.sh --short|--all|--grep|--range`.

Самодокументация (рабочий цикл после любой правки `.asm`): `make docs` = `schema-check` (каждая метка схемы найдена в коде, иначе падение с номером строки `doc/schema.txt`) + `map` (пересборка `doc/kernel_map.md`), ~1 с. Ещё: `make schema-coverage` (отчёт покрытия: 718 глобальных меток, в схеме 192 — 26.7%), `make schema-draft [SRC=файл]` (заготовки `proc`-блоков), `make schema` (HTML). `ALL_ASM` в Makefile включает `include/*.inc.asm`. Полностью автогенерировать `doc/schema.txt` нельзя: это человеческий нарратив (197 proc, 1352 шага), автопроверка ловит только расхождение меток.

## Карта проекта (коротко)

81 файл `.asm`, 32 636 строк: kernel 26 673, boot 3 165, user 2 798. Единственный файл, не влезающий в контекст целиком: `kernel/selftest.inc.asm` (3119 стр. / 108 КБ).
