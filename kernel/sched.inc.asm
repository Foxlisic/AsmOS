; ============================================================================
;  AsmOS
;  kernel/sched.inc.asm — процессы и планировщик
;
;  Процесс — это:
;    - свой каталог страниц: нижняя четверть (ядро, записи 0..255)
;      скопирована из каталога ядра, остальное — память программы;
;    - свой стек ядра (8 КиБ): на нём процесс выполняет системные
;      вызовы и прерывания, на нём же хранится его состояние, пока он
;      не работает;
;    - структура proc (PCB) в куче ядра.
;
;  Переключение — программное, без аппаратного переключения задач:
;  sched_switch сохраняет на стеке ядра текущего процесса четыре
;  регистра, запоминает ESP, загружает ESP и CR3 следующего, пишет в
;  TSS вершину его стека ядра и выполняет RET — уже на чужом стеке.
;  Остальное состояние процесса (все регистры кольца 3, EIP, EFLAGS)
;  лежит в кадре прерывания на его стеке ядра: оно туда попало, когда
;  процесс вошёл в ядро, и вернётся оттуда через IRETD.
;
;  Процесс 0 — само ядро: монитор и самопроверка. Он работает в
;  кольце 0 с каталогом ядра на стеке kernel_stack.
;
;  Ядро не вытесняемое: процесс переключается, только когда сам уходит
;  (ждёт, выходит, уступает) или когда возвращается из ядра в кольцо 3
;  (вытеснение по таймеру). Код ядра никогда не прерывается другим
;  процессом посередине — это избавляет почти все структуры ядра от
;  блокировок. Исключение — файловая система: процесс может уснуть
;  посреди операции, ожидая диск; её защищает fs_lock.
;
;  Ожидание — каналы, как в классическом Unix: sched_sleep(канал) —
;  процесс засыпает; sched_wakeup(канал) — будит всех, кто спит на
;  этом канале. Канал — любое 32-битное число: ID события, адрес
;  буфера клавиатуры, адрес процесса, которого ждут.
; ============================================================================

PROC_MAX            equ 32
PROC_FDS            equ 16              ; дескрипторов файлов на процесс
PROC_KSTACK_PAGES   equ 2               ; стек ядра — 8 КиБ
PROC_NAME_LEN       equ 16
SCHED_QUANTUM       equ 5               ; квант — 5 тиков (50 мс)
FPU_STATE_SIZE      equ 108             ; состояние FPU: FNSAVE/FRSTOR (шаг 27)

; Состояния
P_UNUSED            equ 0
P_READY             equ 1               ; готов, ждёт процессора
P_RUNNING           equ 2               ; выполняется
P_BLOCKED           equ 3               ; спит на канале
P_ZOMBIE            equ 4               ; завершился, код ещё не забрали

; Почему проснулся
WAKE_SIGNAL         equ 0
WAKE_TIMEOUT        equ 1

; Особые значения в таблице дескрипторов процесса
FD_FREE             equ 0
FD_KEYBOARD         equ 0xFFFFFFFE
FD_CONSOLE          equ 0xFFFFFFFF

; Модули DLL процесса (шаг 32): загруженные при запуске (PMOD_STATIC —
; остаются до конца) и через SYS_DLL_OPEN (счётчик ссылок; при нуле
; страницы снимаются). deps — биты номеров модулей, из которых этот
; импортирует: каждый такой держит на нём одну ссылку.
DLL_NAME_MAX    equ 32                  ; имя DLL с нулём
PMOD_MAX        equ 16                  ; DLL в процессе
PMOD_STATIC     equ 1

struc pmod
.name           resb DLL_NAME_MAX
.base           resd 1                  ; 0 — место свободно
.size           resd 1                  ; SizeOfImage
.refs           resd 1                  ; SYS_DLL_OPEN + модули, что из неё импортируют
.deps           resd 1                  ; из каких модулей импортирует (биты)
.flags          resd 1                  ; PMOD_STATIC
endstruc

struc proc
.pid            resd 1
.state          resd 1
.slot           resd 1                  ; номер в таблице procs
.esp            resd 1                  ; сохранённый ESP стека ядра
.page_dir       resd 1                  ; физический адрес каталога
.kstack         resd 1                  ; стек ядра: начало и вершина
.kstack_top     resd 1
.parent         resd 1                  ; pid родителя
.exit_code      resd 1
.wait_chan      resd 1                  ; на каком канале спит
.wake_tick      resd 1                  ; 0 — без срока
.wake_reason    resd 1
.killed         resd 1                  ; 1 — убить при возврате в кольцо 3
.kill_code      resd 1                  ; с каким кодом (0 — EXIT_KILLED)
.autoreap       resd 1                  ; 1 — ядро уберёт зомби само
.ticks          resd 1                  ; тиков процессора
.slice          resd 1                  ; остаток кванта
.brk_start      resd 1                  ; куча программы (SYS_SBRK)
.brk            resd 1
.wm_chan        resd 1                  ; канал: события его окон (адрес поля)
.fpu_used       resd 1                  ; 1 — уже выполнял команды FPU
.cwd            resb CWD_MAX            ; текущий каталог (шаг 31): путь от
                                        ; корня, без «/» в конце (корень — «/»)
.fpu            resb FPU_STATE_SIZE     ; его состояние FPU, пока он не владелец
.fds            resd PROC_FDS
.name           resb PROC_NAME_LEN
.mods           resb pmod_size * PMOD_MAX ; DLL процесса (шаг 32)
endstruc

        section .text

