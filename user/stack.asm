; ============================================================================
;  AsmOS — user/stack.asm
;  Глубокая рекурсия: каждый уровень занимает 1 КиБ стека, 300 уровней —
;  300 КиБ. Ядро даёт программе одну страницу стека, остальные
;  отображаются по требованию в обработчике #PF.
;  Код возврата: 0 — сумма 1 + 2 + ... + 300 верна.
; ============================================================================
%include "lib.inc.asm"

DEPTH   equ 300

start:
        mov     ecx, DEPTH
        call    sum
..@user_stack.sum_check:
        cmp     eax, DEPTH * (DEPTH + 1) / 2
        jne     .bad
..@user_stack.ok:
        PRINT   `stack: 300 KiB of recursion ok\n`
        EXIT    0
.bad:
        EXIT    1

; sum: ECX = n -> EAX = 1 + ... + n; 1 КиБ локальных данных на уровень
sum:
        sub     esp, 1020
        mov     [esp], ecx              ; трогаем низ кадра
        xor     eax, eax
..@user_stack_sum.n_check:
        test    ecx, ecx
        jz      .done
..@user_stack_sum.recurse:
        dec     ecx
        call    sum
        add     eax, [esp]
.done:
        add     esp, 1020
        ret
        PE_END
