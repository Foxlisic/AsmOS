; ============================================================================
;  AsmOS
;  kernel/monitor.inc.asm — монитор ядра
;
;  Командная строка внутри ядра: прочитать строку, найти команду по
;  первому слову, выполнить. Это не оболочка ОС (она будет программой
;  в кольце 3), а постоянный инструмент самодиагностики ядра: проверить
;  драйверы на реальной машине, посмотреть счётчики, память, таблицы
;  страниц. Монитор остаётся в ядре и после появления рабочего стола —
;  как запасной вход, когда остальное не работает. Описание команд —
;  doc/monitor.md.
;
;  Добавить команду: строка в таблицу monitor_commands и подпрограмма.
;  Подпрограмма получает в ESI указатель на аргументы (после имени
;  команды, пробелы пропущены) и может портить любые регистры.
;
;  Строка состояния. В правом верхнем углу экрана — время с запуска и
;  состояние Caps Lock / Num Lock / Scroll Lock. Она обновляется, пока
;  монитор ждёт клавишу (kbd_idle_hook), и пишется прямо в видеопамять
;  поверх текста: отдельной области экрана у консоли пока нет.
; ============================================================================

MONITOR_LINE_SIZE   equ 80
STATUS_ATTR         equ ATTR(COLOR_BLACK, COLOR_LIGHT_GRAY)

        section .text

; ----------------------------------------------------------------------------
;  monitor — главный цикл (не возвращается)
; ----------------------------------------------------------------------------
monitor:
        mov     dword [kbd_idle_hook], status_update
        mov     word [mon_cwd_path], '/' ; текущий каталог — корень
        KPRINTF `\nKernel monitor. Type 'help' for the list of commands.\n`
.loop:
        mov     al, ATTR(COLOR_LIGHT_GREEN, COLOR_BLACK)
        call    con_set_attr
        KPRINTF `> `
        mov     al, ATTR_DEFAULT
        call    con_set_attr

        mov     edi, monitor_line
        mov     ecx, MONITOR_LINE_SIZE
        call    kbd_readline

..@monitor.skip:
        mov     esi, monitor_line
        call    skip_spaces
        cmp     byte [esi], 0
        je      .loop                   ; пустая строка

        ; Поиск команды: сравниваем первое слово с именами из таблицы
        mov     ebx, monitor_commands
.find:
        mov     edi, [ebx]              ; имя команды
..@monitor.table_end:
        test    edi, edi
        jz      .unknown
        call    match_word              ; ZF = 1 — совпало, ESI -> аргументы
        je      .found
        add     ebx, 12
        jmp     .find
.found:
        call    skip_spaces
        ; Команды монитора работают с файловой системой, а программы в
        ; фоне — тоже: монитор держит fs_lock, пока выполняет команду.
        ; Кроме run: монитор ждёт программу, а ей может быть нужна fs
        cmp     dword [ebx + 4], cmd_run
        je      .no_lock
        cmp     dword [ebx + 4], cmd_wm ; (wm тоже ждёт программы)
        je      .no_lock
        call    fs_lock_acquire
        call    [ebx + 4]
        call    fs_lock_release
        jmp     .loop
.no_lock:
        call    [ebx + 4]
        jmp     .loop
.unknown:
        KPRINTF `Unknown command. Type 'help'.\n`
        jmp     .loop

; ----------------------------------------------------------------------------
;  Команды
; ----------------------------------------------------------------------------
; help — имена команд в колонки (на экран в 25 строк они уже не
; помещаются по одной); help <команда> — описание одной команды
HELP_COLUMNS    equ 7

cmd_help:
        mov     ebx, monitor_commands
        cmp     byte [esi], 0
        jne     .one
        xor     ecx, ecx                ; номер в строке
.name:
        mov     eax, [ebx]
        test    eax, eax
        jz      .names_done
        test    ecx, ecx
        jnz     .same_line
        KPRINTF `  `
.same_line:
        KPRINTF `%-10s`, eax
        add     ebx, 12
        inc     ecx
        cmp     ecx, HELP_COLUMNS
        jb      .name
        KPRINTF `\n`
        xor     ecx, ecx
        jmp     .name
.names_done:
        test    ecx, ecx
        jz      .hint
        KPRINTF `\n`
.hint:
        KPRINTF `  help <command> - what a command does\n`
        ret
.one:                                   ; описание одной команды
        mov     edi, [ebx]
        test    edi, edi
        jz      .unknown
        call    match_word
        je      .found
        add     ebx, 12
        jmp     .one
.found:
        KPRINTF `  %s: %s\n`, edi, dword [ebx + 8]
        ret
.unknown:
        KPRINTF `  no such command\n`
        ret

