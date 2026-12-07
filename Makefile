# ============================================================================
#  AsmOS — система сборки
#  Шаг 19: MBR + VBR + загрузчик LOADER.SYS + ядро KERNEL.SYS
#          + программы кольца 3 (user/*.asm, файлы PE) — в ядре и в /BIN
#          + файлы из files/ (в том числе MENU.TXT — меню рабочего стола)
#
#  Запуск по сценарию без окна (снимок экрана, текст, журнал) —
#  tools/qrun.sh, см. doc/aicode.md
#
#  Используются только стандартные инструменты:
#    nasm, dd, sfdisk (util-linux), mkfs.fat (dosfstools),
#    mcopy/mdir/mshowfat (mtools), fsck.fat (dosfstools), qemu-system-i386, cmp
#
#  Цели:
#    make            — собрать образ диска и скопировать на него файлы
#    make run        — запустить в QEMU (make run AUDIO=1 — со звуком
#                      динамика: beep, символ BEL)
#    make run-chs    — пересобрать MBR и VBR без EDD (чтение только CHS)
#    make run-debug  — запустить в QEMU с журналом прерываний и сбросов
#                      процессора (build/qemu.log), без перезагрузки
#    make check      — загрузить в QEMU без окна и сравнить ядро в памяти
#                      (в буфере и на 1 МиБ) с файлом build/kernel.sys
#    make test       — собрать ядро с самопроверкой, выполнить её в QEMU
#                      без окна и сообщить итог
#    make frag       — переписать файлы так, чтобы их цепочки кластеров
#                      были разорваны (проверка FAT-кода)
#    make ls         — содержимое корневого каталога
#    make fat        — цепочки кластеров LOADER.SYS и KERNEL.SYS
#    make schema     — собрать интерактивную схему doc/schema.html
#                      из doc/schema.txt (сначала проверить: make schema-check)
#    make schema-check — только проверить, что doc/schema.txt не разошёлся с
#                      кодом (быстро, ничего не собирает, кроме данных схемы)
#    make schema-coverage — сколько глобальных меток кода упомянуто в схеме
#    make schema-draft [SRC=файл] — заготовки proc-блоков для меток, которых в
#                      схеме нет (подсказка берётся из комментария над меткой)
#    make map        — пересобрать карту исходников doc/kernel_map.md
#    make docs       — schema-check + map: один цикл после правки кода
#    make info       — таблица разделов и параметры FAT
#    make dump       — шестнадцатеричный дамп MBR и VBR на диске
#    make clean      — удалить build/ и disk/
# ============================================================================

# --- Инструменты -------------------------------------------------------------
NASM      := nasm
# -w+all               включить все предупреждения
# -w-unknown-warning   кроме одного: стандартный макрос NASM для директивы
#                      absolute сам вызывает его ложное срабатывание
# -I                   каталоги для %include (корень проекта — для
#                      %include "kernel/..." в ядре)
NASMFLAGS := -f bin -w+all -w-unknown-warning -I include/ -I boot/ -I ./
QEMU      := qemu-system-i386
# QEMU не эмулирует 80386, самая старая доступная модель — 486.
# Соответствие 386 гарантирует директива CPU 386 в исходниках.
# -rtc base=localtime: в часах CMOS — местное время, как на PC с DOS и
# Windows (по умолчанию QEMU ставит UTC, и даты файлов, созданных ядром,
# разошлись бы с датами файлов, скопированных mtools)
QEMUFLAGS := -cpu 486 -m 16M -boot c -rtc base=localtime

# Звук системного динамика. По умолчанию QEMU его не выводит: динамику
# нужен звуковой драйвер хоста. AUDIO=1 подключает PulseAudio (в Ubuntu
# 24.04 его заменяет совместимый PipeWire).
ifdef AUDIO
QEMUFLAGS += -audiodev pa,id=snd0 -machine pcspk-audiodev=snd0
endif

