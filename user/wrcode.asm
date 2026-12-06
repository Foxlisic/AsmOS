; ============================================================================
;  AsmOS — user/wrcode.asm
;  Запись в собственный код. Секция .text отображена только для чтения
;  (нет флага IMAGE_SCN_MEM_WRITE) — #PF, код 0x8E. Только на диске.
; ============================================================================
%include "lib.inc.asm"

start:
        PRINT   `wrcode: patching my own code...\n`
        mov     byte [start], 0x90
        PRINT   `wrcode: code was writable?!\n`
        EXIT    0

        PE_END
