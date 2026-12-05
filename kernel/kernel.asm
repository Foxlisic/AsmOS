; ============================================================================
;  AsmOS — шаг 06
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
;    -DEXCEPTION_TEST=n  вызвать исключение n (0, 3, 6, 13) или
;                  прерывание без обработчика (48), чтобы увидеть отчёт
; ============================================================================

%include "x86.inc.asm"
%include "boot_proto.inc.asm"

        cpu     386
        bits    32
        org     KERNEL_LOAD_ADDR

; Порядок секций в файле и в памяти: .text, за ней .rodata, за ней .bss
        section .text
        section .rodata progbits follows=.text align=4
        section .bss    nobits   follows=.rodata align=16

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
        cmp     dword [boot_magic], BOOT_INFO_MAGIC
        je      .magic_ok
        KPANIC  `Kernel was not started by the AsmOS loader (EAX=%08X)`, \
                dword [boot_magic]
.magic_ok:
        mov     ebx, [boot_info_ptr]
        cmp     dword [ebx + boot_info.magic], BOOT_INFO_MAGIC
        je      .boot_info_ok
        KPANIC  `Invalid boot_info structure at %p`, ebx
.boot_info_ok:

        ; --- Таблицы дескрипторов и прерывания ---
        call    gdt_init                ; своя GDT вместо загрузчиковой
        call    idt_init                ; 256 шлюзов на isr_stub_N
        call    pic_init                ; IRQ 0..15 -> векторы 20h..2Fh

        mov     eax, IRQ_TIMER          ; первый обработчик аппаратного
        mov     edx, timer_irq          ; прерывания — счётчик тиков
        call    irq_set_handler
        call    pic_unmask

        call    nmi_enable
        sti                             ; с этого момента прерывания идут

%ifdef SELFTEST
        call    selftest
        call    selftest_exit           ; в QEMU с isa-debug-exit сюда
%endif                                  ; уже не вернёмся

        call    print_system_info

%ifdef PANIC_TEST
        KPANIC  `Test panic (built with -DPANIC_TEST), value %p`, 0x12345678
%endif
%ifdef EXCEPTION_TEST
        call    exception_test
%endif

; ----------------------------------------------------------------------------
;  Цикл простоя. HLT останавливает процессор до следующего прерывания;
;  проснувшись, обновляем счётчик тиков на экране, если он изменился.
;  Пока делать ядру больше нечего.
; ----------------------------------------------------------------------------
        KPRINTF `  timer      : IRQ 0 at vector 0x%02X, ticks: `, \
                IRQ_BASE + IRQ_TIMER
        mov     eax, [con_row]          ; запоминаем, где печатать счётчик
        mov     [ticks_row], eax
        mov     eax, [con_col]
        mov     [ticks_col], eax
.idle:
        hlt
        mov     eax, [timer_ticks]
        cmp     eax, [ticks_shown]
        je      .idle
        mov     [ticks_shown], eax
        mov     eax, [ticks_row]
        mov     edx, [ticks_col]
        call    con_set_cursor
        KPRINTF `%u`, dword [ticks_shown]
        jmp     .idle

; ----------------------------------------------------------------------------
;  timer_irq — обработчик IRQ 0 (системный таймер)
;  Таймер 8254 BIOS запрограммировал на ~18,2 прерывания в секунду.
;  Свою настройку таймера ядро получит на шаге 07.
; ----------------------------------------------------------------------------
IRQ_TIMER       equ 0

timer_irq:
        inc     dword [timer_ticks]
        ret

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
  %elif EXCEPTION_TEST == 48
        int     0x30                    ; прерывание без обработчика
  %else
    %error "EXCEPTION_TEST: поддерживаются 0, 3, 6, 13, 48"
  %endif
        ret
%endif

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

        ; Таблицы ядра
        KPRINTF `  GDT        : %u descriptors at %p\n`, GDT_ENTRIES, kernel_gdt
        KPRINTF `  IDT        : %u gates at %p, IRQ 0-15 at vectors 0x%02X-0x%02X\n`, \
                IDT_ENTRIES, idt, IRQ_BASE, IRQ_BASE + IRQ_COUNT - 1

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
%ifdef SELFTEST
  %include "kernel/selftest.inc.asm"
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

; Конец образа: последний байт последней секции с содержимым (.rodata).
; Эта метка должна стоять в самом конце файла, после всех модулей.
image_end:

; ============================================================================
;  Неинициализированные данные
; ============================================================================
        section .bss
        alignb  4
boot_magic      resd 1                  ; EAX при входе
boot_info_ptr   resd 1                  ; EBX при входе
timer_ticks     resd 1                  ; число прерываний таймера
ticks_shown     resd 1                  ; последнее показанное значение
ticks_row       resd 1                  ; где на экране счётчик
ticks_col       resd 1

        alignb  16
kernel_stack    resb KERNEL_STACK_SIZE
kernel_stack_top:

bss_end:
