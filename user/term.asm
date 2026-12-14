; ============================================================================
;  AsmOS — user/term.asm
;  Терминал: окно с командной строкой. Только на диске (/BIN/TERM.EXE).
;
;  Команды: help, ls [путь], cat файл, echo текст, date, uptime,
;  mkdir путь, rm путь, cls, exit; любое другое слово — программа:
;      hello          запустить и ждать; её вывод (STDOUT) — сюда, через
;                     канал (SYS_PIPE + SYS_SPAWN с fd канала); Ctrl+C — убить
;      clock &        запустить в фоне (для оконных программ)
;  Пути — от корня (у процессов нет текущего каталога).
;
;  Экран терминала — массив символов и атрибутов (cols × rows по размеру
;  окна); на экран — строками через WD_TEXT. Курсор — клетка в инверсии.
; ============================================================================
%include "lib.inc.asm"
%include "win.inc.asm"

MAX_COLS        equ 79
MAX_ROWS        equ 28
LINE_MAX        equ 120
ATTR_TEXT       equ 7
ATTR_PROMPT     equ 10
ATTR_ERROR      equ 12
ATTR_INFO       equ 11
BG              equ 0

start:
        mov     eax, 20
        mov     edx, 24
        mov     ecx, 560
        mov     esi, 320
        mov     edi, title
        call    win_create
        test    eax, eax
        js      .fail
        mov     ecx, 560
        mov     edx, 320
        call    set_size
        call    clear_screen
        mov     byte [attr], ATTR_INFO
        mov     esi, banner
        call    tputs
        call    prompt
.loop:
        mov     edx, -1
        call    win_wait
        cmp     eax, 1
        jne     .fail
        call    handle_event
        jmp     .loop
.fail:
        EXIT    1

; handle_event: событие в wev (в основном цикле)
handle_event:
        mov     eax, [wev + wevent.type]
        cmp     eax, WE_CLOSE
        je      .close
        cmp     eax, WE_RESIZE
        je      .resize
..@user_term_event.focus:
        cmp     eax, WE_FOCUS           ; курсор: светлый — клавиатура у нас,
        je      .focus                  ; тёмно-серый — у другого окна
        cmp     eax, WE_BLUR
        je      .blur
..@user_term_event.key:
        cmp     eax, WE_KEY
        jne     .done
        mov     eax, [wev + wevent.data]
        test    eax, 0x80000000         ; отпускание
        jnz     .done
        test    al, al
        jz      .done                   ; клавиша без символа
        cmp     al, 13
        je      .enter
        cmp     al, 10
        je      .enter
        cmp     al, 8
        je      .backspace
        cmp     al, 3
        je      .ctrl_c
        cmp     al, ' '
        jb      .done
        mov     ecx, [line_len]
        cmp     ecx, LINE_MAX - 1
        jae     .done
        mov     [line + ecx], al
        inc     dword [line_len]
        call    tputc_cursor
        jmp     .done
.backspace:
        cmp     dword [line_len], 0
        je      .done
        dec     dword [line_len]
        mov     al, 8
        call    tputc_cursor
        jmp     .done
.ctrl_c:
        mov     esi, str_ctrl_c
        call    tputs
        mov     dword [line_len], 0
        call    prompt
        jmp     .done
.enter:
        mov     al, 10
        call    tputc_cursor
        mov     ecx, [line_len]
        mov     byte [line + ecx], 0
        mov     dword [line_len], 0
        call    execute
        call    prompt
        jmp     .done
.resize:
        movzx   ecx, word [wev + wevent.x]
        movzx   edx, word [wev + wevent.y]
        call    set_size
        call    redraw
        jmp     .done
.focus:
        mov     byte [cursor_bg], 7
        call    cursor_on
        jmp     .done
.blur:
        mov     byte [cursor_bg], 8
        call    cursor_on
        jmp     .done
.close:
        EXIT    0
.done:
        ret

; Приглашение: текущий каталог и «> » (шаг 31)
prompt:
        mov     byte [attr], ATTR_PROMPT
        mov     ebx, cwd_buf
        mov     ecx, CWD_MAX
        SYSCALL SYS_GETCWD
        test    eax, eax
        js      .arrow
        mov     esi, cwd_buf
        call    tputs
.arrow:
        mov     esi, str_prompt
        call    tputs
        mov     byte [attr], ATTR_TEXT
        ret