cmd_clear:
        mov     al, ATTR_DEFAULT
        call    con_set_attr
        call    con_clear
        ret

cmd_info:
        call    print_system_info
        ret

cmd_uptime:
        call    format_uptime           ; uptime_text = "ЧЧ:ММ:СС"
        mov     eax, [timer_ticks]
        xor     edx, edx
        mov     ecx, TIMER_HZ
        div     ecx                     ; EDX = сотые доли секунды
        KPRINTF `up %s.%02u, %u ticks at %u Hz\n`, \
                uptime_text, edx, dword [timer_ticks], TIMER_HZ
        ret

; keys — показывать события клавиатуры, пока не нажат Esc
cmd_keys:
        KPRINTF `Press keys, Esc to stop.\n`
.next:
        call    kbd_wait_event
        mov     ebx, eax
        mov     esi, str_press
        test    ebx, KEV_RELEASED
        jz      .kind
        mov     esi, str_release
.kind:
        movzx   ecx, bh                 ; код клавиши
        movzx   edx, bl                 ; символ
        mov     edi, ebx
        shr     edi, KEV_MOD_SHIFT
        and     edi, 0xFF               ; модификаторы
        KPRINTF `  %-7s key 0x%02X  char 0x%02X `, esi, ecx, edx
        cmp     edx, ' '                ; печатный символ — в кавычках,
        jb      .no_glyph               ; иначе три пробела: колонка
        cmp     edx, 0x7E               ; модификаторов не должна съезжать
        ja      .no_glyph
        KPRINTF `'%c'`, edx
        jmp     .mods
.no_glyph:
        KPRINTF `   `
.mods:
        KPRINTF `  mods:`
        mov     eax, edi
        call    print_mods
        KPRINTF `\n`
        cmp     ecx, KEY_ESC
        jne     .next
        test    ebx, KEV_RELEASED
        jz      .next                   ; ждём отпускания Esc, чтобы оно
        ret                             ; не попало в следующую команду

; beep [частота] — звуковой сигнал (по умолчанию 880 Гц)
cmd_beep:
        call    parse_uint
        jnc     .have
        mov     eax, BELL_FREQUENCY
.have:
        cmp     eax, 20
        jb      .bad
        cmp     eax, 20000
        ja      .bad
        mov     edx, 300
        call    speaker_beep
        KPRINTF `Beep %u Hz\n`, eax
        ret
.bad:
        KPRINTF `Frequency must be 20..20000 Hz\n`
        ret

; ints — сколько раз приходил каждый вектор прерывания
cmd_ints:
        xor     ecx, ecx
.next:
        mov     eax, [int_counts + ecx * 4]
        test    eax, eax
        jz      .skip
        mov     esi, str_empty
        cmp     ecx, EXC_COUNT
        jae     .not_exception
        mov     esi, [exception_table + ecx * 8 + 4]
        jmp     .print
.not_exception:
        mov     edx, ecx
        sub     edx, IRQ_BASE
        cmp     edx, IRQ_COUNT
        jae     .print
        KPRINTF `  0x%02X  %10u  IRQ %u\n`, ecx, eax, edx
        jmp     .skip
.print:
        KPRINTF `  0x%02X  %10u  %s\n`, ecx, eax, esi
.skip:
        inc     ecx
        cmp     ecx, IDT_ENTRIES
        jb      .next
        KPRINTF `  spurious IRQs: %u, keyboard buffer overflows: %u\n`, \
                dword [spurious_irqs], dword [kbd_overflows]
        ret

; ----------------------------------------------------------------------------
;  mem — состояние физической памяти и карта занятости
;  Строка из MEM_MAP_WIDTH символов: каждый — 1/64 всей памяти.
;      #  всё занято     .  всё свободно     +  поровну не скажешь: смесь
; ----------------------------------------------------------------------------
MEM_MAP_WIDTH   equ 64

cmd_mem:
        mov     eax, [pmm_total_frames]
        shl     eax, 2
        mov     edx, [pmm_usable_frames]
        shl     edx, 2
        KPRINTF `  memory   : %u KB described, %u KB usable\n`, eax, edx
        mov     eax, [pmm_free_count]
        mov     edx, eax
        shl     edx, 2
        mov     ecx, [pmm_usable_frames]
        sub     ecx, eax
        KPRINTF `  pages    : %u free (%u KB), %u used\n`, eax, edx, ecx
        mov     eax, [pmm_bitmap_dwords]
        mov     edx, eax
        shl     edx, 2
        KPRINTF `  bitmap   : %p, %u bytes (%u dwords), search hint: dword %u\n`, \
                dword [pmm_bitmap], edx, eax, dword [pmm_hint]
        mov     eax, [pmm_first_frame]
        shl     eax, PAGE_SHIFT
        KPRINTF `  first allocatable page: %p\n`, eax

        mov     eax, [pmm_total_frames]
        shl     eax, PAGE_SHIFT - 10
        KPRINTF `  map      : 0 KB .. %u KB\n  [`, eax
        xor     ebx, ebx                ; номер символа
