; ============================================================================
;  AsmOS
;  ulib/combo.inc.asm — библиотека USER: выпадающий список (шаг 25)
;
;  Закрытый: вдавленное поле с выбранной строкой и кнопка ▼ справа.
;  Открытый: под ним — всплывающее окно ядра (SYS_WIN_POPUP, без рамки,
;  поверх всех, фокус остаётся у окна программы) со строками; больше
;  COMBO_ROWS строк — с полосой прокрутки.
;
;     ┌────────────────┬──┐
;     │ Два            │▼ │   закрытый; в фокусе — строка синяя
;     └────────────────┴──┘
;     ┌───────────────────┐   ui_pop — id всплывающего окна (одно на
;     │ Один              │   процесс), ui_pop_elem — чей список,
;     │█Два███████████████│   ui_pop_hot — подсвеченная строка,
;     │ Три               │   ui_pop_top — первая видимая
;     └───────────────────┘
;
;  Строки — те же, что у списка (общий запас ui_items, ui_list_add).
;  Закрывается: выбором строки (WE_CHANGED), щелчком мимо (ядро шлёт окну
;  WE_POPUP_END), Esc, F4, Alt+↑/↓, Tab, потерей фокуса окном.
; ============================================================================

COMBO_ROWS      equ 8           ; строк в выпадающем окне, больше — прокрутка

; draw_combo: EDI -> выпадающий список (из draw_elem)
draw_combo:
        mov     eax, [edi + uie.x]
        mov     edx, [edi + uie.y]
        mov     ecx, [edi + uie.w]
        mov     esi, [edi + uie.h]
        mov     bl, WB_SUNKEN
        call    d_bevel
        add     eax, 2
        add     edx, 2
        sub     ecx, 4
        sub     esi, 4
        call    inner_color
        call    d_fill
..@draw_combo.button:
        ; кнопка ▼ — справа внутри рамки; открыт — вдавлена
        add     eax, ecx
        sub     eax, SB
        mov     ecx, SB
        mov     bl, UI_FACE
        call    d_fill
        call    combo_is_open           ; ZF = 1 — открыт
        mov     bl, WB_RAISED
        jne     .bevel
        mov     bl, WB_PRESSED
.bevel:
        call    d_bevel
        pushfd
        add     eax, SB / 2             ; ▼ посередине
        shr     esi, 1
        add     edx, esi
        popfd
        jne     .arrow
        inc     eax
        inc     edx
.arrow:
        mov     ecx, 1                  ; вниз
        call    mark_color
        call    d_arrow
..@draw_combo.text:
        ; строка: в фокусе (и закрыт) — синяя, с пунктиром
        mov     eax, [edi + uie.x]
        add     eax, 3
        mov     edx, [edi + uie.y]
        add     edx, 3
        mov     ecx, [edi + uie.w]
        sub     ecx, 6 + SB
        mov     esi, [edi + uie.h]
        sub     esi, 6
        call    d_clip
        call    mark_color
        cmp     dword [ui_dfocus], 0
        je      .text
        call    combo_is_open
        je      .text
        push    ebx
        mov     bl, 1
        call    d_fill
        mov     bl, 15
        call    d_focus
        pop     ebx
        mov     bl, 15
.text:
        push    ebx
        call    elem_id
        mov     edx, [edi + uie.value]
        call    item_ptr                ; ESI -> строка
        pop     ebx
        jc      .done                   ; ничего не выбрано
        lea     esi, [esi + uii.text]
        mov     eax, [edi + uie.x]
        add     eax, 5
        call    text_y
        call    d_text
.done:
        ret

; combo_is_open: EDI -> выпадающий список -> ZF = 1 — его окно открыто
combo_is_open:
        push    eax
        cmp     dword [ui_pop], 0
        je      .no
        cmp     dword [ui_pop_kind], POP_COMBO
        jne     .no
        call    elem_id
        cmp     [ui_pop_elem], eax
        jmp     .done
.no:
        or      esp, esp
.done:
        pop     eax
        ret

