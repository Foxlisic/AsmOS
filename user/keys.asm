; ============================================================================
;  AsmOS — user/keys.asm
;  Эхо клавиатуры через SYS_READ (STDIN). q — выход. Клавиатура есть
;  только у процесса на переднем плане: run keys & получит -E_DENIED.
; ============================================================================
%include "lib.inc.asm"

start:
        PRINT   `keys: type something, q to quit\n`
        sub     esp, 16
.loop:
        mov     ebx, STDIN
        mov     ecx, esp
        mov     edx, 16
        SYSCALL SYS_READ
..@user_keys.read_ok:
        test    eax, eax
        js      .error
..@user_keys.echo:
        mov     edx, eax                ; всё прочитанное — на экран
        mov     ecx, esp
        mov     ebx, STDOUT
        SYSCALL SYS_WRITE
..@user_keys.find_q:
        mov     ecx, edx
        mov     edi, esp
        mov     al, 'q'
        repne   scasb
        jne     .loop
..@user_keys.bye:
        PRINT   `\nkeys: bye\n`
        EXIT    0
.error:
        PRINT   `keys: read error `
        call    print_int
        PRINT   `\n`
        EXIT    1
        PE_END
