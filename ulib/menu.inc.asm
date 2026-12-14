; ============================================================================
;  AsmOS
;  ulib/menu.inc.asm — библиотека USER: меню (шаг 26)
;
;  Полоса меню UI_MENU вверху окна и выпадающие из неё меню; контекстное
;  меню (ui_menu_popup) — то же выпадающее меню, только без полосы.
;
;     ┌──────────────────────────────┐
;     │ Файл  Правка  Справка        │  полоса: открытый заголовок —
;     ├┌─────────────┐───────────────┤  вдавлен, выбранный клавишами —
;     │ │ Открыть...  │              │  выпуклый
;     │ │█Сохранить███│              │  меню — всплывающее окно ядра
;     │ │─────────────│              │  (как у выпадающего списка):
;     │ │ Выход       │              │  рамка окна, пункты по 18 точек,
;     │ └─────────────┘              │  черта — 8
;
;  Описание (uidesc.text у UI_MENU) — меню подряд, каждое — строка с нулём,
;  в конце пустая: 'Файл|Открыть...=1|Сохранить=2|-|Выход=9', 0, ..., 0.
;  Строку библиотека не копирует: она должна жить, пока жив элемент.
;
;  Выбор пункта — WE_COMMAND окну: .x — номер полосы (у контекстного — 0),
;  data — номер команды. Мышь: щелчок по заголовку — открыть (ещё щелчок
;  — закрыть), при открытом — меню следует за указателем по заголовкам;
;  отпускание на пункте — выбрать. Клавиши: F10 или Alt — полоса;
;  ← → — заголовки; ↓ Enter — открыть; ↑ ↓ — пункты; Enter — выбрать;
;  Esc — назад.
; ============================================================================

MENU_ITEM_H     equ 18          ; пункт
MENU_SEP_H      equ 8           ; черта
MENU_PAD        equ 3           ; рамка окна меню
MENU_TEXT_X     equ 20          ; текст пункта — от левого края
MENU_TITLE_PAD  equ 6           ; поля заголовка в полосе
uie.menu        equ uie.caret   ; у полосы меню: -> описание

; ----------------------------------------------------------------------------
;  Разбор описания
; ----------------------------------------------------------------------------

; menu_ptr: EDI -> полоса, EAX = номер меню -> ESI -> его строка
; (заголовок); CF = 1 — нет такого
menu_ptr:
        push    eax
        push    ecx
        mov     ecx, eax                ; ECX = сколько строк пропустить
        mov     esi, [edi + uie.menu]
        test    esi, esi
        jz      .no
.next:
        cmp     byte [esi], 0
        je      .no                     ; пустая строка — конец описания
        jecxz   .found
.skip:
        lodsb                           ; к следующей строке
        test    al, al
        jnz     .skip
        dec     ecx
        jmp     .next
.found:
        pop     ecx
        pop     eax
        clc
        ret
.no:
        pop     ecx
        pop     eax
        stc
        ret

; seg_copy: ESI -> текст — скопировать в ui_tmp до «|», «=» или нуля
; (не больше UI_TEXT_MAX − 1). Выход: ESI -> на остановившем символе
seg_copy:
        push    eax
        push    ecx
        push    edi
        mov     edi, ui_tmp
        mov     ecx, UI_TEXT_MAX - 1
.copy:
        mov     al, [esi]
        test    al, al
        jz      .end
        cmp     al, '|'
        je      .end
        cmp     al, '='
        je      .end
        inc     esi
        jecxz   .copy                   ; (не влезает — пропустить)
        stosb
        dec     ecx
        jmp     .copy
.end:
        mov     byte [edi], 0
        pop     edi
        pop     ecx
        pop     eax
        ret

; menu_item: ESI -> пункт (в строке пунктов) -> текст в ui_tmp, EAX = номер
; команды (нет «=» — 0), ESI -> следующий пункт; CF = 1 — пунктов больше нет
menu_item:
        cmp     byte [esi], 0
        je      .end
        call    seg_copy
        xor     eax, eax
        cmp     byte [esi], '='
        jne     .skip
        inc     esi
.digit:                                 ; номер — десятичный
        push    edx
        movzx   edx, byte [esi]
        sub     edx, '0'
        cmp     edx, 9
        ja      .digits_done
        imul    eax, 10
        add     eax, edx
        inc     esi
        pop     edx
        jmp     .digit
.digits_done:
        pop     edx
