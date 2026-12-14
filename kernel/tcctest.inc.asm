; ============================================================================
;  AsmOS
;  kernel/tcctest.inc.asm — самопроверка TCC внутри AsmOS (шаг 30)
;
;  Компилятор — /BIN/TCC.EXE, заголовки — /TCC/INCLUDE, библиотеки —
;  /TCC/LIB, исходники — /SRC. Ядро запускает tcc как обычную программу,
;  потом — то, что он собрал, и сверяет коды возврата. ctest, собранный
;  внутри AsmOS, проверяет и компилятор (проверки libc в коде от TCC; с шага 32 их 82),
;  и libc, собранную TCC.
;  Подключается после argtest.inc.asm (макрос ST_RUN_ARGS).
; ============================================================================

selftest_tcc:
        KPRINTF `Self-test: TCC inside AsmOS\n`
        ST_RUN_ARGS "tcc", 0, "-v"
        ; Два одинаковых круга; память сверяется на втором. На первом куча
        ; ядра растёт под самые большие файлы программ (TCC.EXE, ctest) и
        ; остаётся такой — это не утечка
        call    st_tcc_round
        mov     eax, [pmm_free_count]
        mov     [st_tcc_free0], eax
        call    st_tcc_round
        mov     eax, [pmm_free_count]
        cmp     eax, [st_tcc_free0]
        ST_CHECK "tcc and its programs, second round: all pages returned"
        ret

; Круг: собрать и запустить hello, получить ошибку на bad.c, собрать и
; запустить ctest, удалить собранное
st_tcc_round:
        ST_RUN_ARGS "tcc", 0, "-o /T30A.EXE /SRC/hello.c"
        ST_RUN_ARGS "/T30A.EXE", 7, "AsmOS"
        ST_RUN_ARGS "tcc", 1, "-o /T30B.EXE /SRC/bad.c"   ; ошибка в исходнике
        ST_FS_OPEN "/T30B.EXE", 0
        cmp     eax, FS_E_NOTFOUND
        ST_CHECK "tcc: no output file after a compile error"
        mov     eax, [timer_ticks]
        mov     [st_tcc_t0], eax
        ST_RUN_ARGS "tcc", 0, "-o /T30C.EXE /SRC/ctest.c"
        mov     eax, [timer_ticks]
        sub     eax, [st_tcc_t0]
        imul    eax, 10
        KPRINTF `tcc: ctest.c compiled in %u ms\n`, eax
        ST_RUN_ARGS "/T30C.EXE", 0, `one "two three" \\"q`
        ST_FSW_RM "/T30A.EXE"
        ST_FSW_RM "/T30C.EXE"
        ret

        section .bss
        alignb  4
st_tcc_free0    resd 1
st_tcc_t0       resd 1

        section .text
