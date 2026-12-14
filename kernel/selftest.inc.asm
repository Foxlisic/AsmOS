; ============================================================================
;  AsmOS
;  kernel/selftest.inc.asm — самопроверка ядра (только с -DSELFTEST)
;
;  Набор тестов, которые ядро выполняет само при старте, если собрано
;  с ключом -DSELFTEST (make test):
;    - форматированный вывод: ksprintf сравнивается с ожидаемой строкой;
;    - прерывания: обработчики вызываются, видят и меняют регистры
;      прерванного кода, исключения перехватываются, таймер тикает;
;    - таймер 8254: задержка timer_sleep;
;    - клавиатура: декодер скан-кодов (скан-коды подаются из теста) и
;      настоящий обмен с клавиатурой через IRQ 1 (эхо, светодиоды);
;    - физическая память: выделение, освобождение, проверки ошибок,
;      исчерпание всей памяти, совпадение всех способов поиска;
;    - страничная организация: отображение «один в один», ловушка
;      нулевого указателя, отображение, замена, снятие, сброс TLB,
;      защита кода ядра от записи;
;    - куча ядра: выделение, слияние, рост и возврат страниц, проверки
;      неверных указателей, случайная нагрузка;
;    - события: сигнал, проверка, ожидание, срок, устаревшие номера;
;    - диск ATA: чтение по прерываниям, очередь, CHS, запись с
;      восстановлением, отказы, сторож зависшего диска;
;    - FAT16: пути, длинные имена, чтение файлов, курсор каталога,
;      ошибки, дескрипторы (файлы — из каталога files/ и KERNEL.SYS);
;    - FAT16, запись: создание, запись, усечение, каталоги, удаление,
;      имена, переполнение диска, согласование дескрипторов, fs_check.
;
;  Результат сообщается двумя путями:
;    - на экран (и в отладочную консоль QEMU, если есть -DDEBUGCON);
;    - устройству QEMU isa-debug-exit (порт F4h): запись в порт значения
;      N завершает QEMU с кодом выхода 2N+1. Пишем 0 — все тесты прошли
;      (код 1), 1 — есть ошибки (код 3). Так make test узнаёт итог,
;      не разбирая текст на экране.
; ============================================================================

QEMU_EXIT_PORT      equ 0xF4
QEMU_EXIT_SUCCESS   equ 0               ; код выхода QEMU: 1
QEMU_EXIT_FAILURE   equ 1               ; код выхода QEMU: 3

SELFTEST_BUF_SIZE   equ 128

; ----------------------------------------------------------------------------
;  PF_TEST ожидаемое, формат, аргументы...
;  Один тест форматированного вывода.
; ----------------------------------------------------------------------------
%macro PF_TEST 2-*
        [section .rodata]
  %%expected: db %1, 0
  %%format:   db %2, 0
        __?SECT?__
  %if %0 > 2
        KSPRINTF selftest_buf, %%format, %{3:-1}
  %else
        KSPRINTF selftest_buf, %%format
  %endif
        mov     edx, %%format
        mov     edi, %%expected
        call    selftest_check
%endmacro

        section .text

; ----------------------------------------------------------------------------
;  ST_CHECK "описание" — засчитать проверку по флагу ZF
;  ZF = 1 — успех. Перед макросом выполните сравнение (CMP, TEST).
; ----------------------------------------------------------------------------
%macro ST_CHECK 1
        [section .rodata]
  %%name: db %1, 0
        __?SECT?__
        push    esi
        mov     esi, %%name             ; MOV не меняет флаги
        call    selftest_result
        pop     esi
%endmacro

; ----------------------------------------------------------------------------
;  selftest — выполнить все тесты
;  Выход: EAX = число неудачных тестов
; ----------------------------------------------------------------------------
selftest:
        mov     dword [selftest_passed], 0
        mov     dword [selftest_failed], 0
        call    selftest_printf
        call    selftest_interrupts
        call    selftest_timer
        call    selftest_keyboard
        call    selftest_pmm
        call    selftest_paging
        call    selftest_heap
        call    selftest_events
        call    selftest_ata
        call    selftest_fs
        call    selftest_fsw
        call    selftest_procs
        call    selftest_exec
        call    selftest_fpu
        call    selftest_args
        call    selftest_c
        call    selftest_tcc
        call    selftest_dll
        call    selftest_basic
        call    selftest_vga
        call    selftest_mouse
        call    selftest_wm
        KPRINTF `Total: %u passed, %u failed\n`, \
                dword [selftest_passed], dword [selftest_failed]
        mov     eax, [selftest_failed]
        ret

; ============================================================================
;  Тесты kprintf
; ============================================================================
selftest_printf:
        KPRINTF `\nSelf-test: kprintf\n`

        ; Десятичные числа
        PF_TEST "0",            `%d`, 0
        PF_TEST "42",           `%d`, 42
        PF_TEST "-1",           `%d`, -1
        PF_TEST "2147483647",   `%d`, 0x7FFFFFFF
        PF_TEST "-2147483648",  `%d`, 0x80000000
        PF_TEST "4294967295",   `%u`, 0xFFFFFFFF
        PF_TEST "4294967295",   `%u`, -1

        ; Шестнадцатеричные
        PF_TEST "deadbeef",     `%x`, 0xDEADBEEF
        PF_TEST "DEADBEEF",     `%X`, 0xDEADBEEF
        PF_TEST "0",            `%x`, 0
        PF_TEST "0000001F",     `%08X`, 0x1F
        PF_TEST "0x000B8000",   `%p`, 0xB8000

        ; Ширина и выравнивание
        PF_TEST "   42",        `%5d`, 42
        PF_TEST "42   |",       `%-5d|`, 42
        PF_TEST "00042",        `%05d`, 42
        PF_TEST "-0042",        `%05d`, -42
        PF_TEST "  -42",        `%5d`, -42
        PF_TEST "-42  |",       `%-5d|`, -42
        PF_TEST "-42  |",       `%-05d|`, -42     ; «-» сильнее «0»
        PF_TEST "[1234]",       `[%3u]`, 1234     ; поле шире ширины

        ; Строки и символы
        PF_TEST "abc",          `%s`, "abc"
        PF_TEST "  abc",        `%5s`, "abc"
        PF_TEST "abc  |",       `%-5s|`, "abc"
        PF_TEST "  abc",        `%05s`, "abc"     ; «0» для строк не действует
        PF_TEST "(null)",       `%s`, 0
        PF_TEST "OK",           `%c%c`, 'O', 'K'
        PF_TEST "    *",        `%5c`, '*'

        ; Прочее
        PF_TEST "100%",         `100%%`
        PF_TEST "%q",           `%q`              ; неизвестное — как есть
        PF_TEST "no args",      `no args`
        PF_TEST "",             ``
        PF_TEST "mem=640 KB",   `%s=%u KB`, "mem", 640
        PF_TEST "1 2 3 4 5",    `%d %d %d %d %d`, 1, 2, 3, 4, 5
        ret

; ============================================================================
;  Тесты прерываний
; ============================================================================
ST_VECTOR_A     equ 0x30                ; свободные векторы для тестов
ST_VECTOR_B     equ 0x31

selftest_interrupts:
        KPRINTF `Self-test: interrupts\n`

        ; --- 1. Программное прерывание: обработчик меняет EAX в кадре,
        ;        и прерванный код получает новое значение после IRETD ---
        mov     eax, ST_VECTOR_A
        mov     edx, st_handler_set_eax
        call    int_set_handler
        mov     eax, 0x11111111
        int     ST_VECTOR_A
        cmp     eax, 0x12345678
        ST_CHECK "INT handler changes EAX of interrupted code"

        ; --- 2. Все регистры, кроме изменённых обработчиком, сохраняются ---
        mov     eax, ST_VECTOR_B
        mov     edx, st_handler_empty
        call    int_set_handler
        push    ebp
        mov     eax, 0xA0A0A0A0
        mov     ebx, 0xB0B0B0B0
        mov     ecx, 0xC0C0C0C0
        mov     edx, 0xD0D0D0D0
        mov     esi, 0x50505050
        mov     edi, 0xD1D1D1D1
        mov     ebp, 0xB1B1B1B1
        int     ST_VECTOR_B
        cmp     eax, 0xA0A0A0A0
        jne     .regs_done
        cmp     ebx, 0xB0B0B0B0
        jne     .regs_done
        cmp     ecx, 0xC0C0C0C0
        jne     .regs_done
        cmp     edx, 0xD0D0D0D0
        jne     .regs_done
        cmp     esi, 0x50505050
        jne     .regs_done
        cmp     edi, 0xD1D1D1D1
        jne     .regs_done
        cmp     ebp, 0xB1B1B1B1
.regs_done:
        pop     ebp
        ST_CHECK "registers are preserved across INT"

        ; --- 3. Номер вектора в кадре ---
        cmp     dword [st_last_vector], ST_VECTOR_B
        ST_CHECK "handler sees its vector number in the frame"

        ; --- 4. #DE перехвачен, DIV пропущен ---
        mov     eax, EXC_DE
        mov     edx, st_handler_skip2
        call    int_set_handler
        mov     dword [st_fault_count], 0
        xor     edx, edx
        mov     eax, 1
        xor     ecx, ecx
        div     ecx                     ; F7 F1 — 2 байта
        cmp     dword [st_fault_count], 1
        ST_CHECK "#DE is caught, faulting DIV is skipped"

        ; --- 5. #UD перехвачен ---
        mov     eax, EXC_UD
        mov     edx, st_handler_skip2
        call    int_set_handler
        mov     dword [st_fault_count], 0
        db      0x0F, 0x0B              ; UD2 — 2 байта
        cmp     dword [st_fault_count], 1
        ST_CHECK "#UD is caught"

        ; --- 6. #GP: код ошибки = виноватый селектор ---
        mov     eax, EXC_GP
        mov     edx, st_handler_skip2
        call    int_set_handler
        mov     dword [st_fault_count], 0
        mov     ax, SELECTOR(5, 0)      ; за концом GDT
        mov     ds, ax                  ; 8E D8 — 2 байта
        cmp     dword [st_last_error], SELECTOR(5, 0)
        ST_CHECK "#GP error code is the faulting selector"

        ; Снимаем тестовые обработчики
        xor     edx, edx
        mov     eax, ST_VECTOR_A
        call    int_set_handler
        mov     eax, ST_VECTOR_B
        call    int_set_handler
        mov     eax, EXC_DE
        call    int_set_handler
        mov     eax, EXC_UD
        call    int_set_handler
        mov     eax, EXC_GP
        call    int_set_handler

        ; --- 7. Таймер: тики идут. Если IRQ 0 не работает, HLT не
        ;        проснётся никогда — тогда make test остановит QEMU
        ;        по тайм-ауту и сообщит об ошибке. ---
        mov     eax, [timer_ticks]
        add     eax, 3
.wait_ticks:
        hlt
        cmp     [timer_ticks], eax
        jb      .wait_ticks
        cmp     eax, eax                ; ZF = 1
        ST_CHECK "timer IRQ 0 is ticking"

        ; --- 8. Ни одного ложного IRQ ---
        cmp     dword [spurious_irqs], 0
        ST_CHECK "no spurious IRQs"
        ret

; ============================================================================
;  Тесты таймера
; ============================================================================
selftest_timer:
        KPRINTF `Self-test: timer\n`

        cmp     byte [timer_ready], 1
        ST_CHECK "timer is initialized"

        ; timer_sleep(50 мс) = 5 тиков по 10 мс. Засыпать начинаем в
        ; произвольный момент внутри тика, поэтому прошло 5 или 6 тиков.
        mov     ebx, [timer_ticks]
        mov     eax, 50
        call    timer_sleep
        mov     eax, [timer_ticks]
        sub     eax, ebx
        cmp     eax, 5
        jb      .sleep_bad_f
        cmp     eax, 6
        ja      .sleep_bad
        cmp     eax, eax                ; ZF = 1
        jmp     .sleep_bad
.sleep_bad_f:
        or      esp, esp                ; ZF = 0: провал
.sleep_bad:
        ST_CHECK "timer_sleep(50 ms) takes 5..6 ticks"

        ; timer_get_us никогда не идёт назад (2000 чтений подряд —
        ; среди них наверняка есть чтения на границе тика)
        call    timer_get_us
        mov     ebx, eax
        mov     ecx, 2000
.monotonic:
        call    timer_get_us
        mov     edx, eax
        sub     edx, ebx                ; разность со знаком
        js      .monotonic_bad
        mov     ebx, eax
        loop    .monotonic
.monotonic_bad:
        test    ecx, ecx                ; ECX = 0 — дошли до конца
        ST_CHECK "timer_get_us never goes backwards"

        ; timer_sleep(30) ждёт 3 тика, но первый может наступить сразу:
        ; проходит от 2 до 3 тиков = 20000..30000 мкс
        call    timer_get_us
        mov     ebx, eax
        mov     eax, 30
        call    timer_sleep
        call    timer_get_us
        sub     eax, ebx
        cmp     eax, 19000              ; запас на округление
        jb      .us_bad_f
        cmp     eax, 31000
        ja      .us_bad
        cmp     eax, eax
        jmp     .us_bad
.us_bad_f:
        or      esp, esp                ; ZF = 0: провал
.us_bad:
        ST_CHECK "timer_get_us measures timer_sleep(30 ms)"
        ret

; ============================================================================
;  Тесты клавиатуры
; ============================================================================

; KBD_FEED байт, ... — подать скан-коды декодеру
%macro KBD_FEED 1-*
        [section .rodata]
  %%bytes: db %{1:-1}
  %%end:
        __?SECT?__
        mov     esi, %%bytes
        mov     ecx, %%end - %%bytes
        call    st_kbd_feed
%endmacro

; KBD_EXPECT "описание", событие, маска — следующее событие из буфера,
; наложенное на маску, должно равняться ожидаемому
%macro KBD_EXPECT 3
        mov     eax, %2
        mov     edx, %3
        call    st_kbd_expect
        ST_CHECK %1
%endmacro

; Маски: символ + код + отпускание; то же + модификаторы
KM_KEY          equ KEV_RELEASED | 0xFFFF
KM_ALL          equ KEV_RELEASED | 0xFFFFFF

; EV(символ, код) — ожидаемое событие нажатия; EVR(код) — отпускания
%define EV(ch, key)  (((key) << KEV_KEY_SHIFT) | (ch))
%define EVR(key)     (KEV_RELEASED | ((key) << KEV_KEY_SHIFT))

