; ============================================================================
;  AsmOS
;  kernel/argtest.inc.asm — самопроверка шага 28 (make test): память
;  64 МиБ, аргументы программ, SYS_FSTAT (его проверяют systest и files)
;
;  Подключается после proctest.inc.asm и пользуется его макросами
;  (ST_CHECK, ST_RUN) и подпрограммами.
; ============================================================================

; ST_RUN_ARGS "программа", "аргументы", код — запустить с аргументами,
; дождаться, сравнить код возврата
%macro ST_RUN_ARGS 3
        [section .rodata]
  %%name: db %1, 0
  %%args: db %3, 0
        __?SECT?__
        mov     esi, %%name
        mov     ebx, %%args
        call    st_run_args
        cmp     eax, %2
        ST_CHECK %strcat("run ", %1, " ", %3, ": exit code ", %str(%2))
%endmacro

; ST_ARG_STR адрес_у_программы, "ожидаемое" — строка в памяти процесса
; [st_arg_proc] по этому адресу равна ожидаемой (ZF = 1)
%macro ST_ARG_STR 2
        [section .rodata]
  %%exp:  db %2, 0
        __?SECT?__
        mov     eax, %1
        mov     edi, %%exp
        call    st_arg_streq
%endmacro

selftest_args:
        KPRINTF `Self-test: arguments, 64 MiB\n`

        ; --- Память: QEMU с -m 64M, свободно не меньше 60 МиБ ---
        mov     eax, [pmm_free_count]
        cmp     eax, 60 * 1024 / 4
        setae   al
        cmp     al, 1
        ST_CHECK "more than 60 MiB of free pages (QEMU -m 64M)"

        ; --- Процесс до первого запуска: строки и регистры ---
        ; Ядро не вытесняемое: созданный процесс не выполнится, пока
        ; процесс 0 не уснёт, — его кадр и стек можно рассмотреть
        mov     esi, st_arg_name
        mov     ebx, st_arg_line
        xor     eax, eax
        xor     edx, edx
        xor     ecx, ecx
        call    proc_spawn_args
        mov     [st_arg_pid], eax
        call    proc_find
        mov     [st_arg_proc], ebx
        mov     edi, [ebx + proc.kstack_top]
        sub     edi, int_frame_size     ; кадр прерывания нового процесса
        mov     [st_arg_frame], edi
        ; «args» (5 байт с нулём) под « a  "b c" » (10 байт с нулём)
        cmp     dword [edi + int_frame.ecx], USER_STACK_TOP - 10
        ST_CHECK "entry ECX -> arguments at the top of the stack"
        cmp     dword [edi + int_frame.ebx], USER_STACK_TOP - 10 - 5
        ST_CHECK "entry EBX -> program name below them"
        cmp     dword [edi + int_frame.user_esp], USER_STACK_TOP - 16
        ST_CHECK "entry ESP below the strings, multiple of 16"
        mov     edi, [st_arg_frame]
        ST_ARG_STR [edi + int_frame.ecx], ` a  "b c"`
        ST_CHECK "argument string copied as is"
        mov     edi, [st_arg_frame]
        ST_ARG_STR [edi + int_frame.ebx], "args"
        ST_CHECK "program name copied as given"
        mov     eax, [st_arg_pid]
        call    proc_wait               ; теперь пусть выполнится
        cmp     eax, 2
        ST_CHECK "that process: args counted 2 words"

        ; --- Без аргументов: пустая строка, а не 0 ---
        mov     esi, st_arg_name
        xor     ebx, ebx
        xor     eax, eax
        xor     edx, edx
        xor     ecx, ecx
        call    proc_spawn_args
        mov     [st_arg_pid], eax
        call    proc_find
        mov     [st_arg_proc], ebx
        mov     edi, [ebx + proc.kstack_top]
        sub     edi, int_frame_size
        cmp     dword [edi + int_frame.ecx], USER_STACK_TOP - 1
        ST_CHECK "no arguments: ECX -> empty string"
        mov     eax, [st_arg_pid]
        call    proc_wait
        test    eax, eax
        ST_CHECK "no arguments: args counted 0 words"

        ; --- Слишком длинная строка в ядре обрезается до 1023 байт ---
        mov     edi, st_arg_long
        mov     ecx, SPAWN_ARGS_MAX + 100
        mov     al, 'x'
        rep     stosb
        mov     byte [edi], 0
        mov     esi, st_arg_name
        mov     ebx, st_arg_long
        xor     eax, eax
        xor     edx, edx
        xor     ecx, ecx
        call    proc_spawn_args
        mov     [st_arg_pid], eax
        call    proc_find
        mov     edi, [ebx + proc.kstack_top]
        sub     edi, int_frame_size
        cmp     dword [edi + int_frame.ecx], USER_STACK_TOP - SPAWN_ARGS_MAX
        ST_CHECK "kernel caller: argument string cut to 1023 bytes"
        mov     eax, [st_arg_pid]
        call    proc_wait
        cmp     eax, 1                  ; одно слово (обрезанное до 255)
        ST_CHECK "the long string is one word"

        ; --- Разбор слов (arg_next в args): код — число слов ---
        ST_RUN_ARGS "args", 3, "one two three"
        ST_RUN_ARGS "args", 3, `  tab\tand  spaces  `
        ST_RUN_ARGS "args", 1, `"one word with spaces"`
        ST_RUN_ARGS "args", 3, `a "" b`           ; "" — пустое слово
        ST_RUN_ARGS "args", 1, `x"y z"w`          ; кавычки внутри слова
        ST_RUN_ARGS "args", 2, `\\"q a\\"`        ; \" — кавычка как символ

        ; --- memhog: аргумент — МиБ; 40 есть только при 64 МиБ ---
        mov     eax, [pmm_free_count]
        mov     [st_arg_free0], eax
        ST_RUN_ARGS "memhog", 0, "40"
        ST_RUN_ARGS "memhog", 1, "100"          ; не хватит — код 1
        ST_RUN_ARGS "memhog", 6, "lots"         ; не число
        mov     eax, [pmm_free_count]
        cmp     eax, [st_arg_free0]
        ST_CHECK "memhog 40 / 100: all pages returned"
        ret

; st_run_args: ESI -> имя, EBX -> аргументы. EAX = код возврата
; (0xDEADDEAD — не запустилась)
st_run_args:
        xor     eax, eax
        xor     edx, edx
        xor     ecx, ecx
        call    proc_spawn_args
        jc      .fail
        call    proc_wait
        ret
.fail:
        mov     eax, 0xDEADDEAD
        ret

; st_arg_streq: EAX = адрес в пространстве процесса [st_arg_proc],
; EDI -> ожидаемая строка. ZF = 1 — совпадает (строка — в одной странице)
st_arg_streq:
        push    ebx
        mov     ebx, [st_arg_proc]
        mov     ebx, [ebx + proc.page_dir]
        call    vmm_translate           ; EDX = физический (= адрес ядра)
        jc      .no
        mov     esi, edx
        call    kstrcmp                 ; ZF = 1 — равны
        pop     ebx
        ret
.no:
        or      esp, esp                ; ZF = 0
        pop     ebx
        ret

        section .rodata
st_arg_name     db 'args', 0
st_arg_line     db ' a  "b c"', 0

        section .bss
        alignb  4
st_arg_pid      resd 1
st_arg_proc     resd 1
st_arg_frame    resd 1
st_arg_free0    resd 1
st_arg_long     resb SPAWN_ARGS_MAX + 101

        section .text
