; ============================================================================
;  AsmOS — шаг 04
;  kernel/kernel.asm — заглушка ядра (файл KERNEL.SYS)
;
;  Процессор : Intel 80386
;  Режим     : 32-битный защищённый режим, плоская модель памяти
;  Адрес     : собрано для работы с 0x00100000 (1 МиБ)
;
;  Первый код, который выполняется в защищённом режиме. Заглушка проверяет
;  всё, что ей передал загрузчик, и печатает отчёт:
;    - режим процессора (регистр CR0);
;    - сигнатуру в EAX и структуру boot_info по адресу из EBX;
;    - что образ скопирован на 1 МиБ без искажений (тестовый блок);
;    - что BSS обнулена.
;
;  BIOS в защищённом режиме недоступен: его код рассчитан на реальный
;  режим. Поэтому текст выводится прямо в видеопамять 0xB8000.
;  Подпрограммы вывода здесь ВРЕМЕННЫЕ и минимальные; настоящий драйвер
;  консоли появится на шаге 05.
;
;  Состояние на входе — см. include/boot_proto.inc.asm.
; ============================================================================

%include "x86.inc.asm"
%include "boot_proto.inc.asm"

        cpu     386
        bits    32
        org     KERNEL_LOAD_ADDR

; Временный тестовый блок (см. конец файла)
TEST_KB         equ 96
TEST_MAGIC      equ 0x4B000000

; Текстовый экран
VGA_TEXT        equ 0xB8000
SCREEN_COLS     equ 80
SCREEN_ROWS     equ 25
ATTR_NORMAL     equ 0x07                ; светло-серый на чёрном
ATTR_TITLE      equ 0x0F                ; белый
ATTR_OK         equ 0x0A                ; светло-зелёный
ATTR_FAIL       equ 0x0C                ; светло-красный

; Положение курсора BIOS (область данных BIOS, страница 0)
BDA_CURSOR_COL  equ 0x450
BDA_CURSOR_ROW  equ 0x451

; Регистры контроллера ЭЛТ (CRTC) видеоадаптера
CRTC_INDEX      equ 0x3D4
CRTC_DATA       equ 0x3D5
CRTC_CURSOR_HI  equ 0x0E                ; позиция курсора, старший байт
CRTC_CURSOR_LO  equ 0x0F                ; позиция курсора, младший байт

; ============================================================================
;  Заголовок ядра. Его читает и проверяет загрузчик.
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
        mov     [boot_magic], eax       ; сохраняем, пока не испортили
        mov     [boot_info_ptr], ebx

        call    con_init

        mov     byte [con_attr], ATTR_TITLE
        mov     esi, msg_title
        call    con_puts
        mov     byte [con_attr], ATTR_NORMAL

; --- Режим процессора ---
        mov     esi, msg_mode
        call    con_puts
        mov     eax, cr0
        call    con_hex32
        mov     esi, msg_mode_pe
        test    eax, CR0_PE
        jnz     .mode_ok
        mov     esi, msg_mode_real      ; сюда попасть невозможно: без PE
.mode_ok:                               ; этот код просто не выполнился бы
        call    con_puts

; --- boot_info ---
        mov     esi, msg_bootinfo
        call    con_puts
        mov     eax, [boot_info_ptr]
        call    con_hex32
        cmp     dword [boot_magic], BOOT_INFO_MAGIC
        jne     .bad_bootinfo
        mov     ebx, [boot_info_ptr]
        cmp     dword [ebx + boot_info.magic], BOOT_INFO_MAGIC
        jne     .bad_bootinfo
        call    print_ok
        jmp     .memory
.bad_bootinfo:
        call    print_fail
        jmp     halt

; --- Память по данным загрузчика ---
.memory:
        mov     esi, msg_memory
        call    con_puts
        mov     eax, [ebx + boot_info.ext_mem_kb]
        call    con_dec
        mov     esi, msg_memory_kb
        call    con_puts
        mov     eax, [ebx + boot_info.mmap_count]
        call    con_dec
        mov     esi, msg_memory_regions
        call    con_puts

