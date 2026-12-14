; ============================================================================
;  AsmOS — user/files.asm
;  Файлы из программы: создать, записать 6000 байт, дописать 100,
;  прочитать и сверить, перейти на позицию, размер и позиция (SYS_FSTAT,
;  шаг 28), каталог создать и удалить,
;  файл удалить. Код возврата: 0 — всё верно, иначе номер шага.
; ============================================================================
%include "lib.inc.asm"

FS_E_NOTFOUND   equ 3
SIZE1   equ 6000
SIZE2   equ 100
TOTAL   equ SIZE1 + SIZE2

; STEP n — если EAX < 0, выйти с кодом n
%macro STEP 1
        test    eax, eax
        jns     %%ok
        mov     ebx, %1
        jmp     fail
  %%ok:
%endmacro

start:
        ; Буфер — в куче программы: 8 КиБ
        mov     ebx, 8192
        SYSCALL SYS_SBRK
        STEP    1
        mov     ebp, eax                ; EBP -> буфер
        ; Образец: байт i = i mod 251
        mov     edi, ebp
        xor     ecx, ecx
.pattern:
        mov     eax, ecx
        xor     edx, edx
        mov     ebx, 251
        div     ebx
        mov     [edi + ecx], dl
        inc     ecx
        cmp     ecx, TOTAL
        jb      .pattern
..@user_files.create:
        ; 2. создать и записать первую часть
        mov     ebx, path
        mov     ecx, O_WRITE
        SYSCALL SYS_OPEN
        STEP    2
        mov     esi, eax                ; fd
        mov     ebx, esi
        mov     ecx, ebp
        mov     edx, SIZE1
        SYSCALL SYS_WRITE
        cmp     eax, SIZE1
        mov     ebx, 3
        jne     fail
        mov     ebx, esi
        SYSCALL SYS_CLOSE
..@user_files.append:
        ; 4. дописать вторую
        mov     ebx, path
        mov     ecx, O_APPEND
        SYSCALL SYS_OPEN
        STEP    4
        mov     esi, eax
        mov     ebx, esi
        lea     ecx, [ebp + SIZE1]
        mov     edx, SIZE2
        SYSCALL SYS_WRITE
        cmp     eax, SIZE2
        mov     ebx, 5
        jne     fail
        mov     ebx, esi
        SYSCALL SYS_CLOSE
..@user_files.read:
        ; 6. прочитать всё в верхнюю половину буфера... в стек нельзя
        ; столько — берём ещё кучи
        mov     ebx, 8192
        SYSCALL SYS_SBRK
        STEP    6
        mov     edi, eax                ; EDI -> куда читать
        mov     ebx, path
        mov     ecx, O_READ
        SYSCALL SYS_OPEN
        STEP    7
        mov     esi, eax
        mov     ebx, esi
        mov     ecx, edi
        mov     edx, 8192               ; больше, чем есть
        SYSCALL SYS_READ
        cmp     eax, TOTAL
        mov     ebx, 8
        jne     fail
        ; 9. сверить
        push    esi
        push    edi
        mov     esi, ebp
        mov     ecx, TOTAL
        repe    cmpsb
        pop     edi
        pop     esi
        mov     ebx, 9
        jne     fail
..@user_files.seek:
        ; 10. позиция 4096, прочитать 4 байта
        mov     ebx, esi
        mov     ecx, 4096
        SYSCALL SYS_SEEK
        cmp     eax, 4096
        mov     ebx, 10
        jne     fail
        mov     ebx, esi
        mov     ecx, edi
        mov     edx, 4
        SYSCALL SYS_READ
        cmp     eax, 4
        mov     ebx, 11
        jne     fail
        mov     eax, [edi]
        cmp     eax, [ebp + 4096]
        mov     ebx, 12
        jne     fail
        ; 18. SYS_FSTAT (шаг 28): размер — всё записанное, тип — файл,
        ; позиция — после чтения 4 байт с 4096
        mov     ebx, esi
        mov     ecx, st
        SYSCALL SYS_FSTAT
        STEP    18
        cmp     dword [st + fstat.size], TOTAL
        mov     ebx, 19
        jne     fail
        cmp     byte [st + fstat.type], DT_FILE
        mov     ebx, 20
        jne     fail
        cmp     dword [st + fstat.position], 4100
        mov     ebx, 21
        jne     fail
..@user_files.remove_busy:
        ; 13. удалить открытый нельзя
        mov     ebx, path
        SYSCALL SYS_REMOVE
        cmp     eax, -17                ; FS_E_BUSY
        mov     ebx, 13
        jne     fail
        mov     ebx, esi
        SYSCALL SYS_CLOSE
        ; 14. каталог: создать, удалить
        mov     ebx, dir
        SYSCALL SYS_MKDIR
        STEP    14
        mov     ebx, dir
        SYSCALL SYS_REMOVE
        STEP    15
..@user_files.remove:
        ; 16. файл удалить; потом его нет
        mov     ebx, path
        SYSCALL SYS_REMOVE
        STEP    16
        mov     ebx, path
        mov     ecx, O_READ
        SYSCALL SYS_OPEN
        cmp     eax, -FS_E_NOTFOUND
        mov     ebx, 17
        jne     fail
..@user_files.exit:
        PRINT   `files: create, write, append, read, seek, fstat, mkdir, remove ok\n`
        EXIT    0

fail:
        PRINT   `files: step failed: `
        mov     eax, ebx
        call    print_uint
        PRINT   `\n`
        SYSCALL SYS_EXIT

path    db      `/PTEST.TXT`, 0
dir     db      `/PDIR`, 0

        section .bss
st      resb    fstat_size
        PE_END