; ----------------------------------------------------------------------------
;  sched_init — процесс 0 и планировщик
;  Вызывается до первого event_wait (fs_init уже ждёт диск).
; ----------------------------------------------------------------------------
sched_init:
        pushad
        mov     edi, proc0
        mov     dword [edi + proc.pid], 0
        mov     dword [edi + proc.state], P_RUNNING
        mov     dword [edi + proc.slot], 0
        mov     eax, [kernel_page_dir]
        mov     [edi + proc.page_dir], eax
        mov     dword [edi + proc.kstack], kernel_stack
        mov     dword [edi + proc.kstack_top], kernel_stack_top
        mov     dword [edi + proc.fds + 0], FD_KEYBOARD
        mov     dword [edi + proc.fds + 4], FD_CONSOLE
        mov     dword [edi + proc.fds + 8], FD_CONSOLE
        mov     dword [edi + proc.name], 'kern'
        mov     dword [edi + proc.name + 4], 'el'
..@sched_init.procs:
        mov     [procs], edi
        mov     [cur_proc], edi
        mov     dword [next_pid], 1
        mov     dword [foreground], 0
..@sched_init.tick_hook:
        mov     edx, sched_tick
        call    timer_add_hook
        ; Сопроцессор: у каждого процесса своё состояние, переключение
        ; ленивое (kernel/fpu.inc.asm, шаг 27)
        call    fpu_init
        popad
        ret

; ----------------------------------------------------------------------------
;  schedule — отдать процессор следующему готовому процессу
;  Текущий, если он ещё RUNNING, становится READY и встаёт в конец
;  очереди (круговой обход таблицы). Готовых нет — процессор спит (HLT)
;  до прерывания, которое кого-нибудь разбудит.
;  Можно вызывать с любым IF: флаги сохраняются.
; ----------------------------------------------------------------------------
schedule:
        pushfd
        cli
        push    eax
        push    ecx
        push    esi
        push    edi
        call    sched_reap
        mov     byte [need_resched], 0
        mov     esi, [cur_proc]
..@schedule.running:
        cmp     dword [esi + proc.state], P_RUNNING
        jne     .pick
..@schedule.ready:
        mov     dword [esi + proc.state], P_READY
.pick:
        ; Следующий за текущим по кругу, сам текущий — последним
        mov     ecx, [esi + proc.slot]
        mov     eax, PROC_MAX
.next:
        inc     ecx
        and     ecx, PROC_MAX - 1
        mov     edi, [procs + ecx * 4]
        test    edi, edi
        jz      .skip
        cmp     dword [edi + proc.state], P_READY
        je      .found
.skip:
..@schedule.exhausted:
        dec     eax
        jnz     .next
        ; Готовых нет: ждать прерывания. Стек — того процесса, что был
        ; текущим (он спит или завершается), — ему это не мешает
..@schedule.idle:
        inc     dword [sched_idle_loops]
        sti
        hlt
        cli
        jmp     .pick
.found:
        mov     dword [edi + proc.state], P_RUNNING
        mov     dword [edi + proc.slice], SCHED_QUANTUM
..@schedule.other:
        cmp     edi, esi
        je      .same
        inc     dword [sched_switches]
        call    sched_switch
        ; Снова работаем — уже на своём стеке. Процесс, с которого
        ; переключились на нас, мог завершиться: его стек ядра теперь не
        ; занят, и зомби без родителя можно убрать
..@schedule.reap:
        call    sched_reap
.same:
        pop     edi
        pop     esi
        pop     ecx
        pop     eax
        popfd
        ret

; ----------------------------------------------------------------------------
;  sched_switch — переключиться с процесса ESI на процесс EDI
;  Прерывания запрещены. Возвращается, когда ESI снова выберут.
; ----------------------------------------------------------------------------
sched_switch:
        push    ebp
        push    ebx
        push    esi
        push    edi
        mov     [esi + proc.esp], esp   ; здесь ESI вернётся к работе
..@sched_switch.cur:
        mov     [cur_proc], edi
        call    fpu_switch_to           ; CR0.TS: FPU его или нет
..@sched_switch.dir_check:
        mov     eax, [edi + proc.page_dir]
        mov     ecx, cr3
        cmp     eax, ecx
        je      .same_dir
..@sched_switch.cr3:
        mov     cr3, eax                ; адресное пространство — его
.same_dir:                              ; (TLB сбрасывается)
        mov     eax, [edi + proc.kstack_top]
        mov     [tss + TSS_ESP0], eax   ; стек для входа из кольца 3
..@sched_switch.esp:
        mov     esp, [edi + proc.esp]   ; стек — его
        pop     edi
        pop     esi
        pop     ebx
        pop     ebp
        ret                             ; куда он ушёл (или isr_return)

; ----------------------------------------------------------------------------
;  sched_sleep — уснуть на канале
;  Вход: EAX = канал, EDX = срок в тиках (0 — без срока)
;  Выход: EAX = WAKE_SIGNAL (разбудили) или WAKE_TIMEOUT
;  Проверку условия и вызов делать при запрещённых прерываниях: иначе
;  sched_wakeup может прийти между ними и потеряться (см. event_wait).
; ----------------------------------------------------------------------------
sched_sleep:
        pushfd
        cli
        push    esi
        mov     esi, [cur_proc]
        mov     [esi + proc.wait_chan], eax
        mov     dword [esi + proc.wake_tick], 0
        test    edx, edx
        jz      .no_timeout
        mov     eax, [timer_ticks]
        add     eax, edx
        jnz     .tick
        inc     eax                     ; 0 занят под «без срока»
.tick:
        mov     [esi + proc.wake_tick], eax