selftest_keyboard:
        KPRINTF `Self-test: keyboard\n`

        ; Сохраняем переключатели (тест их меняет) и сбрасываем их
        mov     al, [kbd_locks]
        mov     [st_saved_locks], al
        mov     byte [kbd_locks], 0
        call    st_kbd_drain

        KBD_FEED 0x1E
        KBD_EXPECT "scancode 1E is 'a'", EV('a', KEY_A), KM_ALL
        KBD_FEED 0x9E
        KBD_EXPECT "scancode 9E is release of A, no char", EVR(KEY_A), KM_ALL

        KBD_FEED 0x2A, 0x1E, 0x9E, 0xAA         ; Shift + A
        KBD_EXPECT "LShift press", EV(0, KEY_LSHIFT) | (KMOD_SHIFT << KEV_MOD_SHIFT), KM_ALL
        KBD_EXPECT "Shift+A is 'A' with shift modifier", \
                   EV('A', KEY_A) | (KMOD_SHIFT << KEV_MOD_SHIFT), KM_ALL
        call    st_kbd_drain
        KBD_FEED 0x1E
        KBD_EXPECT "after Shift release 'a' again", EV('a', KEY_A), KM_ALL

        KBD_FEED 0x3A, 0xBA, 0x1E, 0x02         ; Caps Lock, A, 1
        call    st_kbd_skip2                    ; события Caps Lock
        KBD_EXPECT "Caps Lock: A is 'A'", EV('A', KEY_A) | (KMOD_CAPS << KEV_MOD_SHIFT), KM_ALL
        KBD_EXPECT "Caps Lock does not change digits", EV('1', KEY_1), KM_KEY
        KBD_FEED 0x2A, 0x1E, 0xAA               ; Caps + Shift + A
        call    st_kbd_skip1
        KBD_EXPECT "Caps Lock + Shift: A is 'a'", EV('a', KEY_A), KM_KEY
        call    st_kbd_drain
        KBD_FEED 0x3A, 0xBA                     ; Caps Lock выкл.
        call    st_kbd_drain

        KBD_FEED 0x1D, 0x2E, 0x9D               ; Ctrl + C
        call    st_kbd_skip1
        KBD_EXPECT "Ctrl+C is 03h", EV(3, 0x2E) | (KMOD_CTRL << KEV_MOD_SHIFT), KM_ALL
        call    st_kbd_drain

        KBD_FEED 0xE0, 0x48, 0xE0, 0xC8         ; стрелка вверх
        KBD_EXPECT "E0 48 is Up, no char", EV(0, KEY_UP), KM_ALL
        KBD_EXPECT "E0 C8 is release of Up", EVR(KEY_UP), KM_ALL

        KBD_FEED 0xE0, 0x1C                     ; Enter цифрового блока
        KBD_EXPECT "keypad Enter is 0Ah", EV(10, KEY_KP_ENTER), KM_ALL

        ; Print Screen: E0 2A E0 37 ... E0 B7 E0 AA — «поддельный Shift»
        ; вокруг клавиши должен пропасть
        KBD_FEED 0xE0, 0x2A, 0xE0, 0x37, 0xE0, 0xB7, 0xE0, 0xAA
        KBD_EXPECT "PrintScreen: fake shifts skipped", EV(0, KEY_EXT | 0x37), KM_ALL
        KBD_EXPECT "PrintScreen release", EVR(KEY_EXT | 0x37), KM_ALL
        call    st_kbd_count
        cmp     eax, 0
        ST_CHECK "PrintScreen gives exactly 2 events"

        KBD_FEED 0xE1, 0x1D, 0x45, 0xE1, 0x9D, 0xC5   ; Pause
        KBD_EXPECT "Pause: 6 bytes give one event", EV(0, KEY_PAUSE), KM_ALL
        call    st_kbd_count
        cmp     eax, 0
        ST_CHECK "Pause has no release event"

        KBD_FEED 0x47                           ; цифровой блок 7 / Home
        KBD_EXPECT "keypad 7 without Num Lock: no char", EV(0, KEY_KP7), KM_ALL
        mov     byte [kbd_locks], KMOD_NUM
        KBD_FEED 0x47
        KBD_EXPECT "keypad 7 with Num Lock is '7'", EV('7', KEY_KP7), KM_KEY
        mov     byte [kbd_locks], 0
        call    st_kbd_drain

        ; --- Настоящий обмен с клавиатурой через IRQ 1 ---
        ; Команда EEh: клавиатура должна ответить EEh. Ответ приходит
        ; прерыванием, kbd_irq кладёт его в kbd_last_reply.
        mov     byte [kbd_last_reply], 0
        cli
        mov     al, KBD_CMD_ECHO
        call    kbd_send
        sti
        mov     ecx, 20                 ; до 200 мс
.wait_echo:
        cmp     byte [kbd_last_reply], KBD_REPLY_ECHO
        je      .echo_done
        mov     eax, 10
        call    timer_sleep
        loop    .wait_echo
.echo_done:
        cmp     byte [kbd_last_reply], KBD_REPLY_ECHO
        ST_CHECK "keyboard answers ECHO via IRQ 1"

        ; Возвращаем переключатели и ждём, пока отправка светодиодов
        ; (EDh, байт, два подтверждения FAh) дойдёт до конца
        mov     al, [st_saved_locks]
        mov     [kbd_locks], al
        cli
        call    kbd_update_leds
        sti
        mov     ecx, 20
.wait_leds:
        cmp     byte [kbd_led_state], LED_IDLE
        jne     .leds_busy
        cmp     byte [kbd_led_pending], 0
        je      .leds_done
.leds_busy:
        mov     eax, 10
        call    timer_sleep
        loop    .wait_leds
.leds_done:
        cmp     byte [kbd_led_state], LED_IDLE
        ST_CHECK "LED update acknowledged by keyboard"

        cmp     dword [kbd_overflows], 0
        ST_CHECK "no keyboard buffer overflows"
        ret

; st_kbd_feed: ESI -> скан-коды, ECX = сколько. Подаются декодеру при
; запрещённых прерываниях — так же, как их подаёт kbd_irq.
st_kbd_feed:
        pushad
.next:
        lodsb
        pushad
        cli
        call    kbd_decode
        sti
        popad
        loop    .next
        popad
        ret

; st_kbd_expect: EAX = ожидаемое, EDX = маска -> ZF = 1, если совпало
st_kbd_expect:
        push    ecx
        mov     ecx, eax
        call    kbd_poll
        jz      .none                   ; события нет — ZF = 1, но это
        and     eax, edx                ; провал: поправим ниже
        cmp     eax, ecx
        pop     ecx
        ret
.none:
        or      esp, esp                ; ZF = 0
        pop     ecx
        ret

; st_kbd_count: EAX = сколько событий осталось в буфере
st_kbd_count:
        mov     eax, [kbd_head]
        sub     eax, [kbd_tail]
        and     eax, KBD_BUFFER_SIZE - 1
        ret

; Выбросить 1, 2 или все события из буфера
st_kbd_skip2:
        call    kbd_poll
st_kbd_skip1:
        call    kbd_poll
        ret
st_kbd_drain:
        call    kbd_poll
        jnz     st_kbd_drain
        ret

; --- Обработчики для тестов. Вход: EBX -> кадр ---
st_handler_set_eax:
        mov     dword [ebx + int_frame.eax], 0x12345678
        ret

st_handler_empty:
        mov     eax, [ebx + int_frame.vector]
        mov     [st_last_vector], eax
        mov     eax, 0xDEAD                 ; портим регистры — isr_common
        mov     ecx, eax                    ; всё равно восстановит
        mov     edx, eax
        mov     esi, eax
        mov     edi, eax
        mov     ebp, eax
        ret

; Пропустить 2-байтную команду, вызвавшую исключение. Исключения
; #DE, #UD, #GP — «ошибки» (faults): EIP в кадре указывает на саму
; виноватую команду, и без сдвига она выполнилась бы снова.
st_handler_skip2:
        inc     dword [st_fault_count]
        mov     eax, [ebx + int_frame.error]
        mov     [st_last_error], eax
        add     dword [ebx + int_frame.eip], 2
        ret

; ============================================================================
;  Тесты менеджера физической памяти
; ============================================================================
ST_BENCH_ALLOCS     equ 500
DISK_SECTORS_EXPECTED equ 32 * 16 * 63  ; геометрия образа из Makefile
ST_ATA_FAKE_IO      equ 0x1E8           ; третий канал IDE: в QEMU пуст
SECT_PER_CLUS_EXPECTED equ 4            ; из Makefile
MANY_FILES_EXPECTED equ 100             ; из Makefile
ST_FS_BUF           equ 192 * 1024      ; больше KERNEL.SYS (с самопроверкой)
ST_FSW_PATCH_AT     equ 1000            ; перезапись середины большого файла
ST_FSW_PATCH_LEN    equ 3000
ST_FSW_TRUNC        equ 5000            ; усечение

selftest_pmm:
        KPRINTF `Self-test: physical memory\n`
        mov     ebp, [pmm_free_count]   ; EBP = исходное число свободных

        ; --- Устройство карты ---
        mov     eax, [pmm_bitmap]
        test    eax, PAGE_SIZE - 1
        jnz     .layout_bad
        cmp     eax, bss_end
        jb      .layout_bad_f
        mov     eax, [pmm_first_frame]
        shl     eax, PAGE_SHIFT
        cmp     eax, [pmm_bitmap_end]
        jb      .layout_bad_f
        cmp     ebp, 0
        je      .layout_bad_f
        cmp     eax, eax
        jmp     .layout_bad
.layout_bad_f:
        or      esp, esp                ; ZF = 0: провал
.layout_bad:
        ST_CHECK "bitmap is page-aligned, after the kernel; memory is free"

        ; --- Одна страница ---
        call    pmm_alloc_page
        mov     ebx, eax                ; EBX = A
        jc      .one_bad_f
        call    st_pmm_page_ok
        jmp     .one_bad
.one_bad_f:
        or      esp, esp                ; ZF = 0: провал
.one_bad:
        ST_CHECK "pmm_alloc_page returns a valid page"
        lea     eax, [ebp - 1]
        cmp     eax, [pmm_free_count]
        ST_CHECK "free count decreases"

        call    pmm_alloc_page
        mov     edi, eax                ; EDI = B
        cmp     eax, ebx
        jne     .differ
        or      eax, eax                ; совпали: ZF = 0 (адрес не 0)
        jmp     .differ_done
.differ:
        call    st_pmm_page_ok
.differ_done:
        ST_CHECK "second page differs from the first"

        ; --- Проверки освобождения ---
        mov     eax, edi
        call    pmm_check_free
        setnc   al
        cmp     al, 1
        ST_CHECK "allocated page may be freed"
        lea     eax, [edi + 1]
        call    st_pmm_rejected
        ST_CHECK "unaligned address is rejected"
        mov     eax, [pmm_total_frames]
        shl     eax, PAGE_SHIFT
        call    st_pmm_rejected
        ST_CHECK "address beyond memory is rejected"
        mov     eax, KERNEL_LOAD_ADDR
        call    st_pmm_rejected
        ST_CHECK "kernel page is rejected"
        mov     eax, [pmm_bitmap]
        call    st_pmm_rejected
        ST_CHECK "bitmap page is rejected"

        mov     eax, ebx
        call    pmm_free_page           ; освободили A
        call    pmm_check_free          ; повторно — нельзя
        setc    al
        cmp     al, 1
        ST_CHECK "double free is detected"

        call    pmm_alloc_page          ; подсказка вернулась к A
        cmp     eax, ebx
        ST_CHECK "freed page is reused first"
        call    pmm_free_page
        mov     eax, edi
        call    pmm_free_page
        cmp     ebp, [pmm_free_count]
        ST_CHECK "free count is restored"
        call    st_pmm_hint_ok
        ST_CHECK "hint invariant holds"

        ; --- Несколько страниц подряд ---
        mov     ecx, 16
        call    pmm_alloc_pages
        jc      .run_bad
        mov     ebx, eax
        shr     eax, PAGE_SHIFT
        mov     edx, ecx
.run_frame:
        call    pmm_frame_used
        jnc     .run_bad
        inc     eax
        dec     edx
        jnz     .run_frame
        lea     eax, [ebp - 16]
        cmp     eax, [pmm_free_count]
        jmp     .run_done
.run_bad:
        or      esp, esp                ; ZF = 0
.run_done:
        ST_CHECK "pmm_alloc_pages(16) takes 16 consecutive pages"
        mov     eax, ebx
        mov     ecx, 16
        call    pmm_free_pages
        cmp     ebp, [pmm_free_count]
        ST_CHECK "pmm_free_pages returns them"

        xor     ecx, ecx
        call    pmm_alloc_pages
        setc    al
        cmp     al, 1
        ST_CHECK "pmm_alloc_pages(0) fails"
        mov     ecx, [pmm_total_frames]
        call    pmm_alloc_pages
        setc    al
        cmp     al, 1
        ST_CHECK "pmm_alloc_pages(more than exists) fails"
        cmp     ebp, [pmm_free_count]
        ST_CHECK "failed allocation changes nothing"

        ; --- Вся память: выделять, пока не кончится ---
        xor     ebx, ebx                ; список страниц через первое слово
        xor     ecx, ecx                ; сколько выделено
        mov     dword [st_pmm_bad], 0
.grab:
        call    pmm_alloc_page
        jc      .grabbed
        call    st_pmm_page_ok
        jz      .grab_ok
        inc     dword [st_pmm_bad]
.grab_ok:
        mov     [eax], ebx
        mov     ebx, eax
        inc     ecx
        jmp     .grab
.grabbed:
        cmp     ecx, ebp
        ST_CHECK "all free pages can be allocated"
        cmp     dword [st_pmm_bad], 0
        ST_CHECK "no page outside free memory is ever returned"
        cmp     dword [pmm_free_count], 0
        ST_CHECK "free count is zero when memory is exhausted"
.release:
        test    ebx, ebx
        jz      .released
        mov     eax, ebx
        mov     ebx, [eax]
        call    pmm_free_page
        jmp     .release
