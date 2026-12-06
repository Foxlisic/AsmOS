; ============================================================================
;  AsmOS
;  kernel/proctest.inc.asm — самопроверка процессов (часть make test)
;
;  Подключается после selftest.inc.asm и пользуется его макросами
;  (ST_CHECK, KBD_FEED) и подпрограммами.
;
;  Тест — процесс 0 (ядро): он запускает программы кольца 3, ждёт их,
;  убивает, подменяет им каталог страниц. Пока процесс 0 спит, процессор
;  у программ — так проверяется и планировщик.
; ============================================================================

; ST_RUN "программа", код — запустить, дождаться, сравнить код возврата
%macro ST_RUN 2
        [section .rodata]
  %%name: db %1, 0
        __?SECT?__
        mov     esi, %%name
        call    st_run
        cmp     eax, %2
        ST_CHECK %strcat("run ", %1, ": exit code ", %str(%2))
%endmacro

; ST_SPAWN "программа" — запустить (родитель — ядро), EAX = pid
%macro ST_SPAWN 1
        [section .rodata]
  %%name: db %1, 0
        __?SECT?__
        mov     esi, %%name
        xor     eax, eax
        xor     edx, edx
        xor     ecx, ecx
        call    proc_spawn
%endmacro

selftest_procs:
        KPRINTF `Self-test: processes\n`
        mov     eax, [heap_end]         ; утечки — в конце
        mov     [st_heap_end0], eax
        mov     eax, [pmm_free_count]
        mov     [st_proc_free0], eax

        ; --- Устройство ---
        str     ax
        cmp     ax, TSS_SEL
        ST_CHECK "TSS loaded (TR = 0x28)"
        cmp     byte [idt + SYSCALL_VECTOR * 8 + 5], GATE_USER_INT
        ST_CHECK "INT 80h gate has DPL 3, other gates DPL 0"
        mov     eax, [cur_proc]
        cmp     eax, proc0
        jne     .p0_bad
        cmp     dword [eax + proc.pid], 0
.p0_bad:
        ST_CHECK "current process is the kernel (pid 0)"

        ; --- Программы: правильные и неправильные ---
        ST_RUN  "hello", 0
        ST_RUN  "systest", 0
        ST_RUN  "memhog", 0
        ST_RUN  "stack", 0
        ST_RUN  "files", 0
        ST_RUN  "nullptr", EXIT_FAULT + EXC_PF
        ST_RUN  "kread", EXIT_FAULT + EXC_PF
        ST_RUN  "cli", EXIT_FAULT + EXC_GP
        mov     esi, st_noprog
        call    st_run
        cmp     eax, 0xDEADDEAD
        ST_CHECK "spawn of an unknown program fails"

        ; --- Вытеснение: spin не делает системных вызовов ---
        ST_SPAWN "spin"
        mov     [st_pid1], eax
        mov     eax, 200
        call    timer_sleep             ; процесс 0 спит — spin работает
        mov     eax, [st_pid1]
        call    proc_find
        cmp     dword [ebx + proc.ticks], 5
        setae   al
        cmp     al, 1
        ST_CHECK "spin got CPU time while the kernel slept"
        mov     eax, [sched_switches]
        mov     [st_proc_sw0], eax
        ST_SPAWN "spin"                 ; второй — делят процессор
        mov     [st_pid2], eax
        mov     eax, 300
        call    timer_sleep
        mov     eax, [st_pid1]
        call    proc_find
        mov     ecx, [ebx + proc.ticks]
        mov     eax, [st_pid2]
        call    proc_find
        cmp     dword [ebx + proc.ticks], 5
        jb      .share_bad
        mov     eax, [sched_switches]   ; квант 5 тиков: за 300 мс —
        sub     eax, [st_proc_sw0]      ; несколько переключений
        cmp     eax, 4
.share_bad:
        setae   al
        cmp     al, 1
        ST_CHECK "two spins share the CPU (timer preemption)"
        mov     eax, [st_pid1]
        call    proc_kill
        mov     eax, [st_pid2]
        call    proc_kill
        mov     eax, [st_pid1]
        call    proc_wait
        cmp     eax, EXIT_KILLED
        jne     .kill_bad
        mov     eax, [st_pid2]
        call    proc_wait
        cmp     eax, EXIT_KILLED
.kill_bad:
        ST_CHECK "kill of running processes: exit code -1"

        ; --- Убить спящего ---
        ST_SPAWN "tick"
        mov     [st_pid1], eax
        mov     eax, 100
        call    timer_sleep
        mov     eax, [st_pid1]
        call    proc_find
        cmp     dword [ebx + proc.state], P_BLOCKED
        jne     .sleep_bad
        mov     eax, [st_pid1]
        call    proc_kill
        call    proc_wait
        cmp     eax, EXIT_KILLED
