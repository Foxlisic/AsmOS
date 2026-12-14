; ============================================================================
;  AsmOS
;  kernel/fputest.inc.asm — самопроверка сопроцессора (шаг 27, make test)
;
;  Подключается после proctest.inc.asm и пользуется его макросами
;  (ST_CHECK, ST_RUN, ST_SPAWN) и подпрограммами.
; ============================================================================

; ST_FPU_DELTA счётчик, было, "что" — счётчик вырос (было — в памяти)
; не меньше чем на EDX? Результат — в ZF для ST_CHECK
%macro ST_FPU_GREW 3
        mov     eax, [%1]
        sub     eax, [%2]
        cmp     eax, edx
        setae   al
        cmp     al, 1
        ST_CHECK %3
%endmacro

selftest_fpu:
        KPRINTF `Self-test: FPU\n`

        ; --- Сопроцессор найден, CR0 настроен ---
        cmp     byte [fpu_present], 1
        ST_CHECK "FPU detected (QEMU always has one)"
        mov     eax, cr0
        and     eax, CR0_EM | CR0_MP | CR0_TS | CR0_NE_486
        cmp     eax, CR0_MP | CR0_TS
        ST_CHECK "CR0: EM = 0, MP = 1, TS = 1 in the kernel, NE = 0"

        ; --- Программа без FPU ничего не платит ---
        mov     eax, [fpu_traps]
        mov     [st_fpu_traps0], eax
        ST_RUN  "hello", 0
        mov     eax, [fpu_traps]
        cmp     eax, [st_fpu_traps0]
        ST_CHECK "a program without FPU instructions causes no #NM"

        ; --- Счёт в программе; владелец после выхода — никто ---
        mov     eax, [fpu_inits]
        mov     [st_fpu_inits0], eax
        ST_RUN  "fpu", 0
        mov     eax, [fpu_inits]
        sub     eax, [st_fpu_inits0]
        cmp     eax, 1
        ST_CHECK "fpu: one FNINIT (the first FPU instruction of the process)"
        cmp     dword [fpu_owner], 0
        ST_CHECK "the process exited: FPU has no owner"

        ; --- Две программы считают одновременно: состояние не смешивается ---
        mov     eax, [fpu_saves]
        mov     [st_fpu_saves0], eax
        mov     eax, [fpu_restores]
        mov     [st_fpu_restores0], eax
        ST_SPAWN "fpuspin"
        mov     [st_pid1], eax
        ST_SPAWN "fpuspin"
        mov     [st_pid2], eax
        mov     eax, [st_pid1]
        call    proc_wait
        mov     [st_fpu_code1], eax
        mov     eax, [st_pid2]
        call    proc_wait
        or      eax, [st_fpu_code1]
        ST_CHECK "two fpuspin at once: both exit 0 (FPU stack and rounding mode intact)"
        mov     eax, [fpu_saves]
        sub     eax, [st_fpu_saves0]
        mov     ecx, [fpu_restores]
        sub     ecx, [st_fpu_restores0]
        KPRINTF `fpuspin x2: %u FNSAVE, %u FRSTOR\n`, eax, ecx
        mov     edx, 4                  ; секунда по кванту 50 мс — переключений много
        ST_FPU_GREW fpu_saves, st_fpu_saves0, "fpuspin x2: FNSAVE on switches (>= 4)"
        mov     edx, 4
        ST_FPU_GREW fpu_restores, st_fpu_restores0, "fpuspin x2: FRSTOR on switches (>= 4)"
        ; Последний fpuspin оставил в FPU семь чисел и свой режим
        ; округления, а владельца уже нет: новый процесс должен получить
        ; чистое состояние (FNINIT), а не чужие остатки
        ST_RUN  "fpu", 0

        ; --- Неотмаскированная ошибка: IRQ 13, код 0x90 ---
        mov     eax, [fpu_errors]
        mov     [st_fpu_errors0], eax
        ST_RUN  "fpuerr", EXIT_FAULT + EXC_MF
        mov     eax, [fpu_errors]
        sub     eax, [st_fpu_errors0]
        cmp     eax, 1
        ST_CHECK "fpuerr: exactly one IRQ 13"
        cmp     dword [fpu_owner], 0
        ST_CHECK "fpuerr killed: FPU has no owner"
        ST_RUN  "fpuerr", EXIT_FAULT + EXC_MF ; вторая ошибка тоже приходит
        ST_RUN  "fpu", 0                ; (защёлка FERR# снята), FPU исправен

        ; --- Без сопроцессора (как на 386 без 387): #NM завершает программу ---
        mov     eax, cr0
        mov     [st_fpu_cr0], eax
        or      eax, CR0_EM
        mov     cr0, eax
        mov     byte [fpu_present], 0
        ST_RUN  "fpu", EXIT_FAULT + EXC_NM
        ST_RUN  "hello", 0              ; а программа без FPU — работает
        mov     eax, [st_fpu_cr0]
        mov     cr0, eax
        mov     byte [fpu_present], 1
        ST_RUN  "fpu", 0
        ret

        section .bss
        alignb  4
st_fpu_traps0       resd 1
st_fpu_inits0       resd 1
st_fpu_saves0       resd 1
st_fpu_restores0    resd 1
st_fpu_errors0      resd 1
st_fpu_code1        resd 1
st_fpu_cr0          resd 1

        section .text
