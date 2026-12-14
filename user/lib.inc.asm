; ============================================================================
;  AsmOS
;  user/lib.inc.asm — начало каждой программы и маленькая библиотека
;
;  Программа кольца 3 — файл PE32 (include/pe.inc.asm). Компоновщика нет:
;  заголовки MZ, PE и таблицу секций строит этот файл, а NASM в формате
;  -f bin раскладывает секции по смещениям в файле и адресам в памяти:
;
;    секция    в файле            в памяти (RVA)     права
;    .pehdr    0                  0 (база)           чтение
;    .text     с границы 512      со страницы        чтение, исполнение
;    .data     с границы 512      со страницы        чтение, запись
;    .bss      — (нет в файле)    со страницы        чтение, запись, нули
;
;  Как писать программу:
;
;      %include "lib.inc.asm"     ; первым: заголовки и библиотека
;      start:                     ; точка входа (секция .text)
;              ...
;              section .data      ; изменяемые данные
;      counter dd 0
;              section .bss       ; нули, в файле места не занимают
;      buffer  resb 4096
;              PE_END             ; последней строкой: конец секций
;
;  PE_END забыли — NASM сообщит о неизвестных метках pe_*_end.
;
;  У программы нет доступа ни к чему, кроме своей памяти: консоль,
;  клавиатура, файлы, время — только через системные вызовы (INT 80h,
;  include/syscall.inc.asm).
; ============================================================================

        bits    32
        cpu     386

%include "syscall.inc.asm"
%include "pe.inc.asm"
%include "ui.inc.asm"                   ; библиотека USER (шаг 23)

; --- Секции и их размещение ---------------------------------------------------
; start= / follows= — смещение в файле, align= — его выравнивание;
; vstart= / vfollows= — адрес в памяти, valign= — его выравнивание
        section .pehdr  progbits start=0 vstart=PE_IMAGE_BASE
        section .text   progbits follows=.pehdr align=PE_FILE_ALIGN \
                        vfollows=.pehdr valign=PE_SECTION_ALIGN
        section .data   progbits follows=.text align=PE_FILE_ALIGN \
                        vfollows=.text valign=PE_SECTION_ALIGN
        section .bss    nobits vfollows=.data valign=PE_SECTION_ALIGN
        sectalign off                   ; ALIGN/ALIGNB не трогают align= секций
        section .text
pe_text_begin:
        section .data
pe_data_begin:
        section .bss
pe_bss_begin:

; Размеры и адреса. NASM вычитает метки только одной секции, поэтому у
; каждой секции метка начала (pe_*_begin, ставится здесь) и конца (PE_END),
; а адреса секций считаются из размеров — так же, как их раскладывает NASM
; по vfollows/valign и follows/align
%define PE_ALIGN_UP(x, a) (((x) + (a) - 1) & ~((a) - 1))
%define PE_TEXT_VSIZE   (pe_text_end - pe_text_begin)
%define PE_TEXT_RAW     (pe_text_fend - pe_text_begin)
%define PE_DATA_VSIZE   (pe_data_end - pe_data_begin)
%define PE_DATA_RAW     (pe_data_fend - pe_data_begin)
%define PE_BSS_VSIZE    (pe_bss_end - pe_bss_begin)
%define PE_HDR_SIZE     PE_FILE_ALIGN   ; заголовки — первые 512 байт файла
%define PE_TEXT_RVA     PE_SECTION_ALIGN
%define PE_DATA_RVA     (PE_TEXT_RVA + PE_ALIGN_UP(PE_TEXT_VSIZE, PE_SECTION_ALIGN))
%define PE_BSS_RVA      (PE_DATA_RVA + PE_ALIGN_UP(PE_DATA_VSIZE, PE_SECTION_ALIGN))
%define PE_IMAGE_SIZE   (PE_BSS_RVA + PE_ALIGN_UP(PE_BSS_VSIZE, PE_SECTION_ALIGN))
%define PE_TEXT_FILE    PE_HDR_SIZE
%define PE_DATA_FILE    (PE_TEXT_FILE + PE_TEXT_RAW)

; PE_SECTION имя, RVA, размер в памяти, в файле, смещение, флаги
%macro PE_SECTION 6
        db      %1
        times   8 - %strlen(%1) db 0
        dd      %3, %2, %4
        dd      (%4 != 0) * (%5)        ; пустая в файле — смещение 0
        dd      0, 0                    ; релокации, номера строк
        dw      0, 0
        dd      %6