.cell:
        ; Кадры клетки: от total*i/64 до total*(i+1)/64
        mov     eax, [pmm_total_frames]
        mul     ebx
        mov     ecx, MEM_MAP_WIDTH
        div     ecx
        mov     esi, eax                ; первый кадр
        lea     eax, [ebx + 1]
        mul     dword [pmm_total_frames]
        div     ecx
        mov     edi, eax                ; кадр за последним
        xor     ecx, ecx                ; занятых
        xor     edx, edx                ; свободных
        mov     eax, esi
        jmp     .test
.frame:
        call    pmm_frame_used
        jc      .used
        inc     edx
        jmp     .counted
.used:
        inc     ecx
.counted:
        inc     eax
.test:
        cmp     eax, edi
        jb      .frame
        mov     al, '+'
        test    ecx, ecx
        jnz     .some_used
        mov     al, '.'                 ; ни одного занятого
        jmp     .put
.some_used:
        test    edx, edx
        jnz     .put
        mov     al, '#'                 ; ни одного свободного
.put:
        movzx   eax, al
        KPRINTF `%c`, eax
        inc     ebx
        cmp     ebx, MEM_MAP_WIDTH
        jb      .cell
        KPRINTF `]\n  (# used, . free, + mixed; one cell = 1/64 of memory)\n`
        ret

; ----------------------------------------------------------------------------
;  memtest — проверка всей свободной памяти
;
;  1. Выделить все свободные страницы. Они связываются в список через
;     первое двойное слово каждой: там адрес следующей (0 — конец).
;  2. Два прохода по остальным 1023 словам каждой страницы:
;     записать в каждое слово его собственный адрес и проверить; затем
;     инверсию адреса — и снова проверить. Адрес в качестве образца
;     ловит не только «битые» биты, но и замкнутые или оборванные
;     адресные линии: тогда два адреса попадают в одну ячейку и
;     запись во вторую портит первую.
;  3. Вернуть все страницы и сверить счётчик свободных.
; ----------------------------------------------------------------------------
MEMTEST_SHOW_ERRORS equ 8

cmd_memtest:
        mov     ebp, [pmm_free_count]
        mov     eax, ebp
        shl     eax, 2
        KPRINTF `Testing %u free pages (%u KB)...\n`, ebp, eax
        call    timer_get_us
        mov     [memtest_start], eax

        xor     ebx, ebx                ; голова списка
        xor     ecx, ecx                ; страниц в списке
.grab:
        call    pmm_alloc_page
        jc      .grabbed
        mov     [eax], ebx              ; связать
        mov     ebx, eax
        inc     ecx
        jmp     .grab
.grabbed:
        mov     [memtest_pages], ecx
        mov     dword [memtest_errors], 0

        xor     edx, edx                ; проход 0: адрес
        call    memtest_pass
        or      edx, -1                 ; проход 1: инверсия адреса
        call    memtest_pass

        ; Вернуть всё
.release:
        test    ebx, ebx
        jz      .released
        mov     eax, ebx
        mov     ebx, [eax]
        call    pmm_free_page
        jmp     .release
.released:
        call    timer_get_us
        sub     eax, [memtest_start]
        xor     edx, edx
        mov     ecx, 1000
        div     ecx                     ; мс
        mov     ecx, [memtest_pages]
        shl     ecx, 2
        KPRINTF `  %u KB tested in %u ms, %u errors\n`, \
                ecx, eax, dword [memtest_errors]
        cmp     ebp, [pmm_free_count]
        jne     .leak
        KPRINTF `  all pages returned, %u free\n`, dword [pmm_free_count]
        ret
.leak:
        KPRINTF `  ERROR: free page count %u, was %u\n`, \
                dword [pmm_free_count], ebp
        ret

; memtest_pass: EBX = голова списка страниц, EDX = 0 или 0FFFFFFFFh —
; образец «адрес XOR EDX». Сначала запись во все страницы, потом
; проверка: так ошибка адресации (запись в одну ячейку попала в
; другую) успевает проявиться.
memtest_pass:
        pushad
        mov     esi, ebx
.write_page:
        test    esi, esi
        jz      .verify
        lea     edi, [esi + 4]          ; слово 0 — ссылка, пропускаем
        mov     ecx, PAGE_SIZE / 4 - 1
