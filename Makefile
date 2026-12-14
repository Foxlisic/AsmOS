# ============================================================================
#  AsmOS — система сборки
#  Шаг 37: MBR + VBR + загрузчик LOADER.SYS + ядро KERNEL.SYS
#          + программы кольца 3 (user/*.asm, файлы PE) — в ядре и в /BIN
#          + программы на Си (c/progs/*.c, gcc + ld) — в /BIN; их libc (c/lib) —
#            общая /LIBC.DLL в корне диска (шаг 32)
#          + компилятор TCC (c/tcc) — /BIN/TCC.EXE, его заголовки и библиотеки
#            — в /TCC, примеры исходников — в /SRC
#          + библиотека USER (ulib/user.asm) — /USER.DLL в корне диска,
#            подгружается при запуске программы, которая её импортирует
#          + файлы из files/ (в том числе MENU.TXT — меню рабочего стола)
#
#  Запуск по сценарию без окна (снимок экрана, текст, журнал) —
#  tools/qrun.sh, см. doc/aicode.md
#
#  Используются только стандартные инструменты:
#    nasm, dd, sfdisk (util-linux), mkfs.fat (dosfstools),
#    mcopy/mdir/mshowfat (mtools), fsck.fat (dosfstools), qemu-system-i386, cmp;
#    для программ на Си (шаг 29) — gcc, ld, ar, objdump (binutils)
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
#    make pfont      — пропорциональный шрифт: tools/pfont/font.h ->
#                      kernel/pfont.inc.asm (после правки шрифта)
#    make schema     — собрать интерактивную схему doc/schema.html
#                      из doc/schema.txt (сама проверка схемы — часть
#                      обычной сборки make)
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
QEMUFLAGS := -cpu 486 -m 64M -boot c -rtc base=localtime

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
.PHONY: all run run-debug run-chs check test fsck frag ls fat schema pfont info dump clean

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

$(BUILD)/user/%.exe: user/%.asm $(USER_INC) include/syscall.inc.asm include/pe.inc.asm include/ui.inc.asm | $(BUILD)/user
	$(NASM) -f bin -w+all -w-unknown-warning -I include/ -I user/ $< -o $@

# --- Библиотека USER (шаг 23; с шага 31 — /USER.DLL) ------------------------
# Код кольца 3: элементы интерфейса. NASM собирает объектный файл COFF
# (-f win32, --prefix _ — имена с «_», как ждёт ld для PE), ld — DLL:
# экспорт по ulib/user.def, релокации (.reloc), база 0xA0000000.
# Ядро её больше не несёт: файл лежит в корне диска, загрузчик DLL
# (kernel/dll.inc.asm) отображает её в процесс, который её импортирует.
ULIB_OBJ  := $(BUILD)/ulib/user.o
ULIB_DLL  := $(BUILD)/ulib/USER.DLL

$(BUILD)/ulib:
	mkdir -p $@