; combo_open: EDI -> выпадающий список — открыть всплывающее окно под ним
; (строк нет — не открывать). Открыто другое — сначала закрыть его
combo_open:
        pushad
        cmp     dword [edi + uie.count], 0
        je      .done
        call    combo_close
        mov     eax, [edi + uie.count]  ; строк в окне — до COMBO_ROWS
        cmp     eax, COMBO_ROWS
        jbe     .rows
        mov     eax, COMBO_ROWS
.rows:
        mov     [ui_pop_rows], eax
        imul    eax, ROW_H
        add     eax, 2                  ; + чёрная рамка
        mov     [ui_pop_h], eax
..@combo_open.popup:
        mov     ebx, [edi + uie.win]    ; SYS_WIN_POPUP: под элементом, его
        mov     ecx, [edi + uie.y]      ; ширины; не влезет вниз — ядро
        add     ecx, [edi + uie.h]      ; поставит над ним
        shl     ecx, 16
        mov     cx, [edi + uie.x]
        mov     edx, eax
        shl     edx, 16
        mov     dx, [edi + uie.w]
        mov     esi, [edi + uie.h]
        SYSCALL SYS_WIN_POPUP
        test    eax, eax
        js      .done
        mov     [ui_pop], eax
        mov     dword [ui_pop_kind], POP_COMBO
        call    elem_id
        mov     [ui_pop_elem], eax
        mov     dword [ui_pop_cap], 0
        mov     eax, [edi + uie.value]  ; подсвечена — выбранная (или первая)
        test    eax, eax
        jns     .hot
        xor     eax, eax
.hot:
        mov     [ui_pop_hot], eax
        mov     dword [ui_pop_top], 0
        call    pop_show
        call    draw_elem               ; кнопка ▼ — вдавлена
        call    draw_popup
.done:
        popad
        ret

; combo_close: закрыть открытое всплывающее окно (если есть); его список —
; перерисовать
pop_close:                              ; (любое: строк или меню — шаг 26)
combo_close:
        pushad
        mov     ebx, [ui_pop]
        test    ebx, ebx
        jz      .done
        mov     dword [ui_pop], 0
        mov     dword [ui_pop_cap], 0
        SYSCALL SYS_WIN_DESTROY
        mov     eax, [ui_pop_elem]
        call    draw_id
.done:
        popad
        ret

; pop_show: EDI -> список — первая видимая строка окна такая, чтобы
; подсвеченная была видна
pop_show:
        push    eax
        mov     eax, [ui_pop_hot]
        cmp     eax, [ui_pop_top]
        jge     .not_above
        mov     [ui_pop_top], eax
        jmp     .done
.not_above:
        sub     eax, [ui_pop_rows]
        inc     eax
        cmp     eax, [ui_pop_top]
        jle     .done
        mov     [ui_pop_top], eax
.done:
        pop     eax
        ret

; pop_has_sb: EDI -> список -> CF = 0 — строк больше, чем в окне
; (есть полоса прокрутки)
pop_has_sb:
        push    eax
        mov     eax, [ui_pop_rows]
        cmp     eax, [edi + uie.count]  ; CF = 1, если видно < строк
        cmc
        pop     eax
        ret

; draw_popup: EDI -> список — всплывающее окно: чёрная рамка, белое поле,
; строки (подсвеченная — синяя), полоса прокрутки
draw_popup:
        pushad
        mov     eax, [ui_pop]
        mov     [ui_dwin], eax
        mov     dword [ui_ddis], 0
        xor     eax, eax
        xor     edx, edx
        mov     ecx, [edi + uie.w]
        mov     esi, [ui_pop_h]
        mov     bl, 0
        call    d_frame
        inc     eax
        inc     edx
        sub     ecx, 2
        sub     esi, 2
        mov     bl, 15
        call    d_fill
        call    pop_has_sb
        jc      .clip
        sub     ecx, SB
.clip:
        call    d_clip                  ; строки — только в своей части
        mov     [ui_dtext], ecx         ; ширина строки
        mov     ebp, [ui_pop_rows]
        mov     edx, [ui_pop_top]       ; EDX = номер строки
..@draw_popup.rows:
.row:
        cmp     edx, [edi + uie.count]
        jge     .rows_done
        push    edx
        call    elem_id
        call    item_ptr                ; ESI -> строка
        pop     edx
        jc      .next
        push    edx
        mov     eax, edx                ; y строки
        sub     eax, [ui_pop_top]
        imul    eax, ROW_H
        inc     eax
        mov     edx, eax
        mov     eax, 1
        mov     bl, 0
        mov     ecx, [esp]
        cmp     ecx, [ui_pop_hot]
        jne     .text
        push    esi
        mov     ecx, [ui_dtext]
        mov     esi, ROW_H
        mov     bl, 1                   ; подсвеченная — синяя
        call    d_fill
        pop     esi
        mov     bl, 15
.text:
        add     eax, 2
        inc     edx
        lea     esi, [esi + uii.text]
        call    d_text
        pop     edx
.next:
        inc     edx
        dec     ebp
        jnz     .row
.rows_done:
        xor     ecx, ecx
        call    d_clip
        call    pop_has_sb
        jc      .done
        call    sb_load                 ; (UI_COMBO — полоса окна)
        call    sb_draw
.done:
        popad
        ret

; pop_row: EDI -> список, EAX, EDX — точка в окне -> EAX = строка под ней;
; CF = 1 — не строка (рамка, полоса, пусто)
pop_row:
        push    ecx
        push    edx
        cmp     eax, 1
        jl      .no
        mov     ecx, [edi + uie.w]
        dec     ecx
        call    pop_has_sb
        jc      .width
        sub     ecx, SB
.width:
        cmp     eax, ecx
        jge     .no
        dec     edx
        js      .no
        mov     eax, edx
        xor     edx, edx
        mov     ecx, ROW_H
        div     ecx
        cmp     eax, [ui_pop_rows]
        jae     .no
        add     eax, [ui_pop_top]
        cmp     eax, [edi + uie.count]
        jae     .no
        pop     edx
        pop     ecx
        clc
        ret
.no:
        pop     edx
        pop     ecx
        stc
        ret

; combo_pick: EDI -> список, EAX = строка, ECX = UI_BY_*, EBP -> событие —
; выбрать её, закрыть окно; изменилось — событие → WE_CHANGED (окно —
; окно списка). CF = 1 — та же строка, события нет
combo_pick:
        push    eax
        push    edx
        call    combo_close
        cmp     eax, [edi + uie.value]
        je      .same
        mov     [edi + uie.value], eax
        mov     edx, eax                ; data = строка
        call    draw_elem
        mov     eax, [edi + uie.win]
        mov     [ebp + wevent.win], eax
        mov     eax, WE_CHANGED
        call    rewrite
        pop     edx
        pop     eax
        clc
        ret
.same:
        pop     edx
        pop     eax
        stc
        ret

; ============================================================================
;  События всплывающего окна (wevent.win = ui_pop) — из lib_event; все
;  забираются, кроме выбора строки (→ WE_CHANGED окну программы)
; ============================================================================
popup_event:
        mov     eax, [ui_pop_elem]
        call    elem_ptr
        jnc     .have
        call    combo_close             ; списка уже нет
        jmp     ev_take
.have:
        mov     ecx, [ebp + wevent.type]
        movsx   eax, word [ebp + wevent.x]
        movsx   edx, word [ebp + wevent.y]
        cmp     ecx, WE_MOUSE_DOWN
        je      .down
        cmp     ecx, WE_MOUSE_MOVE
        je      .move
        cmp     ecx, WE_MOUSE_ENTER
        je      .move
        cmp     ecx, WE_MOUSE_UP
        je      .up
        cmp     ecx, WE_WHEEL
        je      .wheel
        jmp     ev_take
.down:                                  ; полоса — прокрутка; строка — по
        test    byte [ebp + WEV_BUTTONS], 1 ; отпусканию
        jz      ev_take
        call    pop_has_sb
        jc      ev_take
        call    sb_load
        call    sb_inside
        jc      ev_take
        mov     dword [ui_pop_cap], 1
        call    sb_down
        call    draw_popup
        jmp     ev_take
.move:
        cmp     dword [ui_pop_cap], 0
        je      .hover
        call    sb_load
        call    sb_move
        call    draw_popup
        jmp     ev_take
.hover:                                 ; подсветка — строке под указателем
        call    pop_row
        jc      ev_take
        cmp     eax, [ui_pop_hot]
        je      ev_take
        mov     [ui_pop_hot], eax
        call    draw_popup
        jmp     ev_take
.up:
        cmp     dword [ui_pop_cap], 0
        je      .pick
        test    byte [ebp + WEV_BUTTONS], 1
        jnz     ev_take
        mov     dword [ui_pop_cap], 0
        mov     dword [ui_cap_part], 0
        call    draw_popup
        jmp     ev_take
.pick:
..@popup_event.pick:
        call    pop_row
        jc      ev_take
        mov     ecx, UI_BY_MOUSE
        call    combo_pick
        jc      ev_take
        jmp     ev_pass
.wheel:
        call    sb_load
        movsx   eax, byte [ebp + WEV_WHEEL]
        add     eax, [ui_sb + sb.pos]
        call    sb_set
        call    draw_popup
        jmp     ev_take

; ============================================================================
;  combo_key — WE_KEY, когда фокус у выпадающего списка (из ev_key: EDI ->
;  список, ECX = клавиша, ESI -> uiw). Открыт — клавиши окну строк
; ============================================================================
combo_key:
..@combo_key.closed:
        call    combo_toggle_key        ; F4, Alt+↓/↑ — открыть
        jc      .arrows
        test    ecx, KEV_RELEASED
        jnz     ev_take
        call    combo_open
        jmp     ev_take
.arrows:                                ; ↑ ↓ — выбрать соседнюю строку
        mov     eax, [edi + uie.value]
        cmp     ch, KEY_UP
        je      .up
        cmp     ch, KEY_DOWN
        jne     ev_pass
        inc     eax
        jmp     .set
.up:
        dec     eax
.set:
        test    ecx, KEV_RELEASED
        jnz     ev_take
        cmp     dword [edi + uie.count], 0
        je      ev_take
        test    eax, eax
        jns     .low
        xor     eax, eax
.low:
        cmp     eax, [edi + uie.count]
        jl      .high
        mov     eax, [edi + uie.count]
        dec     eax
.high:
        cmp     eax, [edi + uie.value]
        je      ev_take
        mov     [edi + uie.value], eax
        mov     edx, eax                ; data = строка
        call    draw_elem
        mov     eax, WE_CHANGED
        mov     ecx, UI_BY_KEY
        call    rewrite
        jmp     ev_pass

; combo_key_open: окно строк открыто (EDI -> его список, ECX = клавиша)
; (Tab сюда не приходит: ev_key закрывает окно и переводит фокус)
combo_key_open:
        test    ecx, KEV_RELEASED
        jnz     ev_take
        call    combo_toggle_key
        jnc     .close
        cmp     ch, KEY_ESC
        je      .close
        mov     eax, [ui_pop_hot]
        cmp     ch, KEY_UP
        je      .up
        cmp     ch, KEY_DOWN
        je      .down
        cmp     ch, KEY_ENTER
        jne     ev_take                 ; остальное — мимо программы
..@combo_key_open.enter:
        mov     ecx, UI_BY_KEY          ; Enter — выбрать подсвеченную
        call    combo_pick
        jc      ev_take
        jmp     ev_pass
.up:
        dec     eax
        jns     .hot
        xor     eax, eax
        jmp     .hot
.down:
        inc     eax
        cmp     eax, [edi + uie.count]
        jl      .hot
        dec     eax
.hot:
        mov     [ui_pop_hot], eax
        call    pop_show
        call    draw_popup
        jmp     ev_take
.close:
        call    combo_close
        jmp     ev_take

; combo_toggle_key: ECX = клавиша -> CF = 0 — F4 или Alt+↓ / Alt+↑
combo_toggle_key:
        cmp     ch, KEY_F1 + 3          ; F4
        je      .yes
        test    ecx, KMOD_ALT << 16
        jz      .no
        cmp     ch, KEY_DOWN
        je      .yes
        cmp     ch, KEY_UP
        je      .yes
.no:
        stc
        ret
.yes:
        clc
        ret
