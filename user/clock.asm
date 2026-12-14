; ============================================================================
;  AsmOS — user/clock.asm
;  Часы в окне: циферблат, стрелки и цифры. Показывают время часов CMOS
;  (SYS_DATETIME). Раз в секунду — перерисовка; размер окна можно
;  менять — циферблат подстраивается. Свёрнутые часы не рисуют и не
;  опрашивают время (WE_STATE, шаг 20). Только на диске (/BIN/CLOCK.EXE).
; ============================================================================
%include "lib.inc.asm"
%include "win.inc.asm"

start:
        mov     eax, 380
        mov     edx, 40
        mov     ecx, 200
        mov     esi, 200
        mov     edi, title
        call    win_create
        test    eax, eax
        js      .fail
        mov     dword [width], 200
        mov     dword [height], 200
        mov     dword [shown], -1
.loop:
        mov     edx, -1                 ; свёрнуты — не смотреть на часы и не
        cmp     byte [minimized], 0     ; рисовать: спать до события (шаг 20)
        jne     .wait
        call    now_seconds             ; EAX = секунды от полуночи
        cmp     eax, [shown]
        je      .poll
        mov     [shown], eax
        call    redraw
.poll:
        mov     edx, 250                ; часы CMOS — с точностью до секунды:
                                        ; смотрим на них 4 раза в секунду
.wait:
        call    win_wait
        test    eax, eax
        js      .fail
        jz      .loop                   ; время вышло — проверить часы
..@user_clock.event:
        mov     eax, [wev + wevent.type]
        cmp     eax, WE_CLOSE
        je      .close
        cmp     eax, WE_STATE
        je      .state
        cmp     eax, WE_RESIZE
        jne     .loop
        movzx   eax, word [wev + wevent.x]
        mov     [width], eax
        movzx   eax, word [wev + wevent.y]
        mov     [height], eax
        mov     dword [shown], -1
        jmp     .loop
..@user_clock.state:
.state:
        mov     eax, [wev + wevent.data]
        and     eax, WS_MIN
        mov     [minimized], al
        mov     dword [shown], -1       ; развернули — нарисовать сразу
        jmp     .loop
.close:
        EXIT    0
.fail:
        EXIT    1

; now_seconds: -> EAX = часы · 3600 + минуты · 60 + секунды (SYS_DATETIME)
now_seconds:
        push    ebx
        push    ecx
        push    edx
        mov     ebx, now
        SYSCALL SYS_DATETIME
        movzx   eax, byte [now + datetime.hour]
        imul    eax, 60
        movzx   ecx, byte [now + datetime.minute]
        add     eax, ecx
        imul    eax, 60
        movzx   ecx, byte [now + datetime.second]
        add     eax, ecx
        pop     edx
        pop     ecx
        pop     ebx
        ret

; redraw: циферблат и стрелки для времени [shown] (секунд от полуночи)
redraw:
        pushad
        xor     eax, eax
        xor     edx, edx
        mov     ecx, [width]
        mov     esi, [height]
        mov     bl, 15
        call    wd_fill
        ; Центр и радиус: круг в области над цифрами
        mov     eax, [width]
        shr     eax, 1
        mov     [cx_], eax
        mov     eax, [height]
        sub     eax, 24
        shr     eax, 1
        mov     [cy_], eax
        mov     ecx, [width]
        shr     ecx, 1
        cmp     eax, ecx
        jbe     .r
        mov     eax, ecx
.r:
        sub     eax, 6
        mov     [radius], eax
        ; Деления: 60 точек, каждое пятое — чёрточка
        xor     edi, edi
.tick:
        mov     ebp, [radius]
        call    point                   ; EDI-е деление на радиусе EBP -> EAX, EDX
        mov     ecx, eax
        mov     esi, edx
        mov     eax, edi                ; номер кратен 5?
        push    ecx
        xor     edx, edx
        mov     ecx, 5
        div     ecx
        pop     ecx
        test    edx, edx
        jnz     .dot
        mov     ebp, [radius]
        mov     eax, ebp
        shr     eax, 3
        sub     ebp, eax                ; чёрточка — от 7/8 радиуса
        call    point
        mov     bl, 0
        call    wd_line
        jmp     .next_tick
