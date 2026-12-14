; ============================================================================
;  AsmOS — user/wintest.asm
;  Проверка оконных вызовов изнутри программы (для самопроверки ядра):
;  ошибки — ожидаемые коды, окно — создаётся и закрашивается красным (4),
;  первым событием приходит WE_FOCUS, затем программа ждёт WE_CLOSE (до 5 с). Код возврата: 0 — всё верно,
;  иначе номер проверки. Только на диске (/BIN/WINTEST.EXE).
; ============================================================================
%include "lib.inc.asm"
%include "win.inc.asm"

%macro CHECK 2
        cmp     eax, %2
        je      %%ok
        EXIT    %1
  %%ok:
%endmacro

start:
        ; 1. рисовать в несуществующем окне
        mov     dword [win_id], 0x1234
        mov     bl, 1
        call    wd_pixel
        CHECK   1, -E_BADWIN
        ; 2. окно больше экрана
        mov     eax, 0
        mov     edx, 0
        mov     ecx, 2000
        mov     esi, 100
        mov     edi, title
        call    win_create
        CHECK   2, -E_INVAL
        ; 3. окно 120 × 80 в (100, 100)
        mov     eax, 100
        mov     edx, 100
        mov     ecx, 120
        mov     esi, 80
        mov     edi, title
        call    win_create
        test    eax, eax
        jg      .c4
        EXIT    3
.c4:    ; 4. закрасить красным
        xor     eax, eax
        xor     edx, edx
        mov     ecx, 120
        mov     esi, 80
        mov     bl, 4
        call    wd_fill
        CHECK   4, 0
        ; 15, 16. пропорциональный шрифт: ширина строки (шаг 21)
        mov     eax, 2
        mov     edx, 2
        mov     esi, privet
        mov     bx, (WD_TRANSPARENT << 8) | 15
        call    wd_ptext
        CHECK   15, 37                  ; П7 р6 и6 в6 е6 т6
        call    ptext_width
        CHECK   16, 37
        ; 17. объёмная рамка (шаг 22): выпуклая 30 × 20 в (60, 40) —
        ; точки проверит самопроверка ядра
        mov     eax, 60
        mov     edx, 40
        mov     ecx, 30
        mov     esi, 20
        mov     bl, WB_RAISED
        call    wd_bevel
        CHECK   17, 0
..@user_wintest.bad_args:
        ; 5. текст по указателю в память ядра
        xor     eax, eax
        xor     edx, edx
        mov     esi, 0x100000
        mov     bx, 0xFF0F
        call    wd_text
        CHECK   5, -E_FAULT
        ; 6. неизвестная команда рисования
        mov     dword [wd + wdraw.op], 99
        mov     bl, 1
        call    wd_send
        CHECK   6, -E_INVAL
        ; 7. первое событие нового окна — WE_FOCUS (шаг 20), других нет
        xor     edx, edx
        call    win_wait
        CHECK   7, 1
        mov     eax, [wev + wevent.type]
        CHECK   12, WE_FOCUS
        mov     eax, [wev + wevent.win]
        CHECK   13, [win_id]
        xor     edx, edx
        call    win_wait
        CHECK   14, 0
        ; 8. ждать WE_CLOSE: его пошлёт самопроверка ядра (щелчок по ×)
.wait:
        mov     edx, 5000
        call    win_wait
        CHECK   8, 1
        cmp     dword [wev + wevent.type], WE_CLOSE
        jne     .wait                   ; (движение мыши и т. п. — мимо)
        mov     eax, [wev + wevent.win]
        CHECK   9, [win_id]
..@user_wintest.destroy:
        ; 10. закрыть; второй раз — уже нет такого окна
        call    win_destroy
        CHECK   10, 0
        call    win_destroy
        CHECK   11, -E_BADWIN
        EXIT    0

        section .data
title   db 'wintest', 0
privet  db 'Привет', 0

        PE_END
