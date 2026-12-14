; ============================================================================
;  AsmOS — user/fpuspin.asm
;  Проверка переключения состояния FPU (шаг 27). Программа кладёт в стек
;  FPU семь своих чисел (pid · 16 + i) и ставит свой режим округления
;  (нечётный pid — вверх, чётный — к ближайшему), а потом секунду
;  почти без системных вызовов проверяет, что всё на месте. Её вытесняет
;  таймер; если параллельно работает другая такая же программа, их
;  состояния FPU меняются местами много раз — и должны не смешиваться.
;  Код возврата: 0 — всё цело, 1 — чужое число в стеке, 2 — чужой режим
;  округления, 3 — за всё время ни одного полного прохода.
; ============================================================================
%include "lib.inc.asm"

SPIN_MS         equ 1000
CW_NEAREST      equ 0x037F
CW_UP           equ 0x0B7F

start:
        SYSCALL SYS_GETPID
        mov     ebp, eax                ; EBP = pid
        ; Режим округления: 2,5 → 2 (к ближайшему чётному) или 3 (вверх)
        mov     word [cw], CW_NEAREST
        mov     dword [expect_round], 2
        test    ebp, 1
        jz      .cw
        mov     word [cw], CW_UP
        mov     dword [expect_round], 3
.cw:
        fldcw   [cw]
        ; ST(i) = pid · 16 + i, i = 0..6 (седьмое место свободно — для FLD)
        mov     ecx, 6
.load:
        mov     eax, ebp
        shl     eax, 4
        add     eax, ecx
        mov     [ival], eax
        fild    dword [ival]
        dec     ecx
        jns     .load
        SYSCALL SYS_TIME
        add     eax, SPIN_MS
        mov     [deadline], eax
        xor     esi, esi                ; ESI = число проходов
.pass:
        ; Все семь чисел
        xor     ecx, ecx
.check:
        call    fld_sti                 ; ST(0) = копия ST(ECX)
        fistp   dword [ival]
        mov     eax, ebp
        shl     eax, 4
        add     eax, ecx
        cmp     [ival], eax
        jne     .bad_stack
        inc     ecx
        cmp     ecx, 7
        jb      .check
        ; Режим округления
        fld     qword [d_25]
        fistp   dword [ival]
        mov     eax, [expect_round]
        cmp     [ival], eax
        jne     .bad_round
        inc     esi
        ; Время — раз в 64 прохода (системный вызов — тоже переключение,
        ; но проверять нужно и вытеснение посреди счёта)
        test    esi, 63
        jnz     .pass
        SYSCALL SYS_TIME
        cmp     eax, [deadline]
        jb      .pass
        cmp     esi, 1
        jb      .no_passes
        PRINT   `fpuspin: ok, passes: `
        mov     eax, esi
        call    print_uint
        PRINT   `\n`
        EXIT    0
.bad_stack:
        PRINT   `fpuspin: FPU stack corrupted\n`
        EXIT    1
.bad_round:
        PRINT   `fpuspin: rounding mode corrupted\n`
        EXIT    2
.no_passes:
        EXIT    3

; fld_sti: ECX = 0..6 -> FLD ST(ECX). Номер регистра зашит в команду,
; поэтому — переход по таблице
fld_sti:
        jmp     [.table + ecx * 4]
.table  dd      .r0, .r1, .r2, .r3, .r4, .r5, .r6
.r0:    fld     st0
        ret
.r1:    fld     st1
        ret
.r2:    fld     st2
        ret
.r3:    fld     st3
        ret
.r4:    fld     st4
        ret
.r5:    fld     st5
        ret
.r6:    fld     st6
        ret

        section .data
        align   8
d_25            dq 2.5

        section .bss
deadline        resd 1
expect_round    resd 1
ival            resd 1
cw              resw 1
        PE_END