.released:
        cmp     ebp, [pmm_free_count]
        ST_CHECK "all pages are returned"
        call    st_pmm_hint_ok
        ST_CHECK "hint invariant holds after freeing everything"

        ; --- Все способы поиска из membench находят одно и то же ---
        mov     ecx, [pmm_bitmap_dwords]
        add     ecx, PAGE_SIZE / 4 - 1
        shr     ecx, PAGE_SHIFT - 2
        call    pmm_alloc_pages
        mov     [bench_buffer], eax
        mov     [bench_buffer_pages], ecx
        mov     edi, eax
        call    bench_save
        mov     esi, bench_methods
        mov     dword [st_pmm_bad], 0
.method:
        mov     ebx, [esi]
        test    ebx, ebx
        jz      .methods_done
        push    esi
        mov     esi, [bench_buffer]
        call    bench_restore
        pop     esi
        mov     ecx, ST_BENCH_ALLOCS
        call    bench_run
        jc      .method_bad
        cmp     esi, bench_methods
        jne     .method_compare
        mov     [st_pmm_sum], eax
.method_compare:
        cmp     eax, [st_pmm_sum]
        je      .method_next
.method_bad:
        inc     dword [st_pmm_bad]
.method_next:
        add     esi, 8
        jmp     .method
.methods_done:
        call    bench_cleanup
        cmp     dword [st_pmm_bad], 0
        ST_CHECK "all search methods return the same pages"
        cmp     ebp, [pmm_free_count]
        ST_CHECK "benchmark leaves memory as it was"
        ret

; ============================================================================
;  Тесты страничной организации
; ============================================================================
ST_VIRT         equ USER_SPACE_START + 0x00345000   ; пустой адрес для опытов
ST_MAGIC_1      equ 0x12345678
ST_MAGIC_2      equ 0xCAFEBABE

; ST_PF_EXPECT "описание", адрес, код ошибки — последняя страничная
; ошибка была по этому адресу с этим кодом
%macro ST_PF_EXPECT 3
        mov     eax, [st_fault_count]
        cmp     eax, 1
        jne     %%done
        cmp     dword [st_last_cr2], %2
        jne     %%done
        cmp     dword [st_last_error], %3
%%done:
        ST_CHECK %1
%endmacro

selftest_paging:
        KPRINTF `Self-test: paging\n`
        mov     ebp, [pmm_free_count]
        mov     ebx, [kernel_page_dir]

        ; --- Включено, каталог ядра загружен ---
        mov     eax, cr0
        test    eax, CR0_PG
        jz      .on_bad
        mov     eax, cr3
        cmp     eax, ebx
.on_bad:
        jnz     .on_done
        cmp     byte [paging_enabled], 1
.on_done:
        ST_CHECK "paging is on with the kernel page directory"

        ; --- «Один в один» там, где живёт ядро ---
        mov     eax, KERNEL_LOAD_ADDR + 0x123
        call    st_vmm_identity
        ST_CHECK "kernel code is identity mapped"
        mov     eax, 0xB8000
        call    st_vmm_identity
        ST_CHECK "video memory is identity mapped"
        mov     eax, [pmm_bitmap]
        call    st_vmm_identity
        ST_CHECK "page bitmap is identity mapped"
        mov     eax, kernel_stack_top - 4
        call    st_vmm_identity
        ST_CHECK "kernel stack is identity mapped"
        mov     eax, [paging_identity_end]
        sub     eax, PAGE_SIZE
        call    st_vmm_identity
        ST_CHECK "last page of memory is identity mapped"

        ; --- Права ---
        mov     eax, selftest_paging    ; код: только чтение
        call    vmm_translate
        test    ecx, PG_WRITE
        ST_CHECK "kernel code is read-only"
        mov     eax, kernel_stack_top - 4
        call    vmm_translate
        test    ecx, PG_WRITE
        setnz   al
        cmp     al, 1
        ST_CHECK "kernel stack is writable"
        test    ecx, PG_USER
        ST_CHECK "kernel pages are not accessible to ring 3"

        ; --- Чего нет ---
        xor     eax, eax
        call    vmm_translate
        setc    al
        cmp     al, 1
        ST_CHECK "page 0 is not mapped"
        mov     eax, USER_SPACE_START
        call    vmm_translate
        setc    al
        cmp     al, 1
        ST_CHECK "user space is empty"

        ; --- Ловушка нулевого указателя ---
        mov     eax, EXC_PF
        mov     edx, st_handler_pf
        call    int_set_handler
        mov     dword [st_fault_count], 0
        xor     ebx, ebx
        mov     [ebx], al               ; 2 байта: 88 03
        ST_PF_EXPECT "NULL write -> #PF, CR2 = 0, write to absent page", \
                0, PF_ERR_WRITE
        mov     dword [st_fault_count], 0
        mov     eax, [ebx]              ; 2 байта: 8B 03
        ST_PF_EXPECT "NULL read -> #PF, read from absent page", 0, 0
        mov     ebx, [kernel_page_dir]

        ; --- Своё отображение: кадр F1 по адресу ST_VIRT ---
        call    pmm_alloc_page
        mov     esi, eax                ; ESI = F1
        mov     dword [esi], 0          ; через «один в один»
        mov     eax, ST_VIRT
        mov     edx, esi
        mov     ecx, PG_WRITE
        call    vmm_map_page
        setc    al
        cmp     al, 0
        ST_CHECK "vmm_map_page succeeds (page table created)"
        lea     eax, [ebp - 2]          ; F1 и новая таблица
        cmp     eax, [pmm_free_count]
        ST_CHECK "page table came from the PMM"

        mov     dword [ST_VIRT], ST_MAGIC_1
        cmp     dword [esi], ST_MAGIC_1
        ST_CHECK "write via virtual address lands in the frame"
        mov     eax, ST_VIRT + 0x10
        call    vmm_translate
        lea     eax, [esi + 0x10]
        cmp     edx, eax
        ST_CHECK "vmm_translate returns frame + offset"

        ; Второй виртуальный адрес на тот же кадр
        mov     eax, ST_VIRT + PAGE_SIZE
        mov     edx, esi
        mov     ecx, PG_WRITE
        call    vmm_map_page
        cmp     dword [ST_VIRT + PAGE_SIZE], ST_MAGIC_1
        ST_CHECK "two virtual pages share one frame"

        ; Замена отображения: ST_VIRT -> F2. Перед этим читаем ST_VIRT,
        ; чтобы перевод попал в TLB: без сброса TLB читалось бы F1
        call    pmm_alloc_page
        mov     edi, eax                ; EDI = F2
        mov     dword [edi], ST_MAGIC_2
        mov     eax, [ST_VIRT]
        mov     eax, ST_VIRT
        mov     edx, edi
        mov     ecx, PG_WRITE
        call    vmm_map_page
        cmp     dword [ST_VIRT], ST_MAGIC_2
        ST_CHECK "remapping takes effect (TLB flushed)"

        ; Снятие отображения
        mov     eax, ST_VIRT
        call    vmm_unmap_page
        jc      .unmap_bad_f
        cmp     edx, edi
        jmp     .unmap_bad
.unmap_bad_f:
        or      esp, esp                ; ZF = 0: провал
.unmap_bad:
        ST_CHECK "vmm_unmap_page returns the frame"
        mov     eax, ST_VIRT
        call    vmm_translate
        setc    al
        cmp     al, 1
        ST_CHECK "unmapped page is not translated"
        mov     dword [st_fault_count], 0
        mov     ebx, ST_VIRT
        mov     eax, [ebx]              ; был в TLB — должен быть выброшен
        ST_PF_EXPECT "access after unmap -> #PF", ST_VIRT, 0
        mov     ebx, [kernel_page_dir]

        mov     eax, ST_VIRT
        call    vmm_free_table
        setc    al
        cmp     al, 1
        ST_CHECK "non-empty page table is not freed"
        mov     eax, ST_VIRT + PAGE_SIZE
        call    vmm_unmap_page
        mov     eax, ST_VIRT
        call    vmm_free_table
        setc    al
        cmp     al, 0
        ST_CHECK "empty page table is freed"
        mov     eax, esi
        call    pmm_free_page
        mov     eax, edi
        call    pmm_free_page
        cmp     ebp, [pmm_free_count]
        ST_CHECK "all frames are returned"

        ; Неверные аргументы
        mov     eax, ST_VIRT + 1
        mov     edx, 0x200000
        xor     ecx, ecx
        call    vmm_map_page
        setc    al
        cmp     al, 1
        ST_CHECK "unaligned address is rejected"

        ; --- Защита кода ядра от записи (CR0.WP, только 486+) ---
        cmp     byte [paging_wp], 0
        je      .no_wp
        mov     dword [st_fault_count], 0
        mov     ebx, selftest_paging
        mov     al, [ebx]               ; пишем тот же байт: если защита
        mov     [ebx], al               ; не сработает, код не испортится
        ST_PF_EXPECT "write to kernel code -> #PF (protection)", \
                selftest_paging, PF_ERR_PRESENT | PF_ERR_WRITE
        jmp     .wp_done
.no_wp:
        KPRINTF `  (386: no CR0.WP, kernel code write protection skipped)\n`
.wp_done:
        mov     edx, page_fault         ; вернуть штатный обработчик
        mov     eax, EXC_PF
        call    int_set_handler
        ret

; ============================================================================
;  Тесты кучи ядра
; ============================================================================
ST_HEAP_BIG     equ 100000              ; больше начальной кучи
ST_HEAP_STRESS  equ 4000

; ST_HEAP_OK "описание" — kheap_check не нашёл ошибок
%macro ST_HEAP_OK 1
        call    kheap_check
        setnc   al
        cmp     al, 1
        ST_CHECK %1
%endmacro

; ST_HEAP_FREE_BLOCKS n, "описание" — после kheap_check свободных блоков n
%macro ST_HEAP_FREE_BLOCKS 2
        call    kheap_check
        jc      %%bad
        cmp     dword [heap_stat_free_blocks], %1
        jmp     %%done
%%bad:
        or      esp, esp
%%done:
        ST_CHECK %2
%endmacro

selftest_heap:
        KPRINTF `Self-test: kernel heap\n`
        mov     ebp, [pmm_free_count]   ; исходное состояние: в куче уже
        mov     eax, [heap_end]         ; могут быть блоки ядра (копия FAT)
        mov     [st_heap_end0], eax

        ; --- Исходное состояние ---
        ST_HEAP_FREE_BLOCKS 1, "heap is consistent: one free block"
        call    st_heap_balance
        ST_CHECK "heap pages match the PMM"

        ; --- Простые выделения ---
        mov     ecx, 1
        call    kmalloc
        mov     esi, eax                ; ESI = A (1 байт)
        jc      .a_bad_f
        call    st_heap_ptr_ok
        jmp     .a_bad
.a_bad_f:
        or      esp, esp                ; ZF = 0: провал
.a_bad:
        ST_CHECK "kmalloc(1) returns an aligned heap address"
        mov     ecx, 100
        call    kmalloc
        mov     edi, eax                ; EDI = B (100 байт)
        jc      .b_bad
        call    st_heap_ptr_ok
        jnz     .b_bad
        cmp     edi, esi
        je      .b_bad                  ; совпали: ZF = 1 — исправим ниже
        cmp     eax, eax
        jmp     .b_done
.b_bad:
        or      esp, esp
.b_done:
        ST_CHECK "kmalloc(100) returns another block"
        mov     byte [esi], 0xAA        ; заполнить оба блока целиком
        push    edi
        mov     al, 0xBB
        mov     ecx, 100
        rep     stosb
        pop     edi
        ST_HEAP_OK "writing whole blocks keeps the heap intact"
        cmp     byte [esi], 0xAA
        ST_CHECK "blocks do not overlap"

        xor     ecx, ecx
        call    kmalloc
        setc    al
        cmp     al, 1
        ST_CHECK "kmalloc(0) fails"
        mov     ecx, KHEAP_MAX_ALLOC + 1
        call    kmalloc
        setc    al
        cmp     al, 1
        ST_CHECK "kmalloc(more than the heap window) fails"
        mov     ecx, [pmm_free_count]   ; в окно кучи помещается, но
        add     ecx, 16                 ; свободных кадров столько нет
        shl     ecx, PAGE_SHIFT
        call    kmalloc
        setc    al
        cmp     al, 1
        ST_CHECK "kmalloc(more than free memory) fails"
        mov     eax, [st_heap_end0]
        cmp     [heap_end], eax
        ST_CHECK "failed kmalloc does not grow the heap"
        cmp     ebp, [pmm_free_count]
        ST_CHECK "failed kmalloc takes no pages"

        ; --- Повторное использование и kzalloc ---
        mov     eax, esi
        call    kfree
        mov     ecx, 1
        call    kmalloc
        cmp     eax, esi
        ST_CHECK "freed block is reused"
        call    kfree
        mov     eax, edi                ; B был заполнен 0xBB
        call    kfree
        mov     ecx, 100
        call    kzalloc
        mov     ebx, eax
        push    edi
        mov     edi, eax
        xor     eax, eax
        mov     ecx, 100
        repe    scasb
        pop     edi
        ST_CHECK "kzalloc returns zeroed memory"
        mov     eax, ebx
        call    kfree
        ST_HEAP_FREE_BLOCKS 1, "everything freed: one free block again"

        ; --- Слияние соседей ---
        mov     ecx, 200
        call    kmalloc
        mov     esi, eax                ; P
        call    kmalloc
        mov     edi, eax                ; Q
        call    kmalloc
        mov     ebx, eax                ; R — отделяет P+Q от хвоста
        mov     eax, esi
        call    kfree
        mov     eax, edi
        call    kfree                   ; Q сливается с P
        ST_HEAP_FREE_BLOCKS 2, "freed neighbours merge (P+Q, tail)"
        mov     ecx, 400                ; в одиночку ни P, ни Q не хватит
        call    kmalloc
        cmp     eax, esi
        ST_CHECK "merged block satisfies a bigger request"
        call    kfree
        mov     eax, ebx
        call    kfree                   ; R сливается с P+Q и хвостом
        ST_HEAP_FREE_BLOCKS 1, "freeing the middle block merges both sides"

        ; --- Рост кучи и возврат страниц ---
        mov     ecx, ST_HEAP_BIG
        call    kmalloc
        mov     esi, eax
        jc      .grow_bad
        call    st_heap_ptr_ok
        jnz     .grow_bad
        mov     eax, [heap_end]
        cmp     eax, KHEAP_START + KHEAP_INITIAL
        ja      .grow_ok
.grow_bad:
        or      esp, esp
        jmp     .grow_done
