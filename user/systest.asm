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
        xor     edx, edx                ; без аргументов (шаг 28)
        SYSCALL SYS_SPAWN
        CHECK   14, -E_NOPROC
..@user_systest.spawn_hello:
        ; 15. запустить hello и дождаться: код 0
        mov     ebx, hello
        xor     ecx, ecx
        xor     edx, edx                ; без аргументов (шаг 28)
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
        xor     edx, edx                ; без аргументов (шаг 28)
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
        xor     edx, edx                ; без аргументов (шаг 28)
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
        xor     edx, edx                ; без аргументов (шаг 28)
        SYSCALL SYS_SPAWN
        CHECK   32, -E_BADFD
..@user_systest.args:
        ; 33. аргументы в памяти ядра — -E_FAULT (шаг 28)
        mov     ebx, hello
        xor     ecx, ecx
        mov     edx, 0x100000
        SYSCALL SYS_SPAWN
        CHECK   33, -E_FAULT
        ; 34. аргументы длиннее SPAWN_ARGS_MAX - 1 — -E_INVAL
        mov     edi, longarg
        mov     ecx, SPAWN_ARGS_MAX
        mov     al, 'a'
        rep     stosb
        mov     byte [edi], 0           ; 1024 буквы и нуль
        mov     ebx, hello
        xor     ecx, ecx
        mov     edx, longarg
        SYSCALL SYS_SPAWN
        CHECK   34, -E_INVAL
        ; 35. args с аргументами, вывод — в канал: код = число слов,
        ; текст — каждое слово на своей строке
        SYSCALL SYS_PIPE
        mov     esi, eax
        mov     ebx, args_prog
        mov     ecx, esi
        mov     edx, args_line
        SYSCALL SYS_SPAWN
        test    eax, eax
        jle     .c35_bad
        mov     ebx, eax
        xor     ecx, ecx
        SYSCALL SYS_WAIT
        cmp     eax, 3
        jne     .c35_bad
        mov     ebx, esi
        mov     ecx, pipebuf
        mov     edx, PIPEBUF_SIZE - 1
        SYSCALL SYS_READ
        cmp     eax, args_out_len
        jne     .c36_bad
        push    esi
        mov     esi, pipebuf
        mov     edi, args_out
        mov     ecx, args_out_len
        repe    cmpsb
        pop     esi
        jne     .c36_bad
        mov     ebx, esi                ; канал — DT_PIPE
        mov     ecx, st
        SYSCALL SYS_FSTAT
        movzx   eax, byte [st + fstat.type]
        cmp     eax, DT_PIPE
        jne     .c36_bad
        mov     ebx, esi
        SYSCALL SYS_CLOSE
        jmp     .c37
.c35_bad:
        mov     ebx, 35
        jmp     fail
.c36_bad:
        mov     ebx, 36
        jmp     fail
.c42_bad:
        mov     ebx, 42
        jmp     fail
.c37:   ; 37. SYS_FSTAT: STDOUT — устройство; плохой fd и буфер (шаг 28)
        mov     ebx, STDOUT
        mov     ecx, st
        SYSCALL SYS_FSTAT
        CHECK   37, 0
        movzx   eax, byte [st + fstat.type]
        CHECK   38, DT_CHAR
        mov     ebx, 9
        mov     ecx, st
        SYSCALL SYS_FSTAT
        CHECK   39, -E_BADFD
        mov     ebx, STDOUT
        mov     ecx, 0x100000
        SYSCALL SYS_FSTAT
        CHECK   40, -E_FAULT
        ; 41. каталог /BIN: DT_DIR
        mov     ebx, bindir
        mov     ecx, O_READ
        SYSCALL SYS_OPEN
        mov     esi, eax
        mov     ebx, esi
        mov     ecx, st
        SYSCALL SYS_FSTAT
        movzx   eax, byte [st + fstat.type]
        CHECK   41, DT_DIR
        mov     ebx, esi
        SYSCALL SYS_CLOSE
        ; 42. аргументы почти предельной длины (1022 байта): 1020 букв,
        ; пробел, «b» — два слова; вывод — в канал, его закрываем
        mov     edi, longarg
        mov     ecx, 1020
        mov     al, 'a'
        rep     stosb
        mov     dword [edi], ' b'       ; « b» и нуль
        SYSCALL SYS_PIPE
        mov     esi, eax
        mov     ebx, args_prog
        mov     ecx, esi
        mov     edx, longarg
        SYSCALL SYS_SPAWN
        test    eax, eax
        jle     .c42_bad
        mov     ebx, eax
        xor     ecx, ecx
        SYSCALL SYS_WAIT
        cmp     eax, 2
        jne     .c42_bad
        mov     ebx, esi
        SYSCALL SYS_CLOSE
        ; 43..50. текущий каталог (шаг 31): у потомка ядра — «/»
