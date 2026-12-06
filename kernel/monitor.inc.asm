; ============================================================================
;  AsmOS
;  kernel/monitor.inc.asm — монитор ядра
;
;  Простая командная строка внутри ядра: прочитать строку, найти команду
;  по первому слову, выполнить. Это не оболочка ОС (она будет программой
;  в кольце 3), а инструмент разработчика: проверить драйверы на реальной
;  машине, посмотреть счётчики, перезагрузить.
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

        mov     esi, monitor_line
        call    skip_spaces
        cmp     byte [esi], 0
        je      .loop                   ; пустая строка

        ; Поиск команды: сравниваем первое слово с именами из таблицы
        mov     ebx, monitor_commands
.find:
        mov     edi, [ebx]              ; имя команды
        test    edi, edi
        jz      .unknown
        call    match_word              ; ZF = 1 — совпало, ESI -> аргументы
        je      .found
        add     ebx, 12
        jmp     .find
.found:
        call    skip_spaces
        call    [ebx + 4]
        jmp     .loop
.unknown:
        KPRINTF `Unknown command. Type 'help'.\n`
        jmp     .loop

; ----------------------------------------------------------------------------
;  Команды
; ----------------------------------------------------------------------------
cmd_help:
        mov     ebx, monitor_commands
.next:
        mov     eax, [ebx]
        test    eax, eax
        jz      .done
        KPRINTF `  %-8s %s\n`, eax, dword [ebx + 8]
        add     ebx, 12
        jmp     .next
.done:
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
str_cmd_clear   db 'clear', 0
str_cmd_reboot  db 'reboot', 0
str_help_help   db 'this list', 0
str_help_info   db 'system information', 0
str_help_uptime db 'time since start', 0
str_help_keys   db 'show keyboard events (Esc to stop)', 0
str_help_beep   db 'beep [Hz] - sound from the PC speaker', 0
str_help_ints   db 'interrupt counters', 0
str_help_mem    db 'physical memory and page bitmap', 0
str_help_memtest db 'write and verify all free memory', 0
str_help_membench db 'compare free page search methods', 0
str_help_clear  db 'clear the screen', 0
str_help_reboot db 'reboot the machine (also Ctrl+Alt+Del)', 0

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

        section .text