.grow_ok:
        cmp     eax, eax
.grow_done:
        ST_CHECK "big kmalloc grows the heap"
        push    edi
        mov     edi, esi
        mov     al, 0x5A
        mov     ecx, ST_HEAP_BIG
        rep     stosb                   ; все новые страницы отображены
        pop     edi
        ST_HEAP_OK "whole big block is writable"
        mov     eax, esi
        call    kfree
        mov     eax, [st_heap_end0]
        cmp     [heap_end], eax
        setbe   al
        cmp     al, 1
        ST_CHECK "freeing it shrinks the heap back"
        call    st_heap_balance
        ST_CHECK "heap pages are returned to the PMM"

        ; --- Неверные указатели ---
        mov     ecx, 16
        call    kmalloc
        mov     esi, eax
        inc     eax
        call    st_heap_rejected
        ST_CHECK "unaligned pointer is rejected"
        mov     eax, KERNEL_LOAD_ADDR
        call    st_heap_rejected
        ST_CHECK "pointer outside the heap is rejected"
        lea     eax, [esi + 8]          ; внутри блока, но не его начало
        call    st_heap_rejected
        ST_CHECK "pointer into the middle of a block is rejected"
        ; Выход за границу: 16 байт данных -> блок 32 байта, метка блока —
        ; в слове по смещению 20 от начала данных
        mov     ebx, [esi + 20]
        mov     dword [esi + 20], 0x41414141
        mov     eax, esi
        call    st_heap_rejected
        ST_CHECK "buffer overrun into the footer is detected by kfree"
        push    esi                     ; kheap_check кладёт в ESI причину
        call    kheap_check
        pop     esi
        setc    al
        cmp     al, 1
        ST_CHECK "buffer overrun is detected by kheap_check"
        mov     [esi + 20], ebx         ; починить
        mov     eax, esi
        call    kfree
        mov     eax, esi
        push    esi
        call    kheap_check_ptr
        setc    al
        cmp     al, 1
        jne     .df_done
        cmp     esi, str_heap_double_free
.df_done:
        pop     esi
        ST_CHECK "double free is detected"
        xor     eax, eax
        call    kfree                   ; kfree(0) — ничего не делает
        ST_HEAP_FREE_BLOCKS 1, "kfree(NULL) is harmless"

        ; --- Случайная нагрузка ---
        mov     ebp, [pmm_free_count]   ; heap_pages_balance считает от
        mov     ecx, ST_HEAP_STRESS     ; состояния перед прогоном
        mov     eax, 12345              ; зерно постоянное: прогон повторяем
        call    heap_stress
        setnc   al
        cmp     al, 1
        ST_CHECK "random kmalloc/kfree stress keeps blocks and heap intact"
        ST_HEAP_FREE_BLOCKS 1, "after the stress test the heap is one free block"
        call    heap_pages_balance
        ST_CHECK "after the stress test heap pages match the PMM"
        mov     eax, [heap_end]
        sub     eax, KHEAP_START
        cmp     eax, KHEAP_TRIM + PAGE_SIZE
        setb    al
        cmp     al, 1
        ST_CHECK "free tail above the trim threshold is returned"
        ret

; ============================================================================
;  Тесты событий
; ============================================================================
selftest_events:
        KPRINTF `Self-test: events\n`
        mov     ebp, [events_used]

        call    event_alloc
        mov     esi, eax                ; ESI = событие
        jc      .alloc_bad
        test    eax, eax
        jz      .alloc_bad
        cmp     eax, eax
        jmp     .alloc_done
.alloc_bad:
        or      esp, esp
.alloc_done:
        ST_CHECK "event_alloc returns a non-zero ID"
        call    event_test
        jc      .pending_bad
        jz      .pending_bad
        cmp     eax, eax
        jmp     .pending_done
.pending_bad:
        or      esp, esp
.pending_done:
        ST_CHECK "new event is pending"
        mov     edx, 0x55
        call    event_signal
        setnc   al
        cmp     al, 1
        ST_CHECK "event_signal succeeds"
        mov     eax, esi
        mov     edx, 0x66
        call    event_signal            ; второй раз — не принимается
        setc    al
        cmp     al, 1
        ST_CHECK "second signal is refused"
        mov     eax, esi
        call    event_test
        jc      .sig_bad
        jnz     .sig_bad
        cmp     edx, 0x55
        jmp     .sig_done
.sig_bad:
        or      esp, esp
.sig_done:
        ST_CHECK "event_test sees the signal and its result"
        mov     eax, esi
        xor     edx, edx
        call    event_wait
        jnc     .wait_bad               ; код не 0 — CF = 1
        cmp     eax, 0x55
        jmp     .wait_done
.wait_bad:
        or      esp, esp
.wait_done:
        ST_CHECK "event_wait returns the result at once"
        mov     eax, esi
        call    event_test
        setc    al
        cmp     al, 1
        ST_CHECK "event is freed after event_wait"

        ; Срок ожидания: 30 мс без сигнала
        call    event_alloc
        mov     esi, eax
        call    timer_get_us
        mov     ebx, eax
        mov     eax, esi
        mov     edx, 30
        call    event_wait
        jnc     .timeout_bad
        cmp     eax, EVENT_E_TIMEOUT
        jne     .timeout_bad
        call    timer_get_us
        sub     eax, ebx
        cmp     eax, 29000
        jb      .timeout_bad
        cmp     eax, 51000
        ja      .timeout_bad
        cmp     eax, eax
        jmp     .timeout_done
.timeout_bad:
        or      esp, esp
.timeout_done:
        ST_CHECK "event_wait(30 ms) times out after 30..50 ms"
        mov     eax, esi
        call    event_test
        jc      .kept_bad
        jz      .kept_bad
        cmp     eax, eax
        jmp     .kept_done
.kept_bad:
        or      esp, esp
.kept_done:
        ST_CHECK "event survives a timeout"
        mov     eax, esi
        call    event_free
        mov     eax, esi
        xor     edx, edx
        call    event_signal
        setc    al
        cmp     al, 1
        ST_CHECK "signal after event_free is ignored"

        ; Устаревший номер: ячейка отдана новому событию
        call    event_alloc
        mov     esi, eax
        call    event_free
        call    event_alloc
        mov     edi, eax                ; та же ячейка, другое поколение
        mov     eax, esi
        xor     edx, edx
        call    event_wait
        jnc     .stale_bad
        cmp     eax, EVENT_E_INVALID
        jmp     .stale_done
.stale_bad:
        or      esp, esp
.stale_done:
        ST_CHECK "stale ID is rejected (generation check)"
        mov     eax, edi
        call    event_free

        ; Все ячейки
        xor     ecx, ecx
.grab:
        call    event_alloc
        jc      .grabbed
        mov     [st_event_ids + ecx * 4], eax
        inc     ecx
        jmp     .grab
.grabbed:
        mov     eax, EVENT_SLOTS
        sub     eax, ebp
        cmp     ecx, eax
        ST_CHECK "all event slots can be taken, then event_alloc fails"
.release:
        dec     ecx
        js      .released
        mov     eax, [st_event_ids + ecx * 4]
        call    event_free
        jmp     .release
.released:
        cmp     ebp, [events_used]
        ST_CHECK "all events are returned"
        ret

; ============================================================================
;  Тесты диска ATA (QEMU: диск 0 — наш образ)
; ============================================================================
ST_ATA_CHS_LBA  equ 5000                ; цилиндр 4, головка 15, сектор 24
ST_ATA_CHS_FIRST equ 60                 ; 60..67 — через границу головки

selftest_ata:
        KPRINTF `Self-test: ATA disk\n`
        mov     ebp, [events_used]
        mov     ecx, 16 * ATA_SECTOR
        call    kmalloc
        mov     [st_ata_buf], eax
        mov     ebx, ata_drives         ; диск 0

        ; --- Опознание ---
        cmp     byte [ebx + ata_drive.type], ATA_TYPE_ATA
        jne     .id_bad
        cmp     byte [ebx + ata_drive.lba], 1
        jne     .id_bad
        cmp     dword [ebx + ata_drive.sectors], DISK_SECTORS_EXPECTED
        jne     .id_bad
        cmp     dword [ebx + ata_drive.model], 'QEMU'
.id_bad:
        ST_CHECK "disk 0 found by IDENTIFY: ATA, LBA, size, model"
        cmp     byte [ata_drives + ata_drive_size + ata_drive.type], ATA_TYPE_NONE
        ST_CHECK "absent disk 1 is not detected"

        ; --- Чтение MBR по шагам: запрос, событие, ожидание ---
        mov     esi, [ata_irqs]
        mov     edi, [st_ata_buf]
        xor     eax, eax
        xor     edx, edx
        mov     ecx, 1
        call    ata_read
        jc      .async_bad_f
        test    eax, eax
        jz      .async_bad_f
        xor     edx, edx
        call    event_wait
        jc      .async_bad_f
        cmp     word [edi + 510], 0xAA55
        jne     .async_bad
        cmp     dword [edi + 0x1B8], 0x41534D4F ; DISK_ID из Makefile
        jmp     .async_bad
.async_bad_f:
        or      esp, esp                ; ZF = 0: провал
.async_bad:
        ST_CHECK "ata_read + event_wait reads the MBR"
        mov     eax, [ata_irqs]
        sub     eax, esi
        cmp     eax, 1
        ST_CHECK "one IRQ per sector"

        ; --- Начало раздела: VBR FAT16 ---
        mov     eax, [boot_info_ptr]
        mov     eax, [eax + boot_info.part_lba]
        xor     edx, edx
        mov     ecx, 1
        call    ata_read_sync
        jc      .vbr_bad_f
        cmp     dword [edi + 0x36], 'FAT1'
        jmp     .vbr_bad
.vbr_bad_f:
        or      esp, esp                ; ZF = 0: провал
.vbr_bad:
        ST_CHECK "VBR of the boot partition says FAT16"

        ; --- 8 секторов одним запросом = 8 запросов по сектору ---
        xor     eax, eax
        xor     edx, edx
        mov     ecx, 8
        call    ata_read_sync
        jc      .multi_bad_f
        lea     edi, [edi + 8 * ATA_SECTOR]
        xor     esi, esi
.single:
        mov     eax, esi
        mov     ecx, 1
        call    ata_read_sync
        jc      .multi_bad_f
        add     edi, ATA_SECTOR
        inc     esi
        cmp     esi, 8
        jb      .single
        mov     esi, [st_ata_buf]
        lea     edi, [esi + 8 * ATA_SECTOR]
        mov     ecx, 8 * ATA_SECTOR / 4
        repe    cmpsd
        jmp     .multi_bad
.multi_bad_f:
        or      esp, esp                ; ZF = 0: провал
.multi_bad:
        ST_CHECK "8-sector request equals 8 single-sector requests"

        ; --- Два запроса сразу, ждём в обратном порядке ---
        mov     edi, [st_ata_buf]
        xor     eax, eax                ; MBR -> буфер 0
        xor     edx, edx
        mov     ecx, 1
        call    ata_read
        mov     [st_ata_ev1], eax
        mov     eax, [boot_info_ptr]
        mov     eax, [eax + boot_info.part_lba]
        add     edi, ATA_SECTOR         ; VBR -> буфер 1
        call    ata_read
        mov     [st_ata_ev2], eax
        mov     eax, [st_ata_ev2]
        xor     edx, edx
        call    event_wait
        jc      .two_bad_f
        mov     eax, [st_ata_ev1]
        call    event_wait
        jc      .two_bad_f
        mov     edi, [st_ata_buf]
        cmp     word [edi + 510], 0xAA55
        jne     .two_bad
        cmp     dword [edi + ATA_SECTOR + 0x36], 'FAT1'
        jmp     .two_bad
.two_bad_f:
        or      esp, esp                ; ZF = 0: провал
.two_bad:
        ST_CHECK "two queued requests complete, waited in any order"

        ; --- Полная очередь (прерывания запрещены — ничего не успеет
        ;     выполниться, пока ставим) ---
        cli
        xor     ecx, ecx
.fill:
        push    ecx
        mov     edi, ecx
        and     edi, 7
        shl     edi, 9
        add     edi, [st_ata_buf]
        mov     eax, ecx
        xor     edx, edx
        mov     ecx, 1
        call    ata_read
        pop     ecx
        jc      .filled
        mov     [st_event_ids + ecx * 4], eax
        inc     ecx
        jmp     .fill
.filled:
        sti
        mov     [st_ata_count], ecx
        cmp     eax, ATA_E_BUSY
        jne     .full_bad
        cmp     ecx, ATA_QUEUE
.full_bad:
        ST_CHECK "queue takes ATA_QUEUE requests, then refuses"
        xor     esi, esi
        xor     ecx, ecx
.drain:
        cmp     ecx, [st_ata_count]
        jae     .drained
        mov     eax, [st_event_ids + ecx * 4]
        xor     edx, edx
        call    event_wait
        jnc     .drain_ok
        inc     esi
.drain_ok:
        inc     ecx
        jmp     .drain
.drained:
        test    esi, esi
        ST_CHECK "all queued requests complete"

        ; --- CHS: пересчёт и чтение без LBA ---
        mov     ebx, ata_drives         ; геометрия 32/16/63
        mov     eax, ST_ATA_CHS_LBA     ; 5000 = цилиндр 4, головка 15,
        call    ata_lba_to_chs          ; сектор 24
        cmp     eax, (4 << 8) | 24
        jne     .conv_bad
        cmp     cl, ATA_DEV_BASE | 15
.conv_bad:
        ST_CHECK "LBA 5000 -> cylinder 4, head 15, sector 24"
        mov     eax, 63                 ; первый сектор головки 1
        call    ata_lba_to_chs
        cmp     eax, 1
        jne     .conv2_bad
        cmp     cl, ATA_DEV_BASE | 1
.conv2_bad:
        ST_CHECK "LBA 63 -> cylinder 0, head 1, sector 1"
        ; Секторы 60..67: нули, затем VBR — сдвиг на сектор был бы виден;
        ; запрос переходит с головки 0 на головку 1
        mov     edi, [st_ata_buf]
        mov     eax, ST_ATA_CHS_FIRST
        xor     edx, edx
        mov     ecx, 8
        call    ata_read_sync           ; по LBA
        mov     byte [ata_drives + ata_drive.lba], 0
        add     edi, 8 * ATA_SECTOR
        mov     eax, ST_ATA_CHS_FIRST   ; EAX — уже код результата
        call    ata_read_sync           ; по CHS
        mov     byte [ata_drives + ata_drive.lba], 1
        jc      .chs_bad_f
        mov     esi, [st_ata_buf]
        lea     edi, [esi + 8 * ATA_SECTOR]
        mov     ecx, 8 * ATA_SECTOR / 4
        repe    cmpsd
        jmp     .chs_bad
