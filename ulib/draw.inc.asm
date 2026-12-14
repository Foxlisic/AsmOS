; ============================================================================
;  AsmOS
;  ulib/draw.inc.asm — библиотека USER: рисование элементов (шаги 23–24)
;
;  Всё — командами SYS_WIN_DRAW в буфер окна. Каждый элемент рисуется с
;  отсечением по своему прямоугольнику (WD_CLIP, шаг 24): длинный текст
;  не вылезает за край. Фон — UI_FACE (серый).
; ============================================================================

; draw_id: EAX = номер (0 — ничего) — перерисовать
draw_id:
        push    edi
        test    eax, eax
        jz      .done
        call    elem_ptr
        jc      .done
        call    draw_elem
.done:
        pop     edi
        ret

; draw_elem: EDI -> элемент — нарисовать. Выход: EAX = результат первой
; команды рисования (< 0 — окна нет)
draw_elem:
        pushad
        mov     eax, [edi + uie.win]
        mov     [ui_dwin], eax
        mov     eax, [edi + uie.flags]  ; недоступен — серым «с тенью»
        and     eax, UIE_DISABLED
        mov     [ui_ddis], eax
..@draw_elem.focus:
        ; в фокусе ли (и окно активно); рамка кнопки по умолчанию
        mov     dword [ui_dfocus], 0
        mov     dword [ui_dframe], 0
        mov     ebx, [ui_dwin]
        call    win_find
        jc      .no_focus
        call    elem_id
        mov     edx, eax                ; EDX = номер
        cmp     [esi + uiw.focus], edx
        jne     .not_focused
        cmp     dword [esi + uiw.active], 0
        je      .not_focused
        mov     dword [ui_dfocus], 1
        mov     dword [ui_dframe], 1
.not_focused:
        cmp     [esi + uiw.default], edx
        jne     .no_focus
        push    edi                     ; по умолчанию: рамка, если фокус
        mov     eax, [esi + uiw.focus]  ; не у другой кнопки
        call    elem_ptr
        jc      .default_frame
        cmp     dword [edi + uie.type], UI_BUTTON
        je      .default_done
.default_frame:
        mov     dword [ui_dframe], 1
.default_done:
        pop     edi
.no_focus:
        ; отсечение — по элементу; фон
        mov     eax, [edi + uie.x]
        mov     edx, [edi + uie.y]
        mov     ecx, [edi + uie.w]
        mov     esi, [edi + uie.h]
        call    d_clip
        mov     bl, UI_FACE
        call    d_fill
        mov     eax, [ui_dres]
        mov     [esp + 28], eax
        test    eax, eax
        js      .done
        mov     eax, [edi + uie.type]
        cmp     eax, UI_BUTTON
        je      .button
        cmp     eax, UI_CHECKBOX
        je      .checkbox
        cmp     eax, UI_RADIO
        je      .radio
        cmp     eax, UI_EDIT
        je      .edit
        cmp     eax, UI_LIST
        je      .list
        cmp     eax, UI_SCROLL
        je      .scroll
        cmp     eax, UI_COMBO
        je      .combo
        cmp     eax, UI_MENU
        je      .menu
        call    draw_label
        jmp     .done
.scroll:
        call    sb_load
        call    sb_draw
        jmp     .done
.combo:
        call    draw_combo
        jmp     .done
.menu:
        call    draw_menubar
        jmp     .done
.button:
        call    draw_button
        jmp     .done
.checkbox:
        call    draw_checkbox
        jmp     .done
.radio:
        call    draw_radio
        jmp     .done
.edit:
        call    draw_edit
        jmp     .done
.list:
        call    draw_list
.done:
        xor     ecx, ecx                ; отсечение снять
        call    d_clip
        popad
        ret

; ui_pressed: EDI -> элемент -> ZF = 1 — вдавлен (держат, указатель над ним)
ui_pressed:
        push    eax
        mov     eax, [edi + uie.flags]
        and     eax, UIE_PRESSED | UIE_HOT
        cmp     eax, UIE_PRESSED | UIE_HOT
        pop     eax
        ret

; text_y: EDI -> элемент -> EDX = y строки текста посередине по высоте
text_y:
        mov     edx, [edi + uie.h]
        sub     edx, PF_H
        sar     edx, 1
        add     edx, [edi + uie.y]
        ret

; Кнопка: выпуклая; вдавленная, пока держат; в фокусе или по умолчанию
; (фокус не у другой кнопки) — чёрная рамка вокруг; в фокусе — пунктир
;
;   ┌──────────────┐  ┌──────────────┐ чёрная (фокус, по умолчанию)
;   │  выпуклая    │  │┌────────────┐│
;   │    OK        │  ││ ┌╌╌╌╌╌╌╌╌┐ ││ пунктир — на 4 точки внутри
;   │              │  ││ ╎   OK   ╎ ││
;   └──────────────┘  ││ └╌╌╌╌╌╌╌╌┘ ││
;                     │└────────────┘│
;                     └──────────────┘
draw_button:
..@draw_button.edge:
        mov     eax, [edi + uie.x]
        mov     edx, [edi + uie.y]
        mov     ecx, [edi + uie.w]
        mov     esi, [edi + uie.h]
        cmp     dword [ui_dframe], 0
        je      .bevel
        mov     bl, 0
        call    d_frame                 ; чёрная рамка, объём — внутри
        inc     eax
        inc     edx
        sub     ecx, 2
        sub     esi, 2
.bevel:
        mov     bl, WB_RAISED
        call    ui_pressed
        jne     .draw_bevel
        mov     bl, WB_PRESSED
.draw_bevel:
        call    d_bevel
        ; текст посередине; вдавлена — на точку правее и ниже
        lea     esi, [edi + uie.text]
        call    d_width                 ; EAX = ширина текста
        mov     ecx, [edi + uie.w]
        sub     ecx, eax
        sar     ecx, 1
        add     ecx, [edi + uie.x]
        call    text_y
        mov     eax, ecx
        call    ui_pressed
        jne     .text
        inc     eax
        inc     edx
.text:
        mov     bl, 0
        call    d_label
        ; рамка фокуса
        cmp     dword [ui_dfocus], 0
        je      .done
..@draw_button.focus:
        mov     eax, [edi + uie.x]
        add     eax, 4
        mov     edx, [edi + uie.y]
        add     edx, 4
        mov     ecx, [edi + uie.w]
        sub     ecx, 8
        mov     esi, [edi + uie.h]
        sub     esi, 8
        mov     bl, 0
        call    d_focus
.done:
        ret

; Надпись: текст слева, посередине по высоте
draw_label:
        mov     eax, [edi + uie.x]
        call    text_y
        lea     esi, [edi + uie.text]
        mov     bl, 0
        call    d_label
        ret

; Флажок: вдавленный белый квадрат 13 × 13 (держат или недоступен —
; серый), галочка, текст справа; в фокусе — пунктир вокруг текста
;
;   ┌───────────┐
;   │ ┌───────┐ │        квадрат: WB_SUNKEN, внутри 9 × 9 белое
;   │ │      ▪│ │        галочка 7 × 7: семь столбцов по 3 точки
;   │ │▪   ▪▪▪│ │
;   │ │▪▪ ▪▪▪ │ │ Текст
;   │ │▪▪▪▪▪  │ │
;   │ │ ▪▪▪   │ │
;   │ └───────┘ │
;   └───────────┘
draw_checkbox:
        mov     eax, [edi + uie.x]      ; квадрат: слева, посередине по высоте
        mov     edx, [edi + uie.h]
        sub     edx, BOX
        sar     edx, 1
        add     edx, [edi + uie.y]
        push    eax
        push    edx
        add     eax, 2
        add     edx, 2
        mov     ecx, BOX - 4
        mov     esi, BOX - 4
        call    inner_color             ; BL = белый / серый
        call    d_fill
        pop     edx
        pop     eax
        mov     ecx, BOX
        mov     esi, BOX
        mov     bl, WB_SUNKEN
        call    d_bevel
..@draw_checkbox.mark:
        cmp     dword [edi + uie.value], 0
        je      .text
        push    eax                     ; галочка: столбец c — 3 точки,
        push    edx                     ; начиная со строки check_top[c]
        add     eax, 3
        add     edx, 3
        xor     ecx, ecx
        call    mark_color              ; BL = чёрный / тёмно-серый
.mark:
        push    edx
        movzx   esi, byte [check_top + ecx]
        add     edx, esi
        lea     esi, [edx + 2]
        push    ecx
        mov     ecx, eax
        call    d_line                  ; (EAX, EDX) — (ECX, ESI)
        pop     ecx
        pop     edx
        inc     eax
        inc     ecx
        cmp     ecx, 7
        jb      .mark
        pop     edx
        pop     eax
.text:
        jmp     box_text

; Переключатель: круг 12 × 12 (картинка из radio_pic), точка 4 × 4 —
; выбран; текст справа, как у флажка
draw_radio:
        call    inner_color             ; BL — середина круга
        mov     bh, bl
        call    mark_color              ; BL — точка
..@draw_radio.dot:
        cmp     dword [edi + uie.value], 0
        jne     .picture
        mov     bl, bh                  ; не выбран — точки нет
.picture:
        mov     esi, radio_pic
        push    edi
        mov     edi, ui_img
        mov     ecx, ROUND * ROUND
.pixel:                                 ; буква шаблона -> цвет
        lodsb
        mov     ah, UI_FACE
        cmp     al, '.'
        je      .put
        mov     ah, 8
        cmp     al, 'D'
        je      .put
        mov     ah, 0
        cmp     al, 'K'
        je      .put
        mov     ah, 15
        cmp     al, 'W'
        je      .put
        mov     ah, 7
        cmp     al, 'L'
        je      .put
        mov     ah, bh                  ; 'i' — середина
        cmp     al, 'o'
        jne     .put
        mov     ah, bl                  ; 'o' — точка (если выбран)
.put:
        mov     [edi], ah
        inc     edi
        loop    .pixel
        pop     edi
.blit:
        mov     eax, [edi + uie.x]
        mov     edx, [edi + uie.h]
        sub     edx, ROUND
        sar     edx, 1
        add     edx, [edi + uie.y]
        mov     ecx, ROUND
        mov     esi, ROUND
        push    edi
        mov     edi, ui_img
        call    d_blit
        pop     edi
        ; текст справа; фокус — вокруг текста
box_text:
        mov     eax, [edi + uie.x]
        add     eax, TEXT_DX
        call    text_y
        lea     esi, [edi + uie.text]
        mov     bl, 0
        call    d_label
        cmp     dword [ui_dfocus], 0
        je      .done
..@box_text.focus:
        push    eax
        call    d_width                 ; рамка фокуса — вокруг текста
        mov     ecx, eax
        pop     eax
        sub     eax, 2
        add     ecx, 4
        dec     edx
        mov     esi, PF_H + 2
        mov     bl, 0
        call    d_focus
.done:
        ret

; inner_color: EDI -> элемент -> BL = середина квадрата, круга, поля,
; списка: белый; держат (вдавлен) или недоступен — серый
inner_color:
        mov     bl, 15
        cmp     dword [ui_ddis], 0
        jne     .gray
        call    ui_pressed
        jne     .done
.gray:
        mov     bl, UI_FACE
.done:
        ret

; mark_color: -> BL = галочка, точка, текст в поле: чёрный; недоступен —
; тёмно-серый
mark_color:
        mov     bl, 0
        cmp     dword [ui_ddis], 0
        je      .done
        mov     bl, 8
.done:
        ret

; --- Команды рисования в окно ui_dwin ---------------------------------------
; d_fill, d_frame, d_bevel, d_focus, d_blit (EDI -> точки): EAX = x,
; EDX = y, ECX = ширина, ESI = высота, BL = цвет или вид; d_line:
; (EAX, EDX) — (ECX, ESI); d_clip: отсечение (ECX = 0 — снять).
; Регистры сохраняются; результат SYS_WIN_DRAW — в ui_dres
d_fill:
        mov     dword [ui_wd + wdraw.op], WD_FILL
        jmp     d_rect
d_frame:
        mov     dword [ui_wd + wdraw.op], WD_FRAME
        jmp     d_rect
d_bevel:
        mov     dword [ui_wd + wdraw.op], WD_BEVEL
        jmp     d_rect
d_focus:
        mov     dword [ui_wd + wdraw.op], WD_FOCUS
        jmp     d_rect
d_clip:
        mov     dword [ui_wd + wdraw.op], WD_CLIP
        jmp     d_rect
d_blit:
        mov     dword [ui_wd + wdraw.op], WD_BLIT
        mov     [ui_wd + wdraw.ptr], edi
        jmp     d_rect
d_dither:                               ; BL — чётные точки, BH — нечётные
        mov     dword [ui_wd + wdraw.op], WD_DITHER
        push    eax
        movzx   eax, bh
        mov     [ui_wd + wdraw.color2], eax
        pop     eax
        jmp     d_rect
d_line:
        mov     dword [ui_wd + wdraw.op], WD_LINE
d_rect:
        mov     [ui_wd + wdraw.x], eax
        mov     [ui_wd + wdraw.y], edx
        mov     [ui_wd + wdraw.w], ecx
        mov     [ui_wd + wdraw.h], esi
d_send:
        push    eax
        push    ebx
        push    ecx
        movzx   ebx, bl
        mov     [ui_wd + wdraw.color], ebx
        mov     ebx, [ui_dwin]
        mov     ecx, ui_wd
        SYSCALL SYS_WIN_DRAW
        mov     [ui_dres], eax
        pop     ecx
        pop     ebx
        pop     eax
        ret

; d_text: EAX = x, EDX = y, ESI -> строка UTF-8, BL = цвет; без фона
d_text:
        mov     dword [ui_wd + wdraw.op], WD_PTEXT
        mov     [ui_wd + wdraw.x], eax
        mov     [ui_wd + wdraw.y], edx
        mov     [ui_wd + wdraw.ptr], esi
        mov     dword [ui_wd + wdraw.color2], WD_TRANSPARENT
        jmp     d_send

; d_label: как d_text, но недоступный элемент (ui_ddis) — «вдавленный»
; текст, как в Windows: белый на точку правее и ниже, поверх — тёмно-серый
d_label:
        cmp     dword [ui_ddis], 0
        je      d_text
        push    ebx
        push    eax
        push    edx
        inc     eax
        inc     edx
        mov     bl, 15
        call    d_text
        pop     edx
        pop     eax
        mov     bl, 8
        call    d_text
        pop     ebx
        ret

; d_width: ESI -> строка -> EAX = ширина пропорциональным шрифтом
d_width:
        mov     dword [ui_wd + wdraw.op], WD_PTEXT_W
        mov     [ui_wd + wdraw.ptr], esi
        call    d_send
        mov     eax, [ui_dres]
        ret

; Галочка: первая строка каждого из 7 столбцов (в каждом — 3 точки)
check_top       db 2, 3, 4, 3, 2, 1, 0

; Переключатель 12 × 12: внешнее кольцо — тёмно-серое сверху-слева (D),
; белое снизу-справа (W); внутреннее — чёрное (K) и серое (L); середина
; (i) белая; точка (o) 4 × 4 без углов
radio_pic:
        db      '....DDDD....'
        db      '..DDKKKKDD..'
        db      '.DKKiiiiKKW.'
        db      '.DKiiiiiiLW.'
        db      'DKiiiooiiiLW'
        db      'DKiiooooiiLW'
        db      'DKiiooooiiLW'
        db      'DKiiiooiiiLW'
        db      '.DKiiiiiiLW.'
        db      '.DLLiiiiLLW.'
        db      '..WWLLLLWW..'
        db      '....WWWW....'
%if $ - radio_pic != ROUND * ROUND
%error "radio_pic: не 12 × 12"
%endif