.no_timeout:
        mov     dword [esi + proc.wake_reason], WAKE_SIGNAL
        mov     dword [esi + proc.state], P_BLOCKED
        call    schedule
        mov     eax, [esi + proc.wake_reason]
        pop     esi
        popfd
        ret

; ----------------------------------------------------------------------------
;  sched_wakeup — разбудить всех, кто спит на канале
;  Вход: EAX = канал. Можно вызывать из обработчика прерывания.
; ----------------------------------------------------------------------------
sched_wakeup:
        pushfd
        cli
        push    ecx
        push    edi
        xor     ecx, ecx
.next:
        mov     edi, [procs + ecx * 4]
        test    edi, edi
        jz      .skip
        cmp     dword [edi + proc.state], P_BLOCKED
        jne     .skip
        cmp     [edi + proc.wait_chan], eax
        jne     .skip
..@sched_wakeup.ready:
        mov     dword [edi + proc.state], P_READY
        mov     dword [edi + proc.wake_reason], WAKE_SIGNAL
        mov     byte [need_resched], 1
.skip:
        inc     ecx
        cmp     ecx, PROC_MAX
        jb      .next
        pop     edi
        pop     ecx
        popfd
        ret

; ----------------------------------------------------------------------------
;  sched_tick — на каждом тике таймера (IRQ 0)
;  Учёт времени; сроки сна; квант: истёк — пора переключаться (само
;  переключение — при возврате процесса в кольцо 3, sched_user_return).
; ----------------------------------------------------------------------------
sched_tick:
        mov     esi, [cur_proc]
        cmp     dword [esi + proc.state], P_RUNNING
        jne     .idle
..@sched_tick.slice:
        inc     dword [esi + proc.ticks]
        dec     dword [esi + proc.slice]
        jg      .timeouts
        mov     byte [need_resched], 1
        jmp     .timeouts
.idle:
        inc     dword [sched_idle_ticks] ; процессор простаивает
.timeouts:
        xor     ecx, ecx
.next:
        mov     edi, [procs + ecx * 4]
        test    edi, edi
        jz      .skip
        cmp     dword [edi + proc.state], P_BLOCKED
        jne     .skip
        mov     eax, [edi + proc.wake_tick]
        test    eax, eax
        jz      .skip
        mov     edx, [timer_ticks]
        sub     edx, eax
        js      .skip                   ; срок не вышел
..@sched_tick.timeout:
        mov     dword [edi + proc.state], P_READY
        mov     dword [edi + proc.wake_reason], WAKE_TIMEOUT
        mov     byte [need_resched], 1
.skip:
        inc     ecx
        cmp     ecx, PROC_MAX
        jb      .next
        ret

; ----------------------------------------------------------------------------
;  sched_user_return — процесс возвращается из ядра в кольцо 3
;  Вызывает isr_common, если в кадре CS кольца 3. Единственное место
;  вытеснения: убитый процесс завершается здесь, а истёкший квант
;  (или проснувшийся кто-то) отдаёт процессор.
; ----------------------------------------------------------------------------
sched_user_return:
        mov     esi, [cur_proc]
        cmp     dword [esi + proc.killed], 0
        je      .resched
..@sched_user_return.killed:
        mov     eax, [esi + proc.kill_code] ; ошибка FPU (шаг 27) или
        test    eax, eax                ; просто убит
        jnz     .exit
        mov     eax, EXIT_KILLED
.exit:
        jmp     proc_exit               ; не возвращается
.resched:
        cmp     byte [need_resched], 0
        je      .done
..@sched_user_return.reschedule:
        call    schedule
        jmp     sched_user_return       ; пока спал, могли убить
.done:
        ret

; ----------------------------------------------------------------------------
;  sched_yield — уступить процессор (процесс остаётся готовым)
; ----------------------------------------------------------------------------
sched_yield:
        call    schedule
        ret

; ============================================================================
;  Создание процесса
; ============================================================================

; ----------------------------------------------------------------------------
;  proc_spawn — запустить программу (без аргументов)
;  proc_spawn_args — то же, EBX -> строка аргументов в ядре или 0 (шаг 28)
;  Вход: ESI -> имя встроенной программы или путь к файлу PE,
;        EAX = FILE_ID каталога для относительного пути (0 — корень),
;        EDX = pid родителя, ECX = 1 — уберёт ядро (родитель ждать не будет)
;  Выход: CF = 0 — EAX = pid; CF = 1 — EAX = E_NOPROC (нет программы),
;         E_NOEXEC (не PE для AsmOS), E_NOMEM или код файловой системы
;
;  1. Найти и прочитать образ (exec_open): встроенный или файл. Это
;     единственный шаг, на котором процесс может уснуть (чтение диска);
;     всё дальше выполняется без сна — таблицу процессов никто не
;     изменит посередине.
;  2. Проверить заголовки PE (pe_check).
;  3. Свободное место в таблице, структура proc.
;  4. Каталог страниц: копия записей ядра 0..255, остальное пусто.
;  5. Заголовки и секции — в кадры с USER_BASE (pe_map).
;  6. Стек: одна страница под USER_STACK_TOP, остальное — по требованию.
;     На её вершине — имя (как запустили) и строка аргументов; при входе
;     EBX и ECX указывают на них, ESP — под ними (шаг 28).
;  7. Стек ядра, а на нём — кадр прерывания, как будто процесс вошёл в
;     ядро из своей точки входа, и кадр sched_switch с адресом
;     возврата proc_first_run. Первый же sched_switch на этот процесс
;     «вернётся» туда, а оттуда через isr_return — IRETD в кольцо 3.
; ----------------------------------------------------------------------------
SP_NAME         equ 0                   ; локальные переменные proc_spawn
SP_BUF          equ 4                   ; (на стеке над кадром PUSHAD)
SP_SIZE         equ 8
SP_OWNED        equ 12
SP_UESP         equ 16                  ; начальные ESP, EBX, ECX программы
SP_UNAME        equ 20                  ; (шаг 28)
SP_UARGS        equ 24
SP_DLL          equ 28                  ; -> dctx: модули DLL (шаг 31)
SP_REGS         equ 32                  ; кадр PUSHAD
SP_EAX          equ SP_REGS + 28
SP_ECX          equ SP_REGS + 24
SP_EDX          equ SP_REGS + 20
SP_EBX          equ SP_REGS + 16
SP_ESI          equ SP_REGS + 4

