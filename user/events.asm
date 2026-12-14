; ============================================================================
;  AsmOS — user/events.asm
;  Просмотр событий окна (шаг 20): каждое событие — строка журнала с
;  разобранными полями; сверху — состояние окна: фокус, указатель над
;  рабочей областью, свёрнуто/развёрнуто. Движения мыши подряд — одна
;  строка (последнее место). Пособие к doc/events.md: что именно и в каком
;  порядке приходит программе. Текст — пропорциональным шрифтом (шаг 21):
;  строк помещается больше. Только на диске (/BIN/EVENTS.EXE).
; ============================================================================
%include "lib.inc.asm"
%include "keys.inc.asm"
%include "win.inc.asm"

LOG_MAX         equ 32                  ; строк в журнале
LINE_LEN        equ 64                  ; байт на строку (с нулём)
ROW_H           equ WD_PTEXT_H + 2      ; строка: пропорциональный шрифт (шаг 21)
COL_HEAD        equ 1                   ; цвета: строка состояния
COL_TEXT        equ 0
COL_MOVE        equ 8                   ; движение — серым

start:
        mov     eax, 240
        mov     edx, 70
        mov     ecx, 380
        mov     esi, 260
        mov     edi, title
        call    win_create
        test    eax, eax
        js      .fail
        mov     dword [width], 380
        mov     dword [height], 260
        call    redraw
.loop:
        mov     edx, -1
        call    win_wait
        cmp     eax, 1
        jne     .fail
..@user_events.track:
        mov     eax, [wev + wevent.type]
        cmp     eax, WE_CLOSE
        je      .close
        cmp     eax, WE_FOCUS
        jne     .not_focus
        mov     byte [focused], 1
.not_focus:
        cmp     eax, WE_BLUR
        jne     .not_blur
        mov     byte [focused], 0
.not_blur:
        cmp     eax, WE_MOUSE_ENTER
        jne     .not_enter
        mov     byte [inside], 1
.not_enter:
        cmp     eax, WE_MOUSE_LEAVE
        jne     .not_leave
        mov     byte [inside], 0
.not_leave:
        cmp     eax, WE_STATE
        jne     .not_state
        mov     ecx, [wev + wevent.data]
        mov     [state], ecx
.not_state:
        cmp     eax, WE_RESIZE
        jne     .log
        movzx   ecx, word [wev + wevent.x]
        mov     [width], ecx
        movzx   ecx, word [wev + wevent.y]
        mov     [height], ecx
.log:
        call    log_event
        mov     eax, [state]            ; свёрнуто — рисовать незачем
        test    eax, WS_MIN
        jnz     .loop
        call    redraw
        jmp     .loop
.close:
        EXIT    0
.fail:
        EXIT    1

; ----------------------------------------------------------------------------
;  log_event — событие из wev строкой в журнал
; ----------------------------------------------------------------------------
log_event:
        pushad
        call    str_begin
        mov     ebx, [wev + wevent.type]
        cmp     ebx, WE_LOST
        ja      .unknown
        mov     esi, [names + ebx * 4]
        call    str_add
        cmp     ebx, WE_KEY
        je      .key
        cmp     ebx, WE_RESIZE
        je      .resize
        cmp     ebx, WE_STATE
        je      .state
        cmp     ebx, WE_LOST
        je      .lost
        cmp     ebx, WE_WHEEL
        je      .mouse
        cmp     ebx, WE_MOUSE_UP
        jbe     .mouse
        cmp     ebx, WE_MOUSE_ENTER
        jb      .store                  ; CLOSE, FOCUS, BLUR — без полей