.skip:                                  ; до «|» или конца
        cmp     byte [esi], 0
        je      .done
        cmp     byte [esi], '|'
        je      .bar
        inc     esi
        jmp     .skip
.bar:
        inc     esi
.done:
        clc
        ret
.end:
        stc
        ret

; menu_items: ESI -> строка меню -> ESI -> её пункты (за первой «|»)
menu_items:
        call    seg_copy                ; (заголовок — в ui_tmp)
        cmp     byte [esi], 0
        je      .done
        inc     esi
.done:
        ret

; is_sep: ui_tmp — пункт -> ZF = 1 — черта («-»)
is_sep:
        cmp     word [ui_tmp], '-'
        ret

; ----------------------------------------------------------------------------
;  Полоса
; ----------------------------------------------------------------------------

; menu_title_box: EDI -> полоса, EAX = номер меню -> EAX = x, ECX = ширина
; заголовка; CF = 1 — нет такого
menu_title_box:
        push    edx
        push    esi
        mov     edx, eax                ; EDX = сколько пройти
        mov     eax, [edi + uie.x]
        add     eax, 2
        xor     ecx, ecx
.next:
        push    eax
        mov     eax, ecx
        call    menu_ptr
        pop     eax
        jc      .done
        push    eax
        call    seg_copy
        mov     esi, ui_tmp
        call    d_width
        add     eax, MENU_TITLE_PAD * 2
        mov     esi, eax                ; ESI = ширина этого
        pop     eax
        cmp     ecx, edx
        je      .found
        add     eax, esi
        inc     ecx
        jmp     .next
.found:
        mov     ecx, esi
        clc
.done:
        pop     esi
        pop     edx
        ret

; menu_title_at: EDI -> полоса, EAX = x -> EAX = номер заголовка под ним;
; CF = 1 — мимо
menu_title_at:
        push    ecx
        push    edx
        mov     edx, eax
        xor     eax, eax
.next:
        push    eax
        call    menu_title_box          ; EAX = x, ECX = ширина
        jc      .none
        cmp     edx, eax
        jl      .miss
        add     eax, ecx
        cmp     edx, eax
        jl      .hit
.miss:
        pop     eax
        inc     eax
        jmp     .next
.hit:
        pop     eax
        pop     edx
        pop     ecx
        clc
        ret
.none:
        pop     eax
        pop     edx
        pop     ecx
        stc
        ret

; menu_count: EDI -> полоса -> EAX = сколько меню
menu_count:
        push    esi
        xor     eax, eax
.next:
        call    menu_ptr
        jc      .done
        inc     eax
        jmp     .next
.done:
        pop     esi
        ret

; draw_menubar: EDI -> полоса (из draw_elem): заголовки; выбранный
; клавишами — выпуклый, открытый — вдавленный
draw_menubar:
        xor     ebp, ebp                ; EBP = номер меню
.title:
        mov     eax, ebp
        call    menu_title_box          ; EAX = x, ECX = ширина
        jc      .done
        mov     edx, [edi + uie.y]
        inc     edx
        mov     esi, [edi + uie.h]
        sub     esi, 2
        mov     dword [ui_dtext], 0     ; сдвиг текста (вдавлен — 1)
..@draw_menubar.state:
        push    eax
        call    elem_id
        cmp     [ui_menu_bar], eax
        pop     eax
        jne     .text
        cmp     [ui_menu_title], ebp
        jne     .text
        call    menu_is_open
        jne     .raised
        mov     bl, WB_THIN             ; открыт — вдавлен
        call    d_bevel
        mov     dword [ui_dtext], 1
        jmp     .text
.raised:
        call    thin_raised             ; выбран клавишами — выпуклый
.text:
        add     eax, MENU_TITLE_PAD
        add     eax, [ui_dtext]
        call    text_y
        add     edx, [ui_dtext]
        push    eax
        mov     eax, ebp
        call    menu_ptr
        call    seg_copy
        pop     eax
        mov     esi, ui_tmp
        mov     bl, 0
        call    d_label
        inc     ebp
        jmp     .title
.done:
        ret

; thin_raised: EAX, EDX, ECX, ESI — выпуклая рамка в одну точку: белая
; сверху-слева, тёмно-серая снизу-справа
thin_raised:
        pushad
        lea     edi, [eax + ecx - 1]    ; EDI = x1
        lea     ebp, [edx + esi - 1]    ; EBP = y1
        mov     ecx, edi                ; верх: (x0, y0) — (x1, y0)
        mov     esi, edx
        mov     bl, 15
        call    d_line
        mov     ecx, eax                ; лево: (x0, y0) — (x0, y1)
        mov     esi, ebp
        call    d_line
        mov     bl, 8
        mov     edx, ebp                ; низ: (x0, y1) — (x1, y1)
        mov     ecx, edi
        call    d_line
        mov     eax, edi                ; право: (x1, y0) — (x1, y1)
        mov     edx, [esp + 20]         ; (y0 — EDX из кадра PUSHAD)
        call    d_line
        popad
        ret