proc_spawn:
        push    ebx
        xor     ebx, ebx                ; аргументов нет
        call    proc_spawn_args
        pop     ebx                     ; POP флагов не меняет
        ret

proc_spawn_args:
        pushad
        call    exec_open               ; EAX = образ, ECX, EDX, EBX
..@proc_spawn.found:
        jc      .fail_code
        push    dword 0                 ; SP_DLL
        push    dword 0                 ; SP_UARGS
        push    dword 0                 ; SP_UNAME
        push    dword USER_STACK_TOP    ; SP_UESP
        push    edx                     ; SP_OWNED
        push    ecx                     ; SP_SIZE
        push    eax                     ; SP_BUF
        push    ebx                     ; SP_NAME
        mov     esi, eax
        call    pe_check
..@proc_spawn.pe_ok:
        jc      .noexec
        ; --- DLL (шаг 31): прочитать все, какие нужны (может спать) ---
..@proc_spawn.dlls:
        mov     eax, [esp + SP_BUF]
        mov     ecx, [esp + SP_SIZE]
        mov     edx, [esp + SP_EAX]     ; каталог-основа — для поиска DLL
        mov     esi, [esp + SP_ESI]     ; имя программы — её каталог тоже
        call    dll_ctx_new             ; EAX -> dctx
        jc      .nomem
        mov     [esp + SP_DLL], eax
        mov     ebx, eax
        call    dll_collect
        jc      .fail                   ; EAX = E_NOEXEC
        ; --- Место в таблице ---
        mov     ecx, 1                  ; 0 — процесс ядра
.slot:
        cmp     dword [procs + ecx * 4], 0
        je      .have_slot
        inc     ecx
        cmp     ecx, PROC_MAX
        jb      .slot
        jmp     .nomem
.have_slot:
        push    ecx
        mov     ecx, proc_size
        call    kzalloc
        pop     ecx
        jc      .nomem
        mov     ebp, eax                ; EBP -> proc
        mov     [ebp + proc.slot], ecx
        ; --- Каталог страниц ---
..@proc_spawn.page_dir:
        call    pmm_alloc_page
        jc      .free
        mov     [ebp + proc.page_dir], eax
        mov     edi, eax
        mov     esi, [kernel_page_dir]
        mov     ecx, KERNEL_SPACE_END >> PG_DIR_SHIFT ; 256 записей ядра
        rep     movsd
        mov     ecx, PG_ENTRIES - (KERNEL_SPACE_END >> PG_DIR_SHIFT)
        xor     eax, eax
        rep     stosd                   ; пространство программы пусто
        ; --- Образ: заголовки и секции ---
        mov     esi, [esp + SP_BUF]
        call    pe_map                  ; EAX = точка входа
        jc      .free
        mov     esi, eax                ; ESI = точка входа
..@proc_spawn.dll_map:
        mov     ebx, [esp + SP_DLL]     ; DLL — по местам, IAT (шаг 31)
        call    dll_map_all
        jc      .free_code
        ; --- Стек программы: первая страница ---
..@proc_spawn.user_stack:
        mov     edi, USER_STACK_TOP - PAGE_SIZE
        call    proc_map_zero           ; EAX = кадр (ядро видит его «один
        jc      .free                   ; в один»)
        ; Строки — на вершину страницы: сначала аргументы, под ними имя
..@proc_spawn.args:
        push    esi                     ; ESI = точка входа — сохранить
        lea     edi, [eax + PAGE_SIZE]  ; EDI — вершина (= USER_STACK_TOP)
        mov     esi, [esp + 4 + SP_EBX]
        mov     ecx, SPAWN_ARGS_MAX - 1
        call    .push_str
        mov     [esp + 4 + SP_UARGS], edx
        mov     esi, [esp + 4 + SP_ESI]
        mov     ecx, SYS_PATH_MAX - 1
        call    .push_str
        mov     [esp + 4 + SP_UNAME], edx
        and     edx, ~15                ; ESP — кратен 16 (для Си)
        mov     [esp + 4 + SP_UESP], edx
        pop     esi
        ; --- Стек ядра ---
..@proc_spawn.kstack:
        mov     ecx, PROC_KSTACK_PAGES
        call    pmm_alloc_pages
        jc      .free
        mov     [ebp + proc.kstack], eax
        add     eax, PROC_KSTACK_PAGES * PAGE_SIZE
        mov     [ebp + proc.kstack_top], eax
        ; Кадр прерывания: регистры 0, EIP = точка входа