.chs_bad_f:
        or      esp, esp                ; ZF = 0: провал
.chs_bad:
        ST_CHECK "CHS read across a head boundary equals LBA read"

        ; --- Запись с восстановлением (перед разделом) ---
        mov     dword [mon_disk], 0
        mov     eax, [boot_info_ptr]
        mov     eax, [eax + boot_info.part_lba]
        dec     eax
        mov     [dt_lba], eax
        mov     dword [dt_count], 1
        mov     edi, [st_ata_buf]
        call    dt_write_test_core
        setnc   al
        cmp     al, 1
        ST_CHECK "write 1 sector, read back, restore"
        sub     dword [dt_lba], 3       ; секторы раздела не трогаем
        mov     dword [dt_count], 3
        call    dt_write_test_core
        setnc   al
        cmp     al, 1
        ST_CHECK "write 3 sectors, read back, restore"

        ; --- Отказы ---
        mov     edi, [st_ata_buf]
        xor     eax, eax
        mov     edx, 1                  ; диска 1 нет
        mov     ecx, 1
        call    ata_read
        cmp     eax, ATA_E_NODRIVE
        ST_CHECK "request to an absent disk is refused"
        mov     eax, DISK_SECTORS_EXPECTED
        xor     edx, edx
        mov     ecx, 1
        call    ata_read
        cmp     eax, ATA_E_RANGE
        ST_CHECK "sector beyond the end is refused"
        mov     eax, DISK_SECTORS_EXPECTED - 1
        mov     ecx, 2
        call    ata_read
        cmp     eax, ATA_E_RANGE
        ST_CHECK "request crossing the end is refused"
        xor     eax, eax
        xor     ecx, ecx
        call    ata_read
        cmp     eax, ATA_E_RANGE
        ST_CHECK "zero sectors are refused"

        ; --- Сторож: «диск» на портах, где ничего нет (шина читается
        ;     как FFh: BSY навсегда). Сроки укорочены до 0,2 и 0,1 с ---
        mov     ebx, ata_drives + 3 * ata_drive_size
        mov     byte [ebx + ata_drive.type], ATA_TYPE_ATA
        mov     byte [ebx + ata_drive.lba], 1
        mov     byte [ebx + ata_drive.channel], 1
        mov     byte [ebx + ata_drive.slave], 1
        mov     word [ebx + ata_drive.io], ST_ATA_FAKE_IO
        mov     word [ebx + ata_drive.ctrl], ST_ATA_FAKE_IO + 0x206
        mov     dword [ebx + ata_drive.sectors], 100
        mov     dword [ata_timeout_ticks], 20
        mov     dword [ata_reset_ticks], 10
        mov     esi, [ata_timeouts]
        xor     eax, eax
        mov     edx, 3
        mov     ecx, 1
        call    ata_read
        xor     edx, edx
        call    event_wait
        cmp     eax, ATA_E_TIMEOUT
        ST_CHECK "hung disk: request ends with ATA_E_TIMEOUT"
        lea     eax, [esi + 1]
        cmp     eax, [ata_timeouts]
        ST_CHECK "watchdog counted the timeout"
        mov     ecx, 100                ; дождаться конца сброса канала
.reset_wait:
        cmp     dword [ata_phase], ATA_PH_IDLE
        je      .reset_over
        mov     eax, 10
        call    timer_sleep
        loop    .reset_wait
.reset_over:
        cmp     dword [ata_phase], ATA_PH_IDLE
        ST_CHECK "driver returns to idle after the channel reset"
        mov     byte [ebx + ata_drive.type], ATA_TYPE_NONE
        mov     dword [ata_timeout_ticks], ATA_TIMEOUT_TICKS
        mov     dword [ata_reset_ticks], ATA_RESET_TICKS
        mov     edi, [st_ata_buf]       ; настоящий диск работает дальше
        xor     eax, eax
        xor     edx, edx
        mov     ecx, 1
        call    ata_read_sync
        setnc   al
        cmp     al, 1
        ST_CHECK "real disk still works after that"

        ; --- Итог ---
        cmp     dword [ata_unexpected], 0
        ST_CHECK "no unexpected disk IRQs"
        cmp     ebp, [events_used]
        ST_CHECK "all disk events are freed"
        mov     eax, [st_ata_buf]
        call    kfree
        ret

; ============================================================================
;  Тесты FAT16
; ============================================================================

; ST_FS_OPEN "путь", база — открыть, FILE_ID в EAX; CF как у fs_open
%macro ST_FS_OPEN 2
        [section .rodata]
%%path  db %1, 0
        __?SECT?__
        mov     esi, %%path
        mov     eax, %2
        call    fs_open
%endmacro

; ST_STR_EQ строка_в_памяти, "ожидаемое" — ZF = 1, если равны
%macro ST_STR_EQ 2
        [section .rodata]
%%want  db %2, 0
        __?SECT?__
        lea     esi, %1
        mov     edi, %%want
        call    kstrcmp
%endmacro

selftest_fs:
        KPRINTF `Self-test: FAT16 file system\n`
        mov     eax, [fs_open_count]
        mov     [st_fs_handles0], eax
        call    kheap_check
        mov     eax, [heap_stat_used_bytes]
        mov     [st_fs_heap0], eax
        mov     ecx, ST_FS_BUF
        call    kmalloc
        mov     [st_fs_buf], eax

        ; --- Том ---
        cmp     byte [fs_mounted], 1
        jne     .vol_bad
        cmp     dword [fs_cluster_bytes], SECT_PER_CLUS_EXPECTED * 512
.vol_bad:
        ST_CHECK "boot partition mounted, 2 KB clusters"

        ; --- Корень ---
        ST_FS_OPEN "/", 0
        mov     [st_fs_root], eax
        call    fs_dir_count
        jc      .root_bad_f
        cmp     ecx, 5
        jb      .root_bad_f
        mov     ebx, st_fs_root_names
.root_name:
        mov     esi, [ebx]
        test    esi, esi
        jz      .root_ok
        mov     eax, [st_fs_root]
        call    fs_dir_find
        jc      .root_bad_f
        add     ebx, 4
        jmp     .root_name
.root_ok:
        cmp     eax, eax
        jmp     .root_bad
.root_bad_f:
        or      esp, esp                ; ZF = 0: провал
.root_bad:
        ST_CHECK "root lists HELLO.TXT, docs, MANY, LOADER.SYS, KERNEL.SYS"

        ; --- HELLO.TXT: короткое имя, чтение целиком и по частям ---
        ST_FS_OPEN "/HELLO.TXT", 0
        mov     [st_fs_id], eax
        mov     edi, st_fs_stat
        call    fs_info
        cmp     byte [st_fs_stat + fs_stat.type], FS_TYPE_FILE
        jne     .hello_bad
        cmp     dword [st_fs_stat + fs_stat.size], st_hello_end - st_hello
        jne     .hello_bad
        ST_STR_EQ [st_fs_stat + fs_stat.name], "HELLO.TXT"
        jne     .hello_bad
        ST_STR_EQ [st_fs_stat + fs_stat.short], "HELLO.TXT"
.hello_bad:
        ST_CHECK "HELLO.TXT: file, size, short name without long name"
        mov     eax, [st_fs_id]
        mov     edi, [st_fs_buf]
        mov     ecx, ST_FS_BUF
        call    fs_read
        mov     esi, st_hello
        mov     ecx, st_hello_end - st_hello
        call    st_fs_compare           ; EAX = прочитано
        ST_CHECK "HELLO.TXT read whole equals files/HELLO.TXT"
        mov     eax, [st_fs_id]
        mov     ecx, 100
        call    fs_read
        jc      .eof_bad_f
        test    eax, eax
        jmp     .eof_bad
.eof_bad_f:
        or      esp, esp                ; ZF = 0: провал
.eof_bad:
        ST_CHECK "reading at the end of file returns 0"
        mov     eax, [st_fs_id]
        mov     edx, 6
        call    fs_seek
        mov     edi, [st_fs_buf]
        mov     ecx, 4
        call    fs_read
        cmp     eax, 4
        jne     .seek_bad
        mov     eax, [st_fs_buf]
        cmp     dword [eax], 'from'
.seek_bad:
        ST_CHECK "fs_seek(6) + fs_read(4) = 'from'"
        mov     eax, [st_fs_id]
        mov     edx, st_hello_end - st_hello + 1
        call    fs_seek
        jnc     .past_bad
        cmp     eax, FS_E_RANGE
        jmp     .past_done
.past_bad:
        or      esp, esp
.past_done:
        ST_CHECK "fs_seek past the end is refused"
        ; Кусками по 7 байт
        mov     eax, [st_fs_id]
        xor     edx, edx
        call    fs_seek
        mov     edi, [st_fs_buf]
        xor     ebx, ebx                ; всего
.piece:
        mov     eax, [st_fs_id]
        mov     ecx, 7
        call    fs_read
        jc      .pieces_bad
        add     edi, eax
        add     ebx, eax
        test    eax, eax
        jnz     .piece
        mov     eax, ebx
        mov     edi, [st_fs_buf]
        mov     esi, st_hello
        mov     ecx, st_hello_end - st_hello
        call    st_fs_compare
        jmp     .pieces_done
.pieces_bad:
        or      esp, esp
.pieces_done:
        ST_CHECK "HELLO.TXT read in 7-byte pieces equals the file"
        mov     eax, [st_fs_id]
        call    fs_tell
        cmp     edx, st_hello_end - st_hello
        ST_CHECK "fs_tell at the end = size"
        ; Даты: mtools ставит время копирования
        mov     ax, [st_fs_stat + fs_stat.mdate]
        mov     dx, [st_fs_stat + fs_stat.mtime]
        call    fs_date_decode
        cmp     ecx, 2024
        jb      .date_bad
        cmp     bh, 1
        jb      .date_bad
        cmp     bh, 12
        ja      .date_bad
        cmp     bl, 1
        jb      .date_bad
        cmp     bl, 31
        ja      .date_bad
        cmp     word [st_fs_stat + fs_stat.cdate], 0
        je      .date_bad
        cmp     eax, eax
        jmp     .date_done
.date_bad:
        or      esp, esp
.date_done:
        ST_CHECK "dates decode to a sane calendar date"
        mov     eax, [st_fs_id]
        call    fs_close

        ; --- KERNEL.SYS: много кластеров; файл = образ ядра в памяти ---
        ST_FS_OPEN "/kernel.sys", 0
        mov     [st_fs_id], eax
        mov     edi, st_fs_stat
        call    fs_info
        cmp     dword [st_fs_stat + fs_stat.size], image_end - KERNEL_LOAD_ADDR
        ST_CHECK "KERNEL.SYS size = kernel image size"
        mov     eax, [st_fs_id]
        mov     edi, [st_fs_buf]
        mov     ecx, ST_FS_BUF
        call    fs_read
        mov     esi, KERNEL_LOAD_ADDR
        mov     ecx, image_end - KERNEL_LOAD_ADDR
        call    st_fs_compare
        ST_CHECK "KERNEL.SYS read whole equals the kernel in memory"
        ; Кусками по 1000 байт: границы секторов и кластеров внутри кусков
        mov     eax, [st_fs_id]
        xor     edx, edx
        call    fs_seek
        mov     edi, [st_fs_buf]
        xor     ebx, ebx
.kpiece:
        mov     eax, [st_fs_id]
        mov     ecx, 1000
        call    fs_read
        jc      .kpieces_bad
        add     edi, eax
        add     ebx, eax
        test    eax, eax
        jnz     .kpiece
        mov     eax, ebx
        mov     edi, [st_fs_buf]
        mov     esi, KERNEL_LOAD_ADDR
        mov     ecx, image_end - KERNEL_LOAD_ADDR
        call    st_fs_compare
        jmp     .kpieces_done
.kpieces_bad:
        or      esp, esp
.kpieces_done:
        ST_CHECK "KERNEL.SYS read in 1000-byte pieces equals memory"
        ; Первый сектор из сведений — это начало файла
        mov     eax, [st_fs_stat + fs_stat.first_cluster]
        sub     eax, 2
        imul    eax, SECT_PER_CLUS_EXPECTED
        add     eax, [fs_data_lba]
        cmp     eax, [st_fs_stat + fs_stat.first_sector]
        jne     .sector_bad
        mov     edi, [st_fs_buf]
        xor     edx, edx
        mov     ecx, 1
        call    ata_read_sync
        mov     esi, KERNEL_LOAD_ADDR
        mov     edi, [st_fs_buf]
        mov     ecx, 512 / 4
        repe    cmpsd
.sector_bad:
        ST_CHECK "first_sector from fs_info holds the start of the file"
        mov     eax, [st_fs_id]
        call    fs_close

        ; --- Длинные имена ---
        ST_FS_OPEN "/DOCS/a LONG file NAME.txt", 0
        mov     [st_fs_id], eax
        jc      .lfn_bad_f
        mov     edi, st_fs_stat
        call    fs_info
        ST_STR_EQ [st_fs_stat + fs_stat.name], "A long file name.txt"
        jne     .lfn_bad
        ST_STR_EQ [st_fs_stat + fs_stat.short], "ALONGF~1.TXT"
        jmp     .lfn_bad
.lfn_bad_f:
        or      esp, esp                ; ZF = 0: провал
.lfn_bad:
        ST_CHECK "long name found case-insensitively; long and short names"
        mov     eax, [st_fs_id]
        mov     edi, [st_fs_buf]
        mov     ecx, ST_FS_BUF
        call    fs_read
        mov     esi, st_longname
        mov     ecx, st_longname_end - st_longname
        call    st_fs_compare
        ST_CHECK "its contents equal the file in files/docs"
        mov     ebx, [st_fs_stat + fs_stat.first_cluster]
        mov     eax, [st_fs_id]
        call    fs_close
        ST_FS_OPEN "/docs/ALONGF~1.TXT", 0
        jc      .short_bad_f
        mov     [st_fs_id], eax
        mov     edi, st_fs_stat
        call    fs_info
        mov     eax, [st_fs_id]
        call    fs_close
        cmp     ebx, [st_fs_stat + fs_stat.first_cluster]
        jmp     .short_bad