$(ULIB_OBJ): ulib/user.asm $(wildcard ulib/*.inc.asm) $(COMMON_INC) | $(BUILD)/ulib
	$(NASM) -f win32 --prefix _ -w+all -w-unknown-warning -I include/ -I ulib/ $< -o $@

$(ULIB_DLL): $(ULIB_OBJ) ulib/user.def
	ld -m i386pe --dll -e _dll_entry --image-base 0xA0000000 --subsystem native \
	   --section-alignment 4096 --file-alignment 512 -s -nostdlib -o $@ $(ULIB_OBJ) ulib/user.def

$(KRN_BIN): kernel/kernel.asm $(KERNEL_INC) $(COMMON_INC) $(USER_BIN) | $(BUILD)
	$(NASM) $(NASMFLAGS) $(KERNELFLAGS) $< -o $@

# --- Программы на Си (шаг 29) ------------------------------------------------
# Ядро и системные библиотеки — только NASM; программы с диска можно писать
# на чём угодно. gcc собирает код для 386 (-march=i386) без своей среды
# (-ffreestanding -nostdinc: заголовки — c/include), ld -m i386pe по
# сценарию c/asmos.ld собирает файл PE32 под загрузчик ядра. libc — своя
# (c/lib): crt0 и setjmp на NASM, остальное на Си. libgcc не нужна:
# 64-битное деление — c/lib/divdi3.c.
# Каждая c/progs/<имя>.c — программа /BIN/<ИМЯ>.EXE (только на диске).
# После компоновки — проверка: ни одной команды новее 386 (на DE0-CV их нет).
CC        := gcc
C_INC     := $(wildcard c/include/*.h)
CFLAGS_C  := -m32 -march=i386 -mtune=i386 -D__ASMOS__ -ffreestanding -nostdinc -isystem c/include \
             -fno-pic -fno-pie -fno-stack-protector -fno-asynchronous-unwind-tables \
             -fno-unwind-tables -fno-ident -O2 -std=gnu11 -Wall -Wextra \
             -mlong-double-64 -freg-struct-return
# Последняя строка (шаг 32) — соглашения TCC для PE: long double = double,
# малые структуры возвращаются в регистрах. Тогда одна LIBC.DLL годится и
# программам от gcc, и программам от TCC.
# libc: без подстановки встроенных функций — иначе gcc превратит цикл
# внутри memset в вызов memset (бесконечная рекурсия)
CFLAGS_LIBC := $(CFLAGS_C) -fno-builtin -fno-tree-loop-distribute-patterns
LDFLAGS_C := -m i386pe -T c/asmos.ld --image-base 0x40000000 --subsystem native \
             --section-alignment 4096 --file-alignment 512 -s --disable-reloc-section -nostdlib \
             --no-leading-underscore
LIBC_C    := $(wildcard c/lib/*.c)
LIBC_ASM  := $(filter-out c/lib/crt0.asm,$(wildcard c/lib/*.asm))
LIBC_OBJ  := $(patsubst c/lib/%.c,$(BUILD)/c/lib/%.o,$(LIBC_C)) \
             $(patsubst c/lib/%.asm,$(BUILD)/c/lib/%.o,$(LIBC_ASM))
CRT0      := $(BUILD)/c/lib/crt0.o
# libc — общая DLL в корне диска (шаг 32): /LIBC.DLL, база 0xB0000000.
# Программы от gcc компонуются с библиотекой импорта (libc.dll.a), от TCC —
# с /TCC/LIB/libc.def. В программе остаётся только crt0.
LIBC_DLL  := $(BUILD)/c/LIBC.DLL
LIBC_IMP  := $(BUILD)/c/libc.dll.a
LIBC_BASE := 0xB0000000
C_SRC     := $(wildcard c/progs/*.c)
C_BIN     := $(patsubst c/progs/%.c,$(BUILD)/c/%.exe,$(C_SRC)) $(BUILD)/c/tcc.exe \
             $(BUILD)/c/basic.exe $(BUILD)/c/basrun.exe
# Бейсик (шаги 33–34): исходники c/basic/*.c, *.h — в /BIN/BASIC.EXE (gcc) и на
# диск в /SRC/BASIC (их собирает TCC внутри AsmOS), примеры .BAS — в /BAS
BASIC_C   := $(wildcard c/basic/*.c)
BASIC_H   := $(wildcard c/basic/*.h)
BASIC_MAIN := c/basic/edtest.c c/basic/basrun.c
BASIC_OBJ := $(patsubst c/basic/%.c,$(BUILD)/c/basic/%.o,$(filter-out $(BASIC_MAIN),$(BASIC_C)))
# edtest.c — проверка модели редактора (шаг 34): не в BASIC.EXE, её собирает
# TCC внутри AsmOS при make test. basrun.c (шаг 35) — интерпретатор в консоли:
# /BIN/BASRUN.EXE; проверки интерпретатора — c/basic/tests (*.bas, *.out, *.in)
BASRUN_OBJ := $(patsubst %,$(BUILD)/c/basic/%.o,basrun interp lexer builtins graph)
BASIC_TESTS := $(wildcard c/basic/tests/*.bas c/basic/tests/*.out c/basic/tests/*.in)
BASIC_BAS := $(wildcard c/basic/examples/*.BAS)
# Команды 486 и новее (и FPU P6): их не должно быть в программах
NOT386    := '\b(bswap|cmpxchg|xadd|cpuid|invlpg|wbinvd|invd|rdtsc|rdmsr|wrmsr|cmov[a-z]*|fcmov[a-z]*|f[u]?comip?|sysenter|sysexit|movbe|popcnt|lzcnt)\b'

# Объектные файлы — не промежуточные: make не должен их удалять
.SECONDARY: $(CRT0) $(patsubst c/progs/%.c,$(BUILD)/c/progs/%.o,$(C_SRC)) $(BUILD)/c/progs/tcc.o

$(BUILD)/c/lib $(BUILD)/c/progs:
	mkdir -p $@

$(BUILD)/c/lib/%.o: c/lib/%.c $(C_INC) | $(BUILD)/c/lib
	$(CC) $(CFLAGS_LIBC) -c $< -o $@

$(BUILD)/c/lib/%.o: c/lib/%.asm | $(BUILD)/c/lib
	$(NASM) -f elf32 -w+all $< -o $@

# Экспортируется всё глобальное (--export-all-symbols); имена — как в Си,
# без «_» (--no-leading-underscore): так их ждёт и TCC. Точка входа —
# _dllstart (ядро её не вызывает). Релокации (.reloc) ld делает сам.
$(LIBC_DLL) $(LIBC_IMP) &: $(LIBC_OBJ) c/asmos_dll.ld
	ld -m i386pe --dll -T c/asmos_dll.ld --no-leading-underscore --export-all-symbols -e _dllstart \
	   --image-base $(LIBC_BASE) --subsystem native --section-alignment 4096 \
	   --file-alignment 512 -s -nostdlib --out-implib $(LIBC_IMP) -o $(LIBC_DLL) $(LIBC_OBJ)
	@if objdump -d $(LIBC_DLL) | grep -E -w -q $(NOT386); then \
	    objdump -d $(LIBC_DLL) | grep -E -w $(NOT386) | head; \
	    echo "$(LIBC_DLL): команды новее 386"; rm -f $(LIBC_DLL); exit 1; fi

$(BUILD)/c/progs/%.o: c/progs/%.c $(C_INC) | $(BUILD)/c/progs
	$(CC) $(CFLAGS_C) -c $< -o $@

# TCC (шаг 30): один исходник (ONE_SOURCE), настройка — c/tcc/config.h.
# Предупреждения чужого кода не показываем (-w)
TCC_SRC   := $(wildcard c/tcc/*.c c/tcc/*.h c/tcc/*.def)
$(BUILD)/c/progs/tcc.o: $(TCC_SRC) $(C_INC) | $(BUILD)/c/progs
	$(CC) $(CFLAGS_C) -w -Ic/tcc -c c/tcc/tcc.c -o $@

# --- /TCC на диске (шаг 30) --------------------------------------------------
# TCC внутри AsmOS ищет заголовки в /TCC/INCLUDE, библиотеки — в /TCC/LIB.
# Библиотеки для него собирает тот же TCC, только для хоста (tcc-host):
#   libcrt.a  — то, что входит в каждую программу (шаг 32): crt0.o (NASM,
#               ELF), dllstart.o (точка входа DLL), runmain.o (tcc -run);
#   libc.def  — экспорт /LIBC.DLL (tcc -impdef): сама libc — в DLL;
#   libtcc1.a — помощники TCC: 64-битная арифметика, преобразования
#               чисел, __chkstk (кадр больше 4 КиБ), alloca.
# Всё это сначала складывается в $(TCCROOT) — точная копия /TCC.
TCC_HOST  := $(BUILD)/tcc-host/tcc
TCCROOT   := $(BUILD)/tccroot
TCC_HINC  := tccdefs.h float.h stdalign.h stdnoreturn.h varargs.h
TCC_CRT_OBJ := $(BUILD)/tccobj/crt0.o $(BUILD)/tccobj/dllstart.o $(BUILD)/tccobj/runmain.o
TCC_RT_OBJ   := $(BUILD)/tccobj/libtcc1.o $(BUILD)/tccobj/chkstk.o $(BUILD)/tccobj/alloca.o
TCCROOT_STAMP := $(BUILD)/tccroot.stamp
SAMPLES   := $(wildcard c/samples/*.c)

$(BUILD)/tcc-host $(BUILD)/tccobj:
	mkdir -p $@

$(TCC_HOST): $(TCC_SRC) | $(BUILD)/tcc-host
	gcc -O1 -w -Ic/tcc -o $@ c/tcc/tcc.c -lm

$(BUILD)/tccobj/%.o: c/lib/%.c $(C_INC) $(TCC_HOST) $(TCCROOT)/include/.stamp | $(BUILD)/tccobj
	$(TCC_HOST) -B$(TCCROOT) -c $< -o $@

$(BUILD)/tccobj/%.o: c/lib/%.asm | $(BUILD)/tccobj
	$(NASM) -f elf32 -w+all $< -o $@

$(BUILD)/tccobj/%.o: c/tcc/lib/%.c $(TCC_HOST) $(TCCROOT)/include/.stamp | $(BUILD)/tccobj
	$(TCC_HOST) -B$(TCCROOT) -c $< -o $@

$(BUILD)/tccobj/%.o: c/tcc/lib/%.S $(TCC_HOST) $(TCCROOT)/include/.stamp | $(BUILD)/tccobj
	$(TCC_HOST) -B$(TCCROOT) -c $< -o $@

$(TCCROOT)/include/.stamp: $(C_INC) $(wildcard c/include/sys/*.h) $(addprefix c/tcc/include/,$(TCC_HINC))
	mkdir -p $(TCCROOT)/include/sys $(TCCROOT)/lib
	cp c/include/*.h $(TCCROOT)/include/
	cp c/include/sys/*.h $(TCCROOT)/include/sys/
	cp $(addprefix c/tcc/include/,$(TCC_HINC)) $(TCCROOT)/include/
	touch $@

$(TCCROOT)/lib/libcrt.a: $(TCC_CRT_OBJ)
	rm -f $@
	$(TCC_HOST) -ar rcs $@ $^

$(TCCROOT)/lib/libc.def: $(LIBC_DLL) $(TCC_HOST) $(TCCROOT)/include/.stamp
	$(TCC_HOST) -impdef $(LIBC_DLL) -o $@

$(TCCROOT)/lib/libtcc1.a: $(TCC_RT_OBJ)
	rm -f $@
	$(TCC_HOST) -ar rcs $@ $^

TCC_LIBS := $(addprefix $(TCCROOT)/lib/,libcrt.a libc.def libtcc1.a)

$(TCCROOT_STAMP): $(TCCROOT)/include/.stamp $(TCC_LIBS)
	touch $@

# Два прохода ld: сначала в формате ELF (-r) — crt0 и программа в один
# объект, затем он — в PE вместе с импортом из LIBC.DLL (шаг 32)
$(BUILD)/c/basic:
	mkdir -p $@

$(BUILD)/c/basic/%.o: c/basic/%.c $(BASIC_H) $(C_INC) | $(BUILD)/c/basic
	$(CC) $(CFLAGS_C) -c $< -o $@

$(BUILD)/c/basic.exe: $(BASIC_OBJ) $(CRT0) $(LIBC_IMP) c/asmos.ld
	ld -m elf_i386 -r -o $(BUILD)/c/basic/all.o $(CRT0) $(BASIC_OBJ)
	ld $(LDFLAGS_C) -o $@ $(BUILD)/c/basic/all.o $(LIBC_IMP)
	@if objdump -d $@ | grep -E -w -q $(NOT386); then \
	    objdump -d $@ | grep -E -w $(NOT386) | head; \
	    echo "$@: команды новее 386"; rm -f $@; exit 1; fi

$(BUILD)/c/basrun.exe: $(BASRUN_OBJ) $(CRT0) $(LIBC_IMP) c/asmos.ld
	ld -m elf_i386 -r -o $(BUILD)/c/basic/basrun.all.o $(CRT0) $(BASRUN_OBJ)
	ld $(LDFLAGS_C) -o $@ $(BUILD)/c/basic/basrun.all.o $(LIBC_IMP)
	@if objdump -d $@ | grep -E -w -q $(NOT386); then \
	    objdump -d $@ | grep -E -w $(NOT386) | head; \
	    echo "$@: команды новее 386"; rm -f $@; exit 1; fi

$(BUILD)/c/%.exe: $(BUILD)/c/progs/%.o $(CRT0) $(LIBC_IMP) c/asmos.ld
	ld -m elf_i386 -r -o $(BUILD)/c/progs/$*.all.o $(CRT0) $<
	ld $(LDFLAGS_C) -o $@ $(BUILD)/c/progs/$*.all.o $(LIBC_IMP)
	@if objdump -d $@ | grep -E -w -q $(NOT386); then \
	    objdump -d $@ | grep -E -w $(NOT386) | head; \
	    echo "$@: команды новее 386"; rm -f $@; exit 1; fi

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
$(FILES): $(TESTFILES) $(LDR_BIN) $(KRN_BIN) $(USER_BIN) $(ULIB_DLL) $(LIBC_DLL) $(C_BIN) $(TCCROOT_STAMP) $(SAMPLES) $(BASIC_C) $(BASIC_H) $(BASIC_BAS) $(BASIC_TESTS) | $(DISK_IMG)
	mcopy -o -i $(FATVOL) $(LDR_BIN) ::LOADER.SYS
	mcopy -o -i $(FATVOL) $(KRN_BIN) ::KERNEL.SYS
	mcopy -o -i $(FATVOL) $(ULIB_DLL) ::USER.DLL
	mcopy -o -i $(FATVOL) $(LIBC_DLL) ::LIBC.DLL
	mmd -D s -i $(FATVOL) ::BIN 2>/dev/null || true
	for f in $(USER_BIN) $(C_BIN); do \
	    mcopy -o -i $(FATVOL) $$f ::BIN/$$(basename $$f | tr a-z A-Z); \
	done
	mmd -D s -i $(FATVOL) ::TCC ::TCC/INCLUDE ::TCC/INCLUDE/SYS ::TCC/LIB ::SRC 2>/dev/null || true
	mcopy -o -i $(FATVOL) $(TCCROOT)/include/*.h ::TCC/INCLUDE/
	mcopy -o -i $(FATVOL) $(TCCROOT)/include/sys/*.h ::TCC/INCLUDE/SYS/
	mcopy -o -i $(FATVOL) $(TCC_LIBS) ::TCC/LIB/
	mcopy -o -i $(FATVOL) $(SAMPLES) c/progs/*.c ::SRC/
	mmd -D s -i $(FATVOL) ::SRC/BASIC ::BAS 2>/dev/null || true
	mcopy -o -i $(FATVOL) $(BASIC_C) $(BASIC_H) ::SRC/BASIC/
	mcopy -o -i $(FATVOL) $(BASIC_BAS) ::BAS/
	mmd -D s -i $(FATVOL) ::SRC/BASIC/TESTS 2>/dev/null || true
	mcopy -o -i $(FATVOL) $(BASIC_TESTS) ::SRC/BASIC/TESTS/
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
TEST_TIMEOUT := 120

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
	mcopy -o -i $(FATVOL) $(ULIB_DLL) ::USER.DLL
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
SCHEMA_USED   := tools/schema/used.sh
ALL_ASM       := $(wildcard boot/*.asm boot/loader/*.asm kernel/*.asm user/*.asm ulib/*.asm c/lib/*.asm)

schema: $(SCHEMA_HTML)

# --- Пропорциональный шрифт (шаг 21) -----------------------------------------
# Исходник шрифта — массивы C в tools/pfont/font.h (как для AVR); ядро
# включает их перевод в NASM. Перевод хранится в проекте (kernel/pfont.inc.asm),
# поэтому обычной сборке awk-скрипт не нужен; после правки font.h — make pfont.
pfont:
	awk -f tools/pfont/font2asm.awk tools/pfont/font.h > kernel/pfont.inc.asm.tmp
	mv kernel/pfont.inc.asm.tmp kernel/pfont.inc.asm
	@echo "Шрифт: kernel/pfont.inc.asm"

# Ещё одна зависимость цели all (переменные схемы определены только здесь)
all: $(SCHEMA_DATA)

# Проверка схемы входит в обычную сборку (make): она занимает доли секунды,
# а разошедшаяся с кодом схема сразу останавливает сборку. Данные пишутся
# через временный файл: при ошибке старый результат не выглядит свежим.
# Метки ищутся с начала строки; ..@процедура.точка — якоря схемы (см.
# doc/schema.md): метки нулевой длины, которые не мешают локальным меткам.
# Смотрятся только файлы, которые входят в сборку (tools/schema/used.sh):
# никуда не подключённый *.inc.asm — например, оставшийся от прошлого шага —
# пропускается с предупреждением.
$(SCHEMA_DATA): $(SCHEMA_SRC) $(SCHEMA_AWK) $(SCHEMA_USED) $(ALL_ASM) | $(BUILD)
	grep -nH -E '^[.A-Za-z_][A-Za-z0-9_.@]*:' $$(sh $(SCHEMA_USED) $(ALL_ASM)) > $(SCHEMA_LABELS)
	awk -f $(SCHEMA_AWK) $(SCHEMA_LABELS) $(SCHEMA_SRC) > $@.tmp
	mv $@.tmp $@

$(SCHEMA_HTML): $(SCHEMA_DATA) $(SCHEMA_VIEWER)
	awk -v data=$(SCHEMA_DATA) \
	    '/\/\*SCHEMA_DATA\*\// { while ((getline l < data) > 0) print l; next } { print }' \
	    $(SCHEMA_VIEWER) > $@
	@echo "Схема готова: $@"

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
