; ============================================================================
;  AsmOS
;  kernel/ctest.inc.asm — самопроверка программ на Си (шаг 29, make test)
;
;  Программы на Си лежат только на диске (/BIN/*.EXE, собраны gcc). Ядро
;  запускает их и проверяет коды возврата: ctest сам проверяет libc
;  (строки, printf, числа, 64-битное деление, malloc, qsort, setjmp,
;  файлы, время, system) и аргументы, которые ему переданы.
;  Подключается после argtest.inc.asm (макрос ST_RUN_ARGS).
; ============================================================================

selftest_c:
        KPRINTF `Self-test: C programs\n`
        ; Первый запуск: файл читается в кучу ядра, и куча может вырасти
        ; (выросшую она держит) — память считаем после него
        ST_RUN_ARGS "ctest", 1, ``              ; без аргументов — проверка 1
        mov     eax, [pmm_free_count]
        mov     [st_c_free0], eax
        ST_RUN_ARGS "chello", 2, `one "two three"`
        ST_RUN_ARGS "ctest", 0, `one "two three" \\"q`
        mov     eax, [pmm_free_count]
        cmp     eax, [st_c_free0]
        ST_CHECK "C programs: all pages returned"
        ret

        section .bss
        alignb  4
st_c_free0      resd 1

        section .text