.short_bad_f:
        or      esp, esp                ; ZF = 0: провал
.short_bad:
        ST_CHECK "the same file opens by its short name"

        ST_FS_OPEN "/docs/readme.md", 0
        mov     [st_fs_id], eax
        mov     edi, st_fs_stat
        call    fs_info
        mov     eax, [st_fs_id]
        call    fs_close
        ST_STR_EQ [st_fs_stat + fs_stat.name], "readme.md"
        jne     .nt_bad
        ST_STR_EQ [st_fs_stat + fs_stat.short], "README.MD"
.nt_bad:
        ST_CHECK "lowercase short name (NT flags): readme.md / README.MD"

        ST_FS_OPEN "/docs/?????? ???.txt", 0
        mov     [st_fs_id], eax
        jc      .cyr_bad_f
        mov     edi, [st_fs_buf]
        mov     ecx, ST_FS_BUF
        call    fs_read
        mov     esi, st_cyrillic
        mov     ecx, st_cyrillic_end - st_cyrillic
        call    st_fs_compare
        pushfd
        mov     eax, [st_fs_id]
        call    fs_close
        popfd
        jmp     .cyr_bad
.cyr_bad_f:
        or      esp, esp                ; ZF = 0: провал
.cyr_bad:
        ST_CHECK "Cyrillic long name shows as '?', file reads correctly"

        ; --- Пути: вложенность, «.», «..», относительные ---
        ST_FS_OPEN "/docs/deep/nested/end.txt", 0
        mov     [st_fs_id], eax
        jc      .nested_bad_f
        mov     edi, [st_fs_buf]
        mov     ecx, ST_FS_BUF
        call    fs_read
        mov     esi, st_end_txt
        mov     ecx, st_end_txt_end - st_end_txt
        call    st_fs_compare
        pushfd
        mov     eax, [st_fs_id]
        call    fs_close
        popfd
        jmp     .nested_bad
.nested_bad_f:
        or      esp, esp                ; ZF = 0: провал
.nested_bad:
        ST_CHECK "nested path /docs/deep/nested/end.txt"

        ST_FS_OPEN "/docs", 0
        mov     [st_fs_docs], eax
        mov     edi, st_fs_stat
        call    fs_info
        mov     ebx, [st_fs_stat + fs_stat.first_cluster]
        ST_FS_OPEN "/docs/./deep/..", 0
        jc      .dotdot_bad_f
        mov     [st_fs_id], eax
        mov     edi, st_fs_stat
        call    fs_info
        mov     eax, [st_fs_id]
        call    fs_close
        cmp     ebx, [st_fs_stat + fs_stat.first_cluster]
        jmp     .dotdot_bad
.dotdot_bad_f:
        or      esp, esp                ; ZF = 0: провал
.dotdot_bad:
        ST_CHECK "/docs/./deep/.. is /docs"
        ST_FS_OPEN "/docs/../..", 0
        jc      .up_bad_f
        mov     [st_fs_id], eax
        mov     edi, st_fs_stat
        call    fs_info
        mov     eax, [st_fs_id]
        call    fs_close
        cmp     dword [st_fs_stat + fs_stat.first_cluster], 0
        jmp     .up_bad
.up_bad_f:
        or      esp, esp                ; ZF = 0: провал
.up_bad:
        ST_CHECK "/docs/../.. is the root"
        ST_FS_OPEN "deep/nested/end.txt", [st_fs_docs]
        jc      .rel_bad_f
        mov     [st_fs_id], eax
        mov     edi, st_fs_stat
        call    fs_info
        mov     eax, [st_fs_id]
        call    fs_close
        cmp     dword [st_fs_stat + fs_stat.size], st_end_txt_end - st_end_txt
        jmp     .rel_bad
.rel_bad_f:
        or      esp, esp                ; ZF = 0: провал
.rel_bad:
        ST_CHECK "relative path from an open directory"

        ; --- Курсор каталога (WALK) на /docs ---
        mov     eax, [st_fs_docs]
        call    fs_dir_count
        cmp     ecx, 5
        ST_CHECK "/docs has 5 entries (with ..)"
        mov     eax, [st_fs_docs]
        mov     edi, st_fs_stat
        call    fs_dir_info
        ST_STR_EQ [st_fs_stat + fs_stat.name], ".."
        ST_CHECK "position 0 is .."
        xor     ebx, ebx                ; шагов вперёд
.fwd:
        mov     eax, [st_fs_docs]
        call    fs_dir_next
        jc      .fwd_end
        inc     ebx
        jmp     .fwd
.fwd_end:
        cmp     ebx, 4
        jne     .walk_bad
        mov     eax, [st_fs_docs]
        call    fs_dir_tell
        cmp     ecx, 4
        jne     .walk_bad
        xor     ebx, ebx
.back:
        mov     eax, [st_fs_docs]
        call    fs_dir_prev
        jc      .back_end
        inc     ebx
        jmp     .back
.back_end:
        cmp     ebx, 4
.walk_bad:
        ST_CHECK "next x4 then refuses at the end; prev x4 then refuses"
        mov     eax, [st_fs_docs]
        mov     ecx, 5
        call    fs_dir_seek
        setc    al
        cmp     al, 1
        ST_CHECK "fs_dir_seek past the end is refused"
        mov     eax, [st_fs_docs]
        mov     esi, st_name_deep
        call    fs_dir_find
        jc      .find_bad_f
        mov     eax, [st_fs_docs]
        call    fs_dir_tell             ; курсор там же
        mov     edx, ecx
        mov     eax, [st_fs_docs]
        mov     edi, st_fs_stat
        call    fs_dir_info
        cmp     byte [st_fs_stat + fs_stat.type], FS_TYPE_DIR
        jne     .find_bad
        ST_STR_EQ [st_fs_stat + fs_stat.name], "deep"
        jmp     .find_bad
.find_bad_f:
        or      esp, esp                ; ZF = 0: провал
.find_bad:
        ST_CHECK "fs_dir_find moves the cursor; fs_dir_info without opening"
        mov     eax, [st_fs_docs]
        call    fs_open_at
        jc      .at_bad_f
        mov     ebx, eax
        call    fs_dir_count
        pushfd
        mov     eax, ebx
        call    fs_close
        popfd
        jc      .at_bad_f
        cmp     ecx, 2                  ; «..» и nested
        jmp     .at_bad
.at_bad_f:
        or      esp, esp                ; ZF = 0: провал
.at_bad:
        ST_CHECK "fs_open_at opens the entry under the cursor"
        mov     eax, [st_fs_docs]
        call    fs_close

        ; --- Каталог в несколько кластеров ---
        ST_FS_OPEN "/MANY", 0
        mov     [st_fs_id], eax
        call    fs_dir_count
        cmp     ecx, MANY_FILES_EXPECTED + 1
        ST_CHECK "/MANY: 101 entries over several clusters"
        mov     eax, [st_fs_id]
        mov     ecx, MANY_FILES_EXPECTED
        call    fs_dir_seek
        mov     edi, st_fs_stat
        call    fs_dir_info
        ST_STR_EQ [st_fs_stat + fs_stat.name], "file number 100.txt"
        ST_CHECK "last entry is 'file number 100.txt'"
        mov     eax, [st_fs_id]
        call    fs_open_at
        mov     ebx, eax
        mov     edi, [st_fs_buf]
        mov     ecx, ST_FS_BUF
        call    fs_read
        mov     esi, st_many_100
        mov     ecx, st_many_100_end - st_many_100
        call    st_fs_compare
        pushfd
        mov     eax, ebx
        call    fs_close
        popfd
        ST_CHECK "and it contains 'file 100'"
        mov     eax, [st_fs_id]
        call    fs_close

        ; --- Ошибки ---
        ST_FS_OPEN "/nope.txt", 0
        cmp     eax, FS_E_NOTFOUND
        ST_CHECK "missing file: FS_E_NOTFOUND"
        ST_FS_OPEN "/HELLO.TXT/x", 0
        cmp     eax, FS_E_NOTDIR
        ST_CHECK "file used as a directory: FS_E_NOTDIR"
        mov     eax, [st_fs_root]
        mov     edi, [st_fs_buf]
        mov     ecx, 10
        call    fs_read
        cmp     eax, FS_E_ISDIR
        ST_CHECK "fs_read on a directory: FS_E_ISDIR"
        ST_FS_OPEN "/HELLO.TXT", 0
        mov     ebx, eax
        call    fs_dir_count
        cmp     eax, FS_E_NOTDIR
        pushfd
        mov     eax, ebx
        call    fs_close
        popfd
        ST_CHECK "directory call on a file: FS_E_NOTDIR"
        mov     eax, ebx                ; уже закрыт
        call    fs_close
        cmp     eax, FS_E_BADID
        ST_CHECK "closed FILE_ID is rejected"
        mov     eax, 0x12345
        mov     edi, st_fs_stat
        call    fs_info
        cmp     eax, FS_E_BADID
        ST_CHECK "made-up FILE_ID is rejected"
        ; Устаревший номер: ячейка отдана другому дескриптору
        call    fs_open_root
        mov     ebx, eax
        call    fs_close
        call    fs_open_root            ; занимает первую свободную —
        mov     esi, eax                ; ту же ячейку
        mov     eax, ebx
        xor     eax, esi
        test    eax, FS_SLOT_MASK
        jnz     .stale_bad              ; ячейка другая — тест не о том
        mov     eax, ebx
        mov     edi, st_fs_stat
        call    fs_info
        cmp     eax, FS_E_BADID
.stale_bad:
        pushfd
        mov     eax, esi
        call    fs_close
        popfd
        ST_CHECK "stale FILE_ID is rejected after its slot is reused"

        ; Осиротевшее длинное имя: короткая запись изменилась (так бывает
        ; после переименования системой без VFAT) — контрольная сумма не
        ; сходится, и имя должно стать коротким. Портим запись только в
        ; буфере сектора дескриптора, не на диске
        ST_FS_OPEN "/docs", 0
        mov     [st_fs_id], eax
        mov     esi, st_longname_q
        call    fs_dir_find             ; ECX = позиция
        call    fs_get                  ; EBX -> дескриптор каталога
        mov     edi, [ebx + fsh.index]
        mov     eax, [edi + ecx * 8]    ; короткая запись
        call    fs_raw                  ; ESI -> она же в буфере
        mov     byte [esi + 6], 'X'     ; ALONGF~1 -> ALONGFX1
        mov     eax, [st_fs_id]
        mov     edi, st_fs_stat
        call    fs_dir_info
        ST_STR_EQ [st_fs_stat + fs_stat.name], "ALONGFX1.TXT"
        pushfd
        mov     eax, [st_fs_id]
        call    fs_close
        popfd
        ST_CHECK "orphaned long name (checksum mismatch) falls back to the short name"

        ; --- Все дескрипторы ---
        xor     ebx, ebx
.grab:
        ST_FS_OPEN "/HELLO.TXT", 0
        jc      .grabbed
        mov     [st_event_ids + ebx * 4], eax
        inc     ebx
        cmp     ebx, FS_HANDLES
        jbe     .grab
.grabbed:
        mov     edx, eax                ; код отказа
        ; Корень теста ещё открыт; и fs_open по пути держит два
        ; дескриптора сразу (каталог и следующий элемент): последний
        ; свободный путём не занять
        mov     eax, FS_HANDLES - 2
        sub     eax, [st_fs_handles0]
        cmp     ebx, eax
        jne     .grab_bad
        cmp     edx, FS_E_NOHANDLES
.grab_bad:
        ST_CHECK "all handles can be taken, then FS_E_NOHANDLES"
.release:
        dec     ebx
        js      .released
        mov     eax, [st_event_ids + ebx * 4]
        call    fs_close
        jmp     .release
.released:
        mov     eax, [st_fs_root]
        call    fs_close
        mov     eax, [st_fs_handles0]
        cmp     eax, [fs_open_count]
        ST_CHECK "all handles are closed"
        mov     eax, [st_fs_buf]
        call    kfree
        call    kheap_check
        mov     eax, [st_fs_heap0]
        cmp     eax, [heap_stat_used_bytes]
        ST_CHECK "no heap memory leaked"
        ret

; ============================================================================
;  Тесты записи FAT16 (всё создаётся в /T13 и /T13FILE.TXT и удаляется)
; ============================================================================
ST_FSW_DIRFILES equ 25                  ; 25 * 3 записи > кластера (64)
ST_FSW_CHUNK    equ ST_FS_BUF       ; больше KERNEL.SYS

; ST_FSW_RM "путь" — удалить, ошибки не важны
%macro ST_FSW_RM 1
        [section .rodata]
%%p     db %1, 0
        __?SECT?__
        mov     esi, %%p
        xor     eax, eax
        call    fs_remove
%endmacro

; ST_FSW_CREATE "путь" — создать файл; FILE_ID в EAX
%macro ST_FSW_CREATE 1
        [section .rodata]
%%p     db %1, 0
        __?SECT?__
        mov     esi, %%p
        xor     eax, eax
        call    fs_create
%endmacro

; ST_FSW_NAME_CHECK "путь", "имя", "короткое" — создать, сверить имена,
; закрыть; ZF = 1 — всё совпало
%macro ST_FSW_NAME_CHECK 3
        ST_FSW_CREATE %1
        jc      %%bad
        mov     ebx, eax
        mov     edi, st_fs_stat
        call    fs_info
        mov     eax, ebx
        call    fs_close
        ST_STR_EQ [st_fs_stat + fs_stat.name], %2
        jne     %%done
        ST_STR_EQ [st_fs_stat + fs_stat.short], %3
        jmp     %%done
%%bad:
        or      esp, esp
%%done:
%endmacro

selftest_fsw:
        KPRINTF `Self-test: FAT16 writing\n`
        mov     byte [fsck_verbose], 0
        mov     byte [fsck_fix], 0
        call    st_fsw_cleanup          ; остатки прерванного прогона
        call    kheap_check
        mov     eax, [heap_stat_used_bytes]
        mov     [st_fs_heap0], eax
        call    fs_free_clusters
        mov     [st_fsw_free0], eax
        mov     ecx, ST_FSW_CHUNK
        call    kmalloc
        mov     [st_fs_buf], eax

        call    fs_check
        jc      .initial_bad_f
        cmp     dword [fsck_lost], 0
        jmp     .initial_bad
