; ============================================================================
;  AsmOS
;  kernel/proccmd.inc.asm — команды монитора для процессов
;
;    progs             встроенные программы
;    run <prog> [&]    запустить; без & — ждать завершения (программа на
;                      переднем плане: клавиатура у неё, Ctrl+C её убивает),
;                      с & — в фоне, монитор работает дальше
;    ps                таблица процессов
;    kill <pid>        завершить процесс
;
;  Монитор — это процесс 0. Пока он ждёт программу, запущенную без &,
;  он спит в proc_wait, а процессор достаётся программам.
; ============================================================================

        section .text

; progs — список встроенных программ
cmd_progs:
        mov     ebx, prog_table
.next:
        cmp     ebx, prog_table_end
        jae     .done
        KPRINTF `  %-10s %5u bytes\n`, dword [ebx + prog_desc.name], \
                dword [ebx + prog_desc.size]
        add     ebx, prog_desc_size
        jmp     .next
.done:
        ret

; run <prog> [&]
cmd_run:
        cmp     byte [esi], 0
        je      .usage
        ; Имя — до пробела; за ним, может быть, «&»
        mov     edi, run_name
        mov     ecx, PROC_NAME_LEN - 1
.name:
        lodsb
        cmp     al, ' '
        je      .name_end
        test    al, al
        jz      .name_end0
        stosb
        loop    .name
        jmp     .usage
.name_end0:
        dec     esi
.name_end:
        mov     byte [edi], 0
        call    skip_spaces
        xor     ebp, ebp                ; EBP = 1 — в фоне
        cmp     byte [esi], '&'
        jne     .spawn
        inc     ebp
.spawn:
        mov     esi, run_name
        xor     edx, edx                ; родитель — ядро
        mov     ecx, ebp                ; фоновый — ядро уберёт само
        call    proc_spawn
        jc      .error
        test    ebp, ebp
        jz      .foreground
        KPRINTF `[%u] %s started in background\n`, eax, run_name
        ret
.foreground:
        mov     [foreground], eax       ; клавиатура — программе
        mov     ebx, eax
        call    proc_wait               ; EAX = код возврата
        mov     dword [foreground], 0
        mov     ecx, eax
        call    print_exit_code         ; EBX = pid, ECX = код
        ret
.error:
        cmp     eax, E_NOPROC
        jne     .nomem
        KPRINTF `No such program. Type 'progs'.\n`
        ret
.nomem:
        KPRINTF `Not enough memory\n`
        ret
.usage:
        KPRINTF `Usage: run <program> [&]\n`
        ret

; ----------------------------------------------------------------------------
;  print_exit_code — «[pid] exited with code N (пояснение)»
;  Вход: EBX = pid, ECX = код. Регистры сохраняются.
; ----------------------------------------------------------------------------
print_exit_code:
        pushad
        KPRINTF `[%u] exited with code %d`, ebx, ecx
        cmp     ecx, EXIT_KILLED
        jne     .fault
        KPRINTF ` (killed)`
        jmp     .done
.fault:
        mov     eax, ecx
        sub     eax, EXIT_FAULT
        cmp     eax, EXC_COUNT
        jae     .done
        KPRINTF ` (exception #%s)`, dword [exception_table + eax * 8]
.done:
        KPRINTF `\n`
        popad
        ret

; ps — таблица процессов
cmd_ps:
        KPRINTF `  PID  PPID  STATE    TICKS  MEMORY  NAME\n`
        xor     ecx, ecx
.next:
        mov     ebx, [procs + ecx * 4]
        test    ebx, ebx
        jz      .skip
        mov     eax, [ebx + proc.state]
        mov     eax, [ps_state_names + eax * 4]
        ; Память программы: образ и куча (без стека) — в КиБ
        mov     edx, [ebx + proc.brk]
        sub     edx, USER_BASE
        jae     .mem
        xor     edx, edx                ; процесс ядра
.mem:
        shr     edx, 10
        cmp     dword [ebx + proc.killed], 0
        je      .print
        mov     eax, str_ps_dying
.print:
        lea     esi, [ebx + proc.name]
        KPRINTF `  %3u  %4u  %-7s %6u  %5uK  %s\n`, dword [ebx + proc.pid], \
                dword [ebx + proc.parent], eax, dword [ebx + proc.ticks], \
                edx, esi
.skip:
        inc     ecx
        cmp     ecx, PROC_MAX
        jb      .next
        KPRINTF `  switches: %u, idle ticks: %u, foreground: %u\n`, \
                dword [sched_switches], dword [sched_idle_ticks], \
                dword [foreground]
        ret

; kill <pid>
cmd_kill:
        call    parse_uint
        jc      .usage
        mov     ebx, eax
        call    proc_kill
        jc      .error
        KPRINTF `[%u] killed\n`, ebx
        ret
.error:
        cmp     eax, E_DENIED
        je      .denied
        KPRINTF `No such process\n`
        ret
.denied:
        KPRINTF `The kernel process cannot be killed\n`
        ret
.usage:
        KPRINTF `Usage: kill <pid>\n`
        ret

        section .rodata
        align   4
ps_state_names  dd str_ps_unused, str_ps_ready, str_ps_running
                dd str_ps_blocked, str_ps_zombie
str_ps_unused   db 'unused', 0
str_ps_ready    db 'ready', 0
str_ps_running  db 'running', 0
str_ps_blocked  db 'sleep', 0
str_ps_zombie   db 'zombie', 0
str_ps_dying    db 'dying', 0

        section .bss
run_name        resb PROC_NAME_LEN

        section .text
