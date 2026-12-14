; ============================================================================
;  AsmOS — user/hello.asm
;  Первая программа кольца 3: вывести привет и свой номер процесса.
; ============================================================================
%include "lib.inc.asm"

start:
        PRINT   `Hello from ring 3! I am process `
..@user_hello.getpid:
        SYSCALL SYS_GETPID
        call    print_uint
        PRINT   `.\n`
..@user_hello.exit:
        EXIT    0
        PE_END
