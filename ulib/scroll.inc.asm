; ============================================================================
;  AsmOS
;  ulib/scroll.inc.asm — библиотека USER: полоса прокрутки (шаг 25)
;
;  Одна и та же полоса — у трёх хозяев:
;     UI_SCROLL   отдельный элемент: значение uie.value, наибольшее —
;                 uie.count, страница — uie.caret (ui_set_range)
;     UI_LIST     справа внутри рамки, если строк больше, чем видно:
;                 значение — первая видимая строка (uie.scroll)
;     UI_COMBO    в выпадающем окне (ui_popup): значение — ui_pop_top
;
;  sb_load переписывает полосу хозяина в ui_sb и считает её части:
;
;     ┌──┐ y           a  — стрелка (квадрат со стороной ширины полосы)
;     │▲ │             t0 — начало дорожки, tl — её длина
;     ├──┤ t0          th — длина ползунка: tl × страница / (наибольшее +
;     │░░│                  страница), не меньше 8
;     ├──┤ tp          tp — начало ползунка: t0 + (tl − th) × значение /
;     │  │ ползунок         наибольшее
;     ├──┤
;     │░░│ дорожка — клетка из белого и серого
;     ├──┤
;     │▼ │
;     └──┘
;
;  Мышь: стрелка — ±1, дорожка — ±страница, ползунок — тащить. Пока
;  держат стрелку, она вдавлена (если указатель над ней).
; ============================================================================

SB              equ 16          ; ширина полосы у списка и выпадающего

SB_NONE         equ 0           ; части полосы
SB_DEC          equ 1           ; стрелка вверх / влево
SB_INC          equ 2           ; стрелка вниз / вправо
SB_PAGE_DEC     equ 3           ; дорожка до ползунка
SB_PAGE_INC     equ 4           ; дорожка после
SB_THUMB        equ 5           ; ползунок

; sb_load: EDI -> хозяин полосы — ui_sb: место, значение, наибольшее,
; страница; затем части (sb_calc). Портит ничего
sb_load:
        pushad
        mov     eax, [edi + uie.type]
        cmp     eax, UI_LIST
        je      .list
        cmp     eax, UI_COMBO
        je      .combo
..@sb_load.element:
        mov     eax, [edi + uie.x]      ; элемент UI_SCROLL
        mov     [ui_sb + sb.x], eax
        mov     eax, [edi + uie.y]
        mov     [ui_sb + sb.y], eax
        mov     eax, [edi + uie.w]
        mov     [ui_sb + sb.w], eax
        mov     edx, [edi + uie.h]
        mov     [ui_sb + sb.h], edx
        xor     ecx, ecx
        cmp     edx, eax
        setg    cl                      ; выше, чем шире, — вертикальная
        mov     [ui_sb + sb.vert], ecx
        mov     eax, [edi + uie.value]
        mov     [ui_sb + sb.pos], eax
        mov     eax, [edi + uie.count]
        mov     [ui_sb + sb.max], eax
        mov     eax, [edi + uie.caret]
        mov     [ui_sb + sb.page], eax
        jmp     .calc
.list:                                  ; список: справа внутри рамки
        mov     eax, [edi + uie.x]
        add     eax, [edi + uie.w]
        sub     eax, 2 + SB
        mov     [ui_sb + sb.x], eax
        mov     eax, [edi + uie.y]
        add     eax, 2
        mov     [ui_sb + sb.y], eax
        mov     eax, [edi + uie.h]
        sub     eax, 4
        mov     [ui_sb + sb.h], eax
        mov     eax, [edi + uie.scroll]
        mov     [ui_sb + sb.pos], eax
        call    list_rows               ; EAX = видно строк
        jmp     .rows