..@proc_spawn.iret_frame:
        mov     edi, eax
        sub     edi, int_frame_size
        push    edi
        xor     eax, eax
        mov     ecx, int_frame_size / 4
        rep     stosd
        pop     edi
        mov     dword [edi + int_frame.gs], USER_DS
        mov     dword [edi + int_frame.fs], USER_DS
        mov     dword [edi + int_frame.es], USER_DS
        mov     dword [edi + int_frame.ds], USER_DS
        mov     [edi + int_frame.eip], esi
        mov     dword [edi + int_frame.cs], USER_CS
        mov     dword [edi + int_frame.eflags], EFLAGS_IF | 2 ; бит 1 всегда 1
        mov     eax, [esp + SP_UESP]
        mov     [edi + int_frame.user_esp], eax
        mov     eax, [esp + SP_UNAME]   ; EBX -> имя, ECX -> аргументы
        mov     [edi + int_frame.ebx], eax
        mov     eax, [esp + SP_UARGS]
        mov     [edi + int_frame.ecx], eax
        mov     dword [edi + int_frame.user_ss], USER_DS
        ; Под ним — кадр sched_switch: EDI, ESI, EBX, EBP и адрес возврата
..@proc_spawn.switch_frame:
        sub     edi, 5 * 4
        mov     dword [edi + 16], proc_first_run
        mov     dword [edi + 12], 0     ; EBP
        mov     dword [edi + 8], 0      ; EBX
        mov     dword [edi + 4], 0      ; ESI
        mov     dword [edi + 0], 0      ; EDI
        mov     [ebp + proc.esp], edi
        ; --- Остальное ---
..@proc_spawn.cwd:
        ; Текущий каталог — как у родителя (у монитора — mon_cwd_path)
        push    esi
        mov     esi, mon_cwd_path
        mov     eax, [esp + 4 + SP_EDX] ; pid родителя
        test    eax, eax
        jz      .cwd_copy
        push    ebx
        call    proc_find               ; EBX -> proc
        lea     esi, [ebx + proc.cwd]
        pop     ebx
        jnc     .cwd_copy
        mov     esi, str_root
.cwd_copy:
        cmp     byte [esi], 0           ; монитор ещё не запущен (самопро-
        jne     .cwd_have               ; верка) — пусто: корень
        mov     esi, str_root
.cwd_have:
        lea     edi, [ebp + proc.cwd]
        mov     ecx, CWD_MAX
        rep     movsb
        mov     byte [ebp + proc.cwd + CWD_MAX - 1], 0
        pop     esi
..@proc_spawn.fds:
        mov     dword [ebp + proc.fds + 0], FD_KEYBOARD
        mov     dword [ebp + proc.fds + 4], FD_CONSOLE
        mov     dword [ebp + proc.fds + 8], FD_CONSOLE
        mov     esi, [esp + SP_NAME]
        lea     edi, [ebp + proc.name]
        mov     ecx, PROC_NAME_LEN - 1
.name:
        lodsb
        stosb
        test    al, al
        loopnz  .name
        mov     eax, [esp + SP_EDX]
        mov     [ebp + proc.parent], eax
        mov     eax, [esp + SP_ECX]
        mov     [ebp + proc.autoreap], eax
        pushfd
        cli
        mov     eax, [next_pid]
        inc     dword [next_pid]
        mov     [ebp + proc.pid], eax
        mov     [esp + 4 + SP_EAX], eax ; результат (над ним — PUSHFD)
        mov     dword [ebp + proc.state], P_READY
        mov     ecx, [ebp + proc.slot]
        mov     [procs + ecx * 4], ebp  ; с этого момента его видит
        popfd                           ; планировщик
..@proc_spawn.release:
        call    .release
        add     esp, SP_REGS
        popad
        clc
        ret
.free_code:                             ; EAX = код ошибки
        push    eax
        mov     ebx, ebp
        call    proc_free
        pop     eax
        jmp     .fail
.free:
        mov     ebx, ebp
        call    proc_free
.nomem:
        mov     eax, E_NOMEM
        jmp     .fail
.noexec:
        mov     eax, E_NOEXEC
.fail:
        call    .release
        add     esp, SP_REGS
.fail_code:
        mov     [esp + 28], eax
        popad
        stc
        ret
; .push_str: положить строку ESI (0 — пустая, не длиннее ECX байт без
; нуля) под адрес EDI ядра — в верхнюю страницу стека программы.
; Выход: EDI -> начало строки, EDX = её адрес в пространстве программы.
; Страница стека — одна, строк две: 1024 + 256 байт в неё помещаются
.push_str:
        push    eax
        push    ecx
        xor     eax, eax                ; длина (без нуля), не больше ECX
        test    esi, esi
        jz      .len_done
.len:
        cmp     byte [esi + eax], 0
        je      .len_done
        inc     eax
        cmp     eax, ecx
        jb      .len
.len_done:
        dec     edi
        mov     byte [edi], 0           ; нуль (длинная — обрезается)
        sub     edi, eax
        mov     ecx, eax
        push    edi
        rep     movsb
        pop     edi
        mov     edx, edi                ; адрес у программы: смещение в
        and     edx, PAGE_SIZE - 1      ; странице + адрес страницы
        add     edx, USER_STACK_TOP - PAGE_SIZE
        pop     ecx
        pop     eax
        ret

; Отдать буфер с образом файла (встроенный образ — не наш). Вызывается
; из proc_spawn: локальные переменные — над адресом возврата
.release:
        push    eax
        push    edx
        mov     eax, [esp + 12 + SP_DLL] ; образы DLL и контекст (шаг 31)
        call    dll_ctx_free
        mov     eax, [esp + 12 + SP_BUF]
        mov     edx, [esp + 12 + SP_OWNED]
        call    exec_close
        pop     edx
        pop     eax
        ret

