; ============================================================================
;  AsmOS — user/memhog.asm
;  Куча программы: SYS_SBRK. Берёт 4 раза по 256 КиБ, пишет в каждое
;  слово его адрес, проверяет и отдаёт память обратно.
;  Код возврата: 0 — всё верно, иначе номер неудавшейся проверки.
; ============================================================================
%include "lib.inc.asm"

CHUNK   equ 256 * 1024
CHUNKS  equ 4

start:
        xor     ebx, ebx
        SYSCALL SYS_SBRK                ; текущий конец кучи
        mov     ebp, eax                ; EBP = начало
        mov     esi, CHUNKS
.grow:
        mov     ebx, CHUNK
        SYSCALL SYS_SBRK
        test    eax, eax
        js      .fail1
        dec     esi
        jnz     .grow
        ; Заполнить: в каждом слове — его адрес
        mov     edi, ebp
        mov     ecx, CHUNK * CHUNKS / 4
.fill:
        mov     [edi], edi
        add     edi, 4
        loop    .fill
        mov     edi, ebp
        mov     ecx, CHUNK * CHUNKS / 4
.verify:
        cmp     [edi], edi
        jne     .fail2
        add     edi, 4
        loop    .verify
..@user_memhog.release:
        ; Отдать всё
        mov     ebx, -(CHUNK * CHUNKS)
        SYSCALL SYS_SBRK
        test    eax, eax
        js      .fail3
        xor     ebx, ebx
        SYSCALL SYS_SBRK
        cmp     eax, ebp
        jne     .fail4
        ; Ниже начала — нельзя
        mov     ebx, -4096
        SYSCALL SYS_SBRK
        cmp     eax, -E_INVAL
        jne     .fail5
..@user_memhog.exit:
        PRINT   `memhog: 1 MiB allocated, checked and released\n`
        EXIT    0
.fail1: EXIT    1
.fail2: EXIT    2
.fail3: EXIT    3
.fail4: EXIT    4
.fail5: EXIT    5
        PE_END