.dot:
        mov     eax, ecx
        mov     edx, esi
        mov     bl, 8
        call    wd_pixel
.next_tick:
        inc     edi
        cmp     edi, 60
        jb      .tick
..@user_clock_redraw.hands:
        ; Время
        mov     eax, [shown]
        xor     edx, edx
        mov     ecx, 60
        div     ecx
        mov     [sec], edx
        xor     edx, edx
        div     ecx
        mov     [min], edx
        mov     [hour], eax
        ; Часовая: (часы mod 12) · 5 + минуты / 12, половина радиуса
        xor     edx, edx
        mov     ecx, 12
        div     ecx
        imul    edi, edx, 5
        mov     eax, [min]
        xor     edx, edx
        div     ecx
        add     edi, eax
        mov     ebp, [radius]
        shr     ebp, 1
        mov     bl, 0
        call    hand
        mov     edi, [min]              ; минутная
        mov     ebp, [radius]
        sub     ebp, 14
        mov     bl, 1
        call    hand
        mov     edi, [sec]              ; секундная
        mov     ebp, [radius]
        sub     ebp, 6
        mov     bl, 12
        call    hand
..@user_clock_redraw.digits:
        ; Цифры: чч:мм:сс
        call    str_begin
        mov     eax, [hour]
        call    str_num2
        mov     esi, str_colon
        call    str_add
        mov     eax, [min]
        call    str_num2
        call    str_add
        mov     eax, [sec]
        call    str_num2
        mov     eax, [width]
        sub     eax, 8 * 8
        shr     eax, 1
        mov     edx, [height]
        sub     edx, 20
        mov     esi, sbuf
        mov     bx, (WD_TRANSPARENT << 8) | 1
        call    wd_text
        popad
        ret

; hand: стрелка из центра к делению EDI длиной EBP, цвет BL
hand:
        pushad
        call    point
        mov     ecx, eax
        mov     esi, edx
        mov     eax, [cx_]
        mov     edx, [cy_]
        call    wd_line
        popad
        ret

; point: деление EDI (0..59), радиус EBP -> EAX = x, EDX = y
; Таблица — смещения на радиусе 64: sin и −cos, посчитанные заранее
; (у программы нет ни FPU, ни библиотеки)
point:
        movsx   eax, byte [table + edi * 2]
        imul    eax, ebp
        sar     eax, 6
        add     eax, [cx_]
        movsx   edx, byte [table + edi * 2 + 1]
        imul    edx, ebp
        sar     edx, 6
        add     edx, [cy_]
        ret

        section .data
title       db 'Clock', 0
str_colon   db ':', 0
table:
        db      0, -64
        db      7, -64
        db      13, -63
        db      20, -61
        db      26, -58
        db      32, -55
        db      38, -52
        db      43, -48
        db      48, -43
        db      52, -38
        db      55, -32
        db      58, -26
        db      61, -20
        db      63, -13
        db      64, -7
        db      64, 0
        db      64, 7
        db      63, 13
        db      61, 20
        db      58, 26
        db      55, 32
        db      52, 38
        db      48, 43
        db      43, 48
        db      38, 52
        db      32, 55
        db      26, 58
        db      20, 61
        db      13, 63
        db      7, 64
        db      0, 64
        db      -7, 64
        db      -13, 63
        db      -20, 61
        db      -26, 58
        db      -32, 55
        db      -38, 52
        db      -43, 48
        db      -48, 43
        db      -52, 38
        db      -55, 32
        db      -58, 26
        db      -61, 20
        db      -63, 13
        db      -64, 7
        db      -64, 0
        db      -64, -7
        db      -63, -13
        db      -61, -20
        db      -58, -26
        db      -55, -32
        db      -52, -38
        db      -48, -43
        db      -43, -48
        db      -38, -52
        db      -32, -55
        db      -26, -58
        db      -20, -61
        db      -13, -63
        db      -7, -64

        section .bss
        alignb  4
width       resd 1
height      resd 1
shown       resd 1
cx_         resd 1
cy_         resd 1
radius      resd 1
hour        resd 1
min         resd 1
sec         resd 1
now         resb datetime_size
minimized   resb 1                  ; окно свёрнуто (WE_STATE)

        PE_END