; cd [путь] — без пути в корень (шаг 31); pwd — текущий каталог
cmd_cd:
        mov     ebx, [args]
        cmp     byte [ebx], 0
        jne     .chdir
        mov     ebx, str_root
.chdir:
        SYSCALL SYS_CHDIR
        test    eax, eax
        js      report
        ret

cmd_pwd:
        mov     ebx, cwd_buf
        mov     ecx, CWD_MAX
        SYSCALL SYS_GETCWD
        test    eax, eax
        js      report
        mov     esi, cwd_buf
        call    tputs
        mov     al, 10
        jmp     tputc

; ============================================================================
;  Команды
; ============================================================================

; execute: строка в line
execute:
        pushad
        mov     esi, line
        call    skip_spaces
        cmp     byte [esi], 0
        je      .done
        ; Слово команды — в cmd, ESI -> аргументы
        mov     edi, cmd
        mov     ecx, 31
.word:
        lodsb
        cmp     al, ' '
        je      .word_end
        test    al, al
        jz      .word_end0
        stosb
        loop    .word
.word_end0:
        dec     esi
.word_end:
        mov     byte [edi], 0
        call    skip_spaces
        mov     [args], esi
        mov     ebx, commands
.find:
        mov     edi, [ebx]
..@user_term_exec.table_end:
        test    edi, edi
        jz      .program
        push    esi
        mov     esi, cmd
        call    streq
        pop     esi
        je      .found
        add     ebx, 8
        jmp     .find
.found:
        call    [ebx + 4]
        jmp     .done
.program:
        call    cmd_run
.done:
        popad
        ret

cmd_help:
        mov     esi, str_help
        jmp     tputs

cmd_cls:
        call    clear_screen
        ret

cmd_exit:
        EXIT    0

cmd_echo:
        mov     esi, [args]
        call    tputs
        mov     al, 10
        jmp     tputc

cmd_uptime:
        SYSCALL SYS_TIME
        xor     edx, edx
        mov     ecx, 1000
        div     ecx
        mov     esi, str_uptime
        call    tputs
        call    tputn
        mov     esi, str_seconds
        jmp     tputs

cmd_date:
        mov     ebx, now
        SYSCALL SYS_DATETIME
        movzx   eax, word [now + datetime.year]
        call    tputn
        mov     al, '-'
        call    tputc
        movzx   eax, byte [now + datetime.month]
        call    tputn2
        mov     al, '-'
        call    tputc
        movzx   eax, byte [now + datetime.day]
        call    tputn2
        mov     al, ' '
        call    tputc
        movzx   eax, byte [now + datetime.hour]
        call    tputn2
        mov     al, ':'
        call    tputc
        movzx   eax, byte [now + datetime.minute]
        call    tputn2
        mov     al, ':'
        call    tputc
        movzx   eax, byte [now + datetime.second]
        call    tputn2
        mov     al, 10
        jmp     tputc

cmd_mkdir:
        mov     ebx, [args]
        SYSCALL SYS_MKDIR
        jmp     report

cmd_rm:
        mov     ebx, [args]
        SYSCALL SYS_REMOVE
        jmp     report

; ls [путь]: элементы каталога (каталоги — с «/»), размеры файлов
cmd_ls:
        mov     ebx, [args]
        cmp     byte [ebx], 0
        jne     .open
        mov     ebx, str_dot            ; без пути — текущий каталог
.open:
        mov     ecx, O_READ
        SYSCALL SYS_OPEN
        test    eax, eax
        js      report
        mov     ebp, eax                ; fd
        xor     edi, edi                ; номер элемента
.next:
        mov     ebx, ebp
        mov     ecx, edi
        mov     edx, entry
        SYSCALL SYS_DIR_READ
        cmp     eax, 1
        jne     .done
        mov     esi, entry + dirent.name
        call    tputs
        cmp     byte [entry + dirent.type], DT_DIR
        jne     .file
        mov     al, '/'
        call    tputc
        jmp     .eol
.file:
        mov     esi, str_size_sep
        call    tputs
        mov     eax, [entry + dirent.size]
        call    tputn
.eol:
        mov     al, 10
        call    tputc
        inc     edi
        jmp     .next
.done:
        test    eax, eax
        js      .error
        mov     ebx, ebp
        SYSCALL SYS_CLOSE
        ret
.error:
        push    eax
        mov     ebx, ebp
        SYSCALL SYS_CLOSE
        pop     eax
        jmp     report

