; ============================================================================
;  AsmOS — user/fpuerr.asm
;  Неотмаскированная ошибка сопроцессора (шаг 27): программа снимает маску
;  деления на ноль и делит. Ошибка приходит по IRQ 13 (FERR#), ядро
;  завершает программу кодом 0x90 (EXIT_FAULT + #MF).
; ============================================================================
%include "lib.inc.asm"

start:
        PRINT   `fpuerr: unmasking zero divide and dividing by zero...\n`
        mov     word [cw], 0x037B       ; 037Fh без ZM (бит 2)
        fldcw   [cw]
        fld1
        fldz
..@user_fpu.divide:
        fdivp   st1, st0                ; ошибка — на этой или следующей
        fwait                           ; команде FPU (на 387 — на следующей)
        nop                             ; IRQ 13 приходит после команды
        nop
        PRINT   `fpuerr: no FPU error?!\n`
        EXIT    0

        section .bss
cw              resw 1
        PE_END