; menu_is_open: EDI -> полоса -> ZF = 1 — её меню открыто
menu_is_open:
        push    eax
        cmp     dword [ui_pop], 0
        je      .no
        cmp     dword [ui_pop_kind], POP_MENU
        jne     .no
        call    elem_id
        cmp     [ui_pop_elem], eax
        jmp     .done
.no:
        or      esp, esp
.done:
        pop     eax
        ret

; ----------------------------------------------------------------------------
;  Окно меню
; ----------------------------------------------------------------------------

; menu_open: EDI -> полоса, EAX = номер меню — открыть его окно под
; заголовком (открыто другое — закрыть)
menu_open:
        pushad
        call    pop_close
        mov     ebx, [edi + uie.win]
        mov     [ui_dwin], ebx
        mov     [ui_menu_title], eax
        call    elem_id
        mov     [ui_menu_bar], eax
        mov     eax, [ui_menu_title]
        call    menu_ptr
        jc      .done
        call    menu_items              ; ESI -> пункты
        mov     eax, [ui_menu_title]
        call    menu_title_box          ; EAX = x
        mov     ecx, eax
        mov     edx, [edi + uie.y]
        add     edx, [edi + uie.h]
        mov     ebp, [edi + uie.h]
        call    elem_id
        push    eax
        mov     eax, ecx
        pop     ecx                     ; ECX = чьё (номер полосы)
        call    menu_popup_at
        call    draw_elem               ; заголовок — вдавлен
.done:
        popad
        ret

; menu_popup_at: EBX = окно-хозяин, EAX, EDX — левый верхний угол (в его
; рабочей области), EBP = высота якоря, ESI -> пункты, ECX = чьё (номер
; полосы; 0 — контекстное) — окно меню: размер по пунктам, SYS_WIN_POPUP
menu_popup_at:
        pushad
        mov     [ui_dwin], ebx
        mov     [ui_menu_str], esi
        mov     [ui_menu_owner], ebx
        mov     [ui_pop_elem], ecx
        ; размер: высота — пункты и черты, ширина — по самому длинному
        xor     ecx, ecx                ; ECX = высота
        xor     edi, edi                ; EDI = ширина текста
.measure:
        call    menu_item
        jc      .measured
        call    is_sep
        je      .sep
        add     ecx, MENU_ITEM_H
        push    eax
        push    esi
        mov     esi, ui_tmp
        call    d_width
        cmp     eax, edi
        jbe     .narrow
        mov     edi, eax
.narrow:
        pop     esi
        pop     eax
        jmp     .measure
.sep:
        add     ecx, MENU_SEP_H
        jmp     .measure
.measured:
        add     ecx, MENU_PAD * 2
        add     edi, MENU_TEXT_X + 24
        mov     [ui_menu_w], edi
        mov     [ui_menu_h], ecx
..@menu_popup_at.popup:
        mov     esi, ebp                ; высота якоря
        mov     ecx, [esp + 20]         ; EDX (y) из кадра PUSHAD
        shl     ecx, 16
        mov     cx, [esp + 28]          ; EAX (x)
        mov     edx, [ui_menu_h]
        shl     edx, 16
        mov     dx, [ui_menu_w]
        SYSCALL SYS_WIN_POPUP           ; EBX = хозяин
        test    eax, eax
        js      .done
        mov     [ui_pop], eax
        mov     dword [ui_pop_kind], POP_MENU
        mov     dword [ui_pop_cap], 0
        mov     dword [ui_menu_hot], -1
        call    draw_menu_popup
.done:
        popad
        ret

; menu_item_y: EAX = номер пункта -> EDX = его y в окне меню, ui_tmp —
; текст, EAX = номер команды; CF = 1 — нет такого
menu_item_y:
        push    ecx
        push    esi
        mov     ecx, eax
        mov     esi, [ui_menu_str]
        mov     edx, MENU_PAD
.next:
        call    menu_item
        jc      .done
        jecxz   .found
        push    eax
        call    is_sep
        pop     eax
        mov     eax, MENU_ITEM_H
        jne     .add
        mov     eax, MENU_SEP_H