; cat файл
cmd_cat:
        mov     ebx, [args]
        mov     ecx, O_READ
        SYSCALL SYS_OPEN
        test    eax, eax
        js      report
        mov     ebp, eax
.read:
        mov     ebx, ebp
        mov     ecx, buf
        mov     edx, 256
        SYSCALL SYS_READ
        test    eax, eax
        jle     .done
        mov     ecx, eax
        mov     esi, buf
        call    tputs_n
        jmp     .read
.done:
        mov     ebx, ebp
        SYSCALL SYS_CLOSE
        ret

; ----------------------------------------------------------------------------
;  cmd_run — запустить программу cmd с аргументами (шаг 28: строка после
;  имени, без «&»); «&» в конце — в фоне
;  Не в фоне: вывод через канал — сюда, ждём завершения, Ctrl+C — убить.
; ----------------------------------------------------------------------------
cmd_run:
        mov     esi, [args]
        mov     edi, esi                ; EDI -> конец строки
        xor     ebp, ebp                ; EBP = 1 — в фоне
.end:
        cmp     byte [edi], 0
        je      .trim
        inc     edi
        jmp     .end
.trim:                                  ; с конца: пробелы и один «&»
        cmp     edi, esi
        je      .mode
        mov     al, [edi - 1]
        cmp     al, ' '
        je      .cut
        cmp     al, '&'
        jne     .mode
        test    ebp, ebp
        jnz     .mode
        inc     ebp
.cut:
        dec     edi
        mov     byte [edi], 0
        jmp     .trim
.mode:
        test    ebp, ebp
        jz      .foreground
..@user_term_run.detached:
        mov     ebx, cmd
        mov     ecx, SPAWN_DETACHED
        mov     edx, [args]             ; аргументы
        SYSCALL SYS_SPAWN
        test    eax, eax
        js      report
        push    eax
        mov     byte [attr], ATTR_INFO
        mov     al, '['
        call    tputc
        pop     eax
        call    tputn
        mov     esi, str_started
        call    tputs
        mov     byte [attr], ATTR_TEXT
        ret
.foreground:
        SYSCALL SYS_PIPE
        test    eax, eax
        js      report
        mov     [pipe_fd], eax
        mov     ebx, cmd
        mov     ecx, eax
        mov     edx, [args]             ; аргументы
        SYSCALL SYS_SPAWN
        test    eax, eax
        js      .spawn_error
        mov     [child], eax
.wait:
        call    drain                   ; вывод потомка
        mov     edx, 20                 ; события окна — не дольше 20 мс
        call    win_wait
        cmp     eax, 1
        jne     .check
        mov     eax, [wev + wevent.type]
        cmp     eax, WE_CLOSE
        je      .close
        cmp     eax, WE_KEY
        je      .key
        call    handle_event            ; размер, фокус (не клавиши)
        jmp     .check
.key:
        mov     eax, [wev + wevent.data]
        test    eax, 0x80000000
        jnz     .check
        cmp     al, 3                   ; Ctrl+C
        jne     .check
        mov     ebx, [child]
        SYSCALL SYS_KILL
        mov     esi, str_ctrl_c
        call    tputs
.check:
        mov     ebx, [child]
        mov     ecx, WAIT_NOHANG
        SYSCALL SYS_WAIT
        cmp     eax, -E_AGAIN
        je      .wait
..@user_term_run.finished:
        push    eax                     ; завершился: дочитать вывод
        call    drain
        mov     ebx, [pipe_fd]
        SYSCALL SYS_CLOSE
        pop     eax
        test    eax, eax
        jz      .ok
        mov     byte [attr], ATTR_INFO
        mov     esi, str_exit_code
        call    tputs
        call    tputn_signed
        mov     esi, str_bracket
        call    tputs
        mov     byte [attr], ATTR_TEXT
.ok:
        ret
.close:
        mov     ebx, [child]            ; окно закрывают — потомка тоже
        SYSCALL SYS_KILL
        EXIT    0
.spawn_error:
        push    eax
        mov     ebx, [pipe_fd]
        SYSCALL SYS_CLOSE
        pop     eax
        jmp     report

; drain: всё, что есть в канале, — на экран
drain:
.read:
        mov     ebx, [pipe_fd]
        mov     ecx, buf
        mov     edx, 256
        SYSCALL SYS_READ
        test    eax, eax
        jle     .done
        mov     ecx, eax
        mov     esi, buf
        call    tputs_n
        jmp     .read