%endmacro

; --- Заголовки -----------------------------------------------------------------
        section .pehdr
pe_mz:
        ; IMAGE_DOS_HEADER: значимы MZ и e_lfanew; остальное — чтобы DOS
        ; загрузил и выполнил заглушку ниже
        dw      MZ_MAGIC
        dw      PE_HEADERS_OFFSET       ; e_cblp: байт в последней странице
        dw      1                       ; e_cp: страниц по 512 байт
        dw      0                       ; e_crlc: релокаций DOS нет
        dw      MZ_HEADER_SIZE / 16     ; e_cparhdr: заголовок в параграфах
        dw      0, 0xFFFF               ; e_minalloc, e_maxalloc
        dw      0, PE_HEADERS_OFFSET    ; e_ss, e_sp
        dw      0, 0, 0                 ; e_csum, e_ip, e_cs
        dw      MZ_HEADER_SIZE          ; e_lfarlc
        dw      0                       ; e_ovno
        times   MZ_LFANEW - ($ - pe_mz) db 0
        dd      PE_HEADERS_OFFSET       ; e_lfanew

        ; Заглушка DOS (16 бит): сообщение и выход с кодом 1
        bits    16
        push    cs
        pop     ds
        mov     dx, pe_dos_msg - pe_mz - MZ_HEADER_SIZE
        mov     ah, 9
        int     0x21
        mov     ax, 0x4C01
        int     0x21
pe_dos_msg:
        db      `This is an AsmOS program.\r\n$`
        bits    32
        times   PE_HEADERS_OFFSET - ($ - pe_mz) db 0

..@user_lib.pe_sig:
        ; «PE\0\0» и IMAGE_FILE_HEADER
        dd      PE_SIGNATURE
        dw      PE_MACHINE_I386
        dw      3                       ; секций: .text, .data, .bss
        dd      0                       ; время сборки: 0 — сборка воспроизводима
        dd      0, 0                    ; символов COFF нет
        dw      PE_OPT_SIZE
        dw      IMAGE_FILE_RELOCS_STRIPPED | IMAGE_FILE_EXECUTABLE_IMAGE | \
                IMAGE_FILE_LINE_NUMS_STRIPPED | IMAGE_FILE_LOCAL_SYMS_STRIPPED | \
                IMAGE_FILE_32BIT_MACHINE | IMAGE_FILE_DEBUG_STRIPPED

..@user_lib.optional:
        ; IMAGE_OPTIONAL_HEADER32
        dw      PE_OPT_MAGIC
        db      0, 0                    ; версия «компоновщика»
        dd      PE_TEXT_RAW
        dd      PE_DATA_RAW
        dd      PE_BSS_VSIZE
        dd      start - PE_IMAGE_BASE   ; точка входа — метка start
        dd      PE_TEXT_RVA
        dd      PE_DATA_RVA
        dd      PE_IMAGE_BASE
        dd      PE_SECTION_ALIGN
        dd      PE_FILE_ALIGN
        dw      0, 0, 0, 0              ; версии ОС и образа
        dw      4, 0                    ; версия подсистемы
        dd      0
        dd      PE_IMAGE_SIZE
        dd      PE_HDR_SIZE             ; заголовки и таблица секций
        dd      0                       ; контрольная сумма
        dw      PE_SUBSYSTEM_NATIVE
        dw      0
        dd      USER_STACK_MAX, PE_SECTION_ALIGN ; стек: предел, сразу
        dd      USER_HEAP_MAX, 0        ; куча: предел, сразу
        dd      0
        dd      PE_DIR_COUNT
        dd      0, 0                    ; экспорт
        dd      pe_import_rva, pe_import_size ; импорт (USE_USER, шаг 31)
        times   PE_DIR_COUNT - 2 dd 0, 0 ; остальные каталоги пусты

..@user_lib.sections:
        ; Таблица секций
        PE_SECTION ".text", PE_TEXT_RVA, PE_TEXT_VSIZE, \
                PE_TEXT_RAW, PE_TEXT_FILE, \
                IMAGE_SCN_CNT_CODE | IMAGE_SCN_MEM_EXECUTE | IMAGE_SCN_MEM_READ
        PE_SECTION ".data", PE_DATA_RVA, PE_DATA_VSIZE, \
                PE_DATA_RAW, PE_DATA_FILE, \
                IMAGE_SCN_CNT_INITIALIZED_DATA | IMAGE_SCN_MEM_READ | IMAGE_SCN_MEM_WRITE
        PE_SECTION ".bss", PE_BSS_RVA, PE_BSS_VSIZE, \
                0, 0, \
                IMAGE_SCN_CNT_UNINITIALIZED_DATA | IMAGE_SCN_MEM_READ | IMAGE_SCN_MEM_WRITE

..@user_lib.pe_end:
; PE_IMPORT_USER — таблица импорта USER.DLL (шаг 31), в секции .data:
; описатель, список функций (ILT), IAT — ячейки ui_<имя>, которые ядро
; заполняет адресами функций при запуске, — и строки «подсказка, имя»
%macro PE_UI_ILT 1-*
  %rep %0
        dd      pe_hn_%1 - PE_IMAGE_BASE
    %rotate 1
  %endrep
%endmacro
%macro PE_UI_IAT 1-*
  %rep %0
ui_%1:  dd      pe_hn_%1 - PE_IMAGE_BASE
    %rotate 1
  %endrep
%endmacro
%macro PE_UI_NAMES 1-*
  %rep %0
        align   2, db 0
pe_hn_%1:
        dw      0
        db      'ui_', %str(%1), 0
    %rotate 1
  %endrep
%endmacro
%macro PE_IMPORT_USER 0
        section .data
        align   4, db 0
pe_imports:
        dd      pe_user_ilt - PE_IMAGE_BASE, 0, 0
        dd      pe_user_dll - PE_IMAGE_BASE, pe_user_iat - PE_IMAGE_BASE
        dd      0, 0, 0, 0, 0           ; конец списка
pe_imports_end:
pe_user_ilt:
        PE_UI_ILT UI_FUNCS
        dd      0
pe_user_iat:
        PE_UI_IAT UI_FUNCS
        dd      0
        PE_UI_NAMES UI_FUNCS
pe_user_dll:
        db      'USER.DLL', 0
pe_import_rva   equ pe_imports - PE_IMAGE_BASE
pe_import_size  equ pe_imports_end - pe_imports
%endmacro

; PE_END — последняя строка программы: метки концов секций и выравнивание
; .text и .data в файле до FileAlignment
%macro PE_END 0
%ifdef USE_USER
        PE_IMPORT_USER
%else
pe_import_rva   equ 0
pe_import_size  equ 0
%endif
        section .text
pe_text_end:
        align   PE_FILE_ALIGN, db 0     ; в файле секция — до границы 512
pe_text_fend:
        section .data
pe_data_end:
        align   PE_FILE_ALIGN, db 0
pe_data_fend:
        section .bss
pe_bss_end:
%endmacro

        section .text

; SYSCALL номер — системный вызов (аргументы уже в EBX, ECX, ...)
%macro SYSCALL 1
        mov     eax, %1
        int     SYSCALL_VECTOR
%endmacro

; PRINT `текст` — вывести строку (регистры сохраняются)
%macro PRINT 1
        jmp     %%after
  %%str: db %1, 0
  %%after:
        push    esi
        mov     esi, %%str
        call    print
        pop     esi
%endmacro

; EXIT код
%macro EXIT 1
        mov     ebx, %1
        SYSCALL SYS_EXIT
%endmacro

; ----------------------------------------------------------------------------
;  print — вывести строку ASCIIZ на консоль
;  Вход: ESI -> строка. Регистры сохраняются.
; ----------------------------------------------------------------------------
print:
        pushad
        mov     edi, esi
        xor     al, al
        mov     ecx, -1
        repne   scasb
        not     ecx
        dec     ecx                     ; длина без нуля
..@user_print.write:
        mov     edx, ecx
        mov     ecx, esi
        mov     ebx, STDOUT
        SYSCALL SYS_WRITE
        popad
        ret

; ----------------------------------------------------------------------------
;  print_char — вывести символ AL. Регистры сохраняются.
; ----------------------------------------------------------------------------
print_char:
        pushad
        push    eax                     ; символ — в стек, это и есть буфер
        mov     ecx, esp
        mov     edx, 1
        mov     ebx, STDOUT
        SYSCALL SYS_WRITE
        pop     eax
        popad
        ret

; ----------------------------------------------------------------------------
;  print_uint — вывести EAX десятичным числом без знака. Регистры
;  сохраняются.
; ----------------------------------------------------------------------------
print_uint:
        pushad
        sub     esp, 12
        lea     edi, [esp + 11]
        mov     byte [edi], 0
        mov     ecx, 10
.digit:
        xor     edx, edx
        div     ecx
        add     dl, '0'
        dec     edi
        mov     [edi], dl
        test    eax, eax
        jnz     .digit
..@user_print_uint.print:
        mov     esi, edi
        call    print
        add     esp, 12
        popad
        ret

; ----------------------------------------------------------------------------
;  print_int — вывести EAX десятичным числом со знаком
; ----------------------------------------------------------------------------
print_int:
        push    eax
        test    eax, eax
        jns     .positive
        push    eax
        mov     al, '-'
        call    print_char
        pop     eax
        neg     eax
.positive:
        call    print_uint
        pop     eax
        ret

; ============================================================================
;  Аргументы (шаг 28)
;
;  При запуске EBX -> имя программы (как её запустили), ECX -> строка
;  аргументов: всё, что после имени («run prog a "b c"» — «a "b c"»).
;  Обе строки лежат на вершине стека программы — запомните указатели,
;  если регистры понадобятся. На слова строку делит arg_next; те же
;  правила будут у crt0 программ на Си:
;    - слова разделяются пробелами и табуляциями;
;    - "..." — часть слова с пробелами внутри; сами кавычки в слово не
;      входят (a"b c"d — одно слово «ab cd», "" — пустое слово);
;    - \" — кавычка в слове; остальные \ — обычные символы (пути).
; ============================================================================

; ----------------------------------------------------------------------------
;  arg_next — следующее слово строки аргументов
;  Вход: ESI -> где продолжить, EDI -> буфер, ECX = размер буфера (с нулём)
;  Выход: CF = 0 — слово в буфере (ASCIIZ, длинное — обрезано), EAX =
;         длина, ESI — за словом; CF = 1 — слов больше нет (EAX = 0).
;  Остальные регистры сохраняются.
; ----------------------------------------------------------------------------
arg_next:
        push    ecx
        push    edx
        push    edi
        dec     ecx                     ; место под нуль
        xor     edx, edx                ; EDX = длина слова
        xor     ah, ah                  ; AH = 1 — внутри кавычек
.skip:
        mov     al, [esi]
        cmp     al, ' '
        je      .blank
        cmp     al, 9
        jne     .start
.blank:
        inc     esi
        jmp     .skip
.start:
        test    al, al
        jz      .none
.char:
        mov     al, [esi]
        test    al, al
        jz      .end
        test    ah, ah
        jnz     .quoted
        cmp     al, ' '                 ; вне кавычек пробел — конец слова
        je      .end
        cmp     al, 9
        je      .end
.quoted:
        inc     esi
        cmp     al, '"'
        jne     .backslash
        xor     ah, 1                   ; кавычка: внутрь / наружу
        jmp     .char
.backslash:
        cmp     al, '\'
        jne     .store
        cmp     byte [esi], '"'
        jne     .store
        mov     al, '"'                 ; \" — кавычка как символ
        inc     esi
.store:
        cmp     edx, ecx
        jae     .char                   ; буфер полон: дальше — мимо
        stosb
        inc     edx
        jmp     .char
.end:
        mov     byte [edi], 0
        mov     eax, edx
        pop     edi
        pop     edx
        pop     ecx
        clc
        ret
.none:
        xor     eax, eax
        pop     edi
        pop     edx
        pop     ecx
        stc
        ret

; ----------------------------------------------------------------------------
;  parse_uint — десятичное число без знака из строки
;  Вход: ESI -> строка. Выход: CF = 0 — EAX = число (вся строка — цифры,
;  хотя бы одна, без переполнения); CF = 1 — не число. Регистры сохраняются.
; ----------------------------------------------------------------------------
parse_uint:
        push    ecx
        push    edx
        push    esi
        xor     eax, eax
        cmp     byte [esi], 0
        je      .bad
.digit:
        movzx   ecx, byte [esi]
        test    ecx, ecx
        jz      .ok
        sub     ecx, '0'
        cmp     ecx, 9
        ja      .bad
        mov     edx, 10
        mul     edx
        jc      .bad
        add     eax, ecx
        jc      .bad
        inc     esi
        jmp     .digit
.ok:
        pop     esi
        pop     edx
        pop     ecx
        clc
        ret
.bad:
        pop     esi
        pop     edx
        pop     ecx
        stc
        ret
