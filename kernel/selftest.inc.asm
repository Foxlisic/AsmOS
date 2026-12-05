; ============================================================================
;  AsmOS
;  kernel/selftest.inc.asm — самопроверка ядра (только с -DSELFTEST)
;
;  Набор тестов, которые ядро выполняет само при старте, если собрано
;  с ключом -DSELFTEST (make test):
;    - форматированный вывод: ksprintf сравнивается с ожидаемой строкой;
;    - прерывания: обработчики вызываются, видят и меняют регистры
;      прерванного кода, исключения перехватываются, таймер тикает.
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

        section .text