; --- Образ ядра на своём месте ---
        mov     esi, msg_image
        call    con_puts
        mov     eax, kernel_hdr
        call    con_hex32
        mov     al, '-'
        call    con_putc
        mov     eax, image_end
        call    con_hex32
        mov     esi, test_data          ; проверяем тестовый блок: каждое
        mov     eax, TEST_MAGIC         ; двойное слово = TEST_MAGIC + i
        mov     ecx, TEST_KB * 1024 / 4
.check_image:
        cmp     [esi], eax
        jne     .image_bad
        add     esi, 4
        inc     eax
        loop    .check_image
        call    print_ok
        jmp     .bss
.image_bad:
        call    print_fail

; --- BSS обнулена ---
.bss:
        mov     esi, msg_bss
        call    con_puts
        mov     eax, image_end
        call    con_hex32
        mov     al, '-'
        call    con_putc
        mov     eax, bss_end
        call    con_hex32
        mov     edi, bss_probe          ; область BSS, которую никто ещё
        mov     ecx, BSS_PROBE_SIZE / 4 ; не трогал
        xor     eax, eax
        repe    scasd
        jne     .bss_bad
        call    print_ok
        jmp     halt
.bss_bad:
        call    print_fail

halt:
        mov     esi, msg_halted
        call    con_puts
.stop:
        cli
        hlt
        jmp     .stop

; print_ok / print_fail — вывести «OK» или «FAILED» цветом и перевести строку
print_ok:
        mov     esi, msg_ok
        mov     byte [con_attr], ATTR_OK
        jmp     print_status
print_fail:
        mov     esi, msg_fail
        mov     byte [con_attr], ATTR_FAIL
print_status:
        call    con_puts
        mov     byte [con_attr], ATTR_NORMAL
        mov     al, 10
        jmp     con_putc

; ============================================================================
;  ВРЕМЕННЫЙ вывод на экран (до шага 05)
;
;  Текстовый режим 80x25: видеопамять 0xB8000, на каждую позицию экрана
;  два байта — код символа и атрибут (цвет фона в старшей тетраде, цвет
;  символа в младшей). Позиция (строка, столбец) лежит по адресу
;  0xB8000 + (строка * 80 + столбец) * 2.
; ============================================================================

; con_init — продолжить вывод с того места, где BIOS оставил курсор
con_init:
        movzx   eax, byte [BDA_CURSOR_ROW]
        mov     [con_row], eax
        movzx   eax, byte [BDA_CURSOR_COL]
        mov     [con_col], eax
        mov     byte [con_attr], ATTR_NORMAL
        ret

; con_puts — вывести строку. Вход: ESI -> строка с нулём на конце
con_puts:
        push    eax
        push    esi
.next:
        lodsb
        test    al, al
        jz      .done
        call    con_putc
        jmp     .next
.done:
        call    con_update_cursor
        pop     esi
        pop     eax
        ret

; con_putc — вывести символ. Вход: AL = символ (10 — перевод строки)
con_putc:
        pushad
        cmp     al, 10
        je      .newline

        mov     edi, [con_row]
        imul    edi, SCREEN_COLS
        add     edi, [con_col]
        mov     ah, [con_attr]
        mov     [VGA_TEXT + edi * 2], ax
        inc     dword [con_col]
        cmp     dword [con_col], SCREEN_COLS
        jb      .done

.newline:
        mov     dword [con_col], 0
        inc     dword [con_row]
        cmp     dword [con_row], SCREEN_ROWS
        jb      .done

        ; Прокрутка: строки 1..24 сдвигаются на место 0..23,
        ; последняя строка заполняется пробелами
        mov     esi, VGA_TEXT + SCREEN_COLS * 2
        mov     edi, VGA_TEXT
        mov     ecx, (SCREEN_ROWS - 1) * SCREEN_COLS * 2 / 4
        rep     movsd
        mov     ax, (ATTR_NORMAL << 8) | ' '
        mov     ecx, SCREEN_COLS
        rep     stosw
        mov     dword [con_row], SCREEN_ROWS - 1
.done:
        popad
        ret

; con_update_cursor — передвинуть мигающий курсор на текущую позицию.
; Курсор рисует сам видеоадаптер: его положение (номер символа от начала
; экрана) записывается в регистры 0Eh и 0Fh контроллера ЭЛТ (CRTC).
; Обращение к регистру CRTC — два шага: номер регистра в порт 3D4h,
; значение в порт 3D5h.
con_update_cursor:
        pushad
        mov     ebx, [con_row]
        imul    ebx, SCREEN_COLS
        add     ebx, [con_col]
        mov     dx, CRTC_INDEX
        mov     al, CRTC_CURSOR_LO
        out     dx, al
        inc     dx
        mov     al, bl
        out     dx, al
        dec     dx
        mov     al, CRTC_CURSOR_HI
        out     dx, al
        inc     dx
        mov     al, bh
        out     dx, al
        popad
        ret

; con_hex32 — вывести EAX восемью шестнадцатеричными цифрами
con_hex32:
        pushad
        mov     ecx, 8
.digit:
        rol     eax, 4                  ; старшая тетрада -> младшая
        push    eax
        and     al, 0x0F
        add     al, '0'
        cmp     al, '9'
        jbe     .out
        add     al, 'A' - '9' - 1
.out:
        call    con_putc
        pop     eax
        loop    .digit
        popad
        ret

; con_dec — вывести EAX десятичным числом
con_dec:
        pushad
        mov     ebx, 10
        xor     ecx, ecx
.divide:
        xor     edx, edx
        div     ebx
        push    edx
        inc     ecx
        test    eax, eax
        jnz     .divide
.output:
        pop     eax
        add     al, '0'
        call    con_putc
        loop    .output
        popad
        ret

; ============================================================================
;  Данные (только константы: всё изменяемое лежит в BSS, чтобы образ
;  в памяти оставался побайтно равен файлу — это проверяет make check)
; ============================================================================
msg_title       db 10, 'AsmOS kernel', 10, 0
msg_mode        db '  CPU mode   : CR0 = ', 0
msg_mode_pe     db ', 32-bit protected mode', 10, 0
msg_mode_real   db ', real mode?!', 10, 0
msg_bootinfo    db '  boot info  : at ', 0
msg_memory      db '  memory     : ', 0
msg_memory_kb   db ' KB above 1 MB, ', 0
msg_memory_regions db ' regions in memory map', 10, 0
msg_image       db '  image      : ', 0
msg_bss         db '  BSS        : ', 0
msg_ok          db '  OK', 0
msg_fail        db '  FAILED', 0
msg_halted      db 'System halted.', 0

; ============================================================================
;  ВРЕМЕННЫЙ тестовый блок 96 КиБ: двойные слова TEST_MAGIC + i.
;  Загрузчик кладёт файл в буфер, а затем копирует на 1 МиБ; ядро
;  проверяет блок уже на новом месте. Будет удалён, когда ядро обрастёт
;  настоящим кодом.
; ============================================================================
        align   4
test_data:
%assign i 0
%rep TEST_KB * 1024 / 4
        dd      TEST_MAGIC + i
%assign i i + 1
%endrep

image_end:

; ============================================================================
;  BSS — в файл не входит. Загрузчик обнуляет её перед запуском ядра.
; ============================================================================
absolute image_end
        alignb  4
boot_magic      resd 1                  ; EAX при входе
boot_info_ptr   resd 1                  ; EBX при входе
con_row         resd 1                  ; позиция вывода
con_col         resd 1
con_attr        resb 1                  ; текущий атрибут символов

BSS_PROBE_SIZE  equ 1024
        alignb  4
bss_probe       resb BSS_PROBE_SIZE     ; не используется — только для
                                        ; проверки обнуления
        alignb  16
kernel_stack    resb 4096
kernel_stack_top:
bss_end:
