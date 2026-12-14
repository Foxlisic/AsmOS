; ============================================================================
;  AsmOS — user/controls.asm
;  Пример библиотеки USER (шаги 23–25): все элементы.
;
;     Имя: [поле_____________] [Добавить]   ← кнопка по умолчанию (Enter)
;     ┌список───────────────┐ [Очистить]    ← недоступна, пока список пуст
;     │                     │      ▲ ┌──┐   квадрат: флажок — виден ли,
;     └─────────────────────┘      ▼ └──┘   переключатели — цвет, полоса —
;     Строк: 0                 [Квадрат ▼]  размер, выпадающий — вид
;     [x] Показать квадрат
;     (•) Синий  ( ) Красный  ( ) Зелёный          [Закрыть]
;
;  «Добавить» (или Enter в поле) — текст поля в список; двойной щелчок по
;  строке — обратно в поле. Tab / Shift+Tab — по элементам. Только на
;  диске (/BIN/CONTROLS.EXE), в меню «Пуск» — Controls.
; ============================================================================
%include "lib.inc.asm"
%include "win.inc.asm"

W               equ 360                 ; рабочая область
H               equ 215
SQ_X            equ 300                 ; квадрат: место под ним
SQ_Y            equ 76
SQ_SIZE         equ 40

start:
        mov     eax, 60
        mov     edx, 60
        mov     ecx, W
        mov     esi, H
        mov     edi, title
        call    win_create
        test    eax, eax
        js      .fail
        call    background
        UI_NEW  UI_LABEL, 12, 14, 40, 16, s_name, 0
        UI_NEW  UI_EDIT, 52, 12, 150, 21, 0, 0
        mov     [e_name], eax
        UI_NEW  UI_BUTTON, 210, 11, 80, 23, s_add, 0
        mov     [b_add], eax
        call    [ui_set_default]
        UI_NEW  UI_LIST, 12, 42, 190, 90, 0, 0
        mov     [l_names], eax
        UI_NEW  UI_BUTTON, 210, 42, 80, 23, s_clear, 0
        mov     [b_clear], eax
        UI_NEW  UI_LABEL, 12, 138, 190, 16, s_rows0, 0
        mov     [l_rows], eax
        UI_NEW  UI_CHECKBOX, 12, 160, 150, 17, s_show, 1
        mov     [c_show], eax
        UI_NEW  UI_RADIO, 12, 182, 70, 17, s_blue, UI_GROUP(1) | 1
        mov     [r_blue], eax
        UI_NEW  UI_RADIO, 85, 182, 80, 17, s_red, UI_GROUP(1)
        mov     [r_red], eax
        UI_NEW  UI_RADIO, 170, 182, 85, 17, s_green, UI_GROUP(1)
        mov     [r_green], eax
        UI_NEW  UI_SCROLL, 278, 74, 16, 46, 0, SQ_SIZE - 10
        mov     [s_size], eax
        mov     edx, SQ_SIZE - 10       ; размер: 10..40 — значение 0..30
        mov     ecx, 5
        call    [ui_set_range]
        UI_NEW  UI_COMBO, 210, 136, 138, 21, 0, 0
        mov     [k_kind], eax
        mov     esi, s_fill
        call    [ui_list_add]
        mov     eax, [k_kind]
        mov     esi, s_frame
        call    [ui_list_add]
        mov     eax, [k_kind]
        mov     esi, s_cross
        call    [ui_list_add]
        mov     eax, [k_kind]
        xor     edx, edx
        call    [ui_set]
        UI_NEW  UI_BUTTON, W - 87, H - 33, 75, 23, s_close, 0
        mov     [b_close], eax
        test    eax, eax
        js      .fail
        call    rows                    ; «Очистить» — недоступна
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
        cmp     eax, [b_add]
        je      .add
        cmp     eax, [b_clear]
        je      .clear
        cmp     eax, [l_names]
        jne     .loop
        ; двойной щелчок по строке — её текст в поле
        mov     eax, [l_names]
        mov     edx, [wev + wevent.data]
        mov     edi, text
        mov     ecx, UI_TEXT_MAX
        call    [ui_list_text]
        mov     eax, [e_name]
        mov     esi, text
        call    [ui_set_text]
        jmp     .loop
.add:                                   ; текст поля — строкой в список
        mov     eax, [e_name]
        mov     edi, text
        mov     ecx, UI_ITEM_MAX
        call    [ui_get_text]
        test    eax, eax
        jz      .loop                   ; пусто — нечего
        mov     eax, [l_names]
        mov     esi, text
        call    [ui_list_add]
        mov     edx, eax                ; новую — выбрать (видна)
        mov     eax, [l_names]
        call    [ui_set]
        mov     eax, [e_name]
        mov     esi, s_empty
        call    [ui_set_text]
        call    rows
        jmp     .loop
.clear:
        mov     eax, [l_names]
        call    [ui_list_clear]
        call    rows
        mov     eax, [e_name]           ; кнопка стала недоступна — фокус
        call    [ui_focus]              ; полю
        jmp     .loop
.changed:                               ; флажок или переключатель — квадрат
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

; rows: «Строк: N»; «Очистить» доступна, только если строки есть
rows:
        mov     eax, [l_names]          ; сколько строк: последняя + 1
        mov     edi, text
        xor     ecx, ecx
        xor     edx, edx
.count:
        push    edx
        call    [ui_list_text]
        pop     edx
        test    eax, eax
        js      .counted
        inc     edx
        mov     eax, [l_names]
        jmp     .count
.counted:
        push    edx
        call    str_begin
        mov     esi, s_rows
        call    str_add
        mov     eax, [esp]
        call    str_num
        mov     eax, [l_rows]
        mov     esi, sbuf
        call    [ui_set_text]
        pop     edx
        mov     eax, [b_clear]
        call    [ui_enable]             ; EDX = строк: 0 — недоступна
        ret

; square: поле во вдавленной рамке, в нём фигура: флажок — видна ли,
; переключатели — цвет, полоса — размер, выпадающий — вид
square:
        mov     eax, SQ_X - 2
        mov     edx, SQ_Y - 2
        mov     ecx, SQ_SIZE + 4
        mov     esi, SQ_SIZE + 4
        mov     bl, WB_SUNKEN
        call    wd_bevel
        mov     eax, SQ_X
        mov     edx, SQ_Y
        mov     ecx, SQ_SIZE
        mov     esi, SQ_SIZE
        mov     bl, 15
        call    wd_fill                 ; белое поле
        mov     eax, [c_show]
        call    [ui_get]
        test    eax, eax
        jz      .done
        call    color                   ; BL = цвет
        mov     eax, [s_size]
        call    [ui_get]
        lea     ecx, [eax + 10]         ; сторона 10..40, посередине поля
        mov     eax, SQ_SIZE
        sub     eax, ecx
        shr     eax, 1
        mov     edx, eax
        add     eax, SQ_X
        add     edx, SQ_Y
        mov     esi, ecx
        push    eax
        mov     eax, [k_kind]
        call    [ui_get]
        mov     edi, eax
        pop     eax
        cmp     edi, 1
        je      .frame
        cmp     edi, 2
        je      .cross
        call    wd_fill                 ; закрашенный
        ret
.frame:
        call    wd_frame
        ret
.cross:
        push    ecx
        push    esi
        lea     ecx, [eax + ecx - 1]
        lea     esi, [edx + esi - 1]
        call    wd_line
        xchg    edx, esi
        call    wd_line
        pop     esi
        pop     ecx
.done:
        ret

; color: -> BL = цвет по переключателям: синий, красный, зелёный
color:
        mov     bl, 1
        mov     eax, [r_red]
        call    [ui_get]
        test    eax, eax
        jz      .not_red
        mov     bl, 4
.not_red:
        mov     eax, [r_green]
        call    [ui_get]
        test    eax, eax
        jz      .done
        mov     bl, 2
.done:
        ret

        section .data
title           db 'Controls', 0
s_name          db 'Имя:', 0
s_add           db 'Добавить', 0
s_clear         db 'Очистить', 0
s_rows0         db 'Строк: 0', 0
s_rows          db 'Строк: ', 0
s_show          db 'Показать квадрат', 0
s_blue          db 'Синий', 0
s_red           db 'Красный', 0
s_green         db 'Зелёный', 0
s_close         db 'Закрыть', 0
s_fill          db 'Квадрат', 0
s_frame         db 'Рамка', 0
s_cross         db 'Крест', 0
s_empty         db 0

        section .bss
e_name          resd 1
b_add           resd 1
l_names         resd 1
b_clear         resd 1
l_rows          resd 1
c_show          resd 1
r_blue          resd 1
r_red           resd 1
r_green         resd 1
b_close         resd 1
s_size          resd 1
k_kind          resd 1
text            resb UI_TEXT_MAX

        PE_END