; proc_first_run — сюда «возвращается» первый sched_switch на новый
; процесс. Как при любом возврате в кольцо 3 — сначала точка вытеснения
; (процесс могли убить, пока он ждал первого запуска), потом IRETD
proc_first_run:
        call    sched_user_return
        jmp     isr_return

; proc_map_zero: EBP -> proc, EDI = адрес в пространстве программы.
; Отобразить туда обнулённый кадр (кольцо 3, запись).
; proc_map_page: то же, права — в ECX (PG_USER, PG_WRITE).
; Выход: CF = 0 — EAX = кадр; CF = 1 — нет памяти
proc_map_zero:
        push    ecx
        mov     ecx, PG_WRITE | PG_USER
        call    proc_map_page
        pop     ecx
        ret

proc_map_page:
        push    ebx
        push    ecx
        push    edx
        push    edi
        call    pmm_alloc_page
        jc      .fail
        push    eax
        mov     edi, eax
        xor     eax, eax
        mov     ecx, PAGE_SIZE / 4
        rep     stosd
        pop     edx                     ; кадр
        mov     ebx, [ebp + proc.page_dir]
        mov     eax, [esp]              ; адрес
        mov     ecx, [esp + 8]          ; права
        call    vmm_map_page
        jc      .unmap
        mov     eax, edx
        pop     edi
        pop     edx
        pop     ecx
        pop     ebx
        clc
        ret
.unmap:
        mov     eax, edx
        call    pmm_free_page
.fail:
        pop     edi
        pop     edx
        pop     ecx
        pop     ebx
        stc
        ret

; ----------------------------------------------------------------------------
;  proc_free_user — вернуть всю память программы
;  Вход: EBX -> proc. Все кадры, отображённые выше KERNEL_SPACE_END, и
;  таблицы страниц этой части каталога — в PMM. Записи ядра (0..255)
;  общие — их не трогаем.
; ----------------------------------------------------------------------------
proc_free_user:
        pushad
        mov     esi, [ebx + proc.page_dir]
        test    esi, esi
        jz      .done
        mov     ecx, KERNEL_SPACE_END >> PG_DIR_SHIFT
.pde:
        mov     edi, [esi + ecx * 4]
        test    edi, PG_PRESENT
        jz      .next_pde
        and     edi, PG_ADDR_MASK       ; таблица
        xor     edx, edx
.pte:
        mov     eax, [edi + edx * 4]
        test    eax, PG_PRESENT
        jz      .next_pte
..@proc_free_user.shared:
        test    eax, PG_SHARED          ; общий кадр (код библиотеки USER) —
        jnz     .next_pte               ; не наш, не освобождать (шаг 23)
        and     eax, PG_ADDR_MASK
        call    pmm_free_page
.next_pte:
        inc     edx
        cmp     edx, PG_ENTRIES
        jb      .pte
        mov     eax, edi
        call    pmm_free_page
        mov     dword [esi + ecx * 4], 0
.next_pde:
        inc     ecx
        cmp     ecx, PG_ENTRIES
        jb      .pde
        mov     eax, cr3                ; свой каталог — TLB сбросить
        cmp     eax, esi
        jne     .done
        mov     cr3, eax
.done:
        popad
        ret

; ----------------------------------------------------------------------------
;  proc_free — уничтожить процесс полностью
;  Вход: EBX -> proc (не текущий!). Память программы, каталог, стек ядра,
;  структура, место в таблице.
; ----------------------------------------------------------------------------
proc_free:
        pushad
        call    fpu_forget              ; (proc_exit уже сделал; на всякий
        call    proc_free_user          ; случай: proc уйдёт в кучу)
        mov     eax, [ebx + proc.page_dir]
        test    eax, eax
        jz      .no_dir
        call    pmm_free_page
.no_dir:
        mov     eax, [ebx + proc.kstack]
        test    eax, eax
        jz      .no_stack
        mov     ecx, PROC_KSTACK_PAGES
        call    pmm_free_pages
.no_stack:
        mov     ecx, [ebx + proc.slot]
        cmp     [procs + ecx * 4], ebx
        jne     .not_listed
        mov     dword [procs + ecx * 4], 0
.not_listed:
        mov     eax, ebx
        call    kfree
        popad
        ret

; sched_reap: убрать зомби, которых никто не будет ждать (autoreap).
; Текущий процесс не трогаем: мы работаем на его стеке ядра
sched_reap:
        pushad
        mov     ecx, 1
.next:
        mov     ebx, [procs + ecx * 4]
        test    ebx, ebx
        jz      .skip
        cmp     ebx, [cur_proc]
        je      .skip
        cmp     dword [ebx + proc.state], P_ZOMBIE
        jne     .skip
        cmp     dword [ebx + proc.autoreap], 0
        je      .skip
        call    proc_free
.skip:
        inc     ecx
        cmp     ecx, PROC_MAX
        jb      .next
        popad
        ret

; ============================================================================
;  Завершение
; ============================================================================

; ----------------------------------------------------------------------------
;  proc_exit — завершить текущий процесс
;  Вход: EAX = код возврата. Не возвращается.
;  Файлы закрываются, память программы — в PMM сразу. Каталог, стек
;  ядра и структура остаются, пока родитель не заберёт код (proc_wait)
;  или — если ждать некому — до sched_reap. Стек ядра нельзя отдать
;  сейчас: мы на нём работаем.
; ----------------------------------------------------------------------------
proc_exit:
        mov     ebx, [cur_proc]
        cmp     ebx, proc0
        jne     .user
        KPANIC  `proc_exit called for the kernel process`
.user:
        mov     [ebx + proc.exit_code], eax
        sti                             ; блокировка может ждать
        call    fs_lock_acquire
        xor     ecx, ecx