.combo:                                 ; выпадающее окно: внутри чёрной рамки
        mov     eax, [edi + uie.w]
        sub     eax, 1 + SB
        mov     [ui_sb + sb.x], eax
        mov     dword [ui_sb + sb.y], 1
        mov     eax, [ui_pop_rows]
        imul    eax, ROW_H
        mov     [ui_sb + sb.h], eax
        mov     eax, [ui_pop_top]
        mov     [ui_sb + sb.pos], eax
        mov     eax, [ui_pop_rows]
.rows:                                  ; EAX = видно строк
        mov     dword [ui_sb + sb.w], SB
        mov     dword [ui_sb + sb.vert], 1
        mov     [ui_sb + sb.page], eax
        mov     edx, [edi + uie.count]
        sub     edx, eax                ; наибольшее = строк − видно
        jns     .max
        xor     edx, edx
.max:
        mov     [ui_sb + sb.max], edx
.calc:
        call    sb_calc
        popad
        ret

; sb_calc: части полосы ui_sb (a, t0, tl, th, tp) — по месту и значениям
sb_calc:
        pushad
        mov     eax, [ui_sb + sb.w]     ; вдоль: начало, длина; поперёк — a
        mov     ebx, [ui_sb + sb.y]
        mov     ecx, [ui_sb + sb.h]
        cmp     dword [ui_sb + sb.vert], 0
        jne     .along
        mov     eax, [ui_sb + sb.h]
        mov     ebx, [ui_sb + sb.x]
        mov     ecx, [ui_sb + sb.w]
.along:
        mov     edx, ecx                ; стрелки не длиннее половины
        shr     edx, 1
        cmp     eax, edx
        jle     .arrow
        mov     eax, edx
.arrow:
        mov     [ui_sb + sb.a], eax
        add     ebx, eax
        mov     [ui_sb + sb.t0], ebx
        sub     ecx, eax
        sub     ecx, eax
        mov     [ui_sb + sb.tl], ecx    ; ECX = длина дорожки
..@sb_calc.thumb:
        mov     dword [ui_sb + sb.th], 0
        mov     [ui_sb + sb.tp], ebx
        mov     esi, [ui_sb + sb.max]
        test    esi, esi
        jle     .done                   ; двигать нечего — ползунка нет
        mov     edi, [ui_sb + sb.page]
        mov     eax, ecx                ; th = tl × page / (max + page)
        mul     edi
        add     esi, edi
        jz      .done
        div     esi
        cmp     eax, 8
        jge     .min_ok
        mov     eax, 8
.min_ok:
        cmp     eax, ecx
        jle     .max_ok
        mov     eax, ecx
.max_ok:
        mov     [ui_sb + sb.th], eax
        sub     ecx, eax                ; tp = t0 + (tl − th) × pos / max
        mov     eax, ecx
        mul     dword [ui_sb + sb.pos]
        div     dword [ui_sb + sb.max]
        add     eax, [ui_sb + sb.t0]
        mov     [ui_sb + sb.tp], eax
.done:
        popad
        ret

; sb_along: EAX, EDX — точка -> EAX = её координата вдоль полосы
sb_along:
        cmp     dword [ui_sb + sb.vert], 0
        je      .done
        mov     eax, edx
.done:
        ret

; sb_part: EAX, EDX — точка (внутри полосы) -> EAX = часть SB_*
sb_part:
        push    ecx
        call    sb_along
        mov     ecx, [ui_sb + sb.t0]
        cmp     eax, ecx
        jl      .dec
        add     ecx, [ui_sb + sb.tl]
        cmp     eax, ecx
        jge     .inc
        cmp     dword [ui_sb + sb.th], 0
        je      .none
        mov     ecx, [ui_sb + sb.tp]
        cmp     eax, ecx
        jl      .page_dec
        add     ecx, [ui_sb + sb.th]
        cmp     eax, ecx
        jge     .page_inc
        mov     eax, SB_THUMB
        jmp     .done
.dec:
        mov     eax, SB_DEC
        jmp     .done
.inc:
        mov     eax, SB_INC
        jmp     .done
.page_dec:
        mov     eax, SB_PAGE_DEC
        jmp     .done
.page_inc:
        mov     eax, SB_PAGE_INC
        jmp     .done
.none:
        xor     eax, eax
.done:
        pop     ecx
        ret

; sb_inside: EAX, EDX — точка -> CF = 0 — внутри полосы ui_sb
sb_inside:
        push    ecx
        mov     ecx, eax
        sub     ecx, [ui_sb + sb.x]
        jl      .no
        cmp     ecx, [ui_sb + sb.w]
        jge     .no
        mov     ecx, edx
        sub     ecx, [ui_sb + sb.y]
        jl      .no
        cmp     ecx, [ui_sb + sb.h]
        jge     .no
        pop     ecx
        clc
        ret
.no:
        pop     ecx
        stc
        ret

; sb_set: EDI -> хозяин, EAX = новое значение — в пределы [0, наибольшее],
; записать хозяину. Выход: EAX = 1 — значение изменилось
sb_set:
        push    edx
        test    eax, eax
        jns     .min_ok
        xor     eax, eax
.min_ok:
        cmp     eax, [ui_sb + sb.max]
        jle     .max_ok
        mov     eax, [ui_sb + sb.max]
.max_ok:
        cmp     eax, [ui_sb + sb.pos]
        je      .same
        mov     [ui_sb + sb.pos], eax
        mov     edx, [edi + uie.type]
        cmp     edx, UI_LIST
        je      .list
        cmp     edx, UI_COMBO
        je      .combo
        mov     [edi + uie.value], eax
        jmp     .changed
.list:
        mov     [edi + uie.scroll], eax
        jmp     .changed
.combo:
        mov     [ui_pop_top], eax
.changed:
        mov     eax, 1
        pop     edx
        ret
.same:
        xor     eax, eax
        pop     edx
        ret

; sb_down: EDI -> хозяин, EAX, EDX — нажатие внутри полосы (ui_sb
; загружена). Захват части; стрелка — ±1, дорожка — ±страница; ползунок
; — запомнить, где взялись. Выход: EAX = 1 — значение изменилось
sb_down:
        push    ecx
        push    eax
        call    sb_part
        mov     [ui_cap_part], eax
        mov     dword [ui_cap_hot], 1
        mov     ecx, eax
        pop     eax
        cmp     ecx, SB_THUMB
        jne     .step
..@sb_down.thumb:
        call    sb_along                ; ползунок: смещение от его начала
        sub     eax, [ui_sb + sb.tp]
        mov     [ui_cap_off], eax
        xor     eax, eax
        pop     ecx
        ret
.step:
        mov     eax, ecx
        call    sb_step
        pop     ecx
        ret

; sb_step: EDI -> хозяин, EAX = часть -> шаг значения по части;
; EAX = 1 — изменилось
sb_step:
        push    edx
        mov     edx, [ui_sb + sb.pos]
        cmp     eax, SB_DEC
        je      .dec
        cmp     eax, SB_INC
        je      .inc
        cmp     eax, SB_PAGE_DEC
        je      .page_dec
        cmp     eax, SB_PAGE_INC
        je      .page_inc
        xor     eax, eax
        pop     edx
        ret
.dec:
        dec     edx
        jmp     .set
.inc:
        inc     edx
        jmp     .set
.page_dec:
        sub     edx, [ui_sb + sb.page]
        jmp     .set
.page_inc:
        add     edx, [ui_sb + sb.page]
.set:
        mov     eax, edx
        call    sb_set
        pop     edx
        ret

; sb_move: EDI -> хозяин, EAX, EDX — указатель при захвате части полосы
; (ui_sb загружена). Ползунок — значение по месту указателя; стрелка,
; дорожка — вдавлена, пока указатель над той же частью.
; Выход: EAX = 1 — значение изменилось
sb_move:
        push    ecx
        push    edx
        cmp     dword [ui_cap_part], SB_THUMB
        je      .thumb
        push    eax
        call    sb_inside               ; над той же частью?
        mov     ecx, 0
        jc      .hot
        call    sb_part
        cmp     eax, [ui_cap_part]
        jne     .hot
        inc     ecx
.hot:
        mov     [ui_cap_hot], ecx
        pop     eax
        xor     eax, eax
        jmp     .done
..@sb_move.thumb:
.thumb:                                 ; значение = (место − t0) × max /
        call    sb_along                ; (tl − th), с округлением
        sub     eax, [ui_cap_off]
        sub     eax, [ui_sb + sb.t0]
        mov     ecx, [ui_sb + sb.tl]
        sub     ecx, [ui_sb + sb.th]
        jle     .zero
        imul    dword [ui_sb + sb.max] ; EDX:EAX — со знаком
        push    ecx                     ; + половина делителя — к ближайшему
        shr     ecx, 1
        add     eax, ecx
        adc     edx, 0
        pop     ecx
        idiv    ecx
        call    sb_set
        jmp     .done
.zero:
        xor     eax, eax
.done:
        pop     edx
        pop     ecx
        ret

; sb_draw: EDI -> хозяин (ui_sb загружена, окно — ui_dwin): стрелки,
; дорожка, ползунок
sb_draw:
        pushad
        ; стрелка «меньше»
        mov     eax, [ui_sb + sb.x]
        mov     edx, [ui_sb + sb.y]
        call    sb_arrow_box            ; ECX, ESI — размер стрелки
        mov     ebx, SB_DEC
        call    sb_button
        ; стрелка «больше»
        cmp     dword [ui_sb + sb.vert], 0
        je      .h_inc
        add     edx, [ui_sb + sb.h]
        sub     edx, esi
        jmp     .inc
.h_inc:
        add     eax, [ui_sb + sb.w]
        sub     eax, ecx
.inc:
        mov     ebx, SB_INC
        call    sb_button
..@sb_draw.track:
        ; дорожка: клетка белого и серого
        call    sb_track_rect           ; EAX, EDX, ECX, ESI
        mov     bl, 15
        mov     bh, UI_FACE
        call    d_dither
        ; ползунок — выпуклый
        cmp     dword [ui_sb + sb.th], 0
        je      .done
        cmp     dword [ui_sb + sb.vert], 0
        je      .h_thumb
        mov     edx, [ui_sb + sb.tp]
        mov     esi, [ui_sb + sb.th]
        jmp     .thumb
.h_thumb:
        mov     eax, [ui_sb + sb.tp]
        mov     ecx, [ui_sb + sb.th]
.thumb:
        mov     bl, UI_FACE
        call    d_fill
        mov     bl, WB_RAISED
        call    d_bevel
.done:
        popad
        ret

; sb_arrow_box: -> ECX, ESI — ширина и высота кнопки-стрелки
sb_arrow_box:
        mov     ecx, [ui_sb + sb.w]
        mov     esi, [ui_sb + sb.a]
        cmp     dword [ui_sb + sb.vert], 0
        jne     .done
        mov     ecx, [ui_sb + sb.a]
        mov     esi, [ui_sb + sb.h]
.done:
        ret

; sb_track_rect: -> EAX, EDX, ECX, ESI — дорожка
sb_track_rect:
        mov     eax, [ui_sb + sb.x]
        mov     edx, [ui_sb + sb.y]
        mov     ecx, [ui_sb + sb.w]
        mov     esi, [ui_sb + sb.h]
        cmp     dword [ui_sb + sb.vert], 0
        je      .h
        mov     edx, [ui_sb + sb.t0]
        mov     esi, [ui_sb + sb.tl]
        ret
.h:
        mov     eax, [ui_sb + sb.t0]
        mov     ecx, [ui_sb + sb.tl]
        ret

; sb_button: EAX, EDX, ECX, ESI — кнопка-стрелка, EBX = SB_DEC / SB_INC,
; EDI -> хозяин: серая, выпуклая (держат, указатель над ней — вдавлена,
; значок на точку правее и ниже); значок — треугольник
sb_button:
        pushad
        push    ebx
        mov     bl, UI_FACE
        call    d_fill
        mov     bl, WB_RAISED
        call    sb_pressed              ; ZF = 1 — эта часть вдавлена
        pop     ebx
        jne     .raised
        push    ebx
        mov     bl, WB_PRESSED
        call    d_bevel
        pop     ebx
        inc     eax
        inc     edx
        jmp     .glyph
.raised:
        push    ebx
        mov     bl, WB_RAISED
        call    d_bevel
        pop     ebx
.glyph:
        shr     ecx, 1                  ; середина кнопки
        add     eax, ecx
        shr     esi, 1
        add     edx, esi
        dec     ebx                     ; 0 — «меньше», 1 — «больше»
        mov     ecx, ebx
        cmp     dword [ui_sb + sb.vert], 0
        jne     .vert
        add     ecx, 2                  ; 2 — влево, 3 — вправо
.vert:
        mov     bl, 0                   ; двигать нечего или недоступна —
        cmp     dword [ui_sb + sb.max], 0 ; серый значок
        jle     .gray
        cmp     dword [ui_ddis], 0
        je      .arrow
.gray:
        mov     bl, 8
.arrow:
        call    d_arrow
        popad
        ret

; sb_pressed: EDI -> хозяин, [esp + 4] — часть (из sb_button) -> ZF = 1 —
; этот хозяин захвачен, часть та же и указатель над ней
sb_pressed:
        push    eax
        push    edx
        call    elem_id
        cmp     dword [ui_pop], 0       ; полоса выпадающего окна —
        je      .elem                   ; захват ui_pop_cap
        cmp     dword [edi + uie.type], UI_COMBO
        jne     .elem
        cmp     dword [ui_pop_cap], 0
        je      .no
        jmp     .part
.elem:
        cmp     [ui_capture], eax
        jne     .no
.part:
        mov     eax, [esp + 12]         ; EBX из sb_button (push ebx)
        cmp     [ui_cap_part], eax
        jne     .no
        cmp     dword [ui_cap_hot], 0
        je      .no
        cmp     eax, eax
        jmp     .done
.no:
        or      esp, esp
.done:
        pop     edx
        pop     eax
        ret

; d_arrow: EAX, EDX — середина, ECX = 0 вверх / 1 вниз / 2 влево /
; 3 вправо, BL = цвет — треугольник 7 × 4 (четыре отрезка)
d_arrow:
        pushad
        mov     ebp, ecx
        xor     edi, edi                ; EDI = i: 0..3
.line:
        push    eax
        push    edx
        cmp     ebp, 2
        jae     .horizontal
        ; вверх / вниз: строка, длина 7 − 2i
        lea     ecx, [eax + 3]
        sub     ecx, edi                ; x1 = середина + 3 − i
        sub     eax, 3
        add     eax, edi                ; x0 = середина − 3 + i
        mov     esi, edx
        test    ebp, ebp
        jnz     .down
        add     edx, 2                  ; вверх: строка середина + 2 − i
        sub     edx, edi
        jmp     .row
.down:
        dec     edx                     ; вниз: строка середина − 1 + i
        add     edx, edi
.row:
        mov     esi, edx
        jmp     .draw
.horizontal:
        ; влево / вправо: столбец, длина 7 − 2i
        lea     esi, [edx + 3]
        sub     esi, edi
        sub     edx, 3
        add     edx, edi
        cmp     ebp, 2
        jne     .right
        add     eax, 2                  ; влево: столбец середина + 2 − i
        sub     eax, edi
        jmp     .col
.right:
        dec     eax                     ; вправо: столбец середина − 1 + i
        add     eax, edi
.col:
        mov     ecx, eax
.draw:
        call    d_line
        pop     edx
        pop     eax
        inc     edi
        cmp     edi, 4
        jb      .line
        popad
        ret
