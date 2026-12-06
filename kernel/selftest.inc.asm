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
;      защита кода ядра от записи.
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
        jb      .sleep_bad
        cmp     eax, 6
        ja      .sleep_bad
        cmp     eax, eax                ; ZF = 1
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
        jb      .us_bad
        cmp     eax, 31000
        ja      .us_bad
        cmp     eax, eax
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

selftest_pmm:
        KPRINTF `Self-test: physical memory\n`
        mov     ebp, [pmm_free_count]   ; EBP = исходное число свободных

        ; --- Устройство карты ---
        mov     eax, [pmm_bitmap]
        test    eax, PAGE_SIZE - 1
        jnz     .layout_bad
        cmp     eax, bss_end
        jb      .layout_bad
        mov     eax, [pmm_first_frame]
        shl     eax, PAGE_SHIFT
        cmp     eax, [pmm_bitmap_end]
        jb      .layout_bad
        cmp     ebp, 0
        je      .layout_bad
        cmp     eax, eax
.layout_bad:
        ST_CHECK "bitmap is page-aligned, after the kernel; memory is free"

        ; --- Одна страница ---
        call    pmm_alloc_page
        mov     ebx, eax                ; EBX = A
        jc      .one_bad
        call    st_pmm_page_ok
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
        jc      .unmap_bad
        cmp     edx, edi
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
        xor     edx, edx
        mov     eax, EXC_PF
        call    int_set_handler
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

        section .bss
        alignb  4
selftest_passed resd 1
selftest_failed resd 1
selftest_buf    resb SELFTEST_BUF_SIZE
st_last_vector  resd 1
st_last_error   resd 1
st_fault_count  resd 1
st_last_cr2     resd 1
st_pmm_bad      resd 1
st_pmm_sum      resd 1
st_saved_locks  resb 1

        section .text