.write:
        mov     eax, edi
        xor     eax, edx
        stosd
        loop    .write
        mov     esi, [esi]
        jmp     .write_page
.verify:
        mov     esi, ebx
.verify_page:
        test    esi, esi
        jz      .done
        lea     edi, [esi + 4]
        mov     ecx, PAGE_SIZE / 4 - 1
.check:
        mov     eax, edi
        xor     eax, edx
        cmp     [edi], eax
        je      .ok
        call    memtest_report
.ok:
        add     edi, 4
        loop    .check
        mov     esi, [esi]
        jmp     .verify_page
.done:
        popad
        ret

; memtest_report: EDI = адрес, EAX = ожидаемое значение
memtest_report:
        inc     dword [memtest_errors]
        cmp     dword [memtest_errors], MEMTEST_SHOW_ERRORS
        ja      .quiet
        KPRINTF `  error at %p: wrote %08X, read %08X\n`, edi, eax, dword [edi]
.quiet:
        ret

; ----------------------------------------------------------------------------
;  vm — отображения каталога ядра, сжатые в непрерывные участки
;  Участок: виртуальные страницы подряд, физические кадры подряд,
;  одинаковые права. Отображение «один в один» даёт всего несколько строк.
; ----------------------------------------------------------------------------
cmd_vm:
        mov     ebx, [kernel_page_dir]
        xor     ecx, ecx                ; таблиц
        xor     esi, esi
.count:
        test    dword [ebx + esi * 4], PG_PRESENT
        jz      .count_next
        inc     ecx
.count_next:
        inc     esi
        cmp     esi, PG_ENTRIES
        jb      .count
        mov     eax, ecx
        shl     eax, 2
        KPRINTF `  page directory %p, %u page tables (%u KB)\n`, ebx, ecx, eax
        KPRINTF `  virtual            physical    rights     size\n`

        mov     dword [vm_run_pages], 0
        xor     esi, esi                ; номер записи каталога
.dir:
        mov     edi, [ebx + esi * 4]
        test    edi, PG_PRESENT
        jz      .no_table
        and     edi, PG_ADDR_MASK       ; таблица
        xor     ecx, ecx                ; номер записи таблицы
.page:
        mov     edx, [edi + ecx * 4]
        test    edx, PG_PRESENT
        jz      .no_page
        ; виртуальный адрес = (ESI << 22) | (ECX << 12)
        mov     eax, esi
        shl     eax, PG_DIR_SHIFT
        push    ecx
        shl     ecx, PAGE_SHIFT
        or      eax, ecx
        pop     ecx
        push    ebx
        mov     ebx, [ebx + esi * 4]    ; права: только общие с PDE
        or      ebx, ~(PG_WRITE | PG_USER)
        and     ebx, edx
        and     ebx, PG_WRITE | PG_USER
        and     edx, PG_ADDR_MASK
        call    vm_add_page             ; EAX вирт., EDX физ., EBX права
        pop     ebx
        jmp     .next_page
.no_page:
        call    vm_flush_run
.next_page:
        inc     ecx
        cmp     ecx, PG_ENTRIES
        jb      .page
        jmp     .next_dir
.no_table:
        call    vm_flush_run
.next_dir:
        inc     esi
        cmp     esi, PG_ENTRIES
        jb      .dir
..@cmd_vm.flush:
        call    vm_flush_run
        ret

; vm_add_page: EAX = виртуальный, EDX = физический адрес страницы,
; EBX = права. Продолжить текущий участок или начать новый.
vm_add_page:
        cmp     dword [vm_run_pages], 0
        je      .start
        cmp     ebx, [vm_run_flags]
        jne     .new
        push    ecx
        mov     ecx, [vm_run_pages]
        shl     ecx, PAGE_SHIFT         ; длина участка, байт
        push    ecx
        add     ecx, [vm_run_virt]
        cmp     eax, ecx                ; виртуальный — сразу за участком?
        pop     ecx
        jne     .new_pop
        add     ecx, [vm_run_phys]
        cmp     edx, ecx                ; физический — тоже?
        jne     .new_pop
        pop     ecx
        inc     dword [vm_run_pages]
        ret
.new_pop:
        pop     ecx
.new:
        call    vm_flush_run
.start:
        mov     [vm_run_virt], eax
        mov     [vm_run_phys], edx
        mov     [vm_run_flags], ebx
        mov     dword [vm_run_pages], 1
        ret

; vm_flush_run: напечатать накопленный участок
vm_flush_run:
        pushad
        mov     ecx, [vm_run_pages]
        jecxz   .done
        mov     eax, [vm_run_virt]
        mov     edx, ecx
        shl     edx, PAGE_SHIFT
        lea     edx, [eax + edx - 1]    ; последний байт
        mov     esi, str_vm_ro
        test    byte [vm_run_flags], PG_WRITE
        jz      .rw
        mov     esi, str_vm_rw
