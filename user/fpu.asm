; ============================================================================
;  AsmOS — user/fpu.asm
;  Сопроцессор в программе (шаг 27): арифметика, режимы округления,
;  отмаскированное деление на ноль, синус, состояние FPU после сна.
;  Код возврата: 0 — все проверки прошли, иначе номер первой неудавшейся
;  (ищите CHECK n ниже).
; ============================================================================
%include "lib.inc.asm"

FPU_SW_ZE       equ 1 << 2              ; слово состояния: деление на ноль
CW_NEAREST      equ 0x037F              ; FNINIT: всё замаскировано, 64 бита
CW_CHOP         equ 0x0F7F              ; RC = 11 — к нулю
CW_UP           equ 0x0B7F              ; RC = 10 — вверх
CW_DOWN         equ 0x077F              ; RC = 01 — вниз

; CHECK n, ожидаемое — сравнить EAX, при несовпадении выйти с кодом n
%macro CHECK 2
        cmp     eax, %2
        je      %%ok
        mov     ebx, %1
        jmp     fail
  %%ok:
%endmacro

; ROUND слово, число -> EAX: округлить qword-число в заданном режиме
%macro ROUND 2
        mov     word [cw], %1
        fldcw   [cw]
        fld     qword [%2]
        fistp   dword [ival]
        mov     eax, [ival]
%endmacro

start:
        ; 1. Первая команда FPU: ядро даёт чистое состояние (FNINIT)
        fnstcw  [cw]
        movzx   eax, word [cw]
        CHECK   1, CW_NEAREST
        ; 2. π, округлённое до целого
        fldpi
        fistp   dword [ival]
        mov     eax, [ival]
        CHECK   2, 3
        ; 3. √2 · √2 · 10⁶ = 2000000
        fild    dword [two]
        fsqrt
        fmul    st0, st0
        fimul   dword [million]
        fistp   dword [ival]
        mov     eax, [ival]
        CHECK   3, 2000000
        ; 4. 1 + 2 + … + 100 в плавающей точке
        fldz
        mov     ecx, 100
.sum:
        mov     [ival], ecx
        fiadd   dword [ival]
        loop    .sum
        fistp   dword [ival]
        mov     eax, [ival]
        CHECK   4, 5050
        ; 5. 0,1 + 0,2 в double — ровно 3FD3333333333334h (а не 0,3)
        fld     qword [d_01]
        fadd    qword [d_02]
        fstp    qword [dval]
        mov     eax, [dval]
        CHECK   5, 0x33333334
        mov     eax, [dval + 4]
        CHECK   6, 0x3FD33333
        ; 7..10. Режимы округления (управляющее слово — своё у процесса)
        ROUND   CW_NEAREST, d_25
        CHECK   7, 2                    ; к ближайшему чётному
        ROUND   CW_CHOP, d_27
        CHECK   8, 2
        ROUND   CW_UP, d_21
        CHECK   9, 3
        ROUND   CW_DOWN, d_m21
        CHECK   10, -3
        mov     word [cw], CW_NEAREST
        fldcw   [cw]
        ; 11. Деление на ноль замаскировано: +∞ и флаг ZE, а не ошибка
        fnclex
        fld1
        fldz
        fdivp   st1, st0
        fstp    qword [dval]
        fnstsw  ax
        and     eax, FPU_SW_ZE
        CHECK   11, FPU_SW_ZE
        mov     eax, [dval + 4]
        or      eax, [dval]
        CHECK   12, 0x7FF00000          ; +∞: 7FF0000000000000h
        ; 13. sin(π/6) · 1000 = 500 (FSIN — команда 387)
        fldpi
        fidiv   dword [six]
        fsin
        fimul   dword [thousand]
        fistp   dword [ival]
        mov     eax, [ival]
        CHECK   13, 500
        ; 14. Значение в регистре FPU переживает сон: пока программа спит,
        ; работают другие (и ядро) — регистры FPU должны остаться её
        fld     qword [d_27]
        mov     ebx, 30
        SYSCALL SYS_SLEEP
        SYSCALL SYS_YIELD
        fmul    qword [d_27]            ; 2,7² · 100 = 729
        fimul   dword [hundred]
        fistp   dword [ival]
        mov     eax, [ival]
        CHECK   14, 729
        ; 15. Стек FPU пуст: всё снятое снято (тег-слово — все пустые)
        fnstenv [env]
        movzx   eax, word [env + 8]     ; тег-слово: 11b — пусто
        CHECK   15, 0xFFFF

        PRINT   `fpu: all checks passed\n`
        EXIT    0

fail:
        PRINT   `fpu: check failed: `
        mov     eax, ebx
        call    print_uint
        PRINT   `\n`
        EXIT    ebx

        section .data
        align   8
d_01            dq 0.1
d_02            dq 0.2
d_25            dq 2.5
d_27            dq 2.7
d_21            dq 2.1
d_m21           dq -2.1
two             dd 2
six             dd 6
hundred         dd 100
thousand        dd 1000
million         dd 1000000

        section .bss
        align   8
dval            resq 1
ival            resd 1
env             resb 28
cw              resw 1
        PE_END