.add:
        add     edx, eax
        dec     ecx
        jmp     .next
.found:
        clc
.done:
        pop     esi
        pop     ecx
        ret

; menu_item_at: EDX = y в окне меню -> EAX = номер пункта (не черта);
; CF = 1 — нет
menu_item_at:
        push    ebx
        push    ecx
        xor     ecx, ecx
.next:
        mov     eax, ecx
        push    edx
        call    menu_item_y             ; EDX = y пункта
        mov     ebx, edx
        pop     edx
        jc      .no
        cmp     edx, ebx
        jl      .no
        push    eax
        call    is_sep
        pop     eax
        mov     eax, MENU_ITEM_H
        jne     .height
        mov     eax, MENU_SEP_H
.height:
        add     ebx, eax
        cmp     edx, ebx
        jl      .this
        inc     ecx
        jmp     .next
.this:
        call    is_sep
        je      .no
        mov     eax, ecx
        pop     ecx
        pop     ebx
        clc
        ret
.no:
        pop     ecx
        pop     ebx
        stc
        ret

; draw_menu_popup: окно меню — рамка окна, пункты; подсвеченный — синий
draw_menu_popup:
        pushad
        mov     eax, [ui_pop]
        mov     [ui_dwin], eax
        mov     dword [ui_ddis], 0
        xor     eax, eax
        xor     edx, edx
        mov     ecx, [ui_menu_w]
        mov     esi, [ui_menu_h]
        mov     bl, UI_FACE
        call    d_fill
        mov     bl, WB_WINDOW
        call    d_bevel
        xor     ebp, ebp                ; EBP = номер пункта
..@draw_menu_popup.items:
.item:
        mov     eax, ebp
        call    menu_item_y             ; EDX = y, ui_tmp — текст
        jc      .done
        call    is_sep
        je      .sep
        mov     bl, 0
        cmp     ebp, [ui_menu_hot]
        jne     .text
        mov     eax, MENU_PAD           ; подсвеченный — синяя полоса
        mov     ecx, [ui_menu_w]
        sub     ecx, MENU_PAD * 2
        mov     esi, MENU_ITEM_H
        mov     bl, 1
        call    d_fill
        mov     bl, 15
.text:
        mov     eax, MENU_TEXT_X
        add     edx, (MENU_ITEM_H - PF_H) / 2
        mov     esi, ui_tmp
        call    d_text
        jmp     .next
.sep:                                   ; черта: тёмно-серая и под ней белая
        add     edx, MENU_SEP_H / 2 - 1
        mov     eax, MENU_PAD + 1
        mov     ecx, [ui_menu_w]
        sub     ecx, MENU_PAD + 2
        mov     esi, edx
        mov     bl, 8
        call    d_line
        inc     edx
        inc     esi
        mov     bl, 15
        call    d_line
.next:
        inc     ebp
        jmp     .item
.done:
        popad
        ret

; menu_end: закрыть окно меню, полосу — выключить, перерисовать
menu_end:
        push    eax
        push    edi
        cmp     dword [ui_pop_kind], POP_MENU
        jne     .bar
        call    pop_close
.bar:
        mov     eax, [ui_menu_bar]
        mov     dword [ui_menu_bar], 0
        call    draw_id
        pop     edi
        pop     eax
        ret

; menu_choose: EAX = номер пункта, ECX = UI_BY_*, EBP -> событие — пункт
; выбран: событие → WE_COMMAND окну-хозяину (.x — полоса или 0, data —
; номер команды); меню закрыть. CF = 1 — черта или нет такого
menu_choose:
        push    eax
        push    edx
        push    edi
        call    menu_item_y             ; EAX = номер команды
        jc      .no
        call    is_sep
        je      .no
        mov     edx, eax
        mov     eax, [ui_menu_owner]
        mov     [ebp + wevent.win], eax
        mov     dword [ebp + wevent.type], WE_COMMAND
        mov     [ebp + wevent.data], edx
        mov     eax, [ui_pop_elem]
        mov     [ebp + wevent.elem], ax
        mov     [ebp + wevent.how], cx
        call    menu_end
        pop     edi
        pop     edx
        pop     eax
        clc
        ret
.no:
        pop     edi
        pop     edx
        pop     eax
        stc
        ret