..@user_events.mouse:
.mouse:
        mov     esi, str_x              ; координаты — со знаком (захват)
        call    str_add
        movsx   eax, word [wev + wevent.x]
        call    str_int
        mov     esi, str_y
        call    str_add
        movsx   eax, word [wev + wevent.y]
        call    str_int
        mov     esi, str_b
        call    str_add
        movzx   eax, byte [wev + WEV_BUTTONS]
        call    str_num
        cmp     ebx, WE_MOUSE_DOWN
        je      .clicks
        cmp     ebx, WE_MOUSE_UP
        je      .clicks
        cmp     ebx, WE_WHEEL
        jne     .mods
        mov     esi, str_wheel
        call    str_add
        movsx   eax, byte [wev + WEV_WHEEL]
        call    str_int
        jmp     .mods
.clicks:
        mov     esi, str_clicks
        call    str_add
        movzx   eax, byte [wev + WEV_CLICKS]
        call    str_num
.mods:
        call    add_mods
        jmp     .store
.key:
        mov     esi, str_code
        call    str_add
        movzx   eax, byte [wev + wevent.data + 1]
        call    str_num
        mov     al, [wev + wevent.data]
        cmp     al, ' '
        jb      .key_mods
        cmp     al, 126
        ja      .key_mods
        mov     [char_str + 2], al
        mov     esi, char_str
        call    str_add
.key_mods:
        call    add_mods
        test    dword [wev + wevent.data], 0x80000000
        jz      .store
        mov     esi, str_up
        call    str_add
        jmp     .store
.resize:
        mov     esi, str_space
        call    str_add
        movzx   eax, word [wev + wevent.x]
        call    str_num
        mov     esi, str_times
        call    str_add
        movzx   eax, word [wev + wevent.y]
        call    str_num
        jmp     .store
.state:
        mov     eax, [wev + wevent.data]
        call    add_state
        jmp     .store
.lost:
        mov     esi, str_space
        call    str_add
        mov     eax, [wev + wevent.data]
        call    str_num
        jmp     .store
.unknown:
        mov     esi, str_unknown
        call    str_add
        mov     eax, ebx
        call    str_num
.store:
..@user_events.store:
        ; Движение после движения — заменить последнюю строку
        cmp     ebx, WE_MOUSE_MOVE
        jne     .append
        cmp     ebx, [last_type]
        jne     .append
        cmp     dword [count], 0
        jne     .copy
.append:
        cmp     dword [count], LOG_MAX
        jb      .room
        mov     esi, log + LINE_LEN     ; журнал полон — сдвинуть вверх
        mov     edi, log
        mov     ecx, (LOG_MAX - 1) * LINE_LEN
        rep     movsb
        dec     dword [count]
.room:
        inc     dword [count]
.copy:
        mov     [last_type], ebx
        mov     edi, [count]
        dec     edi
        mov     [types + edi], bl
        imul    edi, LINE_LEN
        add     edi, log
        mov     esi, sbuf
        mov     ecx, LINE_LEN - 1
.char:
        lodsb
        stosb
        test    al, al
        loopnz  .char
        mov     byte [edi], 0
        popad
        ret

; add_mods: модификаторы из байта 2 data (KMOD_*) — словами
add_mods:
        push    eax
        push    esi
        mov     al, [wev + WEV_MODS]
        test    al, KMOD_SHIFT
        jz      .ctrl
        mov     esi, str_shift
        call    str_add
.ctrl:
        test    al, KMOD_CTRL
        jz      .alt
        mov     esi, str_ctrl
        call    str_add
.alt:
        test    al, KMOD_ALT
        jz      .done
        mov     esi, str_alt
        call    str_add
.done:
        pop     esi
        pop     eax
        ret

; add_state: EAX = WS_* — словами
add_state:
        push    esi
        mov     esi, str_normal
        test    eax, WS_MIN
        jz      .max
        mov     esi, str_min
        jmp     .add
.max:
        test    eax, WS_MAX
        jz      .add
        mov     esi, str_max
.add:
        call    str_add
        pop     esi
        ret

; str_int: EAX — число со знаком в sbuf
str_int:
        test    eax, eax
        jns     str_num
        push    esi
        mov     esi, str_minus
        call    str_add
        pop     esi
        push    eax
        neg     eax
        call    str_num
        pop     eax
        ret