# Дополнительные ключи для MBR и VBR (например, -DFORCE_CHS)
BOOTFLAGS ?=
# Дополнительные ключи для загрузчика — отладочные, см. doc/03_loader.md:
#   -DA20_TEST=n  выключить A20 и пропустить способы включения с номером < n
#   -DMEM_TEST=n  пропустить способы определения памяти с номером < n
LOADERFLAGS ?=
# Дополнительные ключи для ядра, см. kernel/kernel.asm:
#   -DSELFTEST    самопроверка при старте (её включает make test)
#   -DDEBUGCON    дублировать вывод консоли в порт E9h (QEMU -debugcon)
#   -DPANIC_TEST  вызвать kpanic в конце, чтобы посмотреть на отчёт
#   -DEXCEPTION_TEST=n  вызвать исключение n (0, 3, 6, 13) или прерывание
#                 без обработчика (48), чтобы посмотреть на отчёт
KERNELFLAGS ?=

# mtools по умолчанию проверяет, что геометрия в BPB «правильная» для
# дискет, и отказывается работать с образами жёстких дисков. Отключаем.
export MTOOLS_SKIP_CHECK := 1

# --- Каталоги и файлы --------------------------------------------------------
BUILD     := build
DISK      := disk

MBR_BIN   := $(BUILD)/mbr.bin
VBR_BIN   := $(BUILD)/vbr.bin
LDR_BIN   := $(BUILD)/loader.sys
KRN_BIN   := $(BUILD)/kernel.sys
PART_IMG  := $(BUILD)/part.img
DISK_IMG  := $(DISK)/asmos.img
FILES     := $(BUILD)/files.stamp
TESTFILES := $(BUILD)/testfiles.stamp

# --- Геометрия диска ---------------------------------------------------------
# Диск 32 цилиндра × 16 головок × 63 сектора = 32256 секторов (15,75 МиБ).
# Такую геометрию имели IDE-диски эпохи 386: 16 головок — предел ATA,
# 63 сектора на дорожку — предел INT 13h. Геометрию явно сообщаем QEMU,
# иначе он «угадывает» её по CHS-полям таблицы разделов.
# Раздел начинается с сектора 63 — начало второй дорожки в классической
# CHS-разметке (так размечали диски DOS и все системы эпохи 386).
SECTOR        := 512
DISK_CYLS     := 32
DISK_HEADS    := 16
DISK_SPT      := 63
# DISK_SECTORS = DISK_CYLS * DISK_HEADS * DISK_SPT
DISK_SECTORS  := 32256
PART_START    := 63
# Размер раздела: 510 дорожек = 32130 секторов. Он должен быть кратен
# 126 секторам: mkfs.fat меряет размер в КиБ (чётное число секторов),
# а с ключом -g округляет файловую систему вниз до целых дорожек.
PART_SECTORS  := 32130
# Тип раздела 04 — FAT16 размером меньше 32 МиБ
PART_TYPE     := 04
# Подпись диска (Disk ID) — байты 'ASMO'
DISK_ID       := 0x41534D4F
VOLUME_LABEL  := ASMOS
# 4 сектора на кластер = кластер 2 КиБ
SECT_PER_CLUS := 4

# Раздел внутри образа для mtools: "образ@@смещение_в_байтах"
# (смещение 63 * 512 = 32256 считает shell при выполнении команды)
FATVOL    = $(DISK_IMG)@@$$(( $(PART_START) * $(SECTOR) ))

# ============================================================================
.PHONY: all run run-debug run-chs check test fsck frag ls fat schema schema-check schema-coverage schema-draft map docs info dump clean

all: $(FILES)

$(BUILD) $(DISK):
	mkdir -p $@

