; ============================================================================
;  AsmOS — user/controls.asm
;  Пример библиотеки USER (шаг 23): кнопки, надписи, флажки, фокус
;  клавиатуры. «Ещё» прибавляет к счётчику, «Сброс» обнуляет; флажки
;  показывают квадрат и красят его; «Закрыть» и × — выход. Tab / Shift+Tab
;  — по элементам, пробел и Enter — нажать. Только на диске
;  (/BIN/CONTROLS.EXE), в меню «Пуск» — Controls.
; ============================================================================
%include "lib.inc.asm"
%include "win.inc.asm"

W               equ 280                 ; рабочая область
H               equ 150
SQ_X            equ 190                 ; квадрат
SQ_Y            equ 50
SQ_SIZE         equ 60

start:
        mov     eax, 60
        mov     edx, 70
        mov     ecx, W
        mov     esi, H
        mov     edi, title
        call    win_create
        test    eax, eax
        js      .fail
        call    background
        UI_NEW  UI_LABEL, 12, 12, 160, 16, s_count0, 0
        mov     [l_count], eax
        UI_NEW  UI_BUTTON, 12, 36, 75, 23, s_more, 0
        mov     [b_more], eax
        UI_NEW  UI_BUTTON, 95, 36, 75, 23, s_reset, 0
        mov     [b_reset], eax
        UI_NEW  UI_CHECKBOX, 12, 72, 160, 17, s_show, 1
        mov     [c_show], eax
        UI_NEW  UI_CHECKBOX, 12, 94, 160, 17, s_red, 0
        mov     [c_red], eax
        UI_NEW  UI_BUTTON, W - 87, H - 33, 75, 23, s_close, 0
        mov     [b_close], eax
        test    eax, eax
        js      .fail
        call    square
.loop:
        mov     edx, -1
        call    win_wait
        cmp     eax, 1
        jne     .fail
..@user_controls.dispatch:
        mov     esi, wev
        call    [ui_event]              ; сначала — библиотеке
        test    eax, eax
        jz      .loop
        mov     eax, [wev + wevent.type]
        cmp     eax, WE_COMMAND
        je      .command
        cmp     eax, WE_CHANGED
        je      .changed
        cmp     eax, WE_RESIZE
        je      .resize
        cmp     eax, WE_CLOSE
        je      .close
        jmp     .loop
.command:
        movzx   eax, word [wev + wevent.elem]
        cmp     eax, [b_close]
        je      .close
        cmp     eax, [b_reset]
        je      .reset
        cmp     eax, [b_more]
        jne     .loop
        inc     dword [count]
        call    show_count
        jmp     .loop
.reset:
        mov     dword [count], 0
        call    show_count
        jmp     .loop
.changed:                               ; любой флажок — квадрат заново
        call    square
        jmp     .loop
.resize:                                ; новый буфер: фон, своё, элементы
        call    background
        call    square
        mov     ebx, [win_id]
        call    [ui_paint]
        jmp     .loop
.close:
        mov     ebx, [win_id]
        call    [ui_destroy_win]
        call    win_destroy
        EXIT    0
.fail:
        EXIT    1

; background: вся рабочая область — серым (с запасом на «развернуть»)
background:
        xor     eax, eax
        xor     edx, edx
        mov     ecx, 640
        mov     esi, 480
        mov     bl, UI_FACE
        call    wd_fill
        ret

; square: квадрат во вдавленной рамке; флажки — виден ли и какого цвета
square:
        mov     eax, SQ_X - 2
        mov     edx, SQ_Y - 2
        mov     ecx, SQ_SIZE + 4
        mov     esi, SQ_SIZE + 4
        mov     bl, WB_SUNKEN
        call    wd_bevel
        mov     eax, [c_show]
        call    [ui_get]
        mov     bl, 15                  ; не показывать — белое поле
        test    eax, eax
        jz      .fill
        mov     eax, [c_red]
        call    [ui_get]
        mov     bl, 1                   ; синий или красный
        test    eax, eax
        jz      .fill
        mov     bl, 4
.fill:
        mov     eax, SQ_X
        mov     edx, SQ_Y
        mov     ecx, SQ_SIZE
        mov     esi, SQ_SIZE
        call    wd_fill
        ret

; show_count: «Нажато: N» — в надпись
show_count:
        call    str_begin
        mov     esi, s_count
        call    str_add
        mov     eax, [count]
        call    str_num
        mov     eax, [l_count]
        mov     esi, sbuf
        call    [ui_set_text]
        ret

        section .data
title           db 'Controls', 0
s_count0        db 'Нажато: 0', 0
s_count         db 'Нажато: ', 0
s_more          db 'Ещё', 0
s_reset         db 'Сброс', 0
s_show          db 'Показать квадрат', 0
s_red           db 'Красный', 0
s_close         db 'Закрыть', 0

        section .bss
count           resd 1
l_count         resd 1
b_more          resd 1
b_reset         resd 1
c_show          resd 1
c_red           resd 1
b_close         resd 1

        PE_END