.rw:
        mov     edi, str_vm_kernel
        test    byte [vm_run_flags], PG_USER
        jz      .user
        mov     edi, str_vm_user
.user:
        shl     ecx, 2                  ; КиБ
        KPRINTF `  %08X-%08X  %08X    %s %s  %u KB\n`, \
                eax, edx, dword [vm_run_phys], esi, edi, ecx
        mov     dword [vm_run_pages], 0
.done:
        popad
        ret

; ----------------------------------------------------------------------------
;  virt адрес — как процессор переводит адрес (шестнадцатеричный)
; ----------------------------------------------------------------------------
cmd_virt:
        call    parse_hex
        jnc     .have
        KPRINTF `Usage: virt <hex address>\n`
        ret
.have:
        mov     ebx, [kernel_page_dir]
        mov     ecx, eax
        shr     ecx, PG_DIR_SHIFT       ; номер записи каталога
        mov     edx, [ebx + ecx * 4]
        KPRINTF `  %p: directory entry %u = %08X`, eax, ecx, edx
        test    edx, PG_PRESENT
        jnz     .table
        KPRINTF ` (no page table)\n  not mapped\n`
        ret
.table:
        and     edx, PG_ADDR_MASK
        mov     ecx, eax
        shr     ecx, PAGE_SHIFT
        and     ecx, PG_ENTRIES - 1     ; номер записи таблицы
        mov     edx, [edx + ecx * 4]
        KPRINTF `, table entry %u = %08X\n`, ecx, edx
        call    vmm_translate           ; EDX = физический, ECX = права
        jnc     .mapped
        KPRINTF `  not mapped\n`
        ret
.mapped:
        mov     esi, str_vm_ro
        test    ecx, PG_WRITE
        jz      .rw
        mov     esi, str_vm_rw
.rw:
        mov     edi, str_vm_kernel
        test    ecx, PG_USER
        jz      .user
        mov     edi, str_vm_user
.user:
        KPRINTF `  -> physical %p, %s %s`, edx, esi, edi
        test    ecx, PG_ACCESSED
        jz      .no_a
        KPRINTF `, accessed`
.no_a:
        test    ecx, PG_DIRTY
        jz      .no_d
        KPRINTF `, dirty`
.no_d:
        KPRINTF `\n`
        ret

; ----------------------------------------------------------------------------
;  heap — состояние кучи ядра и её проверка
; ----------------------------------------------------------------------------
cmd_heap:
        mov     eax, [heap_end]
        mov     edx, eax
        sub     edx, KHEAP_START
        shr     edx, 10
        mov     ecx, [heap_peak]
        sub     ecx, KHEAP_START
        shr     ecx, 10
        KPRINTF `  heap     : %p-%p, %u KB mapped (peak %u KB)\n`, \
                KHEAP_START, eax, edx, ecx
        call    kheap_check
        jnc     .ok
        KPRINTF `  check    : FAILED: %s\n`, esi
        ret
.ok:
        KPRINTF `  used     : %u blocks, %u bytes with headers\n`, \
                dword [heap_stat_used_blocks], dword [heap_stat_used_bytes]
        KPRINTF `  free     : %u blocks, %u bytes, largest %u\n`, \
                dword [heap_stat_free_blocks], dword [heap_stat_free_bytes], \
                dword [heap_stat_largest]
        ; Непустые корзины: «класс:блоков»
        KPRINTF `  bins     :`
        xor     ecx, ecx
.bin:
        bt      [heap_bin_mask], ecx
        jnc     .bin_next
        xor     edx, edx                ; блоков в корзине
        mov     eax, [heap_bins + ecx * 4]
.count:
        test    eax, eax
        jz      .counted
        inc     edx
        mov     eax, [eax + hblk.next]
        jmp     .count
.counted:
        mov     eax, 1
        shl     eax, cl                 ; нижняя граница класса
        KPRINTF ` %u+:%u`, eax, edx
.bin_next:
        inc     ecx
        cmp     ecx, HEAP_BINS
        jb      .bin
        KPRINTF `\n  (size class in bytes : free blocks)\n  check    : OK\n`
        ret

cmd_reboot:
        KPRINTF `Rebooting...\n`
        mov     eax, 200
        call    timer_sleep             ; дать сообщению показаться
        jmp     system_reboot

; ----------------------------------------------------------------------------
;  Вспомогательные подпрограммы
; ----------------------------------------------------------------------------

; skip_spaces: ESI -> строка; пропустить пробелы
skip_spaces:
        cmp     byte [esi], ' '
        jne     .done
        inc     esi
        jmp     skip_spaces