# --- Ассемблирование ---------------------------------------------------------
# Зависимости от подключаемых файлов (%include) перечислены явно, масками.
# Автоматически их мог бы выдать ключ nasm -MD, но в NASM 2.16.01 (версия
# из Ubuntu 24.04) он записывает только главный файл, без подключаемых.
COMMON_INC := $(wildcard include/*.inc.asm)
LOADER_INC := $(wildcard boot/loader/*.inc.asm)
KERNEL_INC := $(wildcard kernel/*.inc.asm)

$(MBR_BIN): boot/mbr.asm | $(BUILD)
	$(NASM) $(NASMFLAGS) $(BOOTFLAGS) $< -o $@

$(VBR_BIN): boot/vbr.asm $(COMMON_INC) | $(BUILD)
	$(NASM) $(NASMFLAGS) $(BOOTFLAGS) $< -o $@

$(LDR_BIN): boot/loader.asm $(LOADER_INC) $(COMMON_INC) | $(BUILD)
	$(NASM) $(NASMFLAGS) $(LOADERFLAGS) $< -o $@

# --- Программы кольца 3 (шаг 14) ---------------------------------------------
# Каждая user/<имя>.asm — отдельная программа, плоский образ с ORG
# USER_BASE. Пока своего формата исполняемых файлов нет (шаг 15), они
# встраиваются в ядро (incbin в kernel/progs.inc.asm) и запускаются по
# имени: run hello. user/*.inc.asm — общие подпрограммы, не программы.
USER_SRC  := $(filter-out %.inc.asm,$(wildcard user/*.asm))
USER_BIN  := $(patsubst user/%.asm,$(BUILD)/user/%.exe,$(USER_SRC))
USER_INC  := $(wildcard user/*.inc.asm)

$(BUILD)/user:
	mkdir -p $@

$(BUILD)/user/%.exe: user/%.asm $(USER_INC) include/syscall.inc.asm include/pe.inc.asm | $(BUILD)/user
	$(NASM) -f bin -w+all -w-unknown-warning -I include/ -I user/ $< -o $@

$(KRN_BIN): kernel/kernel.asm $(KERNEL_INC) $(COMMON_INC) $(USER_BIN) | $(BUILD)
	$(NASM) $(NASMFLAGS) $(KERNELFLAGS) $< -o $@

# --- Образ раздела FAT16 -----------------------------------------------------
# 1. Пустой файл размером с раздел.
# 2. mkfs.fat создаёт файловую систему. Важные ключи:
#      -h  Hidden Sectors: сколько секторов диска лежит ПЕРЕД разделом.
#      -g  геометрия диска (головок/секторов на дорожку) для полей BPB.
#      -D  номер BIOS-диска, записывается в EBPB.
#      -M  дескриптор носителя F8 = жёсткий диск.
# 3. Наш VBR вписывается поверх загрузочного сектора, НЕ затирая BPB:
#    копируем байты 0..2 (jmp short + nop) и 62..511 (код и сигнатура).
$(PART_IMG): $(VBR_BIN) | $(BUILD)
	rm -f $@
	dd if=/dev/zero of=$@ bs=$(SECTOR) count=$(PART_SECTORS) status=none
	mkfs.fat -F 16 -S $(SECTOR) -s $(SECT_PER_CLUS) -h $(PART_START) \
	         -g $(DISK_HEADS)/$(DISK_SPT) -D 0x80 -M 0xF8 -n $(VOLUME_LABEL) $@ >/dev/null
	dd if=$(VBR_BIN) of=$@ bs=1 count=3 conv=notrunc status=none
	dd if=$(VBR_BIN) of=$@ bs=1 skip=62 seek=62 count=450 conv=notrunc status=none

# --- Образ диска -------------------------------------------------------------
# 1. Пустой диск.
# 2. sfdisk пишет таблицу разделов, подпись диска и 55 AA.
# 3. Раздел копируется на своё место (сектор 63).
# 4. Код MBR пишется в первые 440 байт — таблица и подпись диска целы.
# Новый образ пуст: метки скопированных файлов удаляются, чтобы файлы
# скопировались заново (ниже образ — зависимость «только порядка»: mcopy
# меняет время образа, и иначе копирование повторялось бы при каждом make).
$(DISK_IMG): $(MBR_BIN) $(PART_IMG) | $(DISK)
	rm -f $@ $(FILES) $(TESTFILES)
	dd if=/dev/zero of=$@ bs=$(SECTOR) count=$(DISK_SECTORS) status=none
	printf 'label: dos\nlabel-id: %s\nstart=%s, size=%s, type=%s, bootable\n' \
	       $(DISK_ID) $(PART_START) $(PART_SECTORS) $(PART_TYPE) \
	       | sfdisk --quiet $@
	dd if=$(PART_IMG) of=$@ bs=$(SECTOR) seek=$(PART_START) conv=notrunc status=none
	dd if=$(MBR_BIN) of=$@ bs=1 count=440 conv=notrunc status=none

# --- Файлы на разделе FAT16 --------------------------------------------------
# Файлы копируются в уже готовый образ через mcopy, без пересоздания
# файловой системы. Метка $(FILES) — пустой файл, его время изменения
# говорит make, когда копирование выполнялось в последний раз.
#   -o  перезаписывать существующий файл без вопросов
#   mmd -D s  каталог уже есть — пропустить (без -D mmd спрашивает, что
#             делать, и ждёт ответа с клавиатуры: make «зависает»)
$(FILES): $(TESTFILES) $(LDR_BIN) $(KRN_BIN) $(USER_BIN) | $(DISK_IMG)
	mcopy -o -i $(FATVOL) $(LDR_BIN) ::LOADER.SYS
	mcopy -o -i $(FATVOL) $(KRN_BIN) ::KERNEL.SYS
	mmd -D s -i $(FATVOL) ::BIN 2>/dev/null || true
	for f in $(USER_BIN); do \
	    mcopy -o -i $(FATVOL) $$f ::BIN/$$(basename $$f | tr a-z A-Z); \
	done
	touch $@
	@echo "Образ готов: $(DISK_IMG)"

# --- Тестовые файлы (шаг 12) -------------------------------------------------
# Каталог files/ копируется в корень раздела как есть (-s — с подкаталогами):
# короткие и длинные имена, кириллица, вложенные каталоги. Каталог MANY —
# MANY_FILES файлов с длинными именами: он занимает несколько кластеров.
# LC_ALL=C.UTF-8: mtools переводит имена из UTF-8 в UCS-2 длинных имён;
# в локали C кириллица записалась бы побайтно, мусором.
# Своя метка: при пересборке ядра тестовые файлы не переписываются.
TEST_SRC   := $(shell find files -type f | sed 's/ /\\ /g')
MANY_FILES := 100

$(TESTFILES): $(TEST_SRC) | $(DISK_IMG)
	LC_ALL=C.UTF-8 mcopy -o -s -i $(FATVOL) files/* ::/
	mmd -D s -i $(FATVOL) ::MANY 2>/dev/null || true
	for i in $$(seq 1 $(MANY_FILES)); do \
	    printf 'file %s\n' $$i | mcopy -o -i $(FATVOL) - "::MANY/file number $$i.txt"; \
	done
	touch $@

# --- Запуск ------------------------------------------------------------------
QEMUDISK  = -drive file=$(DISK_IMG),format=raw,if=none,id=hd0 \
            -device ide-hd,drive=hd0,bus=ide.0,unit=0,cyls=$(DISK_CYLS),heads=$(DISK_HEADS),secs=$(DISK_SPT)

run: $(FILES)
	$(QEMU) $(QEMUFLAGS) $(QEMUDISK)

# Принудительная пересборка MBR и VBR с чтением только через CHS
BOOT_PRODUCTS = $(MBR_BIN) $(VBR_BIN) $(PART_IMG) $(DISK_IMG) $(FILES)

# Отладочный запуск. При тройной ошибке процессор сбрасывается, и машина
# молча перезагружается — понять, что случилось, невозможно. Ключи QEMU:
#   -no-reboot      вместо перезагрузки остановить эмулятор
#   -no-shutdown    не закрывать окно, чтобы можно было посмотреть экран
#                   и состояние регистров в мониторе (Ctrl+Alt+2)
#   -d int,cpu_reset  записывать в журнал каждое прерывание/исключение и
#                   состояние регистров при сбросе процессора
#   -D файл         куда писать журнал
QEMU_LOG := $(BUILD)/qemu.log

run-debug: $(FILES)
	$(QEMU) $(QEMUFLAGS) $(QEMUDISK) -no-reboot -no-shutdown \
	        -d int,cpu_reset -D $(QEMU_LOG)

run-chs:
	rm -f $(BOOT_PRODUCTS)
	$(MAKE) run BOOTFLAGS=-DFORCE_CHS
	rm -f $(BOOT_PRODUCTS)

# --- Проверка загрузки ядра --------------------------------------------------
# QEMU запускается без окна, с монитором на стандартном вводе. Через
# CHECK_WAIT секунд (загрузка к этому времени закончена) команда монитора
# pmemsave сохраняет в файл столько байт памяти, сколько весит kernel.sys:
#   с адреса 0x10000  — буфер, куда ядро прочитал загрузчик;
#   с адреса 0x100000 — место, куда загрузчик скопировал ядро.
# Затем cmp сравнивает оба снимка с исходным файлом.
CHECK_WAIT := 5
CHECK_BUF  := $(BUILD)/kernel_buf.bin
CHECK_RUN  := $(BUILD)/kernel_1mb.bin

check: $(FILES)
	rm -f $(CHECK_BUF) $(CHECK_RUN)
	( sleep $(CHECK_WAIT); \
	  size=$$(stat -c %s $(KRN_BIN)); \
	  echo "pmemsave 0x10000 $$size \"$(CHECK_BUF)\""; \
	  echo "pmemsave 0x100000 $$size \"$(CHECK_RUN)\""; \
	  sleep 1; echo quit ) \
	  | $(QEMU) $(QEMUFLAGS) $(QEMUDISK) -display none -monitor stdio >/dev/null
	cmp $(KRN_BIN) $(CHECK_BUF) && echo "Буфер 0x10000:   совпадает с файлом"
	cmp $(KRN_BIN) $(CHECK_RUN) && echo "Ядро на 1 МиБ:   совпадает с файлом"

# --- Самопроверка ядра -------------------------------------------------------
# Ядро пересобирается с -DSELFTEST -DDEBUGCON и запускается в QEMU без окна:
#   -debugcon file:...  всё, что ядро пишет в порт E9h, — в файл журнала
#   -device isa-debug-exit,iobase=0xf4,iosize=0x04
#                       запись числа N в порт F4h завершает QEMU с кодом
#                       2N+1: ядро пишет 0 (успех, код 1) или 1 (код 3)
#   timeout             на случай, если ядро зависнет и не сообщит итог
# После проверки обычное ядро собирается и копируется на диск заново,
# чтобы в disk/asmos.img не осталось тестовое.
TEST_LOG     := $(BUILD)/selftest.log
TEST_TIMEOUT := 60

test: $(DISK_IMG)
	rm -f $(KRN_BIN) $(FILES) $(TEST_LOG)
	$(MAKE) --no-print-directory $(FILES) KERNELFLAGS="-DSELFTEST -DDEBUGCON $(TESTFLAGS)"
	timeout $(TEST_TIMEOUT) $(QEMU) $(QEMUFLAGS) $(QEMUDISK) -display none \
	        -debugcon file:$(TEST_LOG) \
	        -device isa-debug-exit,iobase=0xf4,iosize=0x04; \
	status=$$?; \
	rm -f $(KRN_BIN) $(FILES); \
	$(MAKE) --no-print-directory $(FILES) >/dev/null; \
	cat $(TEST_LOG); echo; \
	if [ $$status -eq 1 ]; then echo "SELFTEST PASSED"; \
	else echo "SELFTEST FAILED (QEMU exit code $$status)"; exit 1; fi
	@# Самопроверка пишет на диск — независимая проверка тома после неё
	$(MAKE) --no-print-directory fsck

# --- Проверка фрагментации ---------------------------------------------------
# mtools занимает первые свободные кластеры. Удаляем файлы и чередуем
# занятые и свободные кластеры заполнителями; затем копируем файлы
# заново — они ложатся в «дыры», и цепочки кластеров разрываются.
FILLER = $(BUILD)/filler.bin

frag: $(FILES)
	dd if=/dev/zero of=$(FILLER) bs=$(SECTOR) count=$(SECT_PER_CLUS) status=none
	mdel -i $(FATVOL) ::LOADER.SYS ::KERNEL.SYS
	for i in 1 2 3 4 5 6 7 8; do \
	    mcopy -o -i $(FATVOL) $(FILLER) ::FILL$$i.TMP; \
	done
	mdel -i $(FATVOL) ::FILL1.TMP ::FILL3.TMP ::FILL5.TMP ::FILL7.TMP
	mcopy -o -i $(FATVOL) $(LDR_BIN) ::LOADER.SYS
	mcopy -o -i $(FATVOL) $(KRN_BIN) ::KERNEL.SYS
	mshowfat -i $(FATVOL) ::LOADER.SYS ::KERNEL.SYS

# --- Интерактивная схема исполнения ----------------------------------------
# 1. grep составляет указатель всех меток исходников: файл:строка:метка:
# 2. schema.awk читает указатель и doc/schema.txt, находит каждую метку
#    схемы в исходниках и печатает данные для просмотрщика (JavaScript).
#    Метка не найдена или ошибка в формате — awk завершается с ошибкой,
#    и make останавливается: схема не может разойтись с кодом незаметно.
# 3. Ещё один awk вставляет данные в шаблон просмотрщика вместо строки
#    с маркером SCHEMA_DATA.
SCHEMA_SRC    := doc/schema.txt
SCHEMA_HTML   := doc/schema.html
SCHEMA_AWK    := tools/schema/schema.awk
SCHEMA_VIEWER := tools/schema/viewer.html
SCHEMA_LABELS := $(BUILD)/labels.txt
SCHEMA_DATA   := $(BUILD)/schema_data.js
# Все исходники с метками, включая общие include/*.inc.asm: шаг схемы может ссылаться
# и на них, и тогда расхождение должно быть видно.
ALL_ASM       := $(wildcard boot/*.asm boot/loader/*.asm kernel/*.asm user/*.asm \
                  include/*.inc.asm)

schema: $(SCHEMA_HTML)

$(SCHEMA_HTML): $(SCHEMA_SRC) $(SCHEMA_AWK) $(SCHEMA_VIEWER) $(ALL_ASM) | $(BUILD)
	grep -nH -E '^[.A-Za-z_][A-Za-z0-9_.]*:' $(ALL_ASM) > $(SCHEMA_LABELS)
	awk -f $(SCHEMA_AWK) $(SCHEMA_LABELS) $(SCHEMA_SRC) > $(SCHEMA_DATA)
	awk -v data=$(SCHEMA_DATA) \
	    '/\/\*SCHEMA_DATA\*\// { while ((getline l < data) > 0) print l; next } { print }' \
	    $(SCHEMA_VIEWER) > $@
	@echo "Схема готова: $@"

# --- Самодокументация схемы -------------------------------------------------
# Схема (proc-блоки, шаги, человеческие формулировки) пишется руками, поэтому
# автоматической генерации doc/schema.txt не будет. Автоматизируется то, что
# расходитесь с кодом вы замечали сразу:
#   schema-check   — та же проверка, что делает make schema, но без сборки
#                    HTML: только найти каждую метку схемы в исходниках;
#   schema-coverage — честный отчёт, сколько меток кода схемой не покрыто;
#   schema-draft   — заготовка proc-блока для непокрытой метки: id, файл,
#                    метка и подсказка из комментария над ней. Вставлять в
#                    doc/schema.txt и править формулировки всё равно человеку.
SCHEMA_COVER := tools/schema/coverage.awk
SCHEMA_DRAFT := tools/schema/draft.awk
KMAP_MD     := doc/kernel_map.md

schema-check: $(SCHEMA_LABELS)
	@awk -f $(SCHEMA_AWK) $(SCHEMA_LABELS) $(SCHEMA_SRC) > /dev/null \
	  && echo "doc/schema.txt сходится с кодом: $$(grep -c '^proc ' $(SCHEMA_SRC)) процедур"

$(SCHEMA_LABELS): $(ALL_ASM) | $(BUILD)
	@grep -nH -E '^[.A-Za-z_][A-Za-z0-9_.]*:' $(ALL_ASM) > $@

schema-coverage: $(SCHEMA_LABELS)
	@awk -f $(SCHEMA_COVER) $(SCHEMA_LABELS) $(SCHEMA_SRC)

# По умолчанию — все исходники; свой файл: make schema-draft SRC=kernel/wm.inc.asm
DRAFT_SRC ?= $(ALL_ASM)
schema-draft: $(SCHEMA_LABELS)
	@awk -v skip=$(SCHEMA_SRC) -f $(SCHEMA_DRAFT) $(DRAFT_SRC)

# Карта исходников (doc/kernel_map.md): метки с номерами строк и первыми
# комментариями; генерирует tools/genmap.sh. Карта обязана быть свежей, иначе
# номера строк в ней ведут не туда.
map: $(ALL_ASM) tools/genmap.sh tools/kmap.awk
	@bash tools/genmap.sh $(KMAP_MD)

# Один рабочий цикл после правки кода: схема не разошлась + карта свежая.
docs: schema-check map
	@echo "Схема и карта актуальны."

# --- Проверка тома чужим инструментом --------------------------------------
# fsck.fat (dosfstools) проверяет раздел, вырезанный из образа: всё, что
# записала AsmOS (монитором или самопроверкой), должно быть корректной
# FAT16 и для других систем. -n — только проверка, ничего не исправлять.
FSCK_IMG := $(BUILD)/fsck_part.img

fsck: $(FILES)
	dd if=$(DISK_IMG) of=$(FSCK_IMG) bs=$(SECTOR) skip=$(PART_START) \
	   count=$(PART_SECTORS) status=none
	fsck.fat -n $(FSCK_IMG)
	rm -f $(FSCK_IMG)

# --- Диагностика -------------------------------------------------------------
ls: $(FILES)
	LC_ALL=C.UTF-8 mdir -i $(FATVOL) ::
	LC_ALL=C.UTF-8 mdir -i $(FATVOL) ::docs

fat: $(FILES)
	mshowfat -i $(FATVOL) ::LOADER.SYS ::KERNEL.SYS

info: $(DISK_IMG)
	sfdisk --dump $(DISK_IMG)
	@echo
	file $(PART_IMG)

dump: $(DISK_IMG)
	@echo "=== Сектор 0 (MBR) ==="
	dd if=$(DISK_IMG) bs=$(SECTOR) count=1 status=none | xxd
	@echo "=== Сектор $(PART_START) (VBR) ==="
	dd if=$(DISK_IMG) bs=$(SECTOR) skip=$(PART_START) count=1 status=none | xxd

clean:
	rm -rf $(BUILD) $(DISK) $(SCHEMA_HTML)