; ----------------------------------------------------------------------------
;  ui_menu_popup — контекстное меню (шаг 26)
;  Вход: EBX = окно, EAX, EDX — где (в его рабочей области), ESI -> пункты
;        ('Копировать=1|-|Вставить=2'; строка должна жить, пока меню
;        открыто)
;  Выход: EAX = 0 / < 0 — ошибка. Выбор придёт событием WE_COMMAND:
;         .x = 0, data = номер команды. Щелчок мимо, Esc — закрыто без выбора
; ----------------------------------------------------------------------------
lib_menu_popup:
        pushad
        push    eax
        call    menu_end
        pop     eax
        xor     ecx, ecx                ; чьё — ничьё (0)
        xor     ebp, ebp                ; якоря нет
        call    menu_popup_at
        mov     eax, [ui_pop]
        test    eax, eax
        jz      .fail
        RET_EAX 0
.fail:
        RET_EAX -E_NOMEM

; ----------------------------------------------------------------------------
;  События
; ----------------------------------------------------------------------------

; menu_popup_event — событие окна меню (из lib_event, wevent.win = ui_pop)
menu_popup_event:
        mov     ecx, [ebp + wevent.type]
        movsx   edx, word [ebp + wevent.y]
        cmp     ecx, WE_MOUSE_MOVE
        je      .hover
        cmp     ecx, WE_MOUSE_ENTER
        je      .hover
        cmp     ecx, WE_MOUSE_UP
        jne     ev_take
..@menu_popup_event.up:
        call    menu_item_at            ; отпустили на пункте — выбрать
        jc      ev_take
        mov     ecx, UI_BY_MOUSE
        call    menu_choose
        jc      ev_take
        jmp     ev_pass
.hover:
        mov     eax, -1
        call    menu_item_at
        jnc     .hot
        mov     eax, -1
.hot:
        cmp     eax, [ui_menu_hot]
        je      ev_take
        mov     [ui_menu_hot], eax
        call    draw_menu_popup
        jmp     ev_take

; menu_down — WE_MOUSE_DOWN по полосе (EDI -> полоса, EAX = x): щелчок по
; заголовку — открыть; по открытому (или только что закрытому этим
; щелчком) — закрыть
menu_down:
        mov     ebx, [edi + uie.win]    ; (захват — как у всех: отпускание
                                        ; заберёт ev_up)
        mov     [ui_dwin], ebx
        call    menu_title_at
        jc      .off
        call    menu_is_open
        jne     .closed
        cmp     eax, [ui_menu_title]
        je      .off                    ; тот же — закрыть
        jmp     .open
.closed:
        push    eax
        call    elem_id
        cmp     eax, [ui_prev_closed]
        pop     eax
        jne     .open
        cmp     eax, [ui_closed_title]
        je      ev_take                 ; этим щелчком и закрыли
.open:
        call    menu_open
        jmp     ev_take
.off:
        call    menu_end
        jmp     ev_take

; menu_hover — WE_MOUSE_MOVE окна полосы с открытым меню (EBX = окно):
; указатель над другим заголовком — открыть его. Событие — дальше
menu_hover:
        pushad
        cmp     dword [ui_pop_kind], POP_MENU
        jne     .done
        mov     eax, [ui_pop_elem]
        call    elem_ptr
        jc      .done
        cmp     [edi + uie.win], ebx
        jne     .done
        movsx   eax, word [ebp + wevent.x]
        movsx   edx, word [ebp + wevent.y]
        call    inside
        jc      .done
        mov     [ui_dwin], ebx
        call    menu_title_at
        jc      .done
        cmp     eax, [ui_menu_title]
        je      .done
        call    menu_open
.done:
        popad
        ret

; menu_toggle: EBX = окно — F10 / Alt: полоса выключена — включить первую
; полосу окна (заголовок 0), включена — выключить. CF = 1 — полосы нет
menu_toggle:
        pushad
        cmp     dword [ui_menu_bar], 0
        je      .find
        call    menu_end
        popad
        clc
        ret
.find:
        mov     edi, ui_elems
        mov     ecx, UI_MAX
.next:
        cmp     dword [edi + uie.type], UI_MENU
        jne     .skip
        cmp     [edi + uie.win], ebx
        je      .found
.skip:
        add     edi, uie_size
        loop    .next
        popad
        stc
        ret
.found:
        call    pop_close
        call    elem_id
        mov     [ui_menu_bar], eax
        mov     dword [ui_menu_title], 0
        call    draw_elem
        popad
        clc
        ret

