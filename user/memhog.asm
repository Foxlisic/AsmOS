; ============================================================================
;  AsmOS — user/memhog.asm
;  Куча программы: SYS_SBRK. Берёт память кусками по 256 КиБ, пишет в
;  каждое слово его адрес, проверяет и отдаёт память обратно.
;  Сколько — аргумент в МиБ (шаг 28): «run memhog 40»; без аргумента — 1.
;  Код возврата: 0 — всё верно, иначе номер неудавшейся проверки
;  (1 — памяти не хватило: что успели взять, отдаётся; 6 — аргумент не число).
; ============================================================================
%include "lib.inc.asm"

CHUNK   equ 256 * 1024
MB_MAX  equ 1023                        ; куча — до 1 ГиБ

start:
        mov     esi, ecx                ; строка аргументов
        mov     edi, word_buf
        mov     ecx, 16
        call    arg_next
        mov     eax, 1                  ; без аргумента — 1 МиБ (MOV флагов
        jc      .size                   ; не меняет)
        mov     esi, word_buf
        call    parse_uint
        jc      .fail6
        test    eax, eax
        jz      .fail6
        cmp     eax, MB_MAX
        ja      .fail6
.size:
        mov     [mbytes], eax
        shl     eax, 2                  ; кусков по 256 КиБ
        mov     [chunks], eax
        xor     ebx, ebx
        SYSCALL SYS_SBRK                ; текущий конец кучи
        mov     ebp, eax                ; EBP = начало
        mov     esi, [chunks]
.grow:
        mov     ebx, CHUNK
        SYSCALL SYS_SBRK
        test    eax, eax
        js      .nomem
        dec     esi
        jnz     .grow
        ; Заполнить: в каждом слове — его адрес
        mov     edi, ebp
        mov     ecx, [chunks]
        imul    ecx, CHUNK / 4
.fill:
        mov     [edi], edi
        add     edi, 4
        loop    .fill
        mov     edi, ebp
        mov     ecx, [chunks]
        imul    ecx, CHUNK / 4
.verify:
        cmp     [edi], edi
        jne     .fail2
        add     edi, 4
        loop    .verify
..@user_memhog.release:
        ; Отдать всё
        mov     ebx, [chunks]
        imul    ebx, -CHUNK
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
        PRINT   `memhog: `
        mov     eax, [mbytes]
        call    print_uint
        PRINT   ` MiB allocated, checked and released\n`
        EXIT    0
.nomem:
        ; Не хватило: сколько взяли — отдать, код 1
        PRINT   `memhog: out of memory after `
        mov     eax, [chunks]
        sub     eax, esi
        shr     eax, 2
        call    print_uint
        PRINT   ` MiB\n`
        xor     ebx, ebx
        SYSCALL SYS_SBRK
        mov     ebx, ebp
        sub     ebx, eax                ; отрицательное: назад к началу
        SYSCALL SYS_SBRK
.fail1: EXIT    1
.fail2: EXIT    2
.fail3: EXIT    3
.fail4: EXIT    4
.fail5: EXIT    5
.fail6: EXIT    6

        section .bss
mbytes          resd 1
chunks          resd 1
word_buf        resb 16
        PE_END
