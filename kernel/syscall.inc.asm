; ============================================================================
;  AsmOS
;  kernel/syscall.inc.asm — системные вызовы
;
;  Программа в кольце 3 не может ни вызвать подпрограмму ядра, ни
;  прочитать его память: страницы ядра без бита U/S. Единственная дверь —
;  INT 80h. Шлюз этого вектора — с DPL 3 (остальные — DPL 0, и INT на
;  них из кольца 3 даёт #GP). Процессор переключается на стек ядра
;  процесса (TSS.ESP0), кладёт SS, ESP, EFLAGS, CS, EIP кольца 3, а
;  isr_common — остальные регистры. Получается тот же кадр, что у
;  любого прерывания: номер вызова и аргументы читаются из него, результат
;  пишется в его EAX — POPAD вернёт его программе.
;
;  Соглашение (include/syscall.inc.asm): EAX = номер, аргументы — EBX,
;  ECX, EDX, ESI, EDI. Результат в EAX: >= 0 — успех, < 0 — минус код
;  ошибки. Остальные регистры программы не меняются: их восстановит POPAD.
;
;  Внутри ядра обработчик вызова получает аргументы в регистрах и
;  возвращает, как все подпрограммы ядра: CF = 0 — EAX = результат,
;  CF = 1 — EAX = код ошибки (положительный); знак ставит диспетчер.
;
;  Недоверие к программе. Каждый указатель от программы проверяется:
;  весь буфер должен лежать в пространстве программы (>= USER_BASE) и
;  быть отображён с U/S (и R/W, если ядро будет туда писать). Иначе
;  программа могла бы попросить ядро прочитать файл «в» код ядра.
;
;  Буфер-посредник. Диск пишет данные из обработчика IRQ 14 — в момент,
;  когда процессор может работать в другом процессе, с другим CR3. Адрес
;  буфера программы там означает чужую память. Поэтому файловые данные
;  идут через буфер ядра (sys_bounce, общий для всех: им владеет тот,
;  кто держит fs_lock), а между ним и программой их копирует сам
;  процесс, со своим CR3.
; ============================================================================

SYS_BOUNCE_SIZE equ 4096
SYS_PATH_MAX    equ 256                 ; путь от программы, с нулём

        section .text

; ----------------------------------------------------------------------------
;  syscall_init — шлюз INT 80h и обработчик страничных ошибок
; ----------------------------------------------------------------------------
syscall_init:
        push    eax
        push    edx
        mov     eax, SYSCALL_VECTOR
        mov     edx, syscall_entry
        call    int_set_handler
..@syscall_init.dpl3:
        mov     byte [idt + SYSCALL_VECTOR * 8 + 5], GATE_USER_INT
..@syscall_init.pf:
        mov     eax, EXC_PF
        mov     edx, page_fault
        call    int_set_handler
        pop     edx
        pop     eax
        ret

; ----------------------------------------------------------------------------
;  syscall_entry — диспетчер (обработчик вектора 80h)
;  Вход: EBX -> кадр
; ----------------------------------------------------------------------------
syscall_entry:
        mov     eax, [ebx + int_frame.eax]
        cmp     eax, SYS_COUNT
        jae     .bad
        inc     dword [sys_counts + eax * 4]
..@syscall_entry.args:
        push    ebx                     ; кадр — на стек: EBX уйдёт под аргумент
        mov     ecx, [ebx + int_frame.ecx]
        mov     edx, [ebx + int_frame.edx]
        mov     esi, [ebx + int_frame.esi]
        mov     edi, [ebx + int_frame.edi]
        mov     ebx, [ebx + int_frame.ebx]
..@syscall_entry.sti:
        sti                             ; вызов может ждать (диск, клавиатуру)
        call    [sys_table + eax * 4]
        cli
        pop     ebx
..@syscall_entry.error:
        jnc     .ok
        neg     eax
.ok:
        mov     [ebx + int_frame.eax], eax
        ret
.bad:
        mov     dword [ebx + int_frame.eax], -E_BADCALL
        ret

; ============================================================================
;  Проверка указателей программы
; ============================================================================

; ----------------------------------------------------------------------------
;  user_check — можно ли ядру работать с буфером программы
;  Вход: EAX = адрес, ECX = длина, DL = 1 — ядро будет писать
;  Выход: CF = 1 — нельзя
;  Страницы буфера проверяются по каталогу текущего процесса. Страницы
;  стека, которых ещё нет, отображаются: буфер в нетронутой части стека
;  законен (иначе ядро получило бы #PF на него в кольце 0).
; ----------------------------------------------------------------------------
user_check:
        pushad
        jecxz   .ok
        movzx   ebp, dl                 ; vmm_translate портит EDX и ECX
        cmp     eax, USER_BASE
        jb      .fail
        mov     esi, eax
        add     esi, ecx
        jc      .fail
        cmp     esi, USER_STACK_TOP
        ja      .fail
        dec     esi                     ; ESI = последний байт
        and     eax, PG_ADDR_MASK
        mov     ebx, [cur_proc]
        mov     ebx, [ebx + proc.page_dir]
.page:
        call    vmm_translate           ; ECX = права
..@user_check.mapped:
        jnc     .present
..@user_check.grow:
        call    user_grow_stack         ; нет страницы: может, это стек
        jc      .fail
        jmp     .next
.present:
        test    ecx, PG_USER
        jz      .fail
        test    ebp, ebp
        jz      .next
        test    ecx, PG_WRITE
        jz      .fail
.next:
        add     eax, PAGE_SIZE
        cmp     eax, esi
        jbe     .page
.ok:
        popad
        clc
        ret
.fail:
        popad
        stc
        ret

; ----------------------------------------------------------------------------
;  user_strcpy — скопировать строку программы в ядро
;  Вход: ESI -> строка программы, EDI -> буфер ядра (SYS_PATH_MAX байт)
;  Выход: CF = 1 — EAX = E_FAULT (не в памяти программы) или E_INVAL
;         (длиннее SYS_PATH_MAX - 1)
;  user_strncpy — то же, размер буфера (с нулём) — в ECX (шаг 28)
;  Каждая страница проверяется, когда строка в неё заходит.
; ----------------------------------------------------------------------------
user_strcpy:
        push    ecx
        mov     ecx, SYS_PATH_MAX
        call    user_strncpy
        pop     ecx
        ret

user_strncpy:
        push    ecx
        push    edx
        push    esi
        push    edi
        push    ebp
        mov     ebp, ecx                ; EBP = размер: первый символ
        xor     edx, edx                ; только чтение
.char:
        test    esi, PAGE_SIZE - 1
        jz      .check
        cmp     ecx, ebp                ; первый символ — проверить всегда
        jne     .copy
.check:
        push    ecx
        mov     eax, esi
        mov     ecx, 1
        call    user_check
        pop     ecx
        jc      .fault
.copy:
        lodsb
        stosb
        test    al, al
        jz      .done
        dec     ecx
        jnz     .char
        mov     eax, E_INVAL
        jmp     .fail
.fault:
        mov     eax, E_FAULT
.fail:
        pop     ebp
        pop     edi
        pop     esi
        pop     edx
        pop     ecx
        stc
        ret
.done:
        pop     ebp
        pop     edi
        pop     esi
        pop     edx
        pop     ecx
        clc
        ret

; fd_get: EBX = fd -> ESI -> ячейка таблицы, EAX = значение;
; CF = 1 — EAX = E_BADFD (вне таблицы или свободен)
fd_get:
        cmp     ebx, PROC_FDS
        jae     .bad
        mov     esi, [cur_proc]
        lea     esi, [esi + proc.fds + ebx * 4]
        mov     eax, [esi]
        cmp     eax, FD_FREE
        je      .bad
        clc
        ret
.bad:
        mov     eax, E_BADFD
        stc
        ret

; fs_error: CF = 1 и EAX = код файловой системы — оставить как есть
; (коды FS_E_* и E_* не пересекаются: 1..18 и 100..)

; ============================================================================
;  Обработчики вызовов
;  Вход: аргументы в EBX, ECX, EDX, ESI, EDI. Выход: CF, EAX.
;  Могут портить любые регистры (кадр восстановит регистры программы).
; ============================================================================

; SYS_EXIT: EBX = код
sys_exit:
        mov     eax, ebx
        jmp     proc_exit

; SYS_GETPID
sys_getpid:
        mov     eax, [cur_proc]
        mov     eax, [eax + proc.pid]
        clc
        ret

; SYS_TIME
sys_time:
        call    timer_uptime_ms
        clc
        ret

; SYS_SLEEP: EBX = мс
sys_sleep:
        mov     eax, ebx
        call    timer_sleep
        xor     eax, eax
        clc
        ret

; SYS_YIELD
sys_yield:
        call    sched_yield
        xor     eax, eax
        clc
        ret

; SYS_KILL: EBX = pid
sys_kill:
        mov     eax, ebx
        call    proc_kill
        jc      .done
        xor     eax, eax
.done:
        ret

; SYS_WAIT: EBX = pid
; SYS_WAIT: EBX = pid, ECX = 0 / WAIT_NOHANG
sys_wait:
        mov     eax, ebx
        cmp     ecx, WAIT_NOHANG
        jne     proc_wait
        call    proc_find               ; не ждать: ещё работает — E_AGAIN
        jc      proc_wait               ; (нет такого — пусть ответит он)
        mov     edx, [cur_proc]
        mov     edx, [edx + proc.pid]
        cmp     [ebx + proc.parent], edx
        jne     proc_wait
        cmp     dword [ebx + proc.state], P_ZOMBIE
        je      proc_wait
        mov     eax, E_AGAIN
        stc
        ret

; ----------------------------------------------------------------------------
;  SYS_SPAWN: EBX -> имя встроенной программы или путь к файлу (от корня),
;  ECX = 0 — вывод потомка на консоль, родитель ждёт (SYS_WAIT);
;        fd канала (свой, конец для чтения) — STDOUT и STDERR потомка
;        пишут в этот канал;
;        SPAWN_DETACHED — ждать не будем, потомка уберёт ядро
;  EDX -> строка аргументов (до SPAWN_ARGS_MAX с нулём) или 0 — без них
;  (шаг 28). Строка копируется в кучу ядра, оттуда proc_spawn_args кладёт
;  её на вершину стека потомка.
; ----------------------------------------------------------------------------
SPN_ARGS        equ SYS_PATH_MAX        ; на стеке: имя, за ним -> аргументы

sys_spawn:
        push    dword 0                 ; SPN_ARGS: копия аргументов (0 — нет)
        sub     esp, SYS_PATH_MAX
        mov     ebp, ecx                ; EBP = режим
..@sys_spawn.args:
        test    edx, edx
        jz      .mode
        push    edx
        mov     ecx, SPAWN_ARGS_MAX
        call    kmalloc                 ; EAX -> буфер
        pop     esi
        jc      .nomem
        mov     [esp + SPN_ARGS], eax
        mov     edi, eax
        mov     ecx, SPAWN_ARGS_MAX
        call    user_strncpy            ; E_FAULT / E_INVAL (длиннее)
        jc      .done
.mode:
        xor     edi, edi                ; EDI -> канал (0 — нет)
        mov     ecx, ebp
        test    ecx, ecx
        jz      .name
        cmp     ecx, SPAWN_DETACHED
        je      .name
..@sys_spawn.pipe_fd:
        push    ebx
        mov     ebx, ecx
        call    fd_get                  ; EAX = значение
        pop     ebx
        jc      .done
        push    ebx
        call    fd_is_pipe              ; EBX -> pipe, ECX = конец
        mov     edi, ebx
        pop     ebx
        jnc     .badfd
        cmp     ecx, PIPE_READ
        jne     .badfd
.name:
        push    edi
        mov     esi, ebx
        lea     edi, [esp + 4]
        call    user_strcpy
        pop     edi
        jc      .done
        mov     esi, esp
        ; Основа относительного пути — текущий каталог (шаг 31); её надо
        ; закрыть и при ошибке, поэтому она — на стеке
..@sys_spawn.cwd:
        call    fs_lock_acquire
        call    cwd_base_open           ; EAX = основа (0 — корень)
        call    fs_lock_release
        jc      .done
        push    eax
        lea     esi, [esp + 4]
        mov     ebx, [esp + 4 + SPN_ARGS] ; EBX -> аргументы (или 0)
        mov     edx, [cur_proc]
        mov     edx, [edx + proc.pid]
        xor     ecx, ecx                ; родитель будет ждать
        cmp     ebp, SPAWN_DETACHED
        jne     .spawn
        inc     ecx                     ; уберёт ядро
.spawn:
        call    proc_spawn_args
        pop     ebx                     ; основа
        pushfd
        push    eax
        test    ebx, ebx
        jz      .no_base
        call    fs_lock_acquire
        mov     eax, ebx
        call    fs_close
        call    fs_lock_release
.no_base:
        pop     eax
        popfd
        jc      .done
..@sys_spawn.pipe_out:
        test    edi, edi
        jz      .ok
        ; Вывод потомка — в канал. Потомок ещё не выполнялся (ядро не
        ; вытесняемое), так что его STDOUT/STDERR меняем до первой команды
        push    eax
        call    proc_find               ; EBX -> proc
        lea     eax, [edi + PIPE_WRITE]
        mov     [ebx + proc.fds + 4], eax
        mov     [ebx + proc.fds + 8], eax
        add     dword [edi + pipe.writers], 2
        pop     eax
.ok:
        clc
.done:
        lea     esp, [esp + SYS_PATH_MAX] ; LEA флагов не меняет
        pushfd                          ; копию аргументов — в кучу (она уже
        push    eax                     ; на стеке потомка)
        mov     eax, [esp + 8]
        test    eax, eax
        jz      .no_args
        call    kfree
.no_args:
        pop     eax
        popfd
        lea     esp, [esp + 4]
        ret
.nomem:
        mov     eax, E_NOMEM
        stc
        jmp     .done
.badfd:
        mov     eax, E_BADFD
        stc
        jmp     .done

; SYS_PIPE: -> fd (конец для чтения)
sys_pipe:
        mov     esi, [cur_proc]
        xor     edx, edx
.find:
        cmp     dword [esi + proc.fds + edx * 4], FD_FREE
        je      .have
        inc     edx
        cmp     edx, PROC_FDS
        jb      .find
        mov     eax, E_MFILE
        stc
        ret
.have:
        call    pipe_create
        jc      .nomem
        or      eax, PIPE_READ
        mov     [esi + proc.fds + edx * 4], eax
        mov     eax, edx
        clc
        ret
.nomem:
        mov     eax, E_NOMEM
        stc
        ret

; ----------------------------------------------------------------------------
;  SYS_DIR_READ: EBX = fd каталога, ECX = номер элемента, EDX -> dirent
;  Выход: 1 — элемент в буфере, 0 — номер за концом каталога
;  Без состояния: номер задаёт программа (0, 1, 2, ...).
; ----------------------------------------------------------------------------
sys_dir_read:
        mov     ebp, ecx                ; номер
        mov     edi, edx                ; буфер программы
        call    fd_get
        jc      .ret
        call    fd_is_file
        jnc     .badfd
        mov     ebx, eax                ; FILE_ID
        mov     eax, edi
        mov     ecx, dirent_size
        mov     dl, 1
        call    user_check
        jc      .fault
        sub     esp, fs_stat_size
        call    fs_lock_acquire
        mov     eax, ebx
        call    fs_dir_count            ; ECX = элементов
        jc      .unlock
        cmp     ebp, ecx
        jae     .end
        mov     ecx, ebp
        mov     eax, ebx
        call    fs_dir_seek
        jc      .unlock
        push    edi
        lea     edi, [esp + 4]
        mov     eax, ebx
        call    fs_dir_info
        pop     edi
        jc      .unlock
        call    fs_lock_release
        ; fs_stat -> dirent
        mov     eax, [esp + fs_stat.size]
        mov     [edi + dirent.size], eax
        mov     al, [esp + fs_stat.type]
        mov     [edi + dirent.type], al ; FS_TYPE_* = DT_*
        mov     al, [esp + fs_stat.attr]
        mov     [edi + dirent.attr], al
        mov     ax, [esp + fs_stat.mdate]
        mov     [edi + dirent.mdate], ax
        mov     ax, [esp + fs_stat.mtime]
        mov     [edi + dirent.mtime], ax
        mov     word [edi + dirent.pad], 0
        lea     esi, [esp + fs_stat.name]
        add     edi, dirent.name
        mov     ecx, 255
.copy:
        lodsb
        stosb
        test    al, al
        loopnz  .copy
        mov     byte [edi], 0
        add     esp, fs_stat_size
        mov     eax, 1
        clc
.ret:
        ret
.end:
        call    fs_lock_release
        add     esp, fs_stat_size
        xor     eax, eax
        clc
        ret
.unlock:
        call    fs_lock_release
        add     esp, fs_stat_size
        stc
        ret
.badfd:
        mov     eax, E_BADFD
        stc
        ret
.fault:
        mov     eax, E_FAULT
        stc
        ret

; SYS_DATETIME: EBX -> datetime — дата и время часов CMOS
sys_datetime:
        mov     eax, ebx
        mov     ecx, datetime_size
        mov     dl, 1
        call    user_check
        jc      .fault
        call    rtc_read
        mov     eax, [rtc_now_year]
        mov     [ebx + datetime.year], ax
        mov     al, [rtc_now_month]
        mov     [ebx + datetime.month], al
        mov     al, [rtc_now_day]
        mov     [ebx + datetime.day], al
        mov     al, [rtc_now_hour]
        mov     [ebx + datetime.hour], al
        mov     al, [rtc_now_minute]
        mov     [ebx + datetime.minute], al
        mov     al, [rtc_now_second]
        mov     [ebx + datetime.second], al
        mov     byte [ebx + datetime.pad], 0
        xor     eax, eax
        clc
        ret
.fault:
        mov     eax, E_FAULT
        stc
        ret

; ----------------------------------------------------------------------------
;  SYS_WRITE: EBX = fd, ECX -> данные, EDX = байт
; ----------------------------------------------------------------------------
sys_write:
        mov     ebp, ecx                ; EBP -> данные
        mov     edi, edx                ; EDI = длина
        call    fd_get
        jc      .ret
        push    eax
        mov     eax, ebp
        mov     ecx, edi
        xor     edx, edx                ; ядро будет только читать
        call    user_check
        pop     eax
        jc      .fault
..@sys_write.is_console:
        cmp     eax, FD_CONSOLE
        je      .console
        cmp     eax, FD_KEYBOARD
        je      .badfd
..@sys_write.pipe_or_file:
        call    fd_is_pipe              ; канал: EBX, ECX — конец
        jnc     .file
        cmp     ecx, PIPE_WRITE
        jne     .badfd
        mov     esi, ebp
        mov     ecx, edi
        jmp     pipe_write              ; (возврат — его)
.file:
        ; --- Файл: порциями через буфер-посредник ---
        mov     ebx, eax                ; EBX = FILE_ID
        xor     edx, edx                ; EDX = записано всего
        call    fs_lock_acquire
.chunk:
        test    edi, edi
        jz      .file_done
        mov     ecx, edi
        cmp     ecx, SYS_BOUNCE_SIZE
        jbe     .size
        mov     ecx, SYS_BOUNCE_SIZE
.size:
        push    ecx
        mov     esi, ebp
        push    edi
        mov     edi, sys_bounce
        rep     movsb                   ; программа -> ядро
        pop     edi
        pop     ecx
        mov     eax, ebx
        mov     esi, sys_bounce
        call    fs_write                ; EAX = записано
        jc      .file_error
        add     edx, eax
        add     ebp, eax
        sub     edi, eax
        cmp     eax, ecx
        je      .chunk                  ; меньше — диск заполнился
.file_done:
        call    fs_lock_release
        mov     eax, edx
        clc
        ret
.file_error:
        test    edx, edx                ; что-то уже записали — это и
        jnz     .file_done              ; вернуть, ошибку — в следующий раз
        call    fs_lock_release
        stc
        ret
        ; --- Консоль ---
.console:
        mov     esi, ebp
        mov     ecx, edi
        jecxz   .console_done
.putc:
        lodsb
        call    con_putc
        loop    .putc
.console_done:
        mov     eax, edi
        clc
.ret:
        ret
.badfd:
        mov     eax, E_BADFD
        stc
        ret
.fault:
        mov     eax, E_FAULT
        stc
        ret

; ----------------------------------------------------------------------------
;  SYS_READ: EBX = fd, ECX -> буфер, EDX = байт
;  Клавиатура: ждать хотя бы одного символа, потом забрать, сколько
;  уже есть (не больше EDX). Отпускания и клавиши без символа
;  пропускаются. Читать может только процесс на переднем плане.
; ----------------------------------------------------------------------------
sys_read:
        mov     ebp, ecx                ; EBP -> буфер
        mov     edi, edx                ; EDI = длина
        call    fd_get
        jc      .ret
        push    eax
        mov     eax, ebp
        mov     ecx, edi
        mov     dl, 1                   ; ядро будет писать
        call    user_check
        pop     eax
        jc      .fault
..@sys_read.is_keyboard:
        cmp     eax, FD_KEYBOARD
        je      .keyboard
        cmp     eax, FD_CONSOLE
        je      .badfd
..@sys_read.pipe_or_file:
        call    fd_is_pipe
        jnc     .file
        cmp     ecx, PIPE_READ
        jne     .badfd
        mov     ecx, edi
        mov     edi, ebp
        call    pipe_read               ; не ждёт: сколько есть
        clc
        ret
.file:
        ; --- Файл ---
        mov     ebx, eax
        xor     edx, edx                ; прочитано всего
        call    fs_lock_acquire
.chunk:
        test    edi, edi
        jz      .file_done
        mov     ecx, edi
        cmp     ecx, SYS_BOUNCE_SIZE
        jbe     .size
        mov     ecx, SYS_BOUNCE_SIZE
.size:
        mov     eax, ebx
        push    edi
        mov     edi, sys_bounce
        call    fs_read                 ; EAX = прочитано
        pop     edi
        jc      .file_error
        push    ecx
        mov     ecx, eax
        mov     esi, sys_bounce
        push    edi
        mov     edi, ebp
        rep     movsb                   ; ядро -> программа
        pop     edi
        pop     ecx
        add     edx, eax
        add     ebp, eax
        sub     edi, eax
        cmp     eax, ecx
        je      .chunk                  ; меньше — конец файла
.file_done:
        call    fs_lock_release
        mov     eax, edx
        clc
        ret
.file_error:
        test    edx, edx
        jnz     .file_done
        call    fs_lock_release
        stc
        ret
        ; --- Клавиатура ---
.keyboard:
        xor     edx, edx                ; прочитано
        test    edi, edi
        jz      .kbd_done
        mov     esi, [cur_proc]
.kbd_next:
        cli
        call    kbd_poll
        jz      .kbd_empty
        test    eax, KEV_RELEASED
        jnz     .kbd_next
        test    al, al
        jz      .kbd_next               ; клавиша без символа
        mov     [ebp + edx], al
        inc     edx
        cmp     edx, edi
        jb      .kbd_next
        jmp     .kbd_done
.kbd_empty:
        test    edx, edx
        jnz     .kbd_done               ; что-то уже есть — вернуть
..@sys_read.wait:
        cmp     dword [esi + proc.killed], 0
        jne     .intr
        mov     eax, [esi + proc.pid]
        cmp     eax, [foreground]
        jne     .denied
        mov     eax, kbd_buffer         ; kbd_push разбудит
        push    edx
        xor     edx, edx
        call    sched_sleep
        pop     edx
        jmp     .kbd_next
.kbd_done:
        sti
        mov     eax, edx
        clc
.ret:
        ret
.intr:
        sti
        mov     eax, E_INTR
        stc
        ret
.denied:
        sti
        mov     eax, E_DENIED
        stc
        ret
.badfd:
        mov     eax, E_BADFD
        stc
        ret
.fault:
        mov     eax, E_FAULT
        stc
        ret

; ----------------------------------------------------------------------------
;  SYS_OPEN: EBX -> путь, ECX = режим (O_READ / O_WRITE / O_APPEND)
;  Относительный путь — от корня (текущего каталога у процесса пока нет).
; ----------------------------------------------------------------------------
sys_open:
        cmp     ecx, O_APPEND
        ja      .inval
        mov     ebp, ecx                ; EBP = режим
        ; Свободный дескриптор (0..2 тоже можно, если их закрыли)
        mov     edi, [cur_proc]
        xor     edx, edx
.find:
        cmp     dword [edi + proc.fds + edx * 4], FD_FREE
        je      .have_fd
        inc     edx
        cmp     edx, PROC_FDS
        jb      .find
        mov     eax, E_MFILE
        stc
        ret
.have_fd:
        push    edx                     ; [esp] = номер дескриптора
        sub     esp, SYS_PATH_MAX
        mov     esi, ebx
        mov     edi, esp
        call    user_strcpy
        jc      .out
        call    fs_lock_acquire
        mov     esi, esp
        push    ebp
        mov     ebp, fs_open            ; относительный путь — от текущего
        call    fs_cwd_call             ; каталога процесса (шаг 31)
        pop     ebp
        jnc     .opened
        cmp     ebp, O_READ             ; нет файла: читать нечего,
        je      .unlock                 ; писать — создать
        cmp     eax, FS_E_NOTFOUND
        jne     .unlock
        push    ebp
        mov     ebp, fs_create
        call    fs_cwd_call             ; EAX = FILE_ID
        pop     ebp
        jc      .unlock
        jmp     .ready
.opened:
        mov     ebx, eax                ; EBX = FILE_ID (закрыть при ошибке)
        cmp     ebp, O_WRITE
        jne     .append
        call    fs_truncate             ; позиция 0 — файл пуст
        jc      .close
        jmp     .ready_ebx
.append:
        cmp     ebp, O_APPEND
        jne     .ready_ebx
        sub     esp, fs_stat_size       ; позиция — в конец
        mov     edi, esp
        call    fs_info
        mov     edx, [esp + fs_stat.size]
        lea     esp, [esp + fs_stat_size]
        jc      .close
        mov     eax, ebx
        call    fs_seek
        jc      .close
.ready_ebx:
        mov     eax, ebx
.ready:
        call    fs_lock_release
        add     esp, SYS_PATH_MAX
        pop     edx
        mov     edi, [cur_proc]
        mov     [edi + proc.fds + edx * 4], eax
        mov     eax, edx                ; результат — номер дескриптора
        clc
        ret
.close:
        push    eax                     ; код ошибки
        mov     eax, ebx
        call    fs_close
        pop     eax
.unlock:
        call    fs_lock_release
.out:
        add     esp, SYS_PATH_MAX + 4
        stc
        ret
.inval:
        mov     eax, E_INVAL
        stc
        ret

; ----------------------------------------------------------------------------
;  SYS_CLOSE: EBX = fd
; ----------------------------------------------------------------------------
sys_close:
        call    fd_get
        jc      .done
        mov     dword [esi], FD_FREE
        call    fs_lock_acquire         ; (файлу — нужна, каналу — не мешает)
        call    fd_release
        call    fs_lock_release
.ok:
        xor     eax, eax
        clc
.done:
        ret

; ----------------------------------------------------------------------------
;  SYS_SEEK: EBX = fd, ECX = позиция
; ----------------------------------------------------------------------------
sys_seek:
        call    fd_get
        jc      .done
        call    fd_is_file
        jnc     .badfd
        mov     edx, ecx
        call    fs_lock_acquire
        call    fs_seek
        call    fs_lock_release         ; флаги не меняет
        jc      .done
        mov     eax, edx
        clc
.done:
        ret
.badfd:
        mov     eax, E_BADFD
        stc
        ret

; ----------------------------------------------------------------------------
;  SYS_FSTAT: EBX = fd, ECX -> fstat (шаг 28)
;  Файл: размер, атрибуты, дата, позиция; каталог: тип DT_DIR, позиция —
;  курсор; консоль и клавиатура — DT_CHAR, канал — DT_PIPE (остальное 0).
;  Нужен libc: размер для fseek(SEEK_END), isatty — по типу.
; ----------------------------------------------------------------------------
sys_fstat:
        mov     edi, ecx                ; EDI -> fstat программы
        call    fd_get                  ; EAX = значение
        jc      .ret
        push    eax
        mov     eax, edi
        mov     ecx, fstat_size
        mov     dl, 1                   ; ядро будет писать
        call    user_check
        pop     eax
        jc      .fault
        xor     ecx, ecx                ; обнулить всю структуру
        mov     [edi + fstat.size], ecx
        mov     [edi + fstat.type], ecx ; type, attr, mdate
        mov     [edi + fstat.mtime], ecx ; mtime, pad
        mov     [edi + fstat.position], ecx
..@sys_fstat.file:
        call    fd_is_file
        jc      .file
        mov     byte [edi + fstat.type], DT_CHAR
        cmp     eax, FD_KEYBOARD        ; FD_KEYBOARD, FD_CONSOLE — устройства
        jae     .ok
        mov     byte [edi + fstat.type], DT_PIPE
.ok:
        xor     eax, eax
        clc
.ret:
        ret
.file:
        sub     esp, fs_stat_size
        push    edi
        lea     edi, [esp + 4]
        call    fs_lock_acquire
        call    fs_info                 ; EAX = FILE_ID
        call    fs_lock_release         ; флаги не меняет
        pop     edi
        jc      .unwind
        mov     eax, [esp + fs_stat.size]
        mov     [edi + fstat.size], eax
        mov     al, [esp + fs_stat.type]
        mov     [edi + fstat.type], al  ; FS_TYPE_* = DT_*
        mov     al, [esp + fs_stat.attr]
        mov     [edi + fstat.attr], al
        mov     ax, [esp + fs_stat.mdate]
        mov     [edi + fstat.mdate], ax
        mov     ax, [esp + fs_stat.mtime]
        mov     [edi + fstat.mtime], ax
        mov     eax, [esp + fs_stat.position]
        mov     [edi + fstat.position], eax
        add     esp, fs_stat_size
        jmp     .ok
.unwind:
        add     esp, fs_stat_size
        stc
        ret
.fault:
        mov     eax, E_FAULT
        stc
        ret

; ----------------------------------------------------------------------------
;  SYS_MKDIR, SYS_REMOVE: EBX -> путь
; ----------------------------------------------------------------------------
sys_mkdir:
        mov     ebp, fs_mkdir
        jmp     sys_path_op
sys_remove:
        mov     ebp, fs_remove
sys_path_op:
        sub     esp, SYS_PATH_MAX
        mov     esi, ebx
        mov     edi, esp
        call    user_strcpy
        jc      .done
        call    fs_lock_acquire
        mov     esi, esp
        call    fs_cwd_call             ; от текущего каталога (шаг 31)
        call    fs_lock_release
        jc      .done
        xor     eax, eax
.done:
        lea     esp, [esp + SYS_PATH_MAX]
        ret

; ----------------------------------------------------------------------------
;  Текущий каталог процесса (шаг 31)
;
;  proc.cwd — путь от корня («/», «/SRC», «/hd0/TCC/LIB»). Относительные
;  пути вызовов OPEN, MKDIR, REMOVE, CHDIR, SPAWN считаются от него:
;  каталог открывается и служит основой для fs_open (как mon_cwd у
;  монитора), потом закрывается. Новый процесс получает каталог
;  родителя (proc_spawn).
; ----------------------------------------------------------------------------

; cwd_base_open: ESI -> путь (копия в ядре). Под fs_lock.
; Выход: CF = 0 — EAX = FILE_ID каталога-основы, 0 — корень (путь
; абсолютный или текущий каталог — корень); CF = 1 — EAX = код fs
cwd_base_open:
        cmp     byte [esi], '/'
        je      .root
        cmp     byte [esi], '\'
        je      .root
        push    esi
        mov     esi, [cur_proc]
        lea     esi, [esi + proc.cwd]
..@cwd_base_open.root_cwd:
        cmp     word [esi], '/'         ; «/» и нуль — корень
        je      .root_pop
        xor     eax, eax
        call    fs_open                 ; каталог, от корня
        pop     esi
        ret
.root_pop:
        pop     esi
.root:
        xor     eax, eax                ; CF = 0
        ret

; fs_cwd_call: ESI -> путь, EBP -> функция fs с входом «EAX = основа,
; ESI -> путь» (fs_open, fs_create, fs_mkdir, fs_remove). Под fs_lock.
; Выход — её: EAX, CF. Основа закрывается
fs_cwd_call:
        push    ebx
        call    cwd_base_open
        jc      .out
        mov     ebx, eax                ; EBX = основа (0 — корень)
        call    ebp
        pushfd
        test    ebx, ebx
        jz      .no_base
        push    eax
        mov     eax, ebx
        call    fs_close
        pop     eax
.no_base:
        popfd
.out:
        pop     ebx
        ret

; ----------------------------------------------------------------------------
;  SYS_CHDIR: EBX -> путь (абсолютный или от текущего каталога)
;  Выход: 0; путь не каталог — FS_E_NOTDIR, нет — FS_E_NOTFOUND
; ----------------------------------------------------------------------------
sys_chdir:
        sub     esp, SYS_PATH_MAX
        mov     esi, ebx
        mov     edi, esp
        call    user_strcpy
        jc      .done
        call    fs_lock_acquire
        mov     esi, esp
        mov     ebp, fs_open
        call    fs_cwd_call             ; EAX = FILE_ID
        jc      .unlock
        mov     ebx, eax
..@sys_chdir.is_dir:
        call    fs_dir_count            ; каталог? (CF = 1 — нет)
        pushfd
        push    eax
        mov     eax, ebx
        call    fs_close
        pop     eax
        popfd
        jc      .unlock
        call    fs_lock_release
        ; Каталог есть — пересчитать строку (как «cd» монитора)
        mov     esi, esp
        mov     ebp, [cur_proc]
        lea     ebp, [ebp + proc.cwd]
        call    path_update
        xor     eax, eax
        clc
        jmp     .done
.unlock:
        call    fs_lock_release
        stc
.done:
        lea     esp, [esp + SYS_PATH_MAX]
        ret

; ----------------------------------------------------------------------------
;  SYS_GETCWD: EBX -> буфер, ECX = его размер
;  Выход: длина пути без нуля; буфер мал — E_INVAL
; ----------------------------------------------------------------------------
sys_getcwd:
        mov     esi, [cur_proc]
        lea     esi, [esi + proc.cwd]
        mov     edi, esi                ; длина
        xor     edx, edx
.len:
        cmp     byte [esi + edx], 0
        je      .have_len
        inc     edx
        jmp     .len
.have_len:
        cmp     ecx, edx                ; нужно длина + 1
        jbe     .small
        push    ecx
        mov     eax, ebx
        lea     ecx, [edx + 1]
        push    edx
        mov     dl, 1                   ; ядро будет писать
        call    user_check
        pop     edx
        pop     ecx
        jc      .fault
        mov     edi, ebx
        lea     ecx, [edx + 1]
        rep     movsb
        mov     eax, edx
        clc
        ret
.small:
        mov     eax, E_INVAL
        stc
        ret
.fault:
        mov     eax, E_FAULT
        stc
        ret

; ----------------------------------------------------------------------------
;  SYS_SBRK: EBX = прирост кучи (со знаком)
;  Выход: старый конец кучи. Куча программы — сразу за её образом, от
;  brk_start до brk. Страницы отображаются и снимаются целиком: конец
;  кучи — любой байт, но страница, в которую он попал, уже вся доступна.
; ----------------------------------------------------------------------------
sys_sbrk:
        mov     ebp, [cur_proc]
        mov     esi, [ebp + proc.brk]   ; ESI = старый конец
        ; Новый конец — в [brk_start, USER_BASE + USER_HEAP_MAX]. Сравнения
        ; без знака, но и переполнение надо поймать: прирост со знаком
        mov     edi, esi
        test    ebx, ebx
        js      .shrink
        add     edi, ebx                ; EDI = новый конец
        jc      .inval                  ; ADD перенёс: за 4 ГиБ
        cmp     edi, USER_BASE + USER_HEAP_MAX
        ja      .nomem
        ; --- Рост: отобразить страницы [вверх(старый), вверх(новый)) ---
        lea     eax, [esi + PAGE_SIZE - 1]
        and     eax, PG_ADDR_MASK
        lea     ecx, [edi + PAGE_SIZE - 1]
        and     ecx, PG_ADDR_MASK
        mov     edx, eax                ; EDX = откуда начали (для отката)
.map:
        cmp     eax, ecx
        jae     .set
        push    edi
        mov     edi, eax
        push    eax
        call    proc_map_zero
        pop     eax
        pop     edi
        jc      .rollback
        add     eax, PAGE_SIZE
        jmp     .map
.rollback:
        mov     ecx, eax                ; снять то, что успели
        mov     eax, edx
        call    sbrk_unmap
        jmp     .nomem
.shrink:
        add     edi, ebx                ; EDI = новый конец
        jnc     .inval                  ; ADD без переноса: ушли ниже 0
        cmp     edi, [ebp + proc.brk_start]
        jb      .inval
        lea     eax, [edi + PAGE_SIZE - 1]
        and     eax, PG_ADDR_MASK
        lea     ecx, [esi + PAGE_SIZE - 1]
        and     ecx, PG_ADDR_MASK
        call    sbrk_unmap
.set:
        mov     [ebp + proc.brk], edi
        mov     eax, esi
        clc
        ret
.inval:
        mov     eax, E_INVAL
        stc
        ret
.nomem:
        mov     eax, E_NOMEM
        stc
        ret

; sbrk_unmap: EBP -> proc; снять и освободить страницы [EAX, ECX)
sbrk_unmap:
        pushad
        mov     ebx, [ebp + proc.page_dir]
.next:
        cmp     eax, ecx
        jae     .done
        push    eax
        call    vmm_unmap_page          ; EDX = кадр
        jc      .skip
        mov     eax, edx
        call    pmm_free_page
.skip:
        pop     eax
        add     eax, PAGE_SIZE
        jmp     .next
.done:
        popad
        ret

; ============================================================================
;  Окна (шаг 18): тонкая прослойка над kernel/wm.inc.asm — проверить
;  аргументы и указатели программы, найти окно (только своё)
; ============================================================================

; SYS_WIN_CREATE: EBX = x | y << 16, ECX = ширина | высота << 16, EDX -> заголовок
sys_win_create:
        sub     esp, SYS_PATH_MAX
        mov     esi, edx
        mov     edi, esp
        call    user_strcpy             ; заголовок -> ядро
        jc      .done
        movsx   eax, bx                 ; x, y — со знаком
        sar     ebx, 16
        mov     edx, ebx
        movzx   esi, cx
        shr     ecx, 16
        xchg    ecx, esi                ; ECX = ширина, ESI = высота
        mov     edi, esp
        mov     ebx, [cur_proc]
        call    wm_create
.done:
        lea     esp, [esp + SYS_PATH_MAX]
        ret

; ----------------------------------------------------------------------------
;  SYS_WIN_POPUP (шаг 25): EBX = id окна-хозяина (своего), ECX = x | y << 16
;  (со знаком, в его рабочей области), EDX = ширина | высота << 16,
;  ESI = высота якоря -> EAX = id всплывающего (kernel/wm.inc.asm,
;  wm_create_popup)
; ----------------------------------------------------------------------------
sys_win_popup:
        push    ebp
        mov     ebp, esi                ; высота якоря
        push    ecx
        push    edx
        mov     eax, ebx
        mov     ebx, [cur_proc]
        call    wm_get                  ; ESI -> хозяин
        pop     edx
        pop     ecx
        jc      .done
        movsx   eax, cx                 ; x, y
        sar     ecx, 16
        push    ecx
        movzx   ecx, dx                 ; ширина
        shr     edx, 16
        mov     edi, edx                ; высота
        pop     edx
        call    wm_create_popup
.done:
        pop     ebp
        ret

; SYS_WIN_TIMER (шаг 26): EBX = id окна, ECX = таймер, EDX = мс (0 — стоп)
sys_win_timer:
        push    ecx
        mov     eax, ebx
        mov     ebx, [cur_proc]
        call    wm_get                  ; ESI -> окно
        pop     ecx
        jc      .done
        call    wm_set_timer
        jc      .done
        xor     eax, eax
.done:
        ret

; SYS_WIN_DESTROY: EBX = id
sys_win_destroy:
        mov     eax, ebx
        mov     ebx, [cur_proc]
        call    wm_get
        jc      .done
        call    wm_destroy
        xor     eax, eax
.done:
        ret

; ----------------------------------------------------------------------------
;  SYS_WIN_DRAW: EBX = id, ECX -> wdraw
;  Команда копируется в ядро; строка WD_TEXT — тоже; точки WD_BLIT
;  читаются прямо из памяти программы (проверив весь прямоугольник).
; ----------------------------------------------------------------------------
sys_win_draw:
        sub     esp, wdraw_size + SYS_PATH_MAX
        mov     ebp, ebx                ; id
        mov     eax, ecx
        mov     esi, ecx
        mov     ecx, wdraw_size
        xor     edx, edx
        call    user_check
        jc      .fault
        mov     edi, esp
        rep     movsb                   ; команда -> ядро
..@sys_win_draw.payload:
        mov     eax, [esp + wdraw.op]
        cmp     eax, WD_TEXT
        je      .text
        cmp     eax, WD_PTEXT
        je      .text
        cmp     eax, WD_PTEXT_W
        je      .text
        cmp     eax, WD_BLIT
        jne     .draw
        ; Точки: w × h байт (размеры — в пределах экрана)
        mov     ecx, [esp + wdraw.w]
        cmp     ecx, GFX_WIDTH
        ja      .inval
        mov     eax, [esp + wdraw.h]
        cmp     eax, GFX_HEIGHT
        ja      .inval
        imul    ecx, eax
        mov     eax, [esp + wdraw.ptr]
        xor     edx, edx
        call    user_check
        jc      .fault
        jmp     .draw
.text:
        mov     esi, [esp + wdraw.ptr]
        lea     edi, [esp + wdraw_size]
        call    user_strcpy
        jc      .done
        mov     [esp + wdraw.ptr], edi
.draw:
        mov     eax, ebp
        mov     ebx, [cur_proc]
        call    wm_get                  ; ESI -> win
        jc      .done
        mov     edi, esp
        call    wm_draw                 ; EAX = 0 или ширина строки (WD_PTEXT)
        jmp     .done
.inval:
        mov     eax, E_INVAL
        stc
        jmp     .done
.fault:
        mov     eax, E_FAULT
        stc
.done:
        lea     esp, [esp + wdraw_size + SYS_PATH_MAX]
        ret

; ----------------------------------------------------------------------------
;  SYS_WIN_EVENT: EBX = id (0 — любое своё окно), ECX -> wevent,
;  EDX = ожидание в мс (0 — не ждать, -1 — сколько угодно)
;  Выход: 1 — событие в буфере, 0 — время вышло
;  Процесс спит на канале proc.wm_chan; wm_post будит.
; ----------------------------------------------------------------------------
sys_win_event:
        sub     esp, wevent_size
        mov     ebp, ecx                ; EBP -> буфер программы
        mov     eax, ecx
        mov     ecx, wevent_size
        push    edx
        mov     dl, 1
        call    user_check
        pop     edx
        jc      .fault
        ; Срок: EDI = тик, до которого ждать; 0 — без срока; -1 — не ждать
..@sys_win_event.deadline:
        xor     edi, edi
        cmp     edx, -1
        je      .deadline
        mov     eax, edx
        add     eax, TIMER_MS - 1
        xor     edx, edx
        mov     ecx, TIMER_MS
        div     ecx
        mov     edi, eax
        add     edi, [timer_ticks]
        test    eax, eax
        jnz     .deadline
        mov     edi, -1                 ; -1 — «не ждать»
.deadline:
        push    edi                     ; [esp] = срок, [esp + 4] = событие
.again:
        cli                             ; проверка и сон — без прерываний
        mov     eax, ebx                ; между ними (событие не потеряется)
        call    sys_win_take
..@sys_win_event.empty:
        jnc     .got
        cmp     eax, E_NOEVENT_INTERNAL
        jne     .error
..@sys_win_event.killed_or_late:
        mov     esi, [cur_proc]
        cmp     dword [esi + proc.killed], 0
        jne     .intr
        mov     edx, [esp]
        cmp     edx, -1
        je      .none                   ; не ждать
        test    edx, edx
        jz      .sleep                  ; без срока
        sub     edx, [timer_ticks]
        jle     .none
.sleep:
        lea     eax, [esi + proc.wm_chan]
        call    sched_sleep
        jmp     .again
.got:
        sti
        mov     esi, esp
        add     esi, 4
        mov     edi, ebp
        mov     ecx, wevent_size / 4
        rep     movsd
        mov     eax, 1
        clc
        jmp     .done
.none:
        sti
        xor     eax, eax
        clc
        jmp     .done
.intr:
        sti
        mov     eax, E_INTR
        stc
        jmp     .done
.error:
        sti
        stc
.done:
        lea     esp, [esp + 4 + wevent_size]
        ret
.fault:
        add     esp, wevent_size
        mov     eax, E_FAULT
        stc
        ret

E_NOEVENT_INTERNAL equ -1               ; (внутренний: событий нет)

; sys_win_take: EAX = id (0 — любое окно текущего процесса), событие ->
; [esp + 4] вызывающего (буфер над адресом возврата и сроком).
; CF = 1 — EAX = E_NOEVENT_INTERNAL (пусто) / E_NOWM / E_BADWIN
sys_win_take:
        push    ebx
        push    ecx
        push    esi
        push    edi
        lea     edi, [esp + 16 + 4 + 4] ; буфер события вызывающего
        mov     ebx, [cur_proc]
        test    eax, eax
        jz      .any
        call    wm_get
        jc      .fail
        call    wm_take
        jnc     .ok
        jmp     .empty
.any:
        ; Любое своё окно: событие, случившееся раньше всех (шаг 26) — у
        ; кого первое в очереди старше (wm_seq − номер больше). Иначе щелчок
        ; во всплывающем окне и клавиша после него в главном могли бы
        ; прийти наоборот
        cmp     byte [wm_active], 0
        je      .nowm
        push    ebp
        push    edx
        xor     ebp, ebp                ; EBP -> окно с самым старым
        xor     edx, edx                ; EDX = его возраст
        xor     ecx, ecx
..@sys_win_take.oldest:
.next:
        mov     esi, [wm_windows + ecx * 4]
        test    esi, esi
        jz      .skip
        cmp     [esi + win.owner], ebx
        jne     .skip
        mov     eax, [esi + win.q_tail]
        cmp     eax, [esi + win.q_head]
        je      .skip                   ; пусто
        mov     eax, [esi + win.qseq + eax * 4]
        neg     eax
        add     eax, [wm_seq]           ; возраст = wm_seq − номер
        test    ebp, ebp
        jz      .take_this
        cmp     eax, edx
        jbe     .skip
.take_this:
        mov     ebp, esi
        mov     edx, eax
.skip:
        inc     ecx
        cmp     ecx, WM_MAX_WINDOWS
        jb      .next
        mov     esi, ebp
        pop     edx
        pop     ebp
        test    esi, esi
        jz      .empty
        call    wm_take
        jnc     .ok
.empty:
        mov     eax, E_NOEVENT_INTERNAL
.fail:
        pop     edi
        pop     esi
        pop     ecx
        pop     ebx
        stc
        ret
.nowm:
        mov     eax, E_NOWM
        jmp     .fail
.ok:
        pop     edi
        pop     esi
        pop     ecx
        pop     ebx
        clc
        ret

        section .rodata
        align   4
sys_table:
        dd      sys_exit                ; 0  SYS_EXIT
        dd      sys_write               ; 1  SYS_WRITE
        dd      sys_read                ; 2  SYS_READ
        dd      sys_open                ; 3  SYS_OPEN
        dd      sys_close               ; 4  SYS_CLOSE
        dd      sys_getpid              ; 5  SYS_GETPID
        dd      sys_sleep               ; 6  SYS_SLEEP
        dd      sys_yield               ; 7  SYS_YIELD
        dd      sys_time                ; 8  SYS_TIME
        dd      sys_sbrk                ; 9  SYS_SBRK
        dd      sys_spawn               ; 10 SYS_SPAWN
        dd      sys_wait                ; 11 SYS_WAIT
        dd      sys_kill                ; 12 SYS_KILL
        dd      sys_mkdir               ; 13 SYS_MKDIR
        dd      sys_remove              ; 14 SYS_REMOVE
        dd      sys_seek                ; 15 SYS_SEEK
        dd      sys_win_create          ; 16 SYS_WIN_CREATE
        dd      sys_win_destroy         ; 17 SYS_WIN_DESTROY
        dd      sys_win_draw            ; 18 SYS_WIN_DRAW
        dd      sys_win_event           ; 19 SYS_WIN_EVENT
        dd      sys_pipe                ; 20 SYS_PIPE
        dd      sys_dir_read            ; 21 SYS_DIR_READ
        dd      sys_datetime            ; 22 SYS_DATETIME
        dd      sys_win_popup           ; 23 SYS_WIN_POPUP (шаг 25)
        dd      sys_win_timer           ; 24 SYS_WIN_TIMER (шаг 26)
        dd      sys_fstat               ; 25 SYS_FSTAT (шаг 28)
        dd      sys_chdir               ; 26 SYS_CHDIR (шаг 31)
        dd      sys_getcwd              ; 27 SYS_GETCWD (шаг 31)
        dd      sys_dll_open            ; 28 SYS_DLL_OPEN (шаг 32)
        dd      sys_dll_sym             ; 29 SYS_DLL_SYM (шаг 32)
        dd      sys_dll_close           ; 30 SYS_DLL_CLOSE (шаг 32)
%if ($ - sys_table) / 4 != SYS_COUNT
  %error "sys_table does not match SYS_COUNT"
%endif

        section .bss
        alignb  4
sys_counts      resd SYS_COUNT          ; сколько раз вызывали (для ps/info)
        alignb  16
sys_bounce      resb SYS_BOUNCE_SIZE    ; буфер-посредник (владелец — fs_lock)

        section .text