.initial_bad_f:
        or      esp, esp                ; ZF = 0: провал
.initial_bad:
        ST_CHECK "fs_check: the volume is clean before the tests"

        ; --- fs_check ловит порчу: HELLO.TXT -> кластер readme.md ---
        ST_FS_OPEN "/HELLO.TXT", 0
        mov     ebx, eax
        mov     edi, st_fs_stat
        call    fs_info
        mov     eax, [st_fs_stat + fs_stat.first_cluster]
        mov     [st_fsw_c1], eax
        mov     eax, ebx
        call    fs_close
        ST_FS_OPEN "/docs/readme.md", 0
        mov     ebx, eax
        mov     edi, st_fs_stat
        call    fs_info
        mov     edx, [st_fs_stat + fs_stat.first_cluster]
        mov     eax, ebx
        call    fs_close
        mov     esi, [st_fsw_c1]
        mov     edi, [fs_fat]
        mov     cx, [edi + esi * 2]     ; было: конец цепочки
        mov     [edi + esi * 2], dx     ; только в памяти, без fat_set
        call    fs_check
        setc    al
        mov     [edi + esi * 2], cx     ; вернуть
        cmp     al, 1
        ST_CHECK "fs_check detects a cross-link and a wrong chain length"

        ; --- Потерянный кластер: занят в FAT, ничей ---
        call    fat_alloc
        call    fat_flush
        call    fs_check
        cmp     dword [fsck_lost], 1
        ST_CHECK "fs_check counts a lost cluster"
        mov     byte [fsck_fix], 1
        call    fs_check
        mov     byte [fsck_fix], 0
        call    fs_check
        jc      .fix_bad_f
        cmp     dword [fsck_lost], 0
        jmp     .fix_bad
.fix_bad_f:
        or      esp, esp                ; ZF = 0: провал
.fix_bad:
        ST_CHECK "fs_check fix frees it"

        ; --- Создание файла ---
        ST_FSW_CREATE "/T13FILE.TXT"
        mov     [st_fs_id], eax
        jc      .create_bad_f
        mov     edi, st_fs_stat
        call    fs_info
        cmp     dword [st_fs_stat + fs_stat.size], 0
        jne     .create_bad
        cmp     dword [st_fs_stat + fs_stat.first_cluster], 0
        jne     .create_bad
        ST_STR_EQ [st_fs_stat + fs_stat.name], "T13FILE.TXT"
        jmp     .create_bad
.create_bad_f:
        or      esp, esp                ; ZF = 0: провал
.create_bad:
        ST_CHECK "fs_create: empty file without clusters, 8.3 name"
        mov     ax, [st_fs_stat + fs_stat.cdate]
        xor     edx, edx
        call    fs_date_decode
        cmp     ecx, 2024
        setae   al
        cmp     al, 1
        ST_CHECK "creation date comes from the RTC"
        ST_FSW_CREATE "/t13file.txt"
        cmp     eax, FS_E_EXISTS
        ST_CHECK "creating it again (any case): FS_E_EXISTS"

        ; --- Запись и чтение ---
        mov     eax, [st_fs_id]
        mov     esi, st_fsw_digits
        mov     ecx, 10
        call    fs_write
        jc      .w_bad_f
        cmp     eax, 10
        jmp     .w_bad
.w_bad_f:
        or      esp, esp                ; ZF = 0: провал
.w_bad:
        ST_CHECK "fs_write returns the number of bytes written"
        mov     eax, [st_fs_id]
        xor     edx, edx
        call    fs_seek
        mov     edi, [st_fs_buf]
        mov     ecx, 100
        call    fs_read
        mov     esi, st_fsw_digits
        mov     ecx, 10
        call    st_fs_compare
        ST_CHECK "the same handle reads it back"
        mov     eax, [st_fs_id]
        call    fs_close
        ST_FS_OPEN "/T13FILE.TXT", 0
        mov     [st_fs_id], eax
        mov     edi, [st_fs_buf]
        mov     ecx, 100
        call    fs_read
        mov     esi, st_fsw_digits
        mov     ecx, 10
        call    st_fs_compare
        ST_CHECK "after close and reopen: size and data are on disk"
        mov     eax, [st_fs_id]
        call    fs_close

        ; --- Большой файл в подкаталоге: ядро кусками по 777 байт ---
        ST_FS_OPEN "/T13", 0            ; (его ещё нет)
        cmp     eax, FS_E_NOTFOUND
        jne     .mkdir_bad
        mov     esi, st_fsw_dir
        xor     eax, eax
        call    fs_mkdir
        jc      .mkdir_bad_f
        ST_FS_OPEN "/T13", 0
        jc      .mkdir_bad_f
        mov     ebx, eax
        call    fs_dir_count
        push    ecx
        mov     edi, st_fs_stat
        mov     eax, ebx
        call    fs_dir_info             ; позиция 0
        mov     eax, ebx
        call    fs_close
        pop     ecx
        cmp     ecx, 1
        jne     .mkdir_bad
        ST_STR_EQ [st_fs_stat + fs_stat.name], ".."
        jne     .mkdir_bad
        cmp     dword [st_fs_stat + fs_stat.first_cluster], 0 ; родитель — корень
        jmp     .mkdir_bad
.mkdir_bad_f:
        or      esp, esp                ; ZF = 0: провал
.mkdir_bad:
        ST_CHECK "fs_mkdir: new directory holds only .. pointing to its parent"
        mov     esi, st_fsw_dir
        xor     eax, eax
        call    fs_mkdir
        cmp     eax, FS_E_EXISTS
        ST_CHECK "fs_mkdir again: FS_E_EXISTS"

        ST_FSW_CREATE "/T13/big.bin"
        mov     [st_fs_id], eax
        mov     esi, KERNEL_LOAD_ADDR
        mov     edx, image_end - KERNEL_LOAD_ADDR
.big:
        mov     ecx, 777
        cmp     ecx, edx
        jbe     .big_write
        mov     ecx, edx
.big_write:
        mov     eax, [st_fs_id]
        call    fs_write
        jc      .big_done
        add     esi, eax
        sub     edx, eax
        jnz     .big
.big_done:
        mov     eax, [st_fs_id]
        call    fs_close
        ST_FS_OPEN "/T13/big.bin", 0
        mov     [st_fs_id], eax
        mov     edi, [st_fs_buf]
        mov     ecx, ST_FSW_CHUNK
        call    fs_read
        mov     esi, KERNEL_LOAD_ADDR
        mov     ecx, image_end - KERNEL_LOAD_ADDR
        call    st_fs_compare
        ST_CHECK "multi-cluster file written in 777-byte pieces reads back"
        call    fs_check
        setnc   al
        cmp     al, 1
        ST_CHECK "fs_check: chain length matches the new size"

        ; --- Перезапись середины: размер не меняется ---
        mov     eax, [st_fs_id]
        mov     edx, ST_FSW_PATCH_AT
        call    fs_seek
        mov     edi, [st_fs_buf]        ; образец 0xA5
        mov     al, 0xA5
        mov     ecx, ST_FSW_PATCH_LEN
        rep     stosb
        mov     eax, [st_fs_id]
        mov     esi, [st_fs_buf]
        mov     ecx, ST_FSW_PATCH_LEN
        call    fs_write
        mov     eax, [st_fs_id]
        xor     edx, edx
        call    fs_seek
        mov     edi, [st_fs_buf]
        mov     ecx, ST_FSW_CHUNK
        call    fs_read
        cmp     eax, image_end - KERNEL_LOAD_ADDR
        jne     .patch_bad
        mov     esi, KERNEL_LOAD_ADDR   ; до заплатки — ядро
        mov     edi, [st_fs_buf]
        mov     ecx, ST_FSW_PATCH_AT
        repe    cmpsb
        jne     .patch_bad
        mov     al, 0xA5                ; заплатка
        mov     ecx, ST_FSW_PATCH_LEN
        repe    scasb
        jne     .patch_bad
        add     esi, ST_FSW_PATCH_LEN   ; после — снова ядро
        mov     ecx, image_end - KERNEL_LOAD_ADDR - ST_FSW_PATCH_AT - ST_FSW_PATCH_LEN
        repe    cmpsb
.patch_bad:
        ST_CHECK "overwriting the middle changes only those bytes"

        ; --- Усечение ---
        call    fs_free_clusters
        mov     ebx, eax
        mov     eax, [st_fs_id]
        mov     edx, ST_FSW_TRUNC
        call    fs_seek
        call    fs_truncate
        mov     edi, st_fs_stat
        call    fs_info
        cmp     dword [st_fs_stat + fs_stat.size], ST_FSW_TRUNC
        jne     .trunc_bad
        call    fs_free_clusters        ; освободилось столько кластеров
        sub     eax, ebx
        mov     ecx, eax
        mov     eax, image_end - KERNEL_LOAD_ADDR + 2047
        shr     eax, 11
        sub     eax, (ST_FSW_TRUNC + 2047) >> 11
        cmp     ecx, eax
.trunc_bad:
        ST_CHECK "fs_truncate: new size, clusters past it are freed"
        call    fs_check
        jc      .trunc_check_bad_f
        cmp     dword [fsck_lost], 0
        jmp     .trunc_check_bad
.trunc_check_bad_f:
        or      esp, esp                ; ZF = 0: провал
.trunc_check_bad:
        ST_CHECK "fs_check after truncation: clean, nothing lost"
        mov     eax, [st_fs_id]
        call    fs_close

        ; --- Диск полон: писать, пока пишется ---
        ST_FSW_CREATE "/T13/fill.bin"
        mov     [st_fs_id], eax
        xor     ebx, ebx                ; записано
.fill:
        mov     eax, [st_fs_id]
        mov     esi, [st_fs_buf]
        mov     ecx, ST_FSW_CHUNK
        call    fs_write
        jc      .filled
        add     ebx, eax
        cmp     eax, ST_FSW_CHUNK
        je      .fill
        mov     eax, [st_fs_id]         ; короткая запись — следующая
        mov     ecx, 1                  ; должна сказать «диск полон»
        call    fs_write
.filled:
        cmp     eax, FS_E_DISKFULL
        jne     .full_bad
        call    fs_free_clusters
        test    eax, eax
.full_bad:
        ST_CHECK "disk full: short write, then FS_E_DISKFULL, 0 clusters free"
        mov     edi, st_fs_stat
        mov     eax, [st_fs_id]
        call    fs_info
        cmp     [st_fs_stat + fs_stat.size], ebx
        ST_CHECK "file size = bytes actually written"
        mov     esi, st_fsw_mkdir_full
        xor     eax, eax
        call    fs_mkdir
        cmp     eax, FS_E_DISKFULL
        ST_CHECK "fs_mkdir on a full disk: FS_E_DISKFULL"
        mov     eax, [st_fs_id]
        call    fs_close
        call    fs_check
        setnc   al
        cmp     al, 1
        ST_CHECK "fs_check on a full disk: consistent"
        ; Удалить сразу: свободные кластеры теперь заполнены данными,
        ; и каталог, который вырастет дальше, обязан обнулять новый
        ; кластер — иначе мусор станет «записями»
        ST_FSW_RM "/T13/fill.bin"

        ; --- Имена ---
        ST_FSW_NAME_CHECK "/T13/A new long name.txt", "A new long name.txt", "ANEWLO~1.TXT"
        ST_CHECK "long name gets the short name ANEWLO~1.TXT"
        ST_FSW_NAME_CHECK "/T13/A new long name 2.txt", "A new long name 2.txt", "ANEWLO~2.TXT"
        ST_CHECK "the next one with the same start gets ~2"
        ST_FSW_NAME_CHECK "/T13/lower.md", "lower.md", "LOWER.MD"
        ST_CHECK "lowercase 8.3 name: short name + NT flags, no long name"
        ST_FSW_NAME_CHECK "/T13/MiXed.Txt", "MiXed.Txt", "MIXED~1.TXT"
        ST_CHECK "mixed case needs a long name"
        ST_FSW_NAME_CHECK "/T13/.profile", ".profile", "PROFIL~1"
        ST_CHECK "name starting with a dot: long name, short PROFIL~1"
        xor     ebx, ebx
.badname:
        mov     esi, [st_fsw_badnames + ebx * 4]
        test    esi, esi
        jz      .badnames_ok
        xor     eax, eax
        call    fs_create
        jnc     .badnames_bad
        cmp     eax, FS_E_BADNAME
        jne     .badnames_bad
        inc     ebx
        jmp     .badname
.badnames_ok:
        cmp     eax, eax
        jmp     .badnames_done
.badnames_bad:
        or      esp, esp
.badnames_done:
        ST_CHECK "invalid names are refused (: ? * trailing dot, too long)"

        ; --- Каталог растёт: 25 файлов с длинными именами в /T13/sub ---
        mov     esi, st_fsw_sub
        xor     eax, eax
        call    fs_mkdir
        ST_FS_OPEN "/T13/sub", 0
        mov     [st_fs_docs], eax       ; открытый каталог должен видеть
        xor     ebx, ebx                ; новые файлы
.many:
        call    st_fsw_many_name        ; EBX -> «/T13/sub/entry number N»
        xor     eax, eax
        call    fs_create
        jc      .many_bad
        call    fs_close
        inc     ebx
        cmp     ebx, ST_FSW_DIRFILES
        jb      .many
        mov     eax, [st_fs_docs]
        call    fs_dir_count
        cmp     ecx, ST_FSW_DIRFILES + 1
        jmp     .many_done
.many_bad:
        or      esp, esp
.many_done:
        ST_CHECK "directory grows past one cluster; open handle sees all files"
        call    fs_check
        setnc   al
        cmp     al, 1
        ST_CHECK "fs_check: grown directory is consistent"

        ; --- Удаление ---
        mov     eax, [st_fs_docs]       ; открытый каталог — FS_E_BUSY
        call    fs_close                ; раньше, чем «не пуст»; закрыть
        mov     esi, st_fsw_sub
        xor     eax, eax
        call    fs_remove
        cmp     eax, FS_E_NOTEMPTY
        ST_CHECK "removing a non-empty directory: FS_E_NOTEMPTY"
        ST_FS_OPEN "/T13/sub", 0        ; и снова открыть: он должен
        mov     [st_fs_docs], eax       ; увидеть удаление файлов
        xor     ebx, ebx
        call    st_fsw_many_name
        xor     eax, eax
        call    fs_open                 ; держим файл открытым
        mov     edi, eax
        xor     eax, eax
        call    fs_remove
        cmp     eax, FS_E_BUSY
        pushfd
        mov     eax, edi
        call    fs_close
        popfd
        ST_CHECK "removing an open file: FS_E_BUSY"
        xor     ebx, ebx
        xor     edx, edx                ; ошибок
