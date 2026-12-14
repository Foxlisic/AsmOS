; ============================================================================
;  AsmOS — c/lib/crt0.asm: точка входа программы на Си (шаг 29)
;
;  Ядро запускает программу с EBX -> имя (как её запустили), ECX -> строка
;  аргументов (обе — на вершине стека), ESP кратен 16 (шаг 28). crt0
;  передаёт их __libc_start (c/lib/start.c): та делит строку на слова по
;  правилам arg_next (user/lib.inc.asm), вызывает main и exit.
; ============================================================================
        bits    32
        cpu     386

        global  _start
        extern  __libc_start

        section .text
_start:
        xor     ebp, ebp                ; конец цепочки кадров (для отладчика)
        and     esp, ~15                ; на всякий случай: ядро уже выровняло
        sub     esp, 8                  ; при CALL ESP кратен 16 (System V)
        push    ecx                     ; аргументы
        push    ebx                     ; имя
        call    __libc_start            ; не возвращается (exit)
.hang:
        jmp     .hang

        section .note.GNU-stack noalloc noexec nowrite progbits ; стек не исполняемый (для ld)
