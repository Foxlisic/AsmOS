; ============================================================================
;  AsmOS — user/systest.asm
;  Проверка системных вызовов изнутри программы: правильные вызовы дают
;  ожидаемый результат, неправильные — ожидаемую ошибку, а не падение
;  системы. Код возврата: 0 — все проверки прошли, иначе номер первой
;  неудавшейся (её и ищите ниже по CHECK n).
; ============================================================================
%include "lib.inc.asm"

FS_E_NOTFOUND   equ 3                   ; из kernel/fat.inc.asm

; CHECK n, ожидаемое — сравнить EAX, при несовпадении выйти с кодом n
%macro CHECK 2
        cmp     eax, %2
        je      %%ok
        mov     ebx, %1
        jmp     fail
  %%ok:
%endmacro

start:
        ; 1. getpid — положительный номер
        SYSCALL SYS_GETPID
        mov     ebp, eax
        test    eax, eax
        jg      .c2
        mov     ebx, 1
        jmp     fail
.c2:    ; 2. write на консоль возвращает длину
        mov     ebx, STDOUT
        mov     ecx, msg
        mov     edx, msg_len
        SYSCALL SYS_WRITE
        CHECK   2, msg_len
        ; 3. несуществующий вызов
        SYSCALL 99
        CHECK   3, -E_BADCALL
        ; 4. дескриптор вне таблицы и свободный дескриптор
        mov     ebx, 100
        mov     ecx, msg
        mov     edx, 1
        SYSCALL SYS_WRITE
        CHECK   4, -E_BADFD
        mov     ebx, 7
        SYSCALL SYS_WRITE
        CHECK   5, -E_BADFD
        ; 6. буфер в памяти ядра
        mov     ebx, STDOUT
        mov     ecx, 0x100000
        mov     edx, 16
        SYSCALL SYS_WRITE
        CHECK   6, -E_FAULT
        ; 7. буфер, вылезающий за конец пространства программы
        mov     ecx, USER_STACK_TOP - 4
        mov     edx, 16
        SYSCALL SYS_WRITE
        CHECK   7, -E_FAULT
        ; 8. читать из консоли нельзя. Буфер — под вершиной стека: сам
        ; ESP сейчас равен USER_STACK_TOP, байт [ESP] — уже не наш
        mov     ebx, STDOUT
        lea     ecx, [esp - 4]
        mov     edx, 1
        SYSCALL SYS_READ
        CHECK   8, -E_BADFD
        ; 9. путь в памяти ядра
        mov     ebx, 0x100000
        mov     ecx, O_READ
        SYSCALL SYS_OPEN
        CHECK   9, -E_FAULT
        ; 10. нет такого файла
        mov     ebx, nofile
        mov     ecx, O_READ
        SYSCALL SYS_OPEN
        CHECK   10, -FS_E_NOTFOUND
        ; 11. неверный режим
        mov     ebx, nofile
        mov     ecx, 77
        SYSCALL SYS_OPEN
        CHECK   11, -E_INVAL
        ; 12. процесс ядра не убить
        xor     ebx, ebx
        SYSCALL SYS_KILL
        CHECK   12, -E_DENIED
        ; 13. ждать несуществующий процесс
        mov     ebx, 9999
        SYSCALL SYS_WAIT
        CHECK   13, -E_NOPROC
        ; 14. нет такой программы
        mov     ebx, noprog
        SYSCALL SYS_SPAWN
        CHECK   14, -E_NOPROC
        ; 15. запустить hello и дождаться: код 0
        mov     ebx, hello
        SYSCALL SYS_SPAWN
        test    eax, eax
        jg      .c16
        mov     ebx, 15
        jmp     fail
.c16:   mov     esi, eax                ; pid потомка
        cmp     eax, ebp
        ja      .c16b
        mov     ebx, 16                 ; pid растут
        jmp     fail
.c16b:  mov     ebx, esi
        SYSCALL SYS_WAIT
        CHECK   17, 0
        ; 18. дважды ждать нельзя: зомби уже убран
        mov     ebx, esi
        SYSCALL SYS_WAIT
        CHECK   18, -E_NOPROC
        ; 19. sleep 100 мс: время идёт, процесс спит не меньше
        SYSCALL SYS_TIME
        mov     esi, eax
        mov     ebx, 100
        SYSCALL SYS_SLEEP
        CHECK   19, 0
        SYSCALL SYS_TIME
        sub     eax, esi
        cmp     eax, 100
        jae     .c21
        mov     ebx, 20
        jmp     fail
.c21:   ; 21. yield возвращается
        SYSCALL SYS_YIELD
        CHECK   21, 0
        ; 22. закрыть STDERR, после — им писать нельзя
        mov     ebx, STDERR
        SYSCALL SYS_CLOSE
        CHECK   22, 0
        mov     ebx, STDERR
        mov     ecx, msg
        mov     edx, 1
        SYSCALL SYS_WRITE
        CHECK   23, -E_BADFD
        ; 24. буфер в ещё не отображённой части стека — законен
        mov     ebx, STDOUT
        lea     ecx, [esp - 64 * 1024]
        mov     edx, 0                  ; 0 байт — ничего не проверяется
        SYSCALL SYS_WRITE
        CHECK   24, 0
        ; 25. буфер на 128 КиБ ниже вершины стека: страницы там ещё нет,
        ; проверка указателя её отобразит. Дескриптор STDIN (клавиатура)
        ; для записи не годится — но это проверяется уже после указателя
        mov     ebx, STDIN
        lea     ecx, [esp - 128 * 1024]
        mov     edx, 1
        SYSCALL SYS_WRITE
        CHECK   25, -E_BADFD
        ; 26. а за пределом стека (1 МиБ) — уже чужое
        mov     ebx, STDOUT
        mov     ecx, USER_STACK_TOP - USER_STACK_MAX - 4096
        mov     edx, 1
        SYSCALL SYS_WRITE
        CHECK   26, -E_FAULT
        PRINT   `systest: all checks passed\n`
        EXIT    0

fail:
        PRINT   `systest: check failed: `
        mov     eax, ebx
        call    print_uint
        PRINT   `\n`
        SYSCALL SYS_EXIT                ; EBX = номер проверки

msg     db      `systest: write ok\n`
msg_len equ     $ - msg
nofile  db      `/NO/SUCH.TXT`, 0
noprog  db      `nosuch`, 0
hello   db      `hello`, 0
        PE_END