; ----------------------------------------------------------------------------
;  redraw — строка состояния и последние строки журнала
; ----------------------------------------------------------------------------
redraw:
        pushad
        xor     eax, eax
        xor     edx, edx
        mov     ecx, [width]
        mov     esi, [height]
        mov     bl, 15
        call    wd_fill
        ; Строка состояния
        xor     eax, eax
        xor     edx, edx
        mov     esi, ROW_H + 2
        mov     bl, 7
        call    wd_fill
        call    str_begin
        mov     esi, str_focus
        call    str_add
        mov     esi, str_no
        cmp     byte [focused], 0
        je      .f
        mov     esi, str_yes
.f:
        call    str_add
        mov     esi, str_pointer
        call    str_add
        mov     esi, str_out
        cmp     byte [inside], 0
        je      .p
        mov     esi, str_in
.p:
        call    str_add
        mov     esi, str_window
        call    str_add
        mov     eax, [state]
        call    add_state
        mov     eax, 4
        mov     edx, 2
        mov     esi, sbuf
        mov     bx, (WD_TRANSPARENT << 8) | COL_HEAD
        call    wd_ptext
        ; Журнал: сколько строк помещается под строкой состояния
        mov     eax, [height]
        sub     eax, ROW_H + 4
        xor     edx, edx
        mov     ecx, ROW_H
        div     ecx                     ; EAX = строк на экране
        mov     ecx, [count]
        sub     ecx, eax                ; первая видимая
        jns     .first
        xor     ecx, ecx
.first:
        mov     edx, ROW_H + 4
.line:
        cmp     ecx, [count]
        jae     .done
        mov     esi, ecx
        imul    esi, LINE_LEN
        add     esi, log
        mov     bl, COL_TEXT
        cmp     byte [types + ecx], WE_MOUSE_MOVE
        jne     .draw
        mov     bl, COL_MOVE
.draw:
        mov     bh, WD_TRANSPARENT
        mov     eax, 4
        call    wd_ptext
        add     edx, ROW_H
        inc     ecx
        jmp     .line
.done:
        popad
        ret

        section .data
title       db 'Events', 0
names       dd str_unknown, n_move, n_down, n_up, n_key, n_close, n_resize
            dd n_focus, n_blur, n_wheel, n_enter, n_leave, n_state, n_lost
n_move      db 'MOUSE_MOVE', 0
n_down      db 'MOUSE_DOWN', 0
n_up        db 'MOUSE_UP', 0
n_key       db 'KEY', 0
n_close     db 'CLOSE', 0
n_resize    db 'RESIZE', 0
n_focus     db 'FOCUS', 0
n_blur      db 'BLUR', 0
n_wheel     db 'WHEEL', 0
n_enter     db 'MOUSE_ENTER', 0
n_leave     db 'MOUSE_LEAVE', 0
n_state     db 'STATE', 0
n_lost      db 'LOST', 0
str_unknown db '? ', 0
str_x       db ' x=', 0
str_y       db ' y=', 0
str_b       db ' b=', 0
str_clicks  db ' clicks=', 0
str_wheel   db ' wheel=', 0
str_code    db ' code=', 0
char_str    db " ' '", 0
str_up      db ' up', 0
str_space   db ' ', 0
str_times   db 'x', 0
str_minus   db '-', 0
str_shift   db ' Shift', 0
str_ctrl    db ' Ctrl', 0
str_alt     db ' Alt', 0
str_normal  db ' normal', 0
str_min     db ' minimized', 0
str_max     db ' maximized', 0
str_focus   db 'focus:', 0
str_pointer db '  pointer:', 0
str_window  db '  window:', 0
str_yes     db ' yes', 0
str_no      db ' no', 0
str_in      db ' in', 0
str_out     db ' out', 0

        section .bss
        alignb  4
width       resd 1
height      resd 1
state       resd 1
count       resd 1
last_type   resd 1
focused     resb 1
inside      resb 1
types       resb LOG_MAX
log         resb LOG_MAX * LINE_LEN

        PE_END
