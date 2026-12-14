; ============================================================================
;  AsmOS — user/args.asm
;  Аргументы командной строки (шаг 28): печатает имя, с которым программу
;  запустили, и каждое слово строки аргументов (arg_next — правила crt0:
;  пробелы делят, "..." — слово с пробелами, \" — кавычка).
;      > run args one "two three" 4
;      argv[0] = args
;      argv[1] = one
;      argv[2] = two three
;      argv[3] = 4
;  Код возврата — число аргументов (без argv[0]).
; ============================================================================
%include "lib.inc.asm"

ARG_MAX equ 256

start:
        mov     [argv0], ebx            ; EBX -> имя, ECX -> строка аргументов
        mov     ebp, ecx
        PRINT   `argv[0] = `
        mov     esi, [argv0]
        call    print
        PRINT   `\n`
        mov     esi, ebp
        xor     ebp, ebp                ; EBP = номер
.next:
        mov     edi, word_buf
        mov     ecx, ARG_MAX
        call    arg_next
        jc      .done
        inc     ebp
        PRINT   `argv[`
        mov     eax, ebp
        call    print_uint
        PRINT   `] = `
        push    esi
        mov     esi, word_buf
        call    print
        pop     esi
        PRINT   `\n`
        jmp     .next
.done:
        EXIT    ebp

        section .bss
argv0           resd 1
word_buf        resb ARG_MAX
        PE_END