.done:
        ret

; report: EAX < 0 — сообщение об ошибке
report:
        test    eax, eax
        jns     .done
        neg     eax
        mov     byte [attr], ATTR_ERROR
        mov     esi, errors
.find:
        cmp     dword [esi], 0
        je      .number
        cmp     [esi], eax
        je      .found
        add     esi, 8
        jmp     .find
.found:
        mov     esi, [esi + 4]
        call    tputs
        jmp     .eol
.number:
        mov     esi, str_error
        call    tputs
        call    tputn
.eol:
        mov     al, 10
        call    tputc
        mov     byte [attr], ATTR_TEXT
.done:
        ret

; ============================================================================
;  Экран терминала
; ============================================================================

; set_size: ECX = ширина, EDX = высота окна -> cols, rows (курсор — в пределы)
set_size:
        pushad
        mov     [win_w], ecx
        mov     [win_h], edx
        shr     ecx, 3
        cmp     ecx, MAX_COLS
        jbe     .c
        mov     ecx, MAX_COLS
.c:
        mov     [cols], ecx
        shr     edx, 4
        cmp     edx, MAX_ROWS
        jbe     .r
        mov     edx, MAX_ROWS
.r:
        mov     [rows], edx
        mov     eax, [cur_x]
        cmp     eax, ecx
        jb      .x
        mov     dword [cur_x], 0
.x:
        mov     eax, [cur_y]
        cmp     eax, edx
        jb      .done
        dec     edx
        mov     [cur_y], edx
.done:
        popad
        ret

clear_screen:
        pushad
        mov     edi, chars
        mov     ecx, MAX_COLS * MAX_ROWS
        mov     al, ' '
        rep     stosb
        mov     edi, attrs
        mov     ecx, MAX_COLS * MAX_ROWS
        mov     al, ATTR_TEXT
        rep     stosb
        mov     dword [cur_x], 0
        mov     dword [cur_y], 0
        call    redraw
        popad
        ret

; redraw: всё окно — строками; потом курсор
redraw:
        pushad
        xor     eax, eax
        xor     edx, edx
        mov     ecx, [win_w]
        mov     esi, [win_h]
        mov     bl, BG
        call    wd_fill
        xor     edx, edx
.row:
        cmp     edx, [rows]
        jae     .cursor
        call    draw_row
        inc     edx
        jmp     .row
.cursor:
        call    cursor_on
        popad
        ret

; draw_row: EDX = строка — отрезками одного цвета
draw_row:
        pushad
        mov     ebp, edx
        imul    esi, edx, MAX_COLS      ; ESI = начало строки в массивах
        xor     ecx, ecx                ; столбец
.run:
        cmp     ecx, [cols]
        jae     .done
        mov     bl, [attrs + esi + ecx] ; цвет отрезка
        mov     edi, rowbuf
        mov     edx, ecx                ; начало отрезка
.char:
        cmp     ecx, [cols]
        jae     .flush
        cmp     [attrs + esi + ecx], bl
        jne     .flush
        mov     al, [chars + esi + ecx]
        stosb
        inc     ecx
        jmp     .char
.flush:
        mov     byte [edi], 0
        push    esi
        push    ecx
        mov     eax, edx
        shl     eax, 3                  ; x
        mov     edx, ebp
        shl     edx, 4                  ; y
        mov     esi, rowbuf
        mov     bh, BG
        call    wd_text
        pop     ecx
        pop     esi
        jmp     .run
.done:
        popad
        ret

; draw_cell: клетка (cur_x, cur_y); BH = фон (BG — обычная, 7 — курсор)
draw_cell:
        pushad
        mov     eax, [cur_y]
        imul    esi, eax, MAX_COLS
        add     esi, [cur_x]
        mov     al, [chars + esi]
        mov     [cellbuf], al
        mov     byte [cellbuf + 1], 0
        mov     bl, [attrs + esi]
        cmp     bh, BG
        je      .draw
        mov     bl, BG                  ; курсор: тёмный символ на светлом
.draw:
        mov     eax, [cur_x]
        shl     eax, 3
        mov     edx, [cur_y]
        shl     edx, 4
        mov     esi, cellbuf
        call    wd_text
        popad
        ret