.fd:
        mov     eax, [ebx + proc.fds + ecx * 4]
        call    fd_release              ; файл, конец канала
.fd_next:
        mov     dword [ebx + proc.fds + ecx * 4], FD_FREE
        inc     ecx
        cmp     ecx, PROC_FDS
        jb      .fd
        call    fs_lock_release
        cli
..@proc_exit.windows:
        call    wm_proc_exit            ; окна процесса — убрать
        call    fpu_forget              ; его состояние FPU больше не нужно
..@proc_exit.free_user:
        call    proc_free_user
        ; Потомки становятся сиротами: их уберёт ядро
        mov     eax, [ebx + proc.pid]
        xor     ecx, ecx
.child:
        mov     edi, [procs + ecx * 4]
        test    edi, edi
        jz      .child_next
        cmp     [edi + proc.parent], eax
        jne     .child_next
        mov     dword [edi + proc.parent], 0
        mov     dword [edi + proc.autoreap], 1
.child_next:
        inc     ecx
        cmp     ecx, PROC_MAX
        jb      .child
..@proc_exit.foreground:
        cmp     [foreground], eax       ; клавиатура — снова монитору
        jne     .not_fg
        mov     dword [foreground], 0
.not_fg:
        ; Фоновый процесс (его никто не ждёт): о завершении — сообщить
..@proc_exit.autoreap:
        cmp     dword [ebx + proc.autoreap], 0
        je      .zombie
        push    ebx
        mov     ecx, [ebx + proc.exit_code]
        mov     ebx, [ebx + proc.pid]
        call    print_exit_code
        pop     ebx
.zombie:
        mov     dword [ebx + proc.state], P_ZOMBIE
        mov     eax, ebx                ; родитель спит на адресе потомка
        call    sched_wakeup
        call    schedule                ; навсегда
        KPANIC  `zombie was scheduled`

; ----------------------------------------------------------------------------
;  proc_wait — дождаться завершения потомка и забрать код
;  Вход: EAX = pid потомка
;  Выход: CF = 0 — EAX = код возврата (процесс уничтожен);
;         CF = 1 — EAX = E_NOPROC / E_NOTCHILD / E_INTR
; ----------------------------------------------------------------------------
proc_wait:
        push    ebx
        push    edx
        push    esi
        call    proc_find               ; EBX -> proc
        jc      .noproc
..@proc_wait.child_check:
        mov     esi, [cur_proc]
        mov     edx, [esi + proc.pid]
        cmp     [ebx + proc.parent], edx
        jne     .notchild
.check:
        cli
        cmp     dword [ebx + proc.state], P_ZOMBIE
        je      .zombie
..@proc_wait.killed:
        cmp     dword [esi + proc.killed], 0
        jne     .intr
..@proc_wait.sleep:
        mov     eax, ebx
        xor     edx, edx
        call    sched_sleep             ; proc_exit разбудит
        jmp     .check
.zombie:
        sti
        mov     eax, [ebx + proc.exit_code]
        call    proc_free
        pop     esi
        pop     edx
        pop     ebx
        clc
        ret
.intr:
        sti
        mov     eax, E_INTR
        jmp     .fail
.notchild:
        mov     eax, E_NOTCHILD
        jmp     .fail
.noproc:
        mov     eax, E_NOPROC
.fail:
        pop     esi
        pop     edx
        pop     ebx
        stc
        ret

; ----------------------------------------------------------------------------
;  proc_kill — убить процесс
;  Вход: EAX = pid. Выход: CF = 1 — EAX = E_NOPROC / E_DENIED
;  Процесс помечается; спящий — будится. Завершится он сам, на пути в
;  кольцо 3 (sched_user_return): там его ядерные дела уже закончены.
; ----------------------------------------------------------------------------
proc_kill:
        push    ebx
        test    eax, eax
        jz      .denied                 ; ядро не убивается
        call    proc_find
        jc      .noproc
        pushfd
        cli
        cmp     dword [ebx + proc.state], P_ZOMBIE
        je      .done
..@proc_kill.mark:
        mov     dword [ebx + proc.killed], 1
..@proc_kill.blocked:
        cmp     dword [ebx + proc.state], P_BLOCKED
        jne     .done
..@proc_kill.wake:
        mov     dword [ebx + proc.state], P_READY
        mov     dword [ebx + proc.wake_reason], WAKE_SIGNAL
        mov     byte [need_resched], 1
.done:
        popfd
        pop     ebx
        clc
        ret
.denied:
        mov     eax, E_DENIED
        pop     ebx
        stc
        ret
.noproc:
        mov     eax, E_NOPROC
        pop     ebx
        stc
        ret

; proc_find: EAX = pid -> EBX -> proc; CF = 1 — нет
proc_find:
        push    ecx
        xor     ecx, ecx
.next:
        mov     ebx, [procs + ecx * 4]
        test    ebx, ebx
        jz      .skip
        cmp     [ebx + proc.pid], eax
        je      .found
.skip:
        inc     ecx
        cmp     ecx, PROC_MAX
        jb      .next
        pop     ecx
        stc
        ret
.found:
        pop     ecx
        clc
        ret

; fd_is_file: EAX = значение из таблицы дескрипторов. CF = 1 — это файл
; (FILE_ID — маленькие числа; адреса кучи — каналы; FD_KEYBOARD, FD_CONSOLE)
fd_is_file:
        cmp     eax, FD_FREE
        je      .no
        cmp     eax, KHEAP_START
        jae     .no
        stc
        ret
.no:
        clc
        ret