.done:
        ret

; match_word: совпадает ли слово в ESI с именем в EDI.
; Слово кончается пробелом или нулём. ZF = 1 — совпало, тогда ESI
; сдвигается за слово; иначе ESI не меняется.
match_word:
        push    esi
        push    edi
.next:
        mov     al, [edi]
        test    al, al
        jz      .name_end
        cmp     al, [esi]
        jne     .no
        inc     esi
        inc     edi
        jmp     .next
.name_end:
        mov     al, [esi]               ; слово тоже должно кончиться
        cmp     al, ' '
        je      .yes
        test    al, al
        jnz     .no
.yes:
        pop     edi
        add     esp, 4                  ; ESI оставляем сдвинутым
        cmp     eax, eax                ; ZF = 1
        ret
.no:
        pop     edi
        pop     esi
        or      esp, esp                ; ZF = 0 (ESP не ноль)
        ret

; parse_uint: десятичное число из ESI
; Выход: CF = 0 — EAX = число, ESI за ним; CF = 1 — числа нет
parse_uint:
        push    edx
        xor     eax, eax
        movzx   edx, byte [esi]
        sub     edx, '0'
        cmp     edx, 9
        ja      .none
.digit:
        movzx   edx, byte [esi]
        sub     edx, '0'
        cmp     edx, 9
        ja      .done
        imul    eax, 10
        add     eax, edx
        inc     esi
        jmp     .digit
.done:
        pop     edx
        clc
        ret
.none:
        pop     edx
        stc
        ret

; parse_hex: шестнадцатеричное число из ESI (можно с префиксом 0x)
; Выход: CF = 0 — EAX = число, ESI за ним; CF = 1 — числа нет
parse_hex:
        push    edx
        cmp     word [esi], '0x'        ; в памяти: '0', затем 'x'
        jne     .no_prefix
        add     esi, 2
.no_prefix:
        xor     eax, eax
        call    .digit                  ; хотя бы одна цифра
        jc      .none
.next:
        shl     eax, 4
        or      eax, edx
        inc     esi
        call    .digit
        jnc     .next
        pop     edx
        clc
        ret
.none:
        pop     edx
        stc
        ret
; .digit: [ESI] -> EDX = значение цифры, CF = 1 — не цифра
.digit:
        movzx   edx, byte [esi]
        sub     edx, '0'
        cmp     edx, 9
        jbe     .ok
        movzx   edx, byte [esi]
        or      edx, 0x20               ; A..F -> a..f
        sub     edx, 'a'
        cmp     edx, 5
        ja      .bad
        add     edx, 10
.ok:
        clc
        ret
.bad:
        stc
        ret

; print_mods: AL = модификаторы -> « shift ctrl alt caps num scroll»
print_mods:
        pushad
        mov     ebx, eax
        mov     esi, mod_names
        mov     ecx, 1
.next:
        test    bl, cl
        jz      .skip
        KPRINTF ` %s`, dword [esi]
.skip:
        add     esi, 4
        shl     cl, 1
        cmp     cl, KMOD_SCROLL << 1
        jne     .next
        popad
        ret

; format_uptime: uptime_text = "ЧЧ:ММ:СС" (часы — сколько угодно цифр)
format_uptime:
        pushad
        mov     eax, [timer_ticks]
        xor     edx, edx
        mov     ecx, TIMER_HZ
        div     ecx                     ; EAX = секунды
        xor     edx, edx
        mov     ecx, 60
        div     ecx
        mov     esi, edx                ; ESI = секунды
        xor     edx, edx
        div     ecx                     ; EAX = часы, EDX = минуты
        KSPRINTF uptime_text, `%02u:%02u:%02u`, eax, edx, esi
        popad
        ret

; ----------------------------------------------------------------------------
;  status_update — строка состояния в правом верхнем углу
;  Вызывается из kbd_wait_event при каждом пробуждении процессора.
; ----------------------------------------------------------------------------
status_update:
        pushad
        call    format_uptime
        movzx   eax, byte [kbd_locks]
        mov     ebx, str_caps_off
        test    al, KMOD_CAPS
        jz      .num
        mov     ebx, str_caps_on
.num:
        mov     ecx, str_num_off
        test    al, KMOD_NUM
        jz      .scroll
        mov     ecx, str_num_on
.scroll:
        mov     edx, str_scroll_off
        test    al, KMOD_SCROLL
        jz      .format
        mov     edx, str_scroll_on