..@user_systest.cwd:
        mov     ebx, cwdbuf
        mov     ecx, 64
        SYSCALL SYS_GETCWD
        CHECK   43, 1
        cmp     word [cwdbuf], '/'
        mov     ebx, 44
        jne     fail
        mov     ebx, bindir             ; cd /BIN
        SYSCALL SYS_CHDIR
        CHECK   45, 0
        mov     ebx, cwdbuf
        mov     ecx, 64
        SYSCALL SYS_GETCWD
        CHECK   46, 4
        cmp     dword [cwdbuf], '/BIN'
        mov     ebx, 46
        jne     fail
        mov     ebx, hello_exe          ; относительный путь — от /BIN
        mov     ecx, O_READ
        SYSCALL SYS_OPEN
        test    eax, eax
        mov     ebx, 47
        js      fail
        mov     ebx, eax
        SYSCALL SYS_CLOSE
        mov     ebx, sections_exe       ; и запуск — тоже
        xor     ecx, ecx
        xor     edx, edx
        SYSCALL SYS_SPAWN
        test    eax, eax
        mov     ebx, 48
        jle     fail
        mov     ebx, eax
        xor     ecx, ecx
        SYSCALL SYS_WAIT
        CHECK   48, 0
        mov     ebx, dotdot             ; cd ..
        SYSCALL SYS_CHDIR
        CHECK   49, 0
        mov     ebx, cwdbuf
        mov     ecx, 2                  ; «/» и нуль — помещается
        SYSCALL SYS_GETCWD
        CHECK   50, 1
        mov     ecx, 1                  ; а без места для нуля — нет
        SYSCALL SYS_GETCWD
        CHECK   51, -E_INVAL
        mov     ebx, nofile             ; нет такого каталога
        SYSCALL SYS_CHDIR
        CHECK   52, -FS_E_NOTFOUND
        mov     ebx, hello_bin          ; это файл, а не каталог
        SYSCALL SYS_CHDIR
        CHECK   53, -4                  ; FS_E_NOTDIR
        ; --- DLL во время работы (шаг 32): своего импорта у systest нет ---
..@user_systest.dll:
        mov     ebx, user_dll
        SYSCALL SYS_DLL_OPEN            ; EAX = база
        CHECK   54, ULIB_BASE           ; своя база USER.DLL свободна
        mov     ebx, ULIB_BASE
        mov     ecx, s_ui_create
        SYSCALL SYS_DLL_SYM
        mov     [dll_fn], eax
        cmp     eax, ULIB_BASE
        mov     ebx, 55
        jbe     fail
        cmp     eax, ULIB_BASE + 0x100000
        jae     fail
        mov     ebx, ULIB_BASE
        mov     ecx, 1                  ; номер 1 — ui_create (ulib/user.def)
        SYSCALL SYS_DLL_SYM
        CHECK   56, [dll_fn]
        mov     ebx, ULIB_BASE
        mov     ecx, s_nosuch
        SYSCALL SYS_DLL_SYM
        CHECK   57, -E_NOSYM
        mov     ebx, user_dll_lc        ; та же DLL (регистр не важен)
        SYSCALL SYS_DLL_OPEN
        CHECK   58, ULIB_BASE
        cmp     word [ULIB_BASE], 'MZ'  ; заголовки отображены
        mov     ebx, 59
        jne     fail
        mov     ebx, ULIB_BASE
        SYSCALL SYS_DLL_CLOSE           ; ссылок было 2
        CHECK   60, 0
        mov     ebx, ULIB_BASE
        mov     ecx, s_ui_create
        SYSCALL SYS_DLL_SYM
        CHECK   61, [dll_fn]            ; ещё загружена
        mov     ebx, ULIB_BASE
        SYSCALL SYS_DLL_CLOSE           ; последняя: выгружена
        CHECK   62, 0
        mov     ebx, ULIB_BASE
        mov     ecx, s_ui_create
        SYSCALL SYS_DLL_SYM
        CHECK   63, -E_INVAL            ; такой DLL больше нет
        mov     ebx, ULIB_BASE
        SYSCALL SYS_DLL_CLOSE
        CHECK   64, -E_INVAL
        mov     ebx, nodll
        SYSCALL SYS_DLL_OPEN
        CHECK   65, -FS_E_NOTFOUND
        mov     ebx, hello_bin          ; программа, а не DLL
        SYSCALL SYS_DLL_OPEN
        CHECK   66, -E_NOEXEC
        mov     ebx, user_dll           ; снова — на прежнее место
        SYSCALL SYS_DLL_OPEN
        CHECK   67, ULIB_BASE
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
args_prog db    `args`, 0
args_line db    ` x  "y z"\\" q`, 0   ; три слова: «x», «y z"», «q»
args_out db     `argv[0] = args\nargv[1] = x\nargv[2] = y z"\nargv[3] = q\n`
args_out_len equ $ - args_out
bindir  db      `/BIN`, 0
hello_exe db    `HELLO.EXE`, 0
hello_bin db    `/BIN/HELLO.EXE`, 0
sections_exe db `SECTIONS.EXE`, 0
dotdot  db      `..`, 0
user_dll db     `USER.DLL`, 0
user_dll_lc db  `/user.dll`, 0
nodll   db      `NOSUCH.DLL`, 0
s_ui_create db  `ui_create`, 0
s_nosuch db     `no_such_function`, 0

        section .bss
now     resb    datetime_size
de      resb    dirent_size
PIPEBUF_SIZE equ 128
cwdbuf  resb    64
dll_fn  resd    1
pipebuf resb    PIPEBUF_SIZE
st      resb    fstat_size
longarg resb    SPAWN_ARGS_MAX + 1
        PE_END
