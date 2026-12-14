; ============================================================================
;  AsmOS — user/sections.asm
;  Секции PE: только на диске (/BIN/SECTIONS.EXE), не встроена в ядро.
;  Проверяет, что загрузчик правильно разложил образ:
;    1. по базе 0x40000000 — заголовки файла: «MZ», «PE\0\0»;
;    2. .data — значения из файла, их можно менять;
;    3. .bss — 64 КиБ нулей, их можно менять;
;    4. куча (SYS_SBRK) начинается сразу за образом.
;  Код возврата: 0 — всё верно, иначе номер проверки.
; ============================================================================
%include "lib.inc.asm"

BSS_SIZE        equ 64 * 1024

start:
        ; 1. Заголовки
        cmp     word [PE_IMAGE_BASE], MZ_MAGIC
        mov     ebx, 1
        jne     fail
        mov     eax, [PE_IMAGE_BASE + MZ_LFANEW]
        cmp     dword [PE_IMAGE_BASE + eax], PE_SIGNATURE
        jne     fail
        ; 2. .data
        mov     ebx, 2
        cmp     dword [magic], 0x12345678
        jne     fail
        cmp     byte [greeting], 'd'
        jne     fail
        inc     dword [magic]           ; .data — для записи
        cmp     dword [magic], 0x12345679
        jne     fail
        ; 3. .bss — нули
        mov     ebx, 3
        mov     edi, buffer
        mov     ecx, BSS_SIZE / 4
        xor     eax, eax
..@user_sections.data:
        repe    scasd
        jne     fail
        mov     dword [buffer + BSS_SIZE - 4], 0xCAFE ; запись в последнюю страницу
        ; 4. Куча — за концом образа (за .bss, с границы страницы)
        mov     ebx, 4
        push    ebx
        xor     ebx, ebx
        SYSCALL SYS_SBRK
        pop     ebx
..@user_sections.bss:
        cmp     eax, PE_IMAGE_BASE + PE_IMAGE_SIZE ; SizeOfImage из заголовка
        jne     fail
        cmp     eax, buffer + BSS_SIZE  ; и это действительно за .bss
        jb      fail
        sub     eax, buffer + BSS_SIZE
        cmp     eax, 4096               ; не дальше чем до конца страницы
        jae     fail
        mov     esi, greeting
..@user_sections.heap:
        call    print
        EXIT    0

fail:
        PRINT   `sections: check failed: `
        mov     eax, ebx
        call    print_uint
        PRINT   `\n`
        SYSCALL SYS_EXIT

        section .data
magic           dd      0x12345678
greeting        db      `data, bss, headers and heap are where they should be\n`, 0
..@user_sections.exit:

        section .bss
buffer          resb    BSS_SIZE

        PE_END
