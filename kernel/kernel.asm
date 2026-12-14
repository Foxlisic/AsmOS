; ============================================================================
;  AsmOS — шаг 35
;  kernel/kernel.asm — ядро (файл KERNEL.SYS)
;
;  Процессор : Intel 80386
;  Режим     : 32-битный защищённый режим, плоская модель памяти
;  Адрес     : собрано для работы с 0x00100000 (1 МиБ)
;
;  Состояние на входе — см. include/boot_proto.inc.asm.
;
;  Ядро состоит из главного файла и модулей kernel/*.inc.asm. Формат
;  -f bin не умеет компоновать отдельные объектные файлы, поэтому
;  модули подключаются через %include и собираются вместе.
;
;  Секции. Ядро разложено по трём секциям, как настоящие исполняемые
;  файлы:
;    .text    код и заголовок ядра;
;    .rodata  константы: строки, таблицы — после кода;
;    .bss     неинициализированные данные: в файл не попадают.
;  Каждый модуль сам переключается в нужную секцию, и NASM собирает
;  содержимое каждой секции вместе, в каком бы месте файла оно ни
;  встретилось. Изменяемых данных в образе нет: всё, что меняется,
;  живёт в .bss. Поэтому образ в памяти всегда равен файлу.
;
;  Ключи сборки (KERNELFLAGS в Makefile):
;    -DSELFTEST    выполнить самопроверку и сообщить итог QEMU (make test)
;    -DDEBUGCON    дублировать вывод консоли в порт E9h (отладочная
;                  консоль QEMU/Bochs)
;    -DPANIC_TEST  вызвать kpanic в конце, чтобы посмотреть на отчёт
;    -DEXCEPTION_TEST=n  вызвать исключение n (0, 3, 6, 13, 14) или
;                  прерывание без обработчика (48), чтобы увидеть отчёт
; ============================================================================

%include "x86.inc.asm"
%include "boot_proto.inc.asm"
%include "keys.inc.asm"
%include "fat16.inc.asm"
%include "syscall.inc.asm"
%include "pe.inc.asm"
%include "ui.inc.asm"

        cpu     386
        bits    32
        org     KERNEL_LOAD_ADDR

; Порядок секций в файле и в памяти: .text, .rodata, .imgend (одна
; метка — конец образа), .bss. Образа библиотеки USER в ядре больше нет:
; с шага 31 это файл /USER.DLL (kernel/dll.inc.asm)
        section .text
        section .rodata progbits follows=.text align=4
        section .imgend progbits follows=.rodata align=4
        section .bss    nobits   follows=.imgend align=16

%include "kernel/macros.inc.asm"

KERNEL_STACK_SIZE   equ 8192

        section .text

; ============================================================================
;  Заголовок ядра — первые байты файла. Его читает и проверяет загрузчик.
; ============================================================================
kernel_hdr:
        istruc kernel_header
            at kernel_header.magic,       dd KERNEL_MAGIC
            at kernel_header.version,     dw KERNEL_HDR_VERSION
            at kernel_header.header_size, dw kernel_header_size
            at kernel_header.load_addr,   dd KERNEL_LOAD_ADDR
            at kernel_header.entry,       dd kernel_entry
            at kernel_header.image_end,   dd image_end
            at kernel_header.bss_end,     dd bss_end
        iend

; ============================================================================
;  Точка входа
; ============================================================================
kernel_entry:
        mov     esp, kernel_stack_top   ; первым делом — свой стек
        cld                             ; соглашение ядра: DF = 0 всегда
        mov     [boot_magic], eax
        mov     [boot_info_ptr], ebx

        call    con_init                ; после этого работает kprintf
                                        ; и kpanic

        ; Нас запустил наш загрузчик?
..@kernel.loader_magic:
        cmp     dword [boot_magic], BOOT_INFO_MAGIC
        je      .magic_ok
..@kernel.bad_magic:
        KPANIC  `Kernel was not started by the AsmOS loader (EAX=%08X)`, \
                dword [boot_magic]
.magic_ok:
        mov     ebx, [boot_info_ptr]
        cmp     dword [ebx + boot_info.magic], BOOT_INFO_MAGIC
        je      .boot_info_ok
..@kernel.bad_boot_info:
        KPANIC  `Invalid boot_info structure at %p`, ebx
.boot_info_ok:

        ; --- boot_info и карта памяти лежат в странице 0 (0x500, 0x600).
        ;     Страница 0 после включения страниц не отображается, поэтому
        ;     забираем их к себе в BSS ---
        call    copy_boot_info          ; boot_info_ptr -> копия
        mov     ebx, [boot_info_ptr]

        ; --- Физическая память: битовая карта страниц за ядром ---
        call    pmm_init                ; EBX -> boot_info

        ; --- Таблицы дескрипторов и прерывания ---
        call    gdt_init                ; своя GDT вместо загрузчиковой
        call    idt_init                ; 256 шлюзов на isr_stub_N
        call    pic_init                ; IRQ 0..15 -> векторы 20h..2Fh

        call    timer_init              ; 8254: IRQ 0, 100 Гц
        call    kbd_init                ; 8042: IRQ 1

        ; --- Страничная организация. После неё страница 0 с областью
        ;     данных BIOS недоступна: драйверы, читающие BDA (консоль,
        ;     клавиатура), инициализируются раньше ---
        call    paging_init

        ; --- Куча ядра: kmalloc / kfree ---
        call    kheap_init

        ; --- VGA: регистры, оставленные BIOS, и шрифт из плоскости 2 ---
        call    vga_init

        ; --- Процессы: процесс 0 (ядро), планировщик на таймере,
        ;     INT 80h и обработчик страничных ошибок. До STI и до
        ;     первого ожидания: event_wait уже усыпляет процесс ---
        call    sched_init
        call    syscall_init

..@kernel.irq_on:
        call    nmi_enable
        sti                             ; с этого момента прерывания идут

        ; --- Диски: опрос IDENTIFY ждёт по тикам таймера, поэтому —
        ;     после STI ---
        call    ata_init

        ; --- Мышь PS/2: второй порт 8042, IRQ 12 (ответы ждёт по таймеру) ---
        call    mouse_init

        ; --- Файловая система: загрузочный раздел FAT16 ---
        call    fs_init

..@kernel.selftest:
%ifdef SELFTEST
        call    selftest
        call    selftest_exit           ; в QEMU с isa-debug-exit сюда
%endif                                  ; уже не вернёмся

..@kernel.sysinfo:
        call    print_system_info

%ifdef PANIC_TEST
        KPANIC  `Test panic (built with -DPANIC_TEST), value %p`, 0x12345678
%endif
%ifdef EXCEPTION_TEST
        call    exception_test
%endif

; ----------------------------------------------------------------------------
;  Дальше — монитор ядра: командная строка для проверки драйверов.
;  Он ждёт клавиш на HLT, так что процессор в простое спит.
; ----------------------------------------------------------------------------
        jmp     monitor

%ifdef EXCEPTION_TEST
; ----------------------------------------------------------------------------
;  exception_test — намеренно вызвать исключение (только для проверки)
; ----------------------------------------------------------------------------
exception_test:
        KPRINTF `\nTriggering exception test %u...\n`, EXCEPTION_TEST
  %if EXCEPTION_TEST == 0
        xor     edx, edx                ; #DE: деление на ноль
        mov     eax, 1
        xor     ecx, ecx
        div     ecx
  %elif EXCEPTION_TEST == 3
        int3                            ; #BP: точка останова
  %elif EXCEPTION_TEST == 6
        db      0x0F, 0x0B              ; #UD: UD2 — заведомо неверный код
  %elif EXCEPTION_TEST == 13
        mov     ax, SELECTOR(5, 0)      ; #GP: селектор 0x28 — первый
        mov     ds, ax                  ; за концом GDT (5 дескрипторов)
  %elif EXCEPTION_TEST == 14
        xor     ebx, ebx                ; #PF: запись по нулевому указателю
        mov     [ebx], al
  %elif EXCEPTION_TEST == 48
        int     0x30                    ; прерывание без обработчика
  %else
    %error "EXCEPTION_TEST: поддерживаются 0, 3, 6, 13, 14, 48"
  %endif
        ret
%endif

; ============================================================================
;  copy_boot_info — скопировать boot_info и карту памяти в BSS ядра
;  Вход: [boot_info_ptr] -> boot_info от загрузчика
;  Выход: [boot_info_ptr] -> копия; mmap_addr копии -> копия карты
; ============================================================================
copy_boot_info:
        pushad
        mov     esi, [boot_info_ptr]
        mov     edi, boot_info_copy
        mov     ecx, boot_info_size
        call    kmemcpy
        mov     ecx, [edi + boot_info.mmap_count]
        cmp     ecx, MEMMAP_MAX         ; больше записей загрузчик не кладёт,
        jbe     .count_ok               ; но место под копию — ровно на
        mov     ecx, MEMMAP_MAX         ; MEMMAP_MAX
        mov     [edi + boot_info.mmap_count], ecx
.count_ok:
        imul    ecx, ecx, mmap_entry_size
        mov     esi, [edi + boot_info.mmap_addr]
        mov     dword [edi + boot_info.mmap_addr], mmap_copy
        mov     edi, mmap_copy
        call    kmemcpy
        mov     dword [boot_info_ptr], boot_info_copy
        popad
        ret

; ============================================================================
;  print_system_info — что ядро знает о машине (из boot_info)
; ============================================================================
print_system_info:
        pushad
        mov     ebx, [boot_info_ptr]

        mov     al, ATTR(COLOR_WHITE, COLOR_BLACK)
        call    con_set_attr
        KPRINTF `\nAsmOS kernel\n`
        mov     al, ATTR_DEFAULT
        call    con_set_attr

        ; Консоль
        mov     eax, str_color
        cmp     byte [con_mono], 0
        je      .console
        mov     eax, str_mono
.console:
        KPRINTF `  console    : %s %ux%u, video memory at %p\n`, \
                eax, dword [con_cols], dword [con_rows], dword [con_vram]

        ; Процессор, A20, память
        movzx   eax, byte [ebx + boot_info.cpu]
        mov     edx, str_unknown
        cmp     eax, CPU_386
        jb      .cpu
        cmp     eax, CPU_486
        ja      .cpu
        mov     edx, [cpu_names - CPU_386 * 4 + eax * 4]
.cpu:
        KPRINTF `  CPU        : %s\n`, edx
        mov     edx, str_fpu_none
        cmp     byte [fpu_present], 0
        je      .fpu
        mov     edx, str_fpu_387
.fpu:
        KPRINTF `  FPU        : %s\n`, edx

        movzx   eax, byte [ebx + boot_info.a20_method]
        cmp     eax, A20_FAST
        jbe     .a20
        xor     eax, eax
.a20:
        mov     eax, [a20_names + eax * 4]
        KPRINTF `  A20 line   : %s\n`, eax

        KPRINTF `  memory     : %u KB conventional, %u KB extended\n`, \
                dword [ebx + boot_info.low_mem_kb], \
                dword [ebx + boot_info.ext_mem_kb]

        ; Карта памяти
        movzx   eax, byte [ebx + boot_info.mem_method]
        cmp     eax, MEM_88
        jbe     .mem
        xor     eax, eax
.mem:
        mov     eax, [mem_names + eax * 4]
        KPRINTF `  memory map : %s, %u entries\n`, \
                eax, dword [ebx + boot_info.mmap_count]
        KPRINTF `      base              length            type\n`

        mov     esi, [ebx + boot_info.mmap_addr]
        mov     ecx, [ebx + boot_info.mmap_count]
        jecxz   .kernel
.entry:
        mov     eax, [esi + mmap_entry.type]
        cmp     eax, MMAP_BAD
        jbe     .type
        xor     eax, eax
.type:
        mov     eax, [mmap_type_names + eax * 4]
        KPRINTF `      %08X%08X  %08X%08X  %s\n`, \
                dword [esi + mmap_entry.base_hi], \
                dword [esi + mmap_entry.base_lo], \
                dword [esi + mmap_entry.length_hi], \
                dword [esi + mmap_entry.length_lo], eax
        add     esi, mmap_entry_size
        loop    .entry

        ; Само ядро
.kernel:
        mov     eax, bss_end - KERNEL_LOAD_ADDR + 1023
        shr     eax, 10                 ; КиБ с округлением вверх
        KPRINTF `  kernel     : image %p-%p, BSS up to %p, %u KB in total\n`, \
                KERNEL_LOAD_ADDR, image_end, bss_end, eax

        ; Физическая память
        mov     eax, [pmm_free_count]
        shl     eax, 2                  ; кадр = 4 КиБ
        mov     edx, [pmm_usable_frames]
        shl     edx, 2
        mov     ecx, [pmm_bitmap_dwords]
        shl     ecx, 2                  ; байт
        KPRINTF `  pages      : %u of %u KB free, bitmap %u bytes at %p\n`, \
                eax, edx, ecx, dword [pmm_bitmap]

        ; Страничная организация
        mov     eax, str_wp_on
        cmp     byte [paging_wp], 0
        jne     .wp
        mov     eax, str_wp_off
.wp:
        KPRINTF `  paging     : directory at %p, 0x1000-%p identity mapped\n`, \
                dword [kernel_page_dir], dword [paging_identity_end]
        KPRINTF `               page 0 unmapped, kernel code read-only %s\n`, eax

        ; Куча
        mov     eax, [heap_end]
        sub     eax, KHEAP_START
        shr     eax, 10
        KPRINTF `  heap       : at %p, %u KB mapped, grows up to %u MB\n`, \
                KHEAP_START, eax, (KHEAP_END - KHEAP_START) >> 20

        ; Диски
        xor     ecx, ecx                ; без отметки текущего
        call    print_disks

        ; Том
        cmp     byte [fs_mounted], 0
        je      .no_volume
        call    fs_free_clusters
        imul    eax, [fs_cluster_bytes]
        shr     eax, 10
        mov     ecx, [fs_cluster_bytes]
        shr     ecx, 10
        mov     edx, [fs_clusters]
        imul    edx, ecx
        KPRINTF `  volume     : %s, FAT16, %u KB clusters, %u of %u KB free\n`, \
                fs_label, ecx, eax, edx
        jmp     .volume_done
.no_volume:
        KPRINTF `  volume     : not mounted\n`
.volume_done:

        ; Палитра: 16 цветов символов
        KPRINTF `  colors     : `
        xor     ecx, ecx
.color:
        mov     al, cl                  ; цвет символа = номер, фон чёрный;
        test    al, al                  ; чёрный на чёрном не виден —
        jnz     .color_attr             ; ему серый фон
        mov     al, ATTR(COLOR_BLACK, COLOR_LIGHT_GRAY)
.color_attr:
        call    con_set_attr
        KPRINTF `%X`, ecx
        inc     ecx
        cmp     ecx, 16
        jb      .color
        mov     al, ATTR_DEFAULT
        call    con_set_attr
        KPRINTF `\n`

        ; Таблицы ядра и устройства
        KPRINTF `  GDT        : %u descriptors at %p, TSS at %p (only for ESP0)\n`, GDT_ENTRIES, gdt_table, tss
        KPRINTF `  IDT        : %u gates at %p, IRQ 0-15 at vectors 0x%02X-0x%02X\n`, \
                IDT_ENTRIES, idt, IRQ_BASE, IRQ_BASE + IRQ_COUNT - 1
        KPRINTF `  timer      : 8254 channel 0, %u Hz (divisor %u), IRQ %u\n`, \
                TIMER_HZ, TIMER_DIVISOR, IRQ_TIMER
        KPRINTF `  keyboard   : 8042, US layout, IRQ %u\n`, IRQ_KEYBOARD

        popad
        ret

; ============================================================================
;  Модули ядра
; ============================================================================
%include "kernel/console.inc.asm"
%include "kernel/printf.inc.asm"
%include "kernel/panic.inc.asm"
%include "kernel/string.inc.asm"
%include "kernel/gdt.inc.asm"
%include "kernel/idt.inc.asm"
%include "kernel/pic.inc.asm"
%include "kernel/timer.inc.asm"
%include "kernel/keyboard.inc.asm"
%include "kernel/pmm.inc.asm"
%include "kernel/paging.inc.asm"
%include "kernel/heap.inc.asm"
%include "kernel/event.inc.asm"
%include "kernel/ata.inc.asm"
%include "kernel/rtc.inc.asm"
%include "kernel/fat.inc.asm"
%include "kernel/fatw.inc.asm"
%include "kernel/fsck.inc.asm"
%include "kernel/sched.inc.asm"
%include "kernel/fpu.inc.asm"
%include "kernel/syscall.inc.asm"
%include "kernel/pipe.inc.asm"
%include "kernel/progs.inc.asm"
%include "kernel/exec.inc.asm"
%include "kernel/vga.inc.asm"
%include "kernel/mouse.inc.asm"
%include "kernel/canvas.inc.asm"
%include "kernel/pfont.inc.asm"
%include "kernel/wm.inc.asm"
%include "kernel/dll.inc.asm"
%include "kernel/monitor.inc.asm"
%include "kernel/membench.inc.asm"
%include "kernel/heaptest.inc.asm"
%include "kernel/disktest.inc.asm"
%include "kernel/fscmd.inc.asm"
%include "kernel/proccmd.inc.asm"
%include "kernel/vgacmd.inc.asm"
%include "kernel/mousecmd.inc.asm"
%include "kernel/wmcmd.inc.asm"
%ifdef SELFTEST
  %include "kernel/selftest.inc.asm"
  %include "kernel/proctest.inc.asm"
  %include "kernel/exectest.inc.asm"
  %include "kernel/fputest.inc.asm"
  %include "kernel/argtest.inc.asm"
  %include "kernel/ctest.inc.asm"
  %include "kernel/tcctest.inc.asm"
  %include "kernel/dlltest.inc.asm"
  %include "kernel/vgatest.inc.asm"
  %include "kernel/mousetest.inc.asm"
  %include "kernel/wmtest.inc.asm"
  %include "kernel/basictest.inc.asm"
%endif

; ============================================================================
;  Константы
; ============================================================================
        section .rodata
        align   4
cpu_names       dd str_cpu_386, str_cpu_486
a20_names       dd str_unknown, str_a20_already, str_a20_bios
                dd str_a20_kbc, str_a20_fast
mem_names       dd str_unknown, str_mem_e820, str_mem_e801, str_mem_88
mmap_type_names dd str_unknown, str_type_usable, str_type_reserved
                dd str_type_acpi, str_type_nvs, str_type_bad

str_unknown       db 'unknown', 0
str_color         db 'color', 0
str_mono          db 'monochrome', 0
str_cpu_386       db 'Intel 80386 (or compatible)', 0
str_cpu_486       db '486 or newer', 0
str_fpu_387       db '387-compatible, per-process state, lazy switching', 0
str_fpu_none      db 'none (FPU instructions terminate the program)', 0
str_a20_already   db 'was already on', 0
str_a20_bios      db 'enabled by BIOS INT 15h', 0
str_a20_kbc       db 'enabled by keyboard controller', 0
str_a20_fast      db 'enabled by port 92h', 0
str_mem_e820      db 'BIOS E820h', 0
str_mem_e801      db 'BIOS E801h', 0
str_mem_88        db 'BIOS 88h', 0
str_type_usable   db 'usable', 0
str_type_reserved db 'reserved', 0
str_type_acpi     db 'ACPI reclaimable', 0
str_type_nvs      db 'ACPI NVS', 0
str_type_bad      db 'bad memory', 0
str_wp_on         db '(CR0.WP on)', 0
str_wp_off        db '(386: no CR0.WP, ring 0 ignores it)', 0

; Конец образа — за последней секцией с содержимым
        section .imgend
image_end:

; ============================================================================
;  Неинициализированные данные
; ============================================================================
        section .bss
        alignb  4
boot_magic      resd 1                  ; EAX при входе
boot_info_ptr   resd 1                  ; EBX при входе, затем -> копия
boot_info_copy  resb boot_info_size     ; копии из страницы 0
        alignb  4
mmap_copy       resb MEMMAP_MAX * mmap_entry_size

        alignb  16
kernel_stack    resb KERNEL_STACK_SIZE
kernel_stack_top:

bss_end:
