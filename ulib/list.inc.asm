; ============================================================================
;  AsmOS
;  ulib/list.inc.asm — библиотека USER: список (шаг 24)
;
;  Строки всех списков процесса — в общем запасе ui_items (UI_ITEMS
;  записей uii): чей список (номер элемента) и номер строки в нём. У
;  списка: uie.count — строк, uie.value — выбранная (UI_NONE — нет),
;  uie.scroll — первая видимая.
;
;     ┌──────────────────────┐  WB_SUNKEN, внутри белое, строки по 13 точек
;     │ Один                 │
;     │█Два█████████████████ │  выбранная — синяя, текст белый; в фокусе —
;     │ Три                  │  пунктир вокруг неё
;     └──────────────────────┘
;
;  Мышь: щелчок — выбрать строку (WE_CHANGED), двойной щелчок по
;  выбранной — WE_COMMAND; колесо — прокрутка. Клавиши: ↑ ↓ Home End
;  PgUp PgDn — выбрать (WE_CHANGED). data — номер строки.
; ============================================================================

; ============================================================================
;  ui_list_add — строка в конец списка
;  Вход: EAX = номер списка, ESI -> строка UTF-8 (до UI_ITEM_MAX − 1 байт)
;  Выход: EAX = номер строки / −E_INVAL (не список) / −E_NOMEM (запас полон)
; ============================================================================
lib_list_add:
        pushad
        call    list_ptr
        jc      .inval
        mov     edx, eax
        mov     ebx, ui_items
        mov     ecx, UI_ITEMS
.free:
        cmp     dword [ebx + uii.owner], 0
        je      .take
        add     ebx, uii_size
        loop    .free
        RET_EAX -E_NOMEM
.take:
        mov     [ebx + uii.owner], edx
        mov     eax, [edi + uie.count]
        mov     [ebx + uii.index], eax
        inc     dword [edi + uie.count]
        push    edi
        lea     edi, [ebx + uii.text]
        mov     ecx, UI_ITEM_MAX
        call    copy_str
        pop     edi
        call    draw_elem
        mov     eax, [ebx + uii.index]
        RET_EAX eax
.inval:
        RET_EAX -E_INVAL

; ============================================================================
;  ui_list_clear — убрать все строки. Вход: EAX = номер списка.
;  Выход: EAX = 0 / −E_INVAL
; ============================================================================
lib_list_clear:
        pushad
        call    list_ptr
        jc      .inval
        call    combo_is_open           ; выпадающий открыт — закрыть
        jne     .closed
        call    combo_close
.closed:
        call    list_free_items
        mov     dword [edi + uie.count], 0
        mov     dword [edi + uie.value], UI_NONE
        mov     dword [edi + uie.scroll], 0
        call    draw_elem
        RET_EAX 0
.inval:
        RET_EAX -E_INVAL

; ============================================================================
;  ui_list_text — текст строки в буфер программы
;  Вход: EAX = номер списка, EDX = номер строки, EDI -> буфер, ECX = размер
;  Выход: EAX = длина (как у ui_get_text) / −E_INVAL
; ============================================================================
lib_list_text:
        pushad
        mov     ebx, edi
        call    list_ptr
        jc      .inval
        call    item_ptr                ; ESI -> строка
        jc      .inval
        lea     esi, [esi + uii.text]
        jecxz   .length
        mov     edi, ebx
        call    copy_str
        RET_EAX eax
.length:
        call    str_len
        RET_EAX eax
.inval:
        RET_EAX -E_INVAL

; list_ptr: EAX = номер -> EDI -> список; CF = 1 — нет или не список
list_ptr:
        call    elem_ptr
        jc      .done
        cmp     dword [edi + uie.type], UI_LIST
        je      .done
        cmp     dword [edi + uie.type], UI_COMBO
        je      .done
        stc
.done:
        ret

; item_ptr: EAX = номер списка, EDX = номер строки -> ESI -> uii;
; CF = 1 — нет такой
item_ptr:
        push    ecx
        mov     esi, ui_items
        mov     ecx, UI_ITEMS
.next:
        cmp     [esi + uii.owner], eax
        jne     .skip
        cmp     [esi + uii.index], edx
        je      .found
.skip:
        add     esi, uii_size
        loop    .next
        pop     ecx
        stc
        ret
.found:
        pop     ecx
        clc
        ret

; list_free_items: EDI -> список — его строки вернуть в запас
list_free_items:
        push    eax
        push    ecx
        push    esi
        call    elem_id
        mov     esi, ui_items
        mov     ecx, UI_ITEMS
.next:
        cmp     [esi + uii.owner], eax
        jne     .skip
        mov     dword [esi + uii.owner], 0
.skip:
        add     esi, uii_size
        loop    .next
        pop     esi
        pop     ecx
        pop     eax
        ret

; list_has_sb: EDI -> список -> CF = 0 — строк больше, чем видно: справа
; полоса прокрутки
list_has_sb:
        push    eax
        call    list_rows
        cmp     eax, [edi + uie.count]
        cmc
        pop     eax
        ret

; list_rows: EDI -> список -> EAX = сколько строк видно (не меньше 1)
list_rows:
        push    edx
        push    ecx
        mov     eax, [edi + uie.h]
        sub     eax, 4
        xor     edx, edx
        mov     ecx, ROW_H
        div     ecx
        test    eax, eax
        jg      .done
        mov     eax, 1
.done:
        pop     ecx
        pop     edx
        ret

; list_show: EDI -> список — сдвинуть так, чтобы выбранная строка была видна
list_show:
        push    eax
        push    edx
        mov     edx, [edi + uie.value]
        test    edx, edx
        js      .done
        cmp     edx, [edi + uie.scroll]
        jge     .not_above
        mov     [edi + uie.scroll], edx ; выше видимых — она первая
        jmp     .done
.not_above:
        call    list_rows
        sub     edx, eax
        inc     edx                     ; ниже — она последняя
        cmp     edx, [edi + uie.scroll]
        jle     .done
        mov     [edi + uie.scroll], edx
.done:
        pop     edx
        pop     eax
        ret

; list_scroll: EDI -> список, EAX = на сколько строк (со знаком) —
; прокрутить в пределах [0, строк − видно], перерисовать
list_scroll:
        push    eax
        push    edx
        add     eax, [edi + uie.scroll]
        mov     edx, [edi + uie.count]
        push    eax
        call    list_rows
        sub     edx, eax                ; EDX = наибольший сдвиг
        pop     eax
        cmp     eax, edx
        jle     .max_ok
        mov     eax, edx
.max_ok:
        test    eax, eax
        jns     .min_ok
        xor     eax, eax
.min_ok:
        mov     [edi + uie.scroll], eax
        call    draw_elem
        pop     edx
        pop     eax
        ret

; list_click: EDI -> список, EAX, EDX — щелчок, EBP -> событие.
; Строка под указателем: другая — выбрать, WE_CHANGED; та же двойным
; щелчком — WE_COMMAND. CF = 0 — событие заменено (программе), 1 — забрать
list_click:
        pushad
..@list_click.sb:
        call    list_has_sb             ; щелчок по полосе прокрутки?
        jc      .rows
        call    sb_load
        call    sb_inside
        jc      .rows
        call    sb_down
        call    draw_elem
        popad
        stc
        ret
.rows:
        sub     edx, [edi + uie.y]
        sub     edx, 2
        js      .take
        mov     eax, edx
        xor     edx, edx
        mov     ecx, ROW_H
        div     ecx
        add     eax, [edi + uie.scroll]
        cmp     eax, [edi + uie.count]
        jae     .take                   ; ниже последней строки
        mov     edx, eax                ; EDX = строка
        mov     ecx, UI_BY_MOUSE
..@list_click.double:
        cmp     edx, [edi + uie.value]
        jne     .select
        cmp     byte [ebp + WEV_CLICKS], 2
        jne     .take
        mov     eax, WE_COMMAND         ; двойной щелчок по выбранной
        call    rewrite
        popad
        clc
        ret
.select:
        mov     [edi + uie.value], edx
        call    list_show
        call    draw_elem
        mov     eax, WE_CHANGED
        call    rewrite
        popad
        clc
        ret
.take:
        popad
        stc
        ret

; list_key — WE_KEY списку в фокусе (из ev_key: EDI -> список, ECX =
; клавиша, EBP -> событие); выход — ev_pass / ev_take
list_key:
        call    list_rows
        mov     ebx, eax                ; EBX = видно строк
        mov     eax, [edi + uie.value]
        mov     edx, eax                ; EDX = новая строка
..@list_key.keys:
        cmp     ch, KEY_UP
        je      .up
        cmp     ch, KEY_DOWN
        je      .down
        cmp     ch, KEY_HOME
        je      .home
        cmp     ch, KEY_END
        je      .end
        cmp     ch, KEY_PAGEUP
        je      .page_up
        cmp     ch, KEY_PAGEDOWN
        je      .page_down
        jmp     ev_pass