cursor_on:
        push    ebx
        mov     bh, [cursor_bg]         ; 7 — в фокусе, 8 — нет (шаг 20)
        call    draw_cell
        pop     ebx
        ret

cursor_off:
        push    ebx
        mov     bh, BG
        call    draw_cell
        pop     ebx
        ret

; tputc_cursor: символ AL с курсором (ввод с клавиатуры)
tputc_cursor:
        call    cursor_off
        call    putc_raw
        call    cursor_on
        ret

; tputc / tputs / tputs_n — вывод (курсор убирается и ставится заново)
tputc:
        call    cursor_off
        call    putc_raw
        jmp     cursor_on

tputs:
        call    cursor_off
        push    esi
        push    eax
.next:
        lodsb
        test    al, al
        jz      .done
        call    putc_raw
        jmp     .next
.done:
        pop     eax
        pop     esi
        jmp     cursor_on

; tputs_n: ESI -> байты, ECX = сколько
tputs_n:
        call    cursor_off
        pushad
        jecxz   .done
.next:
        lodsb
        call    putc_raw
        loop    .next
.done:
        popad
        jmp     cursor_on

; tputn: EAX — десятичное число без знака; tputn2 — две цифры;
; tputn_signed — со знаком
tputn_signed:
        test    eax, eax
        jns     tputn
        push    eax
        mov     al, '-'
        call    tputc
        pop     eax
        neg     eax
tputn:
        pushad
        mov     edi, numbuf
        call    utoa
        mov     esi, numbuf
        call    tputs
        popad
        ret
tputn2:
        cmp     eax, 10
        jae     tputn
        push    eax
        mov     al, '0'
        call    tputc
        pop     eax
        jmp     tputn

; putc_raw: символ AL в массив и на экран (без курсора)
putc_raw:
        pushad
        cmp     al, 10
        je      .newline
        cmp     al, 13
        je      .cr
        cmp     al, 8
        je      .back
        cmp     al, 9
        je      .tab
        cmp     al, ' '
        jb      .done
        mov     ecx, [cur_y]
        imul    esi, ecx, MAX_COLS
        add     esi, [cur_x]
        mov     [chars + esi], al
        mov     bl, [attr]
        mov     [attrs + esi], bl
        mov     bh, BG
        call    draw_cell
        inc     dword [cur_x]
        mov     eax, [cur_x]
        cmp     eax, [cols]
        jb      .done
.newline:
        mov     dword [cur_x], 0
        inc     dword [cur_y]
        mov     eax, [cur_y]
        cmp     eax, [rows]
        jb      .done
        call    scroll
        jmp     .done
.cr:
        mov     dword [cur_x], 0
        jmp     .done
.back:
        cmp     dword [cur_x], 0
        je      .done
        dec     dword [cur_x]
        mov     ecx, [cur_y]
        imul    esi, ecx, MAX_COLS
        add     esi, [cur_x]
        mov     byte [chars + esi], ' '
        mov     bh, BG
        call    draw_cell
        jmp     .done
.tab:
        mov     al, ' '
        call    putc_raw
        test    dword [cur_x], 7
        jnz     .tab
.done:
        popad
        ret

; scroll: всё на строку вверх, последняя — пустая; курсор — на неё
scroll:
        pushad
        mov     edi, chars
        mov     esi, chars + MAX_COLS
        mov     ecx, MAX_COLS * (MAX_ROWS - 1)
        rep     movsb
        mov     edi, attrs
        mov     esi, attrs + MAX_COLS
        mov     ecx, MAX_COLS * (MAX_ROWS - 1)
        rep     movsb
        mov     eax, [rows]
        dec     eax
        mov     [cur_y], eax
        imul    edi, eax, MAX_COLS
        push    edi
        add     edi, chars
        mov     ecx, MAX_COLS
        mov     al, ' '
        rep     stosb
        pop     edi
        add     edi, attrs
        mov     ecx, MAX_COLS
        mov     al, ATTR_TEXT
        rep     stosb
        ; На экран: весь текст заново (без заливки — строки с фоном)
        xor     edx, edx
.row:
        cmp     edx, [rows]
        jae     .done
        call    draw_row
        inc     edx
        jmp     .row
.done:
        popad
        ret

; ============================================================================
;  Строки
; ============================================================================

skip_spaces:
        cmp     byte [esi], ' '
        jne     .done
        inc     esi
        jmp     skip_spaces
.done:
        ret