.unmany:
        call    st_fsw_many_name
        xor     eax, eax
        call    fs_remove
        adc     edx, 0
        inc     ebx
        cmp     ebx, ST_FSW_DIRFILES
        jb      .unmany
        mov     eax, [st_fs_docs]
        call    fs_dir_count
        test    edx, edx
        jnz     .unmany_bad
        cmp     ecx, 1                  ; осталось «..»
.unmany_bad:
        ST_CHECK "all files removed; the open directory sees it"
        ; Сырые записи: живы только «.» и «..» — записи длинных имён
        ; удалены вместе с короткими
        mov     eax, [st_fs_docs]
        call    fs_get
        xor     ecx, ecx                ; номер записи
        xor     edx, edx                ; живых
.raw:
        mov     eax, ecx
        call    fs_raw
        jc      .raw_done
        mov     al, [esi]
        cmp     al, DIR_END_MARK
        je      .raw_done
        cmp     al, DIR_DELETED_MARK
        je      .raw_next
        inc     edx
.raw_next:
        inc     ecx
        jmp     .raw
.raw_done:
        cmp     edx, 2
        ST_CHECK "no live entries left except . and .. (long names removed too)"
        mov     esi, st_fsw_sub
        xor     eax, eax
        call    fs_remove
        cmp     eax, FS_E_BUSY          ; он же открыт у нас
        ST_CHECK "removing an open directory: FS_E_BUSY"
        mov     eax, [st_fs_docs]
        call    fs_close
        mov     esi, st_fsw_sub
        xor     eax, eax
        call    fs_remove
        setnc   al
        cmp     al, 1
        ST_CHECK "empty closed directory is removed"
        ST_FS_OPEN "/T13/..", 0         ; «..» удалять нельзя
        call    fs_close
        mov     esi, st_fsw_dotdot
        xor     eax, eax
        call    fs_remove
        cmp     eax, FS_E_DENIED
        ST_CHECK "removing .. is denied"

        ; --- Два дескриптора одного файла ---
        ST_FS_OPEN "/T13FILE.TXT", 0
        mov     [st_fs_id], eax
        ST_FS_OPEN "/T13FILE.TXT", 0
        mov     ebx, eax
        mov     edi, [st_fs_buf]        ; второй прочитал — сектор в его
        mov     ecx, 100                ; буфере
        call    fs_read
        mov     eax, [st_fs_id]
        mov     edx, 10
        call    fs_seek
        mov     esi, st_fsw_digits
        mov     ecx, 10
        call    fs_write                ; первый дописал
        mov     eax, ebx
        mov     edi, st_fs_stat
        call    fs_info
        cmp     dword [st_fs_stat + fs_stat.size], 20
        jne     .two_bad
        mov     eax, ebx
        xor     edx, edx
        call    fs_seek
        mov     edi, [st_fs_buf]
        mov     ecx, 100
        call    fs_read
        cmp     eax, 20
        jne     .two_bad
        mov     esi, st_fsw_digits
        mov     edi, [st_fs_buf]
        add     edi, 10
        mov     ecx, 10
        repe    cmpsb
.two_bad:
        ST_CHECK "second handle sees the new size and the new data"
        mov     eax, ebx
        call    fs_close
        mov     eax, [st_fs_id]
        call    fs_close

        ; --- Уборка: всё удалить, том как был ---
        call    st_fsw_cleanup
        call    fs_free_clusters
        cmp     eax, [st_fsw_free0]
        ST_CHECK "after removing everything free space is as before"
        call    fs_check
        jc      .final_bad_f
        cmp     dword [fsck_lost], 0
        jmp     .final_bad
.final_bad_f:
        or      esp, esp                ; ZF = 0: провал
.final_bad:
        ST_CHECK "fs_check: clean at the end (both FAT copies on disk match)"
        mov     eax, [st_fs_buf]
        call    kfree
        call    kheap_check
        mov     eax, [st_fs_heap0]
        cmp     eax, [heap_stat_used_bytes]
        ST_CHECK "no heap memory leaked by writing"
        ret

; st_fsw_cleanup: удалить всё, что создают тесты записи
st_fsw_cleanup:
        pushad
        xor     ebx, ebx
.many:
        call    st_fsw_many_name
        xor     eax, eax
        call    fs_remove
        inc     ebx
        cmp     ebx, ST_FSW_DIRFILES
        jb      .many
        ST_FSW_RM "/T13/sub"
        ST_FSW_RM "/T13/big.bin"
        ST_FSW_RM "/T13/fill.bin"
        ST_FSW_RM "/T13/A new long name.txt"
        ST_FSW_RM "/T13/A new long name 2.txt"
        ST_FSW_RM "/T13/lower.md"
        ST_FSW_RM "/T13/MiXed.Txt"
        ST_FSW_RM "/T13/.profile"
        ST_FSW_RM "/T13"
        ST_FSW_RM "/T13FILE.TXT"
        ST_FSW_RM "/FULLDIR"
        popad
        ret

; st_fsw_many_name: EBX = номер -> ESI -> «/T13/sub/entry number N»
st_fsw_many_name:
        push    eax
        push    edi
        mov     edi, st_fsw_name_buf
        mov     esi, st_fsw_many_prefix
.copy:
        lodsb
        stosb
        test    al, al
        jnz     .copy
        dec     edi
        mov     eax, ebx                ; номер: две цифры
        aam                             ; AH = десятки, AL = единицы
        add     ax, '00'
        xchg    al, ah
        stosw
        mov     byte [edi], 0
        mov     esi, st_fsw_name_buf
        pop     edi
        pop     eax
        ret

; st_fs_compare: EAX = прочитано (CF от fs_read), EDI -> прочитанное,
; ESI -> ожидаемое, ECX = его длина. ZF = 1 — совпало и длина та же
st_fs_compare:
        jc      .bad
        cmp     eax, ecx
        jne     .done
        push    edi
        repe    cmpsb
        pop     edi
.done:
        ret
.bad:
        or      esp, esp
        ret

; st_heap_balance: EBP = свободных кадров в начале теста. ZF = 1 — PMM
; отдал куче (или получил от неё) ровно столько кадров, на сколько
; страниц куча выросла (сжалась) с начала теста
st_heap_balance:
        push    eax
        push    edx
        mov     eax, [heap_end]
        sub     eax, [st_heap_end0]
        sar     eax, PAGE_SHIFT
        mov     edx, ebp
        sub     edx, [pmm_free_count]
        cmp     edx, eax
        pop     edx
        pop     eax
        ret

; st_heap_ptr_ok: EAX = адрес. ZF = 1 — кратен 8 и внутри кучи
st_heap_ptr_ok:
        test    eax, HEAP_ALIGN - 1
        jnz     .done
        cmp     eax, KHEAP_START + HEAP_HEADER
        jb      .bad
        cmp     eax, [heap_end]
        jae     .bad
        cmp     eax, eax
        ret
.bad:
        or      esp, esp
.done:
        ret

; st_heap_rejected: EAX = адрес. ZF = 1 — kheap_check_ptr его отверг
st_heap_rejected:
        push    esi
        call    kheap_check_ptr
        setc    al
        cmp     al, 1
        pop     esi
        ret

; st_vmm_identity: EAX = адрес. ZF = 1 — отображён в тот же физический
st_vmm_identity:
        push    ebx
        push    ecx
        push    edx
        mov     ebx, [kernel_page_dir]
        call    vmm_translate
        jc      .bad
        cmp     edx, eax
        jmp     .done
.bad:
        or      esp, esp
.done:
        pop     edx
        pop     ecx
        pop     ebx
        ret

; st_handler_pf: страничная ошибка в тесте — запомнить CR2 и код ошибки,
; пропустить 2-байтную команду
st_handler_pf:
        inc     dword [st_fault_count]
        mov     eax, cr2
        mov     [st_last_cr2], eax
        mov     eax, [ebx + int_frame.error]
        mov     [st_last_error], eax
        add     dword [ebx + int_frame.eip], 2
        ret

; st_pmm_page_ok: EAX = адрес. ZF = 1 — страница выровнена, лежит за
; ядром и картой и внутри описанной памяти
st_pmm_page_ok:
        push    eax
        test    eax, PAGE_SIZE - 1
        jnz     .done
        shr     eax, PAGE_SHIFT
        cmp     eax, [pmm_first_frame]
        jb      .bad
        cmp     eax, [pmm_total_frames]
        jae     .bad
        cmp     eax, eax
        jmp     .done
.bad:
        or      esp, esp
.done:
        pop     eax
        ret

; st_pmm_rejected: EAX = адрес. ZF = 1 — pmm_check_free его отверг
st_pmm_rejected:
        push    esi
        call    pmm_check_free
        setc    al
        cmp     al, 1
        pop     esi
        ret

; st_pmm_hint_ok: ZF = 1 — все слова карты до подсказки полные
st_pmm_hint_ok:
        pushad
        mov     edi, [pmm_bitmap]
        mov     ecx, [pmm_hint]
        cmp     ecx, [pmm_bitmap_dwords]
        ja      .bad
        or      eax, -1
        jecxz   .ok
        repe    scasd
        jne     .bad
.ok:
        cmp     eax, eax
        popad
        ret
.bad:
        or      esp, esp
        popad
        ret

; ----------------------------------------------------------------------------
;  selftest_result — засчитать проверку
;  Вход: ZF = 1 — успех, ESI -> описание
; ----------------------------------------------------------------------------
selftest_result:
        jnz     .failed
        inc     dword [selftest_passed]
        ret
.failed:
        inc     dword [selftest_failed]
        pushad
        mov     al, ATTR(COLOR_LIGHT_RED, COLOR_BLACK)
        call    con_set_attr
        KPRINTF `  FAIL: %s\n`, esi
        mov     al, ATTR_DEFAULT
        call    con_set_attr
        popad
        ret

; ----------------------------------------------------------------------------
;  selftest_check — сравнить selftest_buf с ожидаемой строкой
;  Вход: EDX -> формат (для сообщения), EDI -> ожидаемая строка
; ----------------------------------------------------------------------------
selftest_check:
        pushad
        mov     esi, selftest_buf
        call    kstrcmp
        jnz     .failed
        inc     dword [selftest_passed]
        popad
        ret
.failed:
        inc     dword [selftest_failed]
        mov     al, ATTR(COLOR_LIGHT_RED, COLOR_BLACK)
        call    con_set_attr
        KPRINTF `  FAIL: format "%s" gave "%s", expected "%s"\n`, \
                edx, selftest_buf, edi
        mov     al, ATTR_DEFAULT
        call    con_set_attr
        popad
        ret

; ----------------------------------------------------------------------------
;  selftest_exit — сообщить итог QEMU и завершить его
;  Вход: EAX = число неудачных тестов
;  На реальной машине (или в QEMU без isa-debug-exit) запись в порт
;  ни к чему не приводит, и подпрограмма просто возвращается.
; ----------------------------------------------------------------------------
selftest_exit:
        push    eax
        test    eax, eax
        mov     al, QEMU_EXIT_SUCCESS
        jz      .out
        mov     al, QEMU_EXIT_FAILURE
.out:
        out     QEMU_EXIT_PORT, al
        pop     eax
        ret

        section .rodata
; Ожидаемое содержимое — прямо из тестовых файлов: разойтись не могут
st_hello        incbin "files/HELLO.TXT"
st_hello_end:
st_longname     incbin "files/docs/A long file name.txt"
st_longname_end:
st_cyrillic     incbin "files/docs/Привет мир.txt"
st_cyrillic_end:
st_end_txt      incbin "files/docs/deep/nested/end.txt"
st_end_txt_end:
st_many_100     db 'file 100', 10           ; как в Makefile: printf 'file %s\n'
st_many_100_end:
st_name_deep    db 'deep', 0
st_fsw_digits   db '0123456789'
st_fsw_dir      db '/T13', 0
st_fsw_sub      db '/T13/sub', 0
st_fsw_dotdot   db '/T13/..', 0
st_fsw_mkdir_full db '/FULLDIR', 0
st_fsw_many_prefix db '/T13/sub/entry number ', 0
st_fsw_bad1     db '/T13/a:b', 0
st_fsw_bad2     db '/T13/what?', 0
st_fsw_bad3     db '/T13/star*', 0
st_fsw_bad4     db '/T13/dot.', 0
st_fsw_bad5     db '/T13/', 0
st_fsw_bad6     db '/T13/', 'x' * 0
                times 256 db 'x'
                db 0
        align   4
st_fsw_badnames dd st_fsw_bad1, st_fsw_bad2, st_fsw_bad3, st_fsw_bad4
                dd st_fsw_bad5, st_fsw_bad6, 0
st_longname_q   db 'A long file name.txt', 0
        align   4
st_fs_root_names dd st_n_hello, st_n_docs, st_n_many, st_n_loader, st_n_kernel, 0
st_n_hello      db 'hello.txt', 0
st_n_docs       db 'DOCS', 0
st_n_many       db 'many', 0
st_n_loader     db 'LOADER.SYS', 0
st_n_kernel     db 'kernel.sys', 0

        section .bss
        alignb  4
selftest_passed resd 1
selftest_failed resd 1
selftest_buf    resb SELFTEST_BUF_SIZE
st_last_vector  resd 1
st_last_error   resd 1
st_fault_count  resd 1
st_last_cr2     resd 1
st_heap_end0    resd 1
st_event_ids    resd EVENT_SLOTS
st_ata_buf      resd 1
st_ata_ev1      resd 1
st_ata_ev2      resd 1
st_ata_count    resd 1
st_fs_buf       resd 1
st_fs_id        resd 1
st_fs_root      resd 1
st_fs_docs      resd 1
st_fs_handles0  resd 1
st_fs_heap0     resd 1
st_fs_stat      resb fs_stat_size
st_fsw_free0    resd 1
st_fsw_c1       resd 1
st_fsw_name_buf resb 64
st_pmm_bad      resd 1
st_pmm_sum      resd 1
st_saved_locks  resb 1

        section .text