.up:
        dec     edx
        jmp     .clamp
.down:
        inc     edx
        jmp     .clamp
.home:
        xor     edx, edx
        jmp     .clamp
.end:
        mov     edx, [edi + uie.count]
        dec     edx
        jmp     .clamp
.page_up:
        sub     edx, ebx
        jmp     .clamp
.page_down:
        add     edx, ebx
.clamp:
        test    ecx, KEV_RELEASED
        jnz     ev_take
        cmp     dword [edi + uie.count], 0
        je      ev_take
        test    eax, eax                ; ничего не было выбрано — первая
        jns     .limits
        xor     edx, edx
.limits:
        test    edx, edx
        jns     .not_neg
        xor     edx, edx
.not_neg:
        cmp     edx, [edi + uie.count]
        jl      .in_range
        mov     edx, [edi + uie.count]
        dec     edx
.in_range:
        cmp     edx, eax
        je      ev_take
        mov     [edi + uie.value], edx
        call    list_show
        call    draw_elem
        mov     eax, WE_CHANGED
        mov     ecx, UI_BY_KEY
        call    rewrite
        jmp     ev_pass

; draw_list: EDI -> список (из draw_elem): вдавленная рамка, белое поле,
; видимые строки; выбранная — синяя; в фокусе — пунктир вокруг выбранной
; (или первой видимой, если ничего не выбрано)
draw_list:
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
        call    d_clip                  ; строки — только внутри рамки
        mov     esi, ROW_H
        push    eax                     ; [esp + 4] = x строк,
        push    edx                     ; [esp] = y первой видимой
        call    list_rows
        mov     ebp, eax                ; EBP = видно строк
        mov     edx, [edi + uie.scroll] ; EDX = номер строки
..@draw_list.rows:
.row:
        test    ebp, ebp
        jz      .rows_done
        cmp     edx, [edi + uie.count]
        jge     .rows_done
        push    edx
        call    elem_id
        push    esi
        call    item_ptr                ; ESI -> строка
        lea     ebx, [esi + uii.text]
        mov     [ui_dtext], ebx         ; (BL дальше — цвет)
        pop     esi
        pop     edx
        jc      .next_row
        push    edx
        mov     eax, edx                ; y строки
        sub     eax, [edi + uie.scroll]
        imul    eax, ROW_H
        add     eax, [esp + 4]
        mov     edx, eax
        mov     eax, [esp + 8]
        call    mark_color              ; текст: чёрный (тёмно-серый)
        mov     cl, bl
        mov     esi, [esp]
        cmp     esi, [edi + uie.value]
        jne     .text
        push    ebx                     ; выбранная: синяя полоса, текст белый
        mov     esi, ROW_H              ; (недоступен — тёмно-серая)
        call    list_row_w
        mov     bl, 1
        cmp     dword [ui_ddis], 0
        je      .bar
        mov     bl, 8
.bar:
        call    d_fill
        pop     ebx
        mov     cl, 15
.text:
        push    eax
        push    edx
        add     eax, 2
        inc     edx
        mov     esi, [ui_dtext]
        mov     bl, cl
        call    d_text
        pop     edx
        pop     eax
        pop     edx
.next_row:
        inc     edx
        dec     ebp
        jmp     .row
.rows_done:
        pop     edx
        pop     eax
        cmp     dword [ui_dfocus], 0
        je      .done
..@draw_list.focus:
        mov     esi, [edi + uie.value]  ; пунктир: выбранная (если видна),
        mov     bl, 15                  ; на синем — белый
        test    esi, esi
        js      .first
        sub     esi, [edi + uie.scroll]
        js      .first
        push    eax
        call    list_rows
        cmp     esi, eax
        pop     eax
        jl      .focus_row
.first:
        xor     esi, esi                ; иначе — первая видимая, чёрный
        mov     bl, 0
.focus_row:
        imul    esi, ROW_H
        add     edx, esi
        call    list_row_w
        mov     esi, ROW_H
        call    d_focus
.done:
..@draw_list.sb:
        call    list_has_sb             ; строк больше, чем видно — полоса
        jc      .no_sb
        call    sb_load
        call    sb_draw
.no_sb:
        ret

; list_row_w: EDI -> список -> ECX = ширина строки (без полосы прокрутки)
list_row_w:
        mov     ecx, [edi + uie.w]
        sub     ecx, 4
        call    list_has_sb
        jc      .done
        sub     ecx, SB
.done:
        ret