; menu_key — WE_KEY, когда полоса включена или меню открыто (из ev_key:
; ECX = клавиша, EBP -> событие); выход — ev_pass / ev_take
menu_key:
        test    ecx, KEV_RELEASED
        jnz     ev_take
        cmp     ch, KEY_ESC
        je      .esc
        cmp     dword [ui_pop], 0       ; открыто окно меню?
        je      .bar
        cmp     dword [ui_pop_kind], POP_MENU
        jne     .bar
..@menu_key.open:
        cmp     ch, KEY_UP
        je      .up
        cmp     ch, KEY_DOWN
        je      .down
        cmp     ch, KEY_ENTER
        je      .enter
        cmp     ch, KEY_LEFT
        je      .left
        cmp     ch, KEY_RIGHT
        je      .right
        jmp     ev_take
.up:
        mov     edx, -1
        jmp     .move
.down:
        mov     edx, 1
.move:                                  ; к соседнему пункту (не черте),
        call    menu_last               ; по кругу
        inc     eax
        mov     ebx, eax                ; EBX = пунктов
        test    ebx, ebx
        jz      ev_take
        mov     eax, [ui_menu_hot]
        test    eax, eax
        jns     .walk
        mov     eax, -1                 ; ничего не подсвечено: ↓ — первый,
        cmp     edx, 0                  ; ↑ — последний
        jg      .walk
        mov     eax, ebx
.walk:
        mov     ecx, ebx
.step:
        add     eax, edx
        jns     .not_neg
        add     eax, ebx
.not_neg:
        cmp     eax, ebx
        jb      .in_range
        sub     eax, ebx
.in_range:
        push    eax
        push    edx
        call    menu_item_y             ; (ui_tmp — текст пункта)
        call    is_sep
        pop     edx
        pop     eax
        jne     .got
        loop    .step
        jmp     ev_take
.got:
        mov     [ui_menu_hot], eax
        call    draw_menu_popup
        jmp     ev_take
.enter:
        mov     eax, [ui_menu_hot]
        mov     ecx, UI_BY_KEY
        call    menu_choose
        jc      ev_take
        jmp     ev_pass
.left:
        mov     edx, -1
        jmp     .switch
.right:
        mov     edx, 1
.switch:                                ; соседнее меню полосы — открыть
        mov     eax, [ui_menu_bar]
        call    elem_ptr
        jc      ev_take
        call    menu_neighbour
        call    menu_open
        jmp     ev_take
.esc:
        cmp     dword [ui_pop], 0
        je      .off
        cmp     dword [ui_pop_kind], POP_MENU
        jne     .off
        call    pop_close               ; Esc: меню закрыть, полоса остаётся
        mov     eax, [ui_menu_bar]
        call    draw_id
        cmp     dword [ui_menu_bar], 0
        jne     ev_take
.off:
        call    menu_end
        jmp     ev_take
.bar:                                   ; полоса включена, меню закрыто
        mov     eax, [ui_menu_bar]
        call    elem_ptr
        jc      ev_take
        cmp     ch, KEY_LEFT
        je      .bar_left
        cmp     ch, KEY_RIGHT
        je      .bar_right
        cmp     ch, KEY_DOWN
        je      .bar_open
        cmp     ch, KEY_ENTER
        je      .bar_open
        jmp     ev_take
.bar_left:
        mov     edx, -1
        call    menu_neighbour
        mov     [ui_menu_title], eax
        call    draw_elem
        jmp     ev_take
.bar_right:
        mov     edx, 1
        call    menu_neighbour
        mov     [ui_menu_title], eax
        call    draw_elem
        jmp     ev_take
.bar_open:
        mov     eax, [ui_menu_title]
        call    menu_open
        mov     dword [ui_menu_hot], -1 ; ↓ дальше выберет первый пункт
        jmp     ev_take

; menu_neighbour: EDI -> полоса, EDX = ±1 -> EAX = соседний заголовок
; (по кругу)
menu_neighbour:
        push    ecx
        call    menu_count
        mov     ecx, eax
        mov     eax, [ui_menu_title]
        add     eax, edx
        jns     .not_neg
        add     eax, ecx
.not_neg:
        cmp     eax, ecx
        jb      .done
        sub     eax, ecx
.done:
        pop     ecx
        ret

; menu_last: -> EAX = номер последнего пункта окна меню
menu_last:
        push    edx
        xor     eax, eax
.next:
        push    eax
        call    menu_item_y
        pop     eax
        jc      .done
        inc     eax
        jmp     .next
.done:
        dec     eax
        pop     edx
        ret
