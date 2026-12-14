; ============================================================================
;  AsmOS — user/cli.asm
;  Привилегированная команда CLI в кольце 3 (IOPL = 0): #GP, код 0x8D.
;  Запрети программа прерывания — она бы никогда не отдала процессор.
; ============================================================================
%include "lib.inc.asm"

start:
        PRINT   `cli: disabling interrupts...\n`
..@user_faults.cli:
        cli
        PRINT   `cli: interrupts are off?!\n`
        EXIT    0
        PE_END