.format:
        KSPRINTF status_text, ` %s  %s %s %s `, uptime_text, ebx, ecx, edx
        mov     esi, status_text
        call    kstrlen                 ; EAX = длина
        mov     edx, [con_cols]
        sub     edx, eax                ; столбец: прижать к правому краю
        xor     eax, eax                ; строка 0
        mov     bl, STATUS_ATTR
        call    con_write_at
        popad
        ret

; ============================================================================
        section .rodata
        align   4
; Таблица команд: имя, подпрограмма, описание (по 12 байт)
monitor_commands:
        dd      str_cmd_help,   cmd_help,   str_help_help
        dd      str_cmd_info,   cmd_info,   str_help_info
        dd      str_cmd_uptime, cmd_uptime, str_help_uptime
        dd      str_cmd_keys,   cmd_keys,   str_help_keys
        dd      str_cmd_beep,   cmd_beep,   str_help_beep
        dd      str_cmd_ints,   cmd_ints,   str_help_ints
        dd      str_cmd_mem,    cmd_mem,    str_help_mem
        dd      str_cmd_memtest, cmd_memtest, str_help_memtest
        dd      str_cmd_membench, cmd_membench, str_help_membench
        dd      str_cmd_vm,     cmd_vm,     str_help_vm
        dd      str_cmd_virt,   cmd_virt,   str_help_virt
        dd      str_cmd_heap,   cmd_heap,   str_help_heap
        dd      str_cmd_heaptest, cmd_heaptest, str_help_heaptest
        dd      str_cmd_disks,  cmd_disks,  str_help_disks
        dd      str_cmd_disk,   cmd_disk,   str_help_disk
        dd      str_cmd_sector, cmd_sector, str_help_sector
        dd      str_cmd_disktest, cmd_disktest, str_help_disktest
        dd      str_cmd_vol,    cmd_vol,    str_help_vol
        dd      str_cmd_ls,     cmd_ls,     str_help_ls
        dd      str_cmd_cd,     cmd_cd,     str_help_cd
        dd      str_cmd_pwd,    cmd_pwd,    str_help_pwd
        dd      str_cmd_cat,    cmd_cat,    str_help_cat
        dd      str_cmd_stat,   cmd_stat,   str_help_stat
        dd      str_cmd_walk,   cmd_walk,   str_help_walk
        dd      str_cmd_write,  cmd_write,  str_help_write
        dd      str_cmd_append, cmd_append, str_help_append
        dd      str_cmd_mkdir,  cmd_mkdir,  str_help_mkdir
        dd      str_cmd_rm,     cmd_rm,     str_help_rm
        dd      str_cmd_cp,     cmd_cp,     str_help_cp
        dd      str_cmd_fsck,   cmd_fsck,   str_help_fsck
        dd      str_cmd_date,   cmd_date,   str_help_date
        dd      str_cmd_gfx,    cmd_gfx,    str_help_gfx
        dd      str_cmd_vga,    cmd_vga,    str_help_vga
        dd      str_cmd_mouse,  cmd_mouse,  str_help_mouse
        dd      str_cmd_wm,     cmd_wm,     str_help_wm
        dd      str_cmd_progs,  cmd_progs,  str_help_progs
        dd      str_cmd_run,    cmd_run,    str_help_run
        dd      str_cmd_ps,     cmd_ps,     str_help_ps
        dd      str_cmd_kill,   cmd_kill,   str_help_kill
        dd      str_cmd_clear,  cmd_clear,  str_help_clear
        dd      str_cmd_reboot, cmd_reboot, str_help_reboot
        dd      0

mod_names       dd str_m_shift, str_m_ctrl, str_m_alt, str_m_caps, str_m_num, str_m_scroll