.sleep_bad:
        ST_CHECK "kill of a sleeping process wakes and ends it"

        ; --- Чужого потомка не ждут; сирот убирает ядро ---
        mov     esi, st_spin
        xor     eax, eax
        mov     edx, 999                ; «родитель» — не мы
        mov     ecx, 1                  ; ждать его некому
        call    proc_spawn
        mov     [st_pid1], eax
        call    proc_wait
        cmp     eax, E_NOTCHILD
        ST_CHECK "proc_wait on someone else's child: E_NOTCHILD"
        mov     eax, [st_pid1]
        call    proc_kill
        mov     eax, 50
        call    timer_sleep
        mov     eax, [st_pid1]
        call    proc_find
        setc    al
        cmp     al, 1
        ST_CHECK "orphan zombie is reaped by the kernel"
        mov     eax, 12345
        call    proc_kill
        cmp     eax, E_NOPROC
        ST_CHECK "kill of an unknown pid: E_NOPROC"
        xor     eax, eax
        call    proc_kill
        cmp     eax, E_DENIED
        ST_CHECK "kill of the kernel process: E_DENIED"

        ; --- Ленивая синхронизация каталога (белый ящик) ---
        ; У процесса стирается запись каталога для кучи ядра — как будто
        ; куча выросла в новую таблицу после его создания. Ядро с его CR3
        ; обращается к куче: #PF, запись копируется, команда повторяется
        ST_SPAWN "spin"
        mov     [st_pid1], eax
        call    proc_find
        mov     edi, [ebx + proc.page_dir]
        mov     dword [edi + (KHEAP_START >> PG_DIR_SHIFT) * 4], 0
        mov     edx, [pf_kernel_syncs]
        pushfd
        cli
        mov     cr3, edi
        mov     eax, [KHEAP_START]      ; #PF -> синхронизация
        mov     eax, [kernel_page_dir]
        mov     cr3, eax
        popfd
        sub     edx, [pf_kernel_syncs]
        cmp     edx, -1
        jne     .sync_bad
        mov     eax, [kernel_page_dir]
        mov     eax, [eax + (KHEAP_START >> PG_DIR_SHIFT) * 4]
        cmp     eax, [edi + (KHEAP_START >> PG_DIR_SHIFT) * 4]
.sync_bad:
        ST_CHECK "#PF copies a missing kernel PDE into the process directory"

        ; --- Ctrl+C убивает процесс на переднем плане ---
        mov     eax, [st_pid1]
        mov     [foreground], eax
        call    st_kbd_drain
        KBD_FEED 0x1D, 0x2E, 0xAE, 0x9D ; Ctrl, C, отпустить C, Ctrl
        mov     eax, [st_pid1]
        call    proc_wait
        cmp     eax, EXIT_KILLED
        jne     .ctrlc_bad
        cmp     dword [foreground], 0   ; клавиатура вернулась ядру
        jne     .ctrlc_bad
        call    st_kbd_count            ; Ctrl, отпускания C и Ctrl —
        cmp     eax, 3                  ; есть, самого 03h — нет
.ctrlc_bad:
        ST_CHECK "Ctrl+C kills the foreground process, 03h is not queued"
        call    st_kbd_drain

        ; --- Блокировка файловой системы ---
        call    fs_lock_acquire         ; ядро держит fs
        ST_SPAWN "files"
        mov     [st_pid1], eax
        mov     eax, 100
        call    timer_sleep
        mov     eax, [st_pid1]
        call    proc_find
        cmp     dword [ebx + proc.state], P_BLOCKED
        jne     .lock_bad
        cmp     dword [ebx + proc.wait_chan], fs_lock_owner
.lock_bad:
        pushfd
        call    fs_lock_release
        popfd
        ST_CHECK "files waits for fs_lock held by the kernel"
        mov     eax, [st_pid1]
        call    proc_wait
        test    eax, eax
        ST_CHECK "files finishes after fs_lock is released"

        ; --- Ничего не утекло ---
        xor     ecx, ecx
        xor     eax, eax
.count:
        cmp     dword [procs + ecx * 4], 0
        je      .count_next
        inc     eax
.count_next:
        inc     ecx
        cmp     ecx, PROC_MAX
        jb      .count
        cmp     eax, 1
        ST_CHECK "only the kernel process is left"
        mov     ebp, [st_proc_free0]
        call    st_heap_balance
        ST_CHECK "all process memory returned to the PMM"
        ret

; st_run: ESI -> имя -> EAX = код возврата (0xDEADDEAD — не запустилась)
st_run:
        xor     eax, eax
        xor     edx, edx
        xor     ecx, ecx
        call    proc_spawn
        jc      .fail
        call    proc_wait
        ret
.fail:
        mov     eax, 0xDEADDEAD
        ret

        section .rodata
st_noprog       db 'nosuch', 0
st_spin         db 'spin', 0

        section .bss
        alignb  4
st_pid1         resd 1
st_pid2         resd 1
st_proc_free0   resd 1
st_proc_sw0     resd 1

        section .text
