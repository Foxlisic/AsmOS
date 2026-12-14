; ============================================================================
;  AsmOS — user/nullptr.asm
;  Запись по нулевому указателю. Страница 0 не отображена — #PF.
;  Ядро завершает программу с кодом 0x80 + 14 = 0x8E, система работает.
; ============================================================================
%include "lib.inc.asm"

start:
        PRINT   `nullptr: writing to address 0...\n`
..@user_faults.nullptr:
        xor     ebx, ebx
        mov     dword [ebx], 0xDEAD
        PRINT   `nullptr: still alive?!\n`
        EXIT    0
        PE_END