str_cmd_help    db 'help', 0
str_cmd_info    db 'info', 0
str_cmd_uptime  db 'uptime', 0
str_cmd_keys    db 'keys', 0
str_cmd_beep    db 'beep', 0
str_cmd_ints    db 'ints', 0
str_cmd_mem     db 'mem', 0
str_cmd_memtest db 'memtest', 0
str_cmd_membench db 'membench', 0
str_cmd_vm      db 'vm', 0
str_cmd_virt    db 'virt', 0
str_cmd_heap    db 'heap', 0
str_cmd_heaptest db 'heaptest', 0
str_cmd_disks   db 'disks', 0
str_cmd_disk    db 'disk', 0
str_cmd_sector  db 'sector', 0
str_cmd_disktest db 'disktest', 0
str_cmd_vol     db 'vol', 0
str_cmd_ls      db 'ls', 0
str_cmd_cd      db 'cd', 0
str_cmd_pwd     db 'pwd', 0
str_cmd_cat     db 'cat', 0
str_cmd_stat    db 'stat', 0
str_cmd_walk    db 'walk', 0
str_cmd_write   db 'write', 0
str_cmd_append  db 'append', 0
str_cmd_mkdir   db 'mkdir', 0
str_cmd_rm      db 'rm', 0
str_cmd_cp      db 'cp', 0
str_cmd_fsck    db 'fsck', 0
str_cmd_date    db 'date', 0
str_cmd_clear   db 'clear', 0
str_cmd_reboot  db 'reboot', 0
str_cmd_progs   db 'progs', 0
str_cmd_gfx     db 'gfx', 0
str_cmd_vga     db 'vga', 0
str_cmd_mouse   db 'mouse', 0
str_cmd_wm      db 'wm', 0
str_help_wm     db 'wm [program ...] - desktop: windows, taskbar, Start menu (default: term; F12 - exit)', 0
str_help_mouse  db 'mouse [info] - paint with the PS/2 mouse in 640x480 (Esc - exit)', 0
str_help_gfx    db 'graphics 640x480x16 test picture (any key - back to text)', 0
str_help_vga    db 'VGA registers: now and as left by BIOS', 0
str_cmd_run     db 'run', 0
str_cmd_ps      db 'ps', 0
str_cmd_kill    db 'kill', 0
str_help_progs  db 'built-in ring 3 programs', 0
str_help_run    db 'run <program> [args] [&] - start a process (& - in background, Ctrl+C stops)', 0
str_help_ps     db 'process table', 0
str_help_kill   db 'kill <pid> - terminate a process', 0
str_help_help   db 'this list', 0
str_help_info   db 'system information', 0
str_help_uptime db 'time since start', 0
str_help_keys   db 'show keyboard events (Esc to stop)', 0
str_help_beep   db 'beep [Hz] - sound from the PC speaker', 0
str_help_ints   db 'interrupt counters', 0
str_help_mem    db 'physical memory and page bitmap', 0
str_help_memtest db 'write and verify all free memory', 0
str_help_membench db 'compare free page search methods', 0
str_help_vm     db 'kernel page mappings', 0
str_help_virt   db 'virt <hex> - how an address is translated', 0
str_help_heap   db 'kernel heap state and check', 0
str_help_heaptest db 'heaptest [n] - random kmalloc/kfree stress test', 0
str_help_disks  db 'hard disks and driver counters', 0
str_help_disk   db 'disk <n> - select a disk for sector/disktest', 0
str_help_sector db 'sector <lba> [256] - show half of a sector', 0
str_help_disktest db 'disktest [w] - read speed; w: write test', 0
str_help_vol    db 'mounted FAT16 volume', 0
str_help_ls     db 'ls [path] - list a directory', 0
str_help_cd     db 'cd [path] - change the monitor directory', 0
str_help_pwd    db 'current monitor directory', 0
str_help_cat    db 'cat <path> - show a file (first 4 KB)', 0
str_help_stat   db 'stat <path> - everything about a file', 0
str_help_walk   db 'walk [path] - walk a directory with arrow keys', 0
str_help_write  db 'write <path> <text> - replace a file with a line', 0
str_help_append db 'append <path> <text> - add a line to a file', 0
str_help_mkdir  db 'mkdir <path> - create a directory', 0
str_help_rm     db 'rm <path> - delete a file or an empty directory', 0
str_help_cp     db 'cp <from> <to> - copy a file', 0
str_help_fsck   db 'fsck [fix] - check the volume', 0
str_help_date   db 'date and time from the CMOS clock', 0
str_help_clear  db 'clear the screen', 0
str_help_reboot db 'reboot the machine (also Ctrl+Alt+Del)', 0

str_vm_rw       db 'rw', 0
str_vm_ro       db 'ro', 0
str_vm_kernel   db 'kernel', 0
str_vm_user     db 'user  ', 0
str_press       db 'press', 0
str_release     db 'release', 0
str_empty       db '', 0
str_m_shift     db 'shift', 0
str_m_ctrl      db 'ctrl', 0
str_m_alt       db 'alt', 0
str_m_caps      db 'caps', 0
str_m_num       db 'num', 0
str_m_scroll    db 'scroll', 0
str_caps_on     db 'CAPS', 0
str_caps_off    db 'caps', 0
str_num_on      db 'NUM', 0
str_num_off     db 'num', 0
str_scroll_on   db 'SCRL', 0
str_scroll_off  db 'scrl', 0

        section .bss
monitor_line    resb MONITOR_LINE_SIZE
uptime_text     resb 32
status_text     resb 64
        alignb  4
memtest_start   resd 1
memtest_pages   resd 1
memtest_errors  resd 1
vm_run_virt     resd 1                  ; текущий участок команды vm
vm_run_phys     resd 1
vm_run_flags    resd 1
vm_run_pages    resd 1

        section .text