; ============================================================================
;  Исключения в кольце 3 и страничные ошибки
; ============================================================================

; ----------------------------------------------------------------------------
;  proc_fault — исключение в программе: сообщить и завершить её
;  Вход: EBX -> кадр. Не возвращается. Код возврата — EXIT_FAULT + вектор.
;  Ошибка программы не роняет систему: так работает защита памяти.
; ----------------------------------------------------------------------------
proc_fault:
        mov     esi, [cur_proc]
        mov     eax, [ebx + int_frame.vector]
        lea     edx, [esi + proc.name]
        mov     ecx, [exception_table + eax * 8] ; мнемоника
        KPRINTF `\n[%u %s] killed: #%s at EIP %p`, \
                dword [esi + proc.pid], edx, ecx, dword [ebx + int_frame.eip]
        cmp     eax, EXC_PF
        jne     .no_address
        mov     ecx, cr2
        KPRINTF `, address %p`, ecx
.no_address:
        KPRINTF `\n`
..@proc_fault.exit_code:
        mov     eax, [ebx + int_frame.vector]
        add     eax, EXIT_FAULT
        jmp     proc_exit

; ----------------------------------------------------------------------------
;  page_fault — обработчик #PF
;  Не всякая страничная ошибка — ошибка:
;    1. Адрес в пространстве ядра, в каталоге процесса записи нет, а в
;       каталоге ядра есть — ядро завело новую таблицу (выросла куча)
;       уже после создания процесса. Копируем запись и продолжаем.
;    2. Адрес в области стека программы, страницы нет — стек растёт:
;       отображаем обнулённую страницу и продолжаем.
;  Иначе: ошибка в кольце 3 — процесс завершается, в ядре — паника.
; ----------------------------------------------------------------------------
page_fault:
        mov     eax, cr2
        cmp     eax, KERNEL_SPACE_END
        jae     .user_space
        ; --- 1. Запись каталога ядра, которой ещё нет у процесса ---
..@page_fault.sync_check:
        mov     edx, cr3
        cmp     edx, [kernel_page_dir]
        je      .fatal
        shr     eax, PG_DIR_SHIFT
        mov     ecx, [kernel_page_dir]
        mov     ecx, [ecx + eax * 4]
        test    ecx, PG_PRESENT
        jz      .fatal
        test    dword [edx + eax * 4], PG_PRESENT
        jnz     .fatal                  ; запись есть — ошибка настоящая
..@page_fault.copy_pde:
        mov     [edx + eax * 4], ecx    ; отсутствующие записи не кэшируются
        inc     dword [pf_kernel_syncs] ; в TLB — сбрасывать нечего
        ret
.user_space:
        ; --- 2. Рост стека программы ---
        test    dword [ebx + int_frame.error], PF_ERR_PRESENT
        jnz     .fatal
..@page_fault.grow_stack:
        call    user_grow_stack         ; EAX = адрес
        jc      .fatal
        ret
.fatal:
        test    byte [ebx + int_frame.cs], 3
        jnz     proc_fault
..@page_fault.kernel_error:
        jmp     int_panic

; ----------------------------------------------------------------------------
;  user_grow_stack — отобразить страницу стека программы
;  Вход: EAX = адрес. Выход: CF = 1 — адрес не в области стека, процесс
;  ядра или нет памяти. Используется и при проверке указателей
;  системных вызовов: буфер в ещё не тронутой части стека — законен.
; ----------------------------------------------------------------------------
user_grow_stack:
        push    eax
        push    ebp
        push    edi
        mov     ebp, [cur_proc]
        cmp     ebp, proc0
        je      .fail
        cmp     eax, USER_STACK_TOP
        jae     .fail
        cmp     eax, USER_STACK_TOP - USER_STACK_MAX
        jb      .fail
        mov     edi, eax
        and     edi, PG_ADDR_MASK
        call    proc_map_zero
        jc      .fail
        inc     dword [pf_stack_pages]
        pop     edi
        pop     ebp
        pop     eax
        clc
        ret
.fail:
        pop     edi
        pop     ebp
        pop     eax
        stc
        ret

; ============================================================================
;  Блокировка файловой системы
; ============================================================================

; fs_lock_acquire / fs_lock_release — один владелец; остальные спят.
; Процесс может уснуть посреди операции файловой системы (ждёт диск), а
; её рабочие буферы общие — второй процесс внутри fs их бы испортил
fs_lock_acquire:
        pushfd
        cli
        push    eax
        push    edx
.again:
        cmp     dword [fs_lock_owner], 0
        je      .take
..@fs_lock_acquire.sleep:
        mov     eax, fs_lock_owner      ; канал — адрес блокировки
        xor     edx, edx
        call    sched_sleep
        jmp     .again
.take:
        mov     eax, [cur_proc]
        mov     [fs_lock_owner], eax
        pop     edx
        pop     eax
        popfd
        ret

fs_lock_release:
        push    eax
        mov     dword [fs_lock_owner], 0
        mov     eax, fs_lock_owner
        call    sched_wakeup
        pop     eax
        ret

        section .bss
        alignb  4
procs               resd PROC_MAX       ; таблица процессов (0 — пусто)
cur_proc            resd 1              ; текущий
next_pid            resd 1
foreground          resd 1              ; pid процесса с клавиатурой (0 — монитор)
fs_lock_owner       resd 1
sched_switches      resd 1              ; статистика
sched_idle_ticks    resd 1
sched_idle_loops    resd 1
pf_kernel_syncs     resd 1
pf_stack_pages      resd 1
need_resched        resb 1
        alignb  4
proc0               resb proc_size      ; процесс ядра

        section .text
