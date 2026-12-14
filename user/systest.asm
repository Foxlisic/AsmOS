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
..@user_systest.fault_ptrs:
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
..@user_systest.open:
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
..@user_systest.procs:
        ; 12. процесс ядра не убить
        xor     ebx, ebx
        SYSCALL SYS_KILL
        CHECK   12, -E_DENIED
        ; 13. ждать несуществующий процесс
        mov     ebx, 9999
        xor     ecx, ecx                ; ждать (не WAIT_NOHANG)
        SYSCALL SYS_WAIT
        CHECK   13, -E_NOPROC
        ; 14. нет такой программы
        mov     ebx, noprog
        xor     ecx, ecx                ; вывод — на консоль, ждать будем
        SYSCALL SYS_SPAWN
        CHECK   14, -E_NOPROC
..@user_systest.spawn_hello:
        ; 15. запустить hello и дождаться: код 0
        mov     ebx, hello
        xor     ecx, ecx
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
        xor     ecx, ecx                ; ждать (не WAIT_NOHANG)
        SYSCALL SYS_WAIT
        CHECK   17, 0
        ; 18. дважды ждать нельзя: зомби уже убран
        mov     ebx, esi
        xor     ecx, ecx                ; ждать (не WAIT_NOHANG)
        SYSCALL SYS_WAIT
        CHECK   18, -E_NOPROC
..@user_systest.sleep:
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
..@user_systest.stack_buf:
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
        ; --- Шаг 19 ---
        ; 27. дата и время: год 2000.., месяц 1..12
        mov     ebx, now
        SYSCALL SYS_DATETIME
        CHECK   27, 0
        cmp     word [now + datetime.year], 2000
        jae     .c27b
        mov     ebx, 27
        jmp     fail
.c27b:  movzx   eax, byte [now + datetime.month]
        dec     eax
        cmp     eax, 12
        jb      .c28
        mov     ebx, 27
        jmp     fail
.c28:   ; 28. каталог /BIN: элемент 0 есть и с именем, элемента 9999 нет
        mov     ebx, bindir
        mov     ecx, O_READ
        SYSCALL SYS_OPEN
        mov     esi, eax                ; fd
        test    eax, eax
        js      .c28_bad
        mov     ebx, esi
        xor     ecx, ecx
        mov     edx, de
        SYSCALL SYS_DIR_READ
        cmp     eax, 1
        jne     .c28_bad
        cmp     byte [de + dirent.name], 0
        je      .c28_bad
        mov     ebx, esi
        mov     ecx, 9999
        mov     edx, de
        SYSCALL SYS_DIR_READ
        test    eax, eax
        jnz     .c28_bad
        mov     ebx, STDOUT             ; не каталог — нельзя
        xor     ecx, ecx
        mov     edx, de
        SYSCALL SYS_DIR_READ
        cmp     eax, -E_BADFD
        jne     .c28_bad
        mov     ebx, esi
        SYSCALL SYS_CLOSE
        jmp     .c29
.c28_bad:
        mov     ebx, 28
        jmp     fail
.c29:   ; 29. канал: вывод hello — в него
        SYSCALL SYS_PIPE
        mov     esi, eax
        test    eax, eax
        js      .c29_bad
        mov     ebx, hello
        mov     ecx, esi
        SYSCALL SYS_SPAWN
        test    eax, eax
        jle     .c29_bad
        mov     ebx, eax
        xor     ecx, ecx
        SYSCALL SYS_WAIT
        test    eax, eax
        jnz     .c29_bad
        mov     ebx, esi
        mov     ecx, pipebuf
        mov     edx, 64
        SYSCALL SYS_READ
        cmp     eax, 5
        jl      .c29_bad
        cmp     dword [pipebuf], 'Hell'
        jne     .c29_bad
        mov     ebx, esi                ; пусто — 0, а не ожидание
        mov     ecx, pipebuf
        mov     edx, 64
        SYSCALL SYS_READ
        mov     ebx, esi
        SYSCALL SYS_CLOSE
        jmp     .c30
.c29_bad:
        mov     ebx, 29
        jmp     fail
.c30:   ; 30. ждать, не ожидая: spin ещё работает — -E_AGAIN; убить
        mov     ebx, spin
        xor     ecx, ecx
        SYSCALL SYS_SPAWN
        mov     esi, eax
        mov     ebx, esi
        mov     ecx, WAIT_NOHANG
        SYSCALL SYS_WAIT
        CHECK   30, -E_AGAIN
        mov     ebx, esi
        SYSCALL SYS_KILL
        mov     ebx, esi
        xor     ecx, ecx
        SYSCALL SYS_WAIT
        CHECK   31, EXIT_KILLED
        ; 32. запуск с чужим «каналом» (STDOUT) — -E_BADFD
        mov     ebx, hello
        mov     ecx, STDOUT
        SYSCALL SYS_SPAWN
        CHECK   32, -E_BADFD
        PRINT   `systest: all checks passed\n`
..@user_systest.exit:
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
spin    db      `spin`, 0
bindir  db      `/BIN`, 0

        section .bss
now     resb    datetime_size
de      resb    dirent_size
pipebuf resb    64
        PE_END
