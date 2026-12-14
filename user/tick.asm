; ============================================================================
;  AsmOS — user/tick.asm
;  Фоновый счётчик: 10 раз через полсекунды выводит свой pid и номер.
;  Пока процесс спит (SYS_SLEEP), процессор свободен — run tick & и
;  монитор продолжает работать; два tick & чередуют вывод.
; ============================================================================
%include "lib.inc.asm"

TICKS   equ 10

start:
        SYSCALL SYS_GETPID
        mov     ebp, eax
        xor     esi, esi
.loop:
        inc     esi
        PRINT   `[tick `
        mov     eax, ebp
        call    print_uint
        PRINT   `] `
        mov     eax, esi
        call    print_uint
        PRINT   `\n`
        mov     ebx, 500
        SYSCALL SYS_SLEEP
        cmp     esi, TICKS
        jb      .loop
..@user_tick.exit:
        EXIT    0
        PE_END