; streq: ESI, EDI -> строки. ZF = 1 — равны
streq:
        push    eax
        push    esi
        push    edi
.next:
        mov     al, [esi]
        cmp     al, [edi]
        jne     .done
        inc     esi
        inc     edi
        test    al, al
        jnz     .next
.done:
        pop     edi
        pop     esi
        pop     eax
        ret

        section .data
title       db 'Terminal', 0
cursor_bg   db 7                    ; фон курсора: 7 — окно в фокусе, 8 — нет
banner      db 'AsmOS terminal. Type help for commands.', 10, 0
str_prompt  db '> ', 0
str_dot     db '.', 0
str_ctrl_c  db '^C', 10, 0
str_root    db '/', 0
str_size_sep db '  ', 0
str_uptime  db 'up ', 0
str_seconds db ' s', 10, 0
str_started db '] started in background', 10, 0
str_exit_code db '[exit code ', 0
str_bracket db ']', 10, 0
str_error   db 'error ', 0
str_help:
        db      'help            this text', 10
        db      'ls [path]       list a directory (current one by default)', 10
        db      'cd [path], pwd  change / show the current directory', 10
        db      'cat file        print a file', 10
        db      'echo text       print text', 10
        db      'date, uptime    clock (CMOS) and time since boot', 10
        db      'mkdir path, rm path', 10
        db      'cls, exit', 10
        db      'name            run /BIN/NAME.EXE, its output here (Ctrl+C - kill)', 10
        db      'name &          run in background (windowed programs)', 10, 0

        align   4
commands:
        dd      s_help, cmd_help
        dd      s_ls, cmd_ls
        dd      s_cd, cmd_cd
        dd      s_pwd, cmd_pwd
        dd      s_cat, cmd_cat
        dd      s_echo, cmd_echo
        dd      s_date, cmd_date
        dd      s_uptime, cmd_uptime
        dd      s_mkdir, cmd_mkdir
        dd      s_rm, cmd_rm
        dd      s_cls, cmd_cls
        dd      s_exit, cmd_exit
        dd      0
s_help      db 'help', 0
s_ls        db 'ls', 0
s_cd        db 'cd', 0
s_pwd       db 'pwd', 0
s_cat       db 'cat', 0
s_echo      db 'echo', 0
s_date      db 'date', 0
s_uptime    db 'uptime', 0
s_mkdir     db 'mkdir', 0
s_rm        db 'rm', 0
s_cls       db 'cls', 0
s_exit      db 'exit', 0

        align   4
errors:
        dd      3, e_notfound           ; FS_E_NOTFOUND
        dd      4, e_notdir             ; FS_E_NOTDIR
        dd      5, e_isdir              ; FS_E_ISDIR
        dd      12, e_exists            ; FS_E_EXISTS
        dd      13, e_badname           ; FS_E_BADNAME
        dd      16, e_notempty          ; FS_E_NOTEMPTY
        dd      17, e_busy              ; FS_E_BUSY
        dd      18, e_denied            ; FS_E_DENIED
        dd      19, e_nodev             ; FS_E_NODEV
        dd      E_NOPROC, e_noproc
        dd      E_NOEXEC, e_noexec
        dd      E_FAULT, e_fault
        dd      0
e_notfound  db 'not found', 0
e_exists    db 'already exists', 0
e_notdir    db 'not a directory', 0
e_isdir     db 'is a directory', 0
e_badname   db 'bad name (8.3)', 0
e_notempty  db 'directory not empty', 0
e_busy      db 'busy (open)', 0
e_denied    db 'denied', 0
e_nodev     db 'no such disk', 0
e_noproc    db 'no such program', 0
e_noexec    db 'not an AsmOS program', 0
e_fault     db 'bad address', 0

        section .bss
        alignb  4
win_w       resd 1
win_h       resd 1
cols        resd 1
rows        resd 1
cur_x       resd 1
cur_y       resd 1
line_len    resd 1
args        resd 1
pipe_fd     resd 1
child       resd 1
now         resb datetime_size
entry       resb dirent_size
attr        resb 1
cellbuf     resb 2
line        resb LINE_MAX
cmd         resb 32
numbuf      resb 12
rowbuf      resb MAX_COLS + 1
buf         resb 256
chars       resb MAX_COLS * MAX_ROWS
attrs       resb MAX_COLS * MAX_ROWS

        section .bss
cwd_buf     resb CWD_MAX
        PE_END
