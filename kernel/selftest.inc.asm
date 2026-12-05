; ============================================================================
;  AsmOS
;  kernel/selftest.inc.asm — самопроверка ядра (только с -DSELFTEST)
;
;  Набор тестов, которые ядро выполняет само при старте, если собрано
;  с ключом -DSELFTEST (make test). Сейчас проверяется форматированный
;  вывод: каждый тест вызывает ksprintf и сравнивает результат с
;  ожидаемой строкой.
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
;  selftest — выполнить все тесты
;  Выход: EAX = число неудачных тестов
; ----------------------------------------------------------------------------
selftest:
        mov     dword [selftest_passed], 0
        mov     dword [selftest_failed], 0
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

        KPRINTF `kprintf: %u passed, %u failed\n`, \
                dword [selftest_passed], dword [selftest_failed]
        mov     eax, [selftest_failed]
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

        section .text
