; ============================================================================
;  AsmOS
;  kernel/wmtest.inc.asm — самопроверка оконной системы (часть make test)
;
;  Холст — на маленьком буфере. Оконная система — по-настоящему: графика,
;  окна ядра (владелец — процесс 0) и окно программы wintest; мышь —
;  событиями, которые тест подаёт прямо в wm_mouse; результат — по
;  точкам, прочитанным обратно из плоскостей VGA.
; ============================================================================

; ST_WMOUSE x, y, кнопки, изменились — событие мыши в оконную систему
%macro ST_WMOUSE 4
        mov     word [st_wm_ev + mouse_event.x], %1
        mov     word [st_wm_ev + mouse_event.y], %2
        mov     byte [st_wm_ev + mouse_event.buttons], %3
        mov     byte [st_wm_ev + mouse_event.changed], %4
        mov     esi, st_wm_ev
        call    wm_mouse
%endmacro

; ST_WHIT x, y, окно (переменная), часть, метка — wm_hit не то: переход
%macro ST_WHIT 5
        mov     eax, %1
        mov     edx, %2
        call    wm_hit
        cmp     esi, %3
        jne     %5
        cmp     ecx, %4
        jne     %5
%endmacro

; ST_CVPX x, y, цвет, метка — точка холста st_cv
%macro ST_CVPX 4
        cmp     byte [st_cv_buf + (%2) * ST_CV_W + (%1)], %3
        jne     %4
%endmacro

; ST_WWHEEL x, y, кнопки, шаги — событие колеса мыши (шаг 20)
%macro ST_WWHEEL 4
        mov     byte [st_wm_ev + mouse_event.wheel], %4
        ST_WMOUSE %1, %2, %3, 0
        mov     byte [st_wm_ev + mouse_event.wheel], 0
%endmacro

; ST_EV тип, маска, значение — строка таблицы для st_wm_expect:
; (data & маска) = значение; маска 0 — data не проверять
%macro ST_EV 3
        dd      %1, %2, %3
%endmacro

ST_CV_W         equ 32
ST_CV_H         equ 16

selftest_wm:
        KPRINTF `Self-test: window system\n`
        call    kheap_check
        mov     eax, [heap_stat_used_blocks]
        mov     [st_exec_blocks0], eax
        mov     eax, [heap_end]
        mov     [st_heap_end0], eax
        mov     eax, [pmm_free_count]
        mov     [st_proc_free0], eax

        ; --- Холст ---
        mov     edi, st_cv_buf
        mov     ecx, ST_CV_W * ST_CV_H
        xor     al, al
        rep     stosb
        mov     ebp, st_cv
        mov     eax, st_cv_buf
        mov     ecx, ST_CV_W
        mov     edx, ST_CV_H
        call    cv_init
        mov     eax, -5                 ; наполовину за левым верхним углом
        mov     edx, -5
        mov     ecx, 10
        mov     esi, 10
        mov     bl, 7
        call    cv_fill
        ST_CVPX 0, 0, 7, .cv1_bad
        ST_CVPX 4, 4, 7, .cv1_bad
        ST_CVPX 5, 4, 0, .cv1_bad
        ST_CVPX 4, 5, 0, .cv1_bad
        mov     eax, 28                 ; за правым нижним
        mov     edx, 12
        mov     ecx, 100
        mov     esi, 100
        mov     bl, 9
        call    cv_fill
        ST_CVPX 31, 15, 9, .cv1_bad
        ST_CVPX 27, 15, 0, .cv1_bad
.cv1_bad:
        ST_CHECK "canvas: fill clipped at all edges (negative coordinates)"
        mov     eax, 8                  ; отсечение [8, 16) × [0, 16)
        xor     edx, edx
        mov     ecx, 16
        mov     esi, ST_CV_H
        call    cv_set_clip
        xor     eax, eax
        xor     edx, edx
        mov     ecx, ST_CV_W
        mov     esi, ST_CV_H
        mov     bl, 2
        call    cv_fill
        ST_CVPX 7, 8, 0, .clip_bad
        ST_CVPX 8, 8, 2, .clip_bad
        ST_CVPX 15, 8, 2, .clip_bad
        ST_CVPX 16, 8, 0, .clip_bad
.clip_bad:
        ST_CHECK "canvas: clip rectangle"
        mov     eax, st_cv_buf
        mov     ecx, ST_CV_W
        mov     edx, ST_CV_H
        call    cv_init                 ; отсечение — снова весь холст
        mov     eax, 20
        mov     edx, 2
        mov     ecx, 30
        mov     esi, 7
        mov     bl, 12
        call    cv_line
        ST_CVPX 20, 2, 12, .line_bad
        ST_CVPX 30, 7, 12, .line_bad
.line_bad:
        ST_CHECK "canvas: line endpoints"
        mov     eax, -2                 ; картинка 4 × 4 с (−2, −2): в (0, 0)
        mov     edx, -2                 ; попадает её точка (2, 2)
        mov     ecx, 4
        mov     esi, 4
        mov     edi, st_cv_src
        mov     ebx, 4
        call    cv_blit
        ST_CVPX 0, 0, 0x22, .blit_bad
        ST_CVPX 1, 1, 0x33, .blit_bad
        ST_CVPX 2, 2, 7, .blit_bad      ; (за картинкой — прежнее)
.blit_bad:
        ST_CHECK "canvas: blit clipped, source offset accordingly"

        ; --- Объёмные рамки (шаг 22) ---
        mov     eax, st_cv_buf          ; холст заново (отсечение — весь),
        mov     ecx, ST_CV_W            ; залит красным
        mov     edx, ST_CV_H
        call    cv_init
        xor     eax, eax
        xor     edx, edx
        mov     ecx, ST_CV_W
        mov     esi, ST_CV_H
        mov     bl, 4
        call    cv_fill
        mov     eax, 2                  ; выпуклая 10 × 8 в (2, 2)
        mov     edx, 2
        mov     ecx, 10
        mov     esi, 8
        mov     bl, CV_BEVEL_RAISED
        call    cv_bevel
        ST_CVPX 2, 2, 15, .bevel_bad    ; внешняя: свет
        ST_CVPX 11, 9, 0, .bevel_bad    ;          тень
        ST_CVPX 11, 2, 0, .bevel_bad    ; углы справа-сверху и слева-снизу —
        ST_CVPX 2, 9, 0, .bevel_bad     ; тени
        ST_CVPX 3, 3, 7, .bevel_bad     ; внутренняя: свет
        ST_CVPX 10, 8, 8, .bevel_bad    ;             тень
        ST_CVPX 6, 6, 4, .bevel_bad     ; середина не тронута
        mov     eax, 14                 ; рамка окна 10 × 8 в (14, 2)
        mov     bl, CV_BEVEL_WINDOW
        call    cv_bevel
        ST_CVPX 14, 2, 7, .bevel_bad
        ST_CVPX 15, 3, 15, .bevel_bad
        ST_CVPX 23, 9, 0, .bevel_bad
        ST_CVPX 22, 8, 8, .bevel_bad
        mov     eax, 26                 ; тонкая 5 × 5 в (26, 2)
        mov     ecx, 5
        mov     esi, 5
        mov     bl, CV_BEVEL_THIN
        call    cv_bevel
        ST_CVPX 26, 2, 8, .bevel_bad
        ST_CVPX 30, 6, 15, .bevel_bad
        ST_CVPX 27, 3, 4, .bevel_bad    ; внутренней линии нет
        xor     eax, eax                ; вид вне таблицы — ничего
        mov     edx, 12
        mov     bl, CV_BEVEL_COUNT
        call    cv_bevel
        ST_CVPX 0, 12, 4, .bevel_bad
        mov     eax, 8                  ; клетка 6 × 4 в (8, 12): чётная
        mov     ecx, 6                  ; x + y — белая, нечётная — серая
        mov     esi, 4
        mov     bl, 15
        mov     bh, 7
        call    cv_dither
        ST_CVPX 8, 12, 15, .bevel_bad
        ST_CVPX 9, 12, 7, .bevel_bad
        ST_CVPX 9, 13, 15, .bevel_bad
        ST_CVPX 12, 15, 7, .bevel_bad
        ST_CVPX 14, 15, 4, .bevel_bad   ; за краем — прежнее
.bevel_bad:
        ST_CHECK "canvas: bevels (raised, window, thin, bad kind), dither"

        ; --- Пропорциональный шрифт (шаг 21) ---
        ; Разбор UTF-8: A, Ё, я, € (3 байта — «?»), 01h, одинокое 80h, D0h
        ; без продолжения («?», затем x), конец
        mov     esi, st_pf_utf8
        mov     edi, st_pf_idx
.pf_dec:
        call    pf_next
        cmp     eax, [edi]
        jne     .pf_dec_bad
        add     edi, 4
        test    eax, eax
        jns     .pf_dec
        cmp     esi, st_pf_utf8_end     ; конец не сдвигает ESI
.pf_dec_bad:
        ST_CHECK "pfont: UTF-8 decoding: ASCII, Cyrillic, Yo, unknown and broken -> '?'"
        mov     esi, st_pf_privet
        call    pf_width
        cmp     eax, 37                 ; П7 р6 и6 в6 е6 т6
        jne     .pf_w_bad
        mov     esi, st_pf_terminal     ; 40 точек в 30: «Term..»
        mov     edi, st_pf_buf
        mov     ecx, 30
        call    pf_fit
        mov     esi, st_pf_buf
        mov     edi, st_pf_term_fit
        call    kstrcmp
        jne     .pf_w_bad
        mov     esi, st_pf_terminal     ; влезает — как есть
        mov     edi, st_pf_buf
        mov     ecx, 40
        call    pf_fit
        mov     esi, st_pf_buf
        mov     edi, st_pf_terminal
        call    kstrcmp
.pf_w_bad:
        ST_CHECK "pfont: text width, fit with '..'"
        ; «ЩЖ» в (0, 0): Щ начинается с бита 6 байта картинки (3 байта на строку)
        mov     edi, st_cv_buf
        mov     ecx, ST_CV_W * ST_CV_H
        xor     al, al
        rep     stosb
        mov     ebp, st_cv
        mov     eax, st_cv_buf
        mov     ecx, ST_CV_W
        mov     edx, ST_CV_H
        call    cv_init
        xor     eax, eax
        xor     edx, edx
        mov     esi, st_pf_shch
        mov     bh, 1
        mov     cl, CV_TRANSPARENT
        call    cv_ptext
        xor     edx, edx                ; строка холста -> маска (бит 31 — x = 0)
.pf_row:
        xor     ebx, ebx
        imul    esi, edx, ST_CV_W
        add     esi, st_cv_buf
        mov     ecx, ST_CV_W
.pf_col:
        lodsb
        cmp     al, 1
        cmc                             ; CF = точка есть
        rcl     ebx, 1
        loop    .pf_col
        cmp     ebx, [st_pf_masks + edx * 4]
        jne     .pf_draw_bad
        inc     edx
        cmp     edx, PF_HEIGHT
        jb      .pf_row
        cmp     byte [st_cv_buf + PF_HEIGHT * ST_CV_W + 2], 0 ; ниже — пусто
.pf_draw_bad:
        ST_CHECK "pfont: glyphs drawn bit-exact (Shch: from bit 6, 11 wide), nothing below"

        ; --- Оконная система ---
        call    wm_start
        jc      .start_bad_f
        cmp     byte [wm_active], 1
        jne     .start_bad
        cmp     byte [vga_mode], VGA_MODE_GFX
        jmp     .start_bad
.start_bad_f:
        or      esp, esp                ; ZF = 0: провал
.start_bad:
        ST_CHECK "wm_start: graphics on, screen buffer allocated"
        ST_PX   10, 10, WM_DESKTOP, .desk_bad
.desk_bad:
        ST_CHECK "empty desktop composed and blitted to the VGA planes"
        mov     eax, 50                 ; окно A: (50, 50), 100 × 60
        mov     edx, 50
        mov     ecx, 100
        mov     esi, 60
        mov     edi, st_wm_title_a
        mov     ebx, proc0
        call    wm_create
        jc      .create_bad_f
        mov     [st_wm_id_a], eax
        mov     eax, 100                ; окно B: (100, 80), 100 × 60
        mov     edx, 80
        mov     ecx, 100
        mov     esi, 60
        mov     edi, st_wm_title_b
        mov     ebx, proc0
        call    wm_create
        jc      .create_bad_f
        mov     [st_wm_id_b], eax
        cmp     eax, [st_wm_id_a]
        je      .create_bad_f
        mov     ebx, proc0
        call    wm_get
        mov     [st_wm_b], esi
        mov     eax, [st_wm_id_a]
        call    wm_get
        mov     [st_wm_a], esi
        mov     eax, [esi + win.slot]   ; фокус — у нового (B)
        cmp     eax, [wm_focus]
        je      .create_bad_f
.create_ok:
        cmp     eax, eax
        jmp     .create_bad
.create_bad_f:
        or      esp, esp                ; ZF = 0: провал
.create_bad:
        ST_CHECK "wm_create: two windows, the new one on top and focused"
        xor     eax, eax
        xor     edx, edx
        mov     ecx, 2000
        mov     esi, 50
        mov     edi, st_wm_title_a
        mov     ebx, proc0
        call    wm_create
        setc    al
        cmp     al, 1
        ST_CHECK "wm_create rejects a window larger than the screen"
        ; Попадания
        ST_WHIT 110, 90, [st_wm_b], HT_TITLE, .hit_bad
        ST_WHIT 190, 90, [st_wm_b], HT_CLOSE, .hit_bad
        ST_WHIT 205, 164, [st_wm_b], HT_GRIP, .hit_bad
        ST_WHIT 120, 110, [st_wm_b], HT_CLIENT, .hit_bad   ; B закрывает A
        ST_WHIT 101, 140, [st_wm_b], HT_BORDER, .hit_bad
        ST_WHIT 60, 60, [st_wm_a], HT_TITLE, .hit_bad
        ST_WHIT 10, 10, 0, HT_NONE, .hit_bad
.hit_bad:
        ST_CHECK "wm_hit: title, close, grip, client, border, desktop; top window wins"
        ; Рисование и композиция
        mov     esi, [st_wm_a]
        mov     dword [st_wdraw + wdraw.op], WD_FILL
        mov     dword [st_wdraw + wdraw.x], 0
        mov     dword [st_wdraw + wdraw.y], 0
        mov     dword [st_wdraw + wdraw.w], 100
        mov     dword [st_wdraw + wdraw.h], 60
        mov     dword [st_wdraw + wdraw.color], 4
        mov     edi, st_wdraw
        call    wm_draw
        jc      .draw_bad_f
        call    wm_flush
        ST_PX   60, 100, 4, .draw_bad   ; A — красная
        ST_PX   120, 110, 15, .draw_bad ; B поверх — белая
        ST_PX   60, 60, WM_INACTIVE, .draw_bad
        ST_PX   180, 101, WM_ACTIVE, .draw_bad ; низ заголовка — под кнопками
        jmp     .draw_bad
.draw_bad_f:
        or      esp, esp                ; ZF = 0: провал
.draw_bad:
        ST_CHECK "drawing in a window buffer; overlap and title colours on screen"
        ; Отсечение окна (шаг 24): WD_CLIP (10, 10) 5 × 5, заливка всего A —
        ; закрашено только внутри; WD_CLIP с w = 0 — снято
        mov     esi, [st_wm_a]
        mov     edi, st_wdraw
        mov     dword [edi + wdraw.op], WD_CLIP
        mov     dword [edi + wdraw.x], 10
        mov     dword [edi + wdraw.y], 10
        mov     dword [edi + wdraw.w], 5
        mov     dword [edi + wdraw.h], 5
        call    wm_draw
        mov     dword [edi + wdraw.op], WD_FILL
        mov     dword [edi + wdraw.x], 0
        mov     dword [edi + wdraw.y], 0
        mov     dword [edi + wdraw.w], 100
        mov     dword [edi + wdraw.h], 60
        mov     dword [edi + wdraw.color], 2
        call    wm_draw
        mov     ebx, [esi + win.buf]    ; рабочая область A — 100 точек в строке
        cmp     byte [ebx + 10 * 100 + 10], 2
        jne     .wclip_bad
        cmp     byte [ebx + 14 * 100 + 14], 2
        jne     .wclip_bad
        cmp     byte [ebx + 15 * 100 + 14], 4   ; под окном отсечения — прежнее
        jne     .wclip_bad
        cmp     byte [ebx + 10 * 100 + 9], 4    ; левее
        jne     .wclip_bad
        mov     dword [edi + wdraw.op], WD_CLIP
        mov     dword [edi + wdraw.w], 0
        call    wm_draw
        mov     dword [edi + wdraw.op], WD_FILL
        mov     dword [edi + wdraw.x], 30
        mov     dword [edi + wdraw.y], 30
        mov     dword [edi + wdraw.w], 1
        mov     dword [edi + wdraw.h], 1
        call    wm_draw
        cmp     byte [ebx + 30 * 100 + 30], 2
.wclip_bad:
        ST_CHECK "WD_CLIP: drawing limited to the clip rectangle; w = 0 removes it"
        mov     esi, [st_wm_a]
        call    wm_raise
        call    wm_flush
        ST_PX   120, 110, 4, .raise_bad ; теперь A сверху
        ST_PX   60, 60, WM_ACTIVE, .raise_bad
        ST_PX   180, 101, WM_INACTIVE, .raise_bad
.raise_bad:
        ST_CHECK "wm_raise: A on top and focused; covered part shown from its buffer"
        ; Фокус (шаг 20): A — создано, B создано поверх, A поднято
        mov     esi, [st_wm_a]
        mov     edi, st_ev_focus_a
        call    st_wm_expect
        jne     .focus_bad
        mov     esi, [st_wm_b]
        mov     edi, st_ev_focus_b
        call    st_wm_expect
.focus_bad:
        ST_CHECK "focus: WE_FOCUS / WE_BLUR on create and raise, in order"
        ; Перетаскивание B за заголовок: (180, 101) -> (200, 161)
        ; (строка под кнопками заголовка: выше x = 180 — кнопка «развернуть»)
        ST_WMOUSE 180, 101, MP_LEFT, MP_LEFT
        ST_WMOUSE 200, 161, MP_LEFT, 0
        ST_WMOUSE 200, 161, 0, MP_LEFT
        mov     esi, [st_wm_b]
        cmp     dword [esi + win.x], 120
        jne     .move_bad
        cmp     dword [esi + win.y], 140
        jne     .move_bad
        cmp     dword [wm_drag], DRAG_NONE
        jne     .move_bad
        call    wm_flush
        ST_PX   190, 90, WM_DESKTOP, .move_bad   ; старое место — рабочий стол
        ST_PX   180, 161, WM_ACTIVE, .move_bad   ; заголовок на новом
.move_bad:
        ST_CHECK "drag by the title moves the window (and raises it)"
        ; Уголок B: внешний (120, 140) 108 × 86 -> тянем на (+40, +20)
        call    st_wm_drain_ab
        ST_WMOUSE 225, 223, MP_LEFT, MP_LEFT
        cmp     dword [wm_drag], DRAG_RESIZE
        jne     .resize_bad
        ST_WMOUSE 265, 243, MP_LEFT, 0
        mov     esi, [st_wm_b]
        cmp     dword [esi + win.cw], 100 ; пока тянем — только контур
        jne     .resize_bad
        ST_WMOUSE 265, 243, 0, MP_LEFT
        mov     esi, [st_wm_b]
        cmp     dword [esi + win.cw], 140
        jne     .resize_bad
        cmp     dword [esi + win.ch], 80
        jne     .resize_bad
        call    st_wm_take
        jc      .resize_bad_f
        cmp     dword [st_wev + wevent.type], WE_RESIZE
        jne     .resize_bad
        cmp     word [st_wev + wevent.x], 140
        jne     .resize_bad
        cmp     word [st_wev + wevent.y], 80
        jmp     .resize_bad
.resize_bad_f:
        or      esp, esp                ; ZF = 0: провал
.resize_bad:
        ST_CHECK "grip: outline while dragging, new size and WE_RESIZE on release"
        ; Кнопка ×: B снаружи (120, 140) 148 × 106 -> × в (247..262, 145..160)
        ST_WMOUSE 250, 150, MP_LEFT, MP_LEFT
        call    wm_flush                ; держим — кнопка вдавлена: сверху-
        ST_PX   247, 146, 0, .close_bad ; слева чёрная (шаг 22)
        ST_WMOUSE 250, 150, 0, MP_LEFT
        mov     esi, [st_wm_b]
        call    st_wm_take
        jc      .close_bad_f
        cmp     dword [st_wev + wevent.type], WE_CLOSE
        jne     .close_bad
        call    wm_flush                ; отпустили — снова выпуклая
        ST_PX   247, 146, 15, .close_bad
        ST_WMOUSE 250, 150, MP_LEFT, MP_LEFT ; нажали и увели — не закрывать
        ST_WMOUSE 200, 200, MP_LEFT, 0  ; (указатель ушёл — выпуклая)
        call    wm_flush
        ST_PX   247, 146, 15, .close_bad
        ST_WMOUSE 200, 200, 0, MP_LEFT  ; (отпустили над рабочей областью B)
        mov     esi, [st_wm_b]
        mov     edi, st_ev_close
        call    st_wm_expect
        jmp     .close_bad
.close_bad_f:
        or      esp, esp                ; ZF = 0: провал
.close_bad:
        ST_CHECK "close button: pressed look while held over it; WE_CLOSE only when released over it"
        ; Рабочая область B: начало (124, 162); указатель уже над ней
        call    st_wm_drain_ab
        mov     dword [wm_click_win], 0 ; щелчки — с нуля
        ST_WMOUSE 130, 170, MP_LEFT, MP_LEFT
        ST_WMOUSE 20, 10, MP_LEFT, 0    ; за пределами окна — всё равно ему
        ST_WMOUSE 25, 12, MP_LEFT, 0    ; (склеится с предыдущим)
        ST_WMOUSE 25, 12, 0, MP_LEFT
        mov     esi, [st_wm_b]
        call    st_wm_take
        jc      .client_bad_f
        cmp     dword [st_wev + wevent.type], WE_MOUSE_DOWN
        jne     .client_bad
        cmp     word [st_wev + wevent.x], 6
        jne     .client_bad
        cmp     word [st_wev + wevent.y], 8
        jne     .client_bad
        cmp     byte [st_wev + WEV_BUTTONS], MP_LEFT
        jne     .client_bad
        cmp     byte [st_wev + WEV_CLICKS], 1
        jne     .client_bad
        test    byte [st_wev + WEV_MODS], KMOD_SHIFT | KMOD_CTRL | KMOD_ALT
        jnz     .client_bad
        call    st_wm_take
        jc      .client_bad_f
        cmp     dword [st_wev + wevent.type], WE_MOUSE_MOVE
        jne     .client_bad
        cmp     word [st_wev + wevent.x], 25 - 124
        jne     .client_bad
        mov     edi, st_ev_client       ; отпустили снаружи — LEAVE
        call    st_wm_expect
        jmp     .client_bad
.client_bad_f:
        or      esp, esp                ; ZF = 0: провал
.client_bad:
        ST_CHECK "client: down, captured (merged) move outside, up, then WE_MOUSE_LEAVE"
        call    st_wm_drain_ab
        mov     eax, 'q' | (KEY_Q << 8)
        call    wm_key
        jc      .key_bad_f
        mov     esi, [st_wm_b]          ; фокус — у B (по нему щёлкали)
        call    st_wm_take
        jc      .key_bad_f
        cmp     dword [st_wev + wevent.type], WE_KEY
        jne     .key_bad
        cmp     byte [st_wev + wevent.data], 'q'
        jne     .key_bad
        mov     eax, KEY_F12 << 8
        call    wm_key
        setc    al
        cmp     al, 1
        jmp     .key_bad
.key_bad_f:
        or      esp, esp                ; ZF = 0: провал
.key_bad:
        ST_CHECK "keyboard: WE_KEY to the focused window, F12 asks to leave"
        ; Таймер окна (шаг 26): 50 мс, 300 мс никто не читает — в очереди
        ; один WE_TIMER, не шесть; выключили — больше нет
        call    st_wm_drain_ab
        mov     esi, [st_wm_b]
        mov     ecx, 1
        mov     edx, 50
        call    wm_set_timer
        mov     eax, 300
        call    st_pump
        call    st_count_timer          ; EAX = сколько WE_TIMER 1
        cmp     eax, 1
        jne     .wtimer_bad
        mov     esi, [st_wm_b]
        mov     ecx, 1
        xor     edx, edx
        call    wm_set_timer
        mov     eax, 150
        call    st_pump
        call    st_count_timer
        test    eax, eax
.wtimer_bad:
        ST_CHECK "window timer: WE_TIMER coalesced while unread, stops when set to 0"

        ; --- События шага 20 ---
        ; Указатель: рабочая область A (видна из-под B) -> B -> рабочий стол
        call    st_wm_drain_ab
        ST_WMOUSE 60, 100, 0, 0
        ST_WMOUSE 130, 170, 0, 0
        ST_WMOUSE 10, 10, 0, 0
        mov     esi, [st_wm_a]
        call    st_wm_take
        jc      .hover_bad_f
        cmp     dword [st_wev + wevent.type], WE_MOUSE_ENTER
        jne     .hover_bad
        cmp     word [st_wev + wevent.x], 60 - 54
        jne     .hover_bad
        cmp     word [st_wev + wevent.y], 100 - 72
        jne     .hover_bad
        mov     edi, st_ev_hover_a
        call    st_wm_expect
        jne     .hover_bad
        mov     esi, [st_wm_b]
        mov     edi, st_ev_hover_b
        call    st_wm_expect
        jmp     .hover_bad
.hover_bad_f:
        or      esp, esp                ; ZF = 0: провал
.hover_bad:
        ST_CHECK "pointer: WE_MOUSE_ENTER / LEAVE between two windows and the desktop"

        ; Щелчки: двойной рядом; далеко — заново; другая кнопка — заново
        ; (и обратно — тоже); через 0,6 с — заново; с Shift — модификатор
        call    st_wm_drain_ab
        mov     dword [wm_click_win], 0
        ST_WMOUSE 130, 170, MP_LEFT, MP_LEFT
        ST_WMOUSE 130, 170, 0, MP_LEFT
        ST_WMOUSE 132, 171, MP_LEFT, MP_LEFT
        ST_WMOUSE 132, 171, 0, MP_LEFT
        ST_WMOUSE 150, 171, MP_LEFT, MP_LEFT    ; dx = 18
        ST_WMOUSE 150, 171, 0, MP_LEFT
        ST_WMOUSE 150, 171, MP_RIGHT, MP_RIGHT
        ST_WMOUSE 150, 171, 0, MP_RIGHT
        ST_WMOUSE 150, 171, MP_LEFT, MP_LEFT
        ST_WMOUSE 150, 171, 0, MP_LEFT
        ST_WMOUSE 150, 180, MP_LEFT, MP_LEFT    ; dy = 9
        ST_WMOUSE 150, 180, 0, MP_LEFT
        mov     eax, 600
        call    timer_sleep
        ST_WMOUSE 150, 180, MP_LEFT, MP_LEFT
        ST_WMOUSE 150, 180, 0, MP_LEFT
        mov     byte [kbd_shift_l], 1
        ST_WMOUSE 150, 180, MP_LEFT, MP_LEFT
        mov     byte [kbd_shift_l], 0
        ST_WMOUSE 150, 180, 0, MP_LEFT
        mov     esi, [st_wm_b]
        mov     edi, st_ev_clicks
        call    st_wm_expect
.clicks_bad:
        ST_CHECK "clicks: count 1, 2 (double), restart on distance, other button, time; Shift"

        ; Колесо: над B — ему (+2, −1); над рабочим столом — никому;
        ; с нажатой в B кнопкой — B, даже снаружи
        call    st_wm_drain_ab
        ST_WWHEEL 150, 180, 0, 2
        mov     esi, [st_wm_b]
        call    st_wm_take
        jc      .wheel_bad_f
        cmp     dword [st_wev + wevent.type], WE_WHEEL
        jne     .wheel_bad
        cmp     word [st_wev + wevent.x], 150 - 124
        jne     .wheel_bad
        cmp     word [st_wev + wevent.y], 180 - 162
        jne     .wheel_bad
        movsx   eax, byte [st_wev + WEV_WHEEL]
        cmp     eax, 2
        jne     .wheel_bad
        ST_WWHEEL 150, 180, 0, -1
        ST_WWHEEL 10, 10, 0, 1
        ST_WMOUSE 150, 180, MP_LEFT, MP_LEFT
        ST_WWHEEL 10, 10, MP_LEFT, 1
        ST_WMOUSE 10, 10, 0, MP_LEFT
        mov     esi, [st_wm_b]
        mov     edi, st_ev_wheel
        call    st_wm_expect
        jne     .wheel_bad
        mov     esi, [st_wm_a]          ; A колеса не получало
        call    st_wm_take
        jnc     .wheel_bad_f
        cmp     eax, eax
        jmp     .wheel_bad
.wheel_bad_f:
        or      esp, esp                ; ZF = 0: провал
.wheel_bad:
        ST_CHECK "wheel: to the window under the pointer, steps signed; captured; not to others"

        ; Переполнение очереди A: 40 событий в 31 место — 9 потеряно; одно
        ; место освободилось — потеряно ещё одно (нужно два); два — WE_LOST
        ; с числом 10, затем само событие
        call    st_wm_drain_ab
        mov     esi, [st_wm_a]
        mov     ebp, 40
.lost_fill:
        mov     eax, WE_KEY
        xor     ecx, ecx
        xor     edx, edx
        mov     ebx, ebp
        call    wm_post
        dec     ebp
        jnz     .lost_fill
        cmp     dword [esi + win.lost], 40 - (WM_QUEUE - 1)
        jne     .lost_bad
        call    st_wm_take
        mov     eax, WE_KEY
        mov     ebx, 0x1234
        call    wm_post                 ; одно место — потеряно
        cmp     dword [esi + win.lost], 10
        jne     .lost_bad
        call    st_wm_take
        mov     eax, WE_KEY
        mov     ebx, 0x1234
        call    wm_post                 ; два места — WE_LOST и событие
        cmp     dword [esi + win.lost], 0
        jne     .lost_bad
        mov     ebp, WM_QUEUE - 3       ; оставшиеся клавиши из 40
.lost_keys:
        call    st_wm_take
        jc      .lost_bad_f
        cmp     dword [st_wev + wevent.type], WE_KEY
        jne     .lost_bad
        dec     ebp
        jnz     .lost_keys
        mov     edi, st_ev_lost
        call    st_wm_expect
        jmp     .lost_bad
.lost_bad_f:
        or      esp, esp                ; ZF = 0: провал
.lost_bad:
        ST_CHECK "full queue: events counted as lost, then WE_LOST (10) before the next"
        mov     esi, [st_wm_a]
        call    wm_destroy
        mov     esi, [st_wm_b]
        call    wm_destroy
        call    st_wm_count
        test    eax, eax
        jnz     .destroy_bad
        mov     eax, [st_wm_id_a]
        mov     ebx, proc0
        call    wm_get
        cmp     eax, E_BADWIN
        jne     .destroy_bad
        call    wm_flush
        ST_PX   120, 110, WM_DESKTOP, .destroy_bad
.destroy_bad:
        ST_CHECK "wm_destroy: windows gone, stale id rejected, desktop repainted"

        ; --- Программа с окном ---
        mov     esi, st_wm_prog
        xor     eax, eax
        xor     edx, edx
        xor     ecx, ecx
        call    proc_spawn
        mov     [st_pid1], eax
        mov     eax, 300                ; создаст окно и будет ждать
        call    timer_sleep
        call    wm_flush
        call    st_wm_count
        cmp     eax, 1
        jne     .prog_bad
        ST_PX   215, 190, 4, .prog_bad  ; рабочая область — красная
        ST_PX   160, 106, WM_ACTIVE, .prog_bad  ; заголовок, над текстом
        ; WD_BEVEL из wintest: рабочая область с (104, 122), рамка 30 × 20
        ; в (60, 40) — белый и серый сверху-слева, чёрный и тёмно-серый
        ; снизу-справа, середина красная (шаг 22)
        ST_PX   104 + 60, 122 + 40, 15, .prog_bad
        ST_PX   104 + 61, 122 + 41, 7, .prog_bad
        ST_PX   104 + 89, 122 + 59, 0, .prog_bad
        ST_PX   104 + 88, 122 + 58, 8, .prog_bad
        ST_PX   104 + 60, 122 + 59, 0, .prog_bad  ; угол снизу-слева — тень
        ST_PX   104 + 75, 122 + 50, 4, .prog_bad
.prog_bad:
        ST_CHECK "wintest: window created and filled from ring 3"
        ST_WMOUSE 210, 110, MP_LEFT, MP_LEFT ; × у окна (100, 100) 128 × 106
        ST_WMOUSE 210, 110, 0, MP_LEFT
        mov     eax, [st_pid1]
        call    proc_wait
        test    eax, eax
        jnz     .prog_close_bad
        call    st_wm_count
        test    eax, eax
.prog_close_bad:
        ST_CHECK "wintest: error codes ok, WE_CLOSE received, window destroyed, exit 0"
        mov     esi, st_wm_prog
        xor     eax, eax
        xor     edx, edx
        xor     ecx, ecx
        call    proc_spawn
        mov     [st_pid1], eax
        mov     eax, 300
        call    timer_sleep
        mov     eax, [st_pid1]
        call    proc_kill
        call    proc_wait
        cmp     eax, EXIT_KILLED
        jne     .kill_bad
        call    st_wm_count
        test    eax, eax
.kill_bad:
        ST_CHECK "process killed: its window removed by proc_exit"

        ; --- Библиотека USER (шаги 23–24): uitest — окно (100, 100)
        ; 300 × 200, рабочая область с (104, 122). Элементы (в рабочей
        ; области): OK (10, 10) 75 × 23, надпись (10, 45), флажок (10, 70)
        ; 120 × 17 (квадрат — с (10, 72)), Cancel (100, 10) — по умолчанию,
        ; поле (10, 100) 120 × 21, список (150, 45) 120 × 70 (строки по 13
        ; с y = 47), «Первый» (10, 130) и «Второй» (10, 150) — круги с
        ; y = 132 и 152, недоступный флажок (150, 130) ---
        mov     esi, st_ui_prog
        xor     eax, eax
        xor     edx, edx
        xor     ecx, ecx
        call    proc_spawn
        mov     [st_pid1], eax
        mov     eax, 400
        call    timer_sleep
        ; Отображение (шаг 31): USER.DLL загружена с диска по своему
        ; ImageBase (0xA0000000 — место свободно): заголовки и код — только
        ; чтение, дальше есть страница данных (.bss) с записью
        mov     eax, [st_pid1]
        call    proc_find
        jc      .ulib_bad
        mov     ebx, [ebx + proc.page_dir]
        mov     eax, ULIB_BASE
        call    vmm_translate
        jc      .ulib_bad
        and     ecx, PG_USER | PG_WRITE
        cmp     ecx, PG_USER            ; заголовки: кольцо 3, без записи
        jne     .ulib_bad
        mov     eax, ULIB_BASE + PAGE_SIZE
        call    vmm_translate           ; код
        jc      .ulib_bad
        test    ecx, PG_WRITE
        jnz     .ulib_bad
        mov     esi, ULIB_BASE + 16 * PAGE_SIZE
.ulib_data:
        add     eax, PAGE_SIZE
        cmp     eax, esi
        jae     .ulib_nodata
        push    eax
        call    vmm_translate
        pop     eax
        jc      .ulib_data
        test    ecx, PG_WRITE
        jz      .ulib_data
        cmp     eax, eax                ; ZF = 1: нашлась
        jmp     .ulib_bad
.ulib_nodata:
        or      esp, esp                ; ZF = 0
.ulib_bad:
        ST_CHECK "USER.DLL at 0xA0000000: headers and code read-only, data writable"
        ; Вид: OK в фокусе — чёрная рамка, объём внутри, пунктир; Cancel по
        ; умолчанию, но фокус у кнопки — без рамки; флажок пуст; поле —
        ; вдавленное, белое; «Первый» с точкой; недоступный флажок — серый
        call    wm_flush
        ST_PX   114, 132, 0, .ui_look_bad
        ST_PX   115, 133, 15, .ui_look_bad
        ST_PX   118, 136, 0, .ui_look_bad       ; точка пунктира (x + y чётная)
        ST_PX   119, 136, 7, .ui_look_bad       ; между точками — фон
        ST_PX   204, 132, 15, .ui_look_bad      ; Cancel — без рамки
        ST_PX   114, 194, 8, .ui_look_bad       ; квадрат флажка: вдавлен,
        ST_PX   117, 200, 15, .ui_look_bad      ; внутри белый
        ST_PX   150, 167, UI_FACE, .ui_look_bad ; надпись — на сером
        ST_PX   114, 222, 8, .ui_look_bad       ; поле: вдавлено,
        ST_PX   117, 226, 15, .ui_look_bad      ; внутри белое
        ST_PX   119, 259, 0, .ui_look_bad       ; точка «Первый»
        ST_PX   119, 279, 15, .ui_look_bad      ; «Второй» — без точки
        ST_PX   257, 257, UI_FACE, .ui_look_bad ; недоступный — серый внутри
.ui_look_bad:
        ST_CHECK "USER library: all elements drawn; focus, default button, disabled look"
        ; Щелчок по флажку: галочка, фокус ему; Cancel — рамка по умолчанию
        ST_WMOUSE 120, 200, MP_LEFT, MP_LEFT
        ST_WMOUSE 120, 200, 0, MP_LEFT
        mov     eax, 200
        call    timer_sleep
        call    wm_flush
        ST_PX   117, 200, 0, .ui_click_bad      ; галочка
        ST_PX   130, 194, 0, .ui_click_bad      ; пунктир вокруг текста
        ST_PX   114, 132, 15, .ui_click_bad     ; OK — без фокуса
        ST_PX   204, 132, 0, .ui_click_bad      ; Cancel — рамка по умолчанию
        ; OK: нажали, увели, отпустили — ничего (фокус — OK); Tab — флажок,
        ; пробел
        ST_WMOUSE 150, 143, MP_LEFT, MP_LEFT
        ST_WMOUSE 150, 330, MP_LEFT, 0
        ST_WMOUSE 150, 330, 0, MP_LEFT
        mov     eax, (KEY_TAB << 8) | 9
        call    wm_key
        mov     eax, (KEY_SPACE << 8) | ' '
        call    wm_key
        mov     eax, 200
        call    timer_sleep
        call    wm_flush
        ST_PX   117, 200, 15, .ui_click_bad     ; галочки нет
.ui_click_bad:
        ST_CHECK "USER library: checkbox by mouse and Space, focus follows, default button frame"
        ; Enter у флажка — кнопка по умолчанию; Tab — Cancel, Enter;
        ; Shift+Tab дважды — OK, пробел; «z»
        mov     eax, (KEY_ENTER << 8) | 13
        call    wm_key
        mov     eax, (KEY_TAB << 8) | 9
        call    wm_key
        mov     eax, (KEY_ENTER << 8) | 13
        call    wm_key
        mov     eax, (KEY_TAB << 8) | 9 | (KMOD_SHIFT << 16)
        call    wm_key
        mov     eax, (KEY_TAB << 8) | 9 | (KMOD_SHIFT << 16)
        call    wm_key
        mov     eax, (KEY_SPACE << 8) | ' '
        call    wm_key
        mov     eax, (KEY_Z << 8) | 'z'
        call    wm_key
        ; Щелчок по надписи — программе
        ST_WMOUSE 150, 175, MP_LEFT, MP_LEFT
        ST_WMOUSE 150, 175, 0, MP_LEFT
        ; OK: нажали — вдавлена (в рамке фокуса), отпустили — WE_COMMAND
        ST_WMOUSE 150, 143, MP_LEFT, MP_LEFT
        mov     eax, 200
        call    timer_sleep
        call    wm_flush
        ST_PX   114, 132, 0, .ui_press_bad
        ST_PX   115, 133, 0, .ui_press_bad      ; вдавлена: сверху-слева чёрная
.ui_press_bad:
        ST_CHECK "USER library: button pressed look while held"
        ST_WMOUSE 150, 143, 0, MP_LEFT
        ; Поле: щелчок, «h», «i», Backspace, ←, «X», Enter
        ST_WMOUSE 174, 232, MP_LEFT, MP_LEFT
        ST_WMOUSE 174, 232, 0, MP_LEFT
        mov     eax, (0x23 << 8) | 'h'          ; (скан-код H)
        call    wm_key
        mov     eax, (0x17 << 8) | 'i'          ; I
        call    wm_key
        mov     eax, (KEY_BACKSPACE << 8) | 8
        call    wm_key
        mov     eax, KEY_LEFT << 8
        call    wm_key
        mov     eax, (0x2D << 8) | 'X' | (KMOD_SHIFT << 16) ; X
        call    wm_key
        mov     eax, (KEY_ENTER << 8) | 13
        call    wm_key
        ; Поле на экране: «Xh» с (118, 227), курсор после «X» (фокус —
        ; у поля); сверка с тем же текстом, нарисованным здесь
        mov     eax, 300
        call    timer_sleep
        call    wm_flush
        mov     esi, st_ui_xh_x         ; x курсора = ширина «X»
        call    pf_width
        mov     ecx, eax
        mov     eax, 118
        mov     edx, 227
        mov     esi, st_ui_xh
        mov     bx, 0x000F              ; текст чёрный, фон белый
        call    st_cmp_text
        ST_CHECK "USER library: edit field text and caret on screen"
        ; Список: щелчок по строке 1, ↓, двойной щелчок по строке 0
        ST_WMOUSE 304, 188, MP_LEFT, MP_LEFT
        ST_WMOUSE 304, 188, 0, MP_LEFT
        mov     eax, KEY_DOWN << 8
        call    wm_key
        ST_WMOUSE 304, 175, MP_LEFT, MP_LEFT
        ST_WMOUSE 304, 175, 0, MP_LEFT
        ST_WMOUSE 304, 175, MP_LEFT, MP_LEFT
        ST_WMOUSE 304, 175, 0, MP_LEFT
        ; Переключатели: щелчок по «Второй»; ↓ — по кругу к «Первый»
        ST_WMOUSE 140, 280, MP_LEFT, MP_LEFT
        ST_WMOUSE 140, 280, 0, MP_LEFT
        mov     eax, KEY_DOWN << 8
        call    wm_key
        mov     eax, 300
        call    timer_sleep
        call    wm_flush
        ST_PX   320, 175, 1, .ui_more_bad       ; строка 0 — синяя
        ST_PX   119, 259, 0, .ui_more_bad       ; «Первый» — снова с точкой
        ST_PX   119, 279, 15, .ui_more_bad
        mov     eax, 258                ; строка 0: «Один» белым на синем
        mov     edx, 170
        mov     esi, st_ui_one
        mov     bx, 0x0F01
        mov     ecx, -1
        call    st_cmp_text
.ui_more_bad:
        ST_CHECK "USER library: edit field, list (click, keys, double click), radio group"
        ; Tab от выбранного переключателя: невыбранный, недоступный и
        ; полоса пропускаются — к выпадающему; пробел — программе
        mov     eax, (KEY_TAB << 8) | 9
        call    wm_key
        mov     eax, (KEY_SPACE << 8) | ' '
        call    wm_key
        ; --- Шаг 25. Полоса (280, 10) 16 × 100, 0..50, страница 10: на
        ; экране (384, 132); дорожка 148..215, ползунок 11 точек ---
        ST_WMOUSE 392, 224, MP_LEFT, MP_LEFT    ; стрелка вниз: 5 -> 6
        ST_WMOUSE 392, 224, 0, MP_LEFT
        ST_WMOUSE 392, 200, MP_LEFT, MP_LEFT    ; дорожка под ползунком: 16
        ST_WMOUSE 392, 200, 0, MP_LEFT
        ST_WMOUSE 392, 170, MP_LEFT, MP_LEFT    ; ползунок (166..176) —
        ST_WMOUSE 392, 227, MP_LEFT, 0          ; вниз до конца: 50
        ST_WMOUSE 392, 227, 0, MP_LEFT
        ST_WWHEEL 392, 180, 0, -3               ; колесо: 47
        ; Полоса списка (8 строк, видно 5): стрелка вниз — с (356, 219)
        ST_WMOUSE 364, 227, MP_LEFT, MP_LEFT
        ST_WMOUSE 364, 227, 0, MP_LEFT
        mov     eax, 300
        call    timer_sleep
        call    wm_flush
        ST_PX   386, 205, UI_FACE, .ui_sb_bad   ; ползунок у 47: 201..211
        ST_PX   386, 180, 15, .ui_sb_bad        ; дорожка — клетка
        ST_PX   387, 180, UI_FACE, .ui_sb_bad
        mov     eax, 258                ; список сдвинут на строку: первая
        mov     edx, 170                ; видимая — «Два», не выбрана
        mov     esi, st_ui_two
        mov     bx, 0x000F
        mov     ecx, -1
        call    st_cmp_text
.ui_sb_bad:
        ST_CHECK "USER library: scrollbar (arrow, track, thumb drag, wheel), list scrollbar"
        ; Выпадающий (150, 160) 120 × 21: на экране (254, 282); окно строк —
        ; под ним с (254, 303), 3 строки
        ST_WMOUSE 300, 292, MP_LEFT, MP_LEFT    ; открыть
        ST_WMOUSE 300, 292, 0, MP_LEFT
        mov     eax, 300
        call    timer_sleep
        call    wm_flush
        ST_PX   254, 303, 0, .ui_combo_bad      ; рамка окна строк
        ST_PX   320, 323, 1, .ui_combo_bad      ; «Бета» (выбрана) — синяя
        ST_WMOUSE 300, 336, MP_LEFT, MP_LEFT    ; «Гамма»
        ST_WMOUSE 300, 336, 0, MP_LEFT
        mov     eax, 300
        call    timer_sleep
        call    wm_flush
        ST_PX   350, 335, WM_DESKTOP, .ui_combo_bad ; окно строк закрыто
        mov     eax, KEY_UP << 8                ; ↑ — «Бета»
        call    wm_key
        mov     eax, (KEY_F1 + 3) << 8          ; F4 — открыть, ↓, Enter
        call    wm_key
        mov     eax, KEY_DOWN << 8
        call    wm_key
        mov     eax, (KEY_ENTER << 8) | 13
        call    wm_key
        mov     eax, (KEY_F1 + 3) << 8          ; F4 — открыть; щелчок мимо
        call    wm_key
        mov     eax, 200
        call    timer_sleep
        ST_WMOUSE 376, 310, MP_LEFT, MP_LEFT    ; справа от окна строк: там
        ST_WMOUSE 376, 310, 0, MP_LEFT          ; его (невидимая) рамка — но
                                                ; щелчок — окну программы
        mov     eax, 300
        call    timer_sleep
        call    wm_flush
        ST_PX   350, 335, WM_DESKTOP, .ui_combo_bad
        ST_WMOUSE 300, 292, MP_LEFT, MP_LEFT    ; щелчок — открыть,
        ST_WMOUSE 300, 292, 0, MP_LEFT
        mov     eax, 300
        call    timer_sleep
        call    wm_flush
        ST_PX   254, 303, 0, .ui_combo_bad
        ST_WMOUSE 300, 292, MP_LEFT, MP_LEFT    ; ещё щелчок — закрыть
        ST_WMOUSE 300, 292, 0, MP_LEFT
        mov     eax, 300
        call    timer_sleep
        call    wm_flush
        ST_PX   350, 335, WM_DESKTOP, .ui_combo_bad
.ui_combo_bad:
        ST_CHECK "USER library: dropdown (popup window, pick, keys, click outside, toggle)"
        ; Щелчок по недоступному флажку — программе; ×
        ST_WMOUSE 300, 260, MP_LEFT, MP_LEFT
        ST_WMOUSE 300, 260, 0, MP_LEFT
        ST_WMOUSE 394, 112, MP_LEFT, MP_LEFT    ; × окна
        ST_WMOUSE 394, 112, 0, MP_LEFT
        call    st_ui_step26
        mov     eax, [st_pid1]
        call    proc_wait
        mov     [st_ui_code], eax
        test    eax, eax
        jnz     .ui_prog_bad
        call    st_wm_count
        test    eax, eax
.ui_prog_bad:
        ST_CHECK "uitest: API errors and values, text cut, list, radio, events in order, exit 0"
        cmp     dword [st_ui_code], 0   ; код возврата — номер проверки
        je      .ui_code_ok
        KPRINTF `  uitest exit code %d\n`, dword [st_ui_code]
.ui_code_ok:
        call    st_basic_wm             ; IDE Бейсика (шаг 33)

        ; --- Рабочий стол (шаг 19): панель задач, развернуть/свернуть, меню ---
        call    wm_flush
        ST_PX   300, WM_DESK_H, WM_FRAME, .tb_bad    ; кромка панели: серая,
        ST_PX   300, WM_DESK_H + 1, 15, .tb_bad      ; под ней белая (шаг 22)
        ST_PX   300, WM_DESK_H + 12, WM_FRAME, .tb_bad
        ST_PX   300, WM_DESK_H - 1, WM_DESKTOP, .tb_bad
        mov     eax, 300                ; панель — не окно и не рабочий стол
        mov     edx, WM_DESK_H + 5
        call    wm_hit
        test    esi, esi
        jnz     .tb_bad
        cmp     dword [wm_menu_count], 1 ; меню прочитано; первый пункт —
        jl      .tb_bad                 ; терминал (тест ниже запускает его)
        mov     esi, wm_menu + WM_MENU_LABEL
        mov     edi, st_wm_term
        call    kstrcmp
.tb_bad:
        ST_CHECK "taskbar drawn below the desktop, menu read from /MENU.TXT"
        mov     eax, 50                 ; окно C: (50, 50), 100 × 60
        mov     edx, 50
        mov     ecx, 100
        mov     esi, 60
        mov     edi, st_wm_title_a
        mov     ebx, proc0
        call    wm_create
        jc      .max_fail
        mov     ebx, proc0
        call    wm_get
        mov     [st_wm_a], esi
        call    st_wm_drain             ; (WE_FOCUS нового окна)
        ; «развернуть»: внешний x1 = 158 -> кнопка в (119..134, 55..70)
        ST_WMOUSE 125, 60, MP_LEFT, MP_LEFT
        ST_WMOUSE 125, 60, 0, MP_LEFT
        mov     esi, [st_wm_a]
        cmp     dword [esi + win.cw], WM_MAX_W
        jne     .max_bad
        cmp     dword [esi + win.ch], WM_MAX_H
        jne     .max_bad
        cmp     dword [esi + win.x], 0
        jne     .max_bad
        call    st_wm_take
        jc      .max_fail
        cmp     dword [st_wev + wevent.type], WE_RESIZE
        jne     .max_bad
        cmp     word [st_wev + wevent.x], WM_MAX_W
        jne     .max_bad
        mov     edi, st_ev_max          ; WE_STATE (WS_MAX); указатель теперь
        call    st_wm_expect            ; над рабочей областью — ENTER
        jne     .max_bad
        call    wm_flush
        ST_PX   300, WM_DESK_H - 6, WM_CLIENT_BG, .max_bad ; окно — до панели
        ST_PX   300, WM_DESK_H + 12, WM_FRAME, .max_bad   ; панель — поверх
        ; кнопка C на панели (единственное окно, в фокусе) — вдавленная,
        ; поле в клетку (шаг 22); «Start» — выпуклая
        ST_PX   TB_BTN_X, WM_DESK_H + 3, 0, .max_bad
        ST_PX   TB_BTN_X + 3, WM_DESK_H + 5, 15, .max_bad  ; x + y чётная
        ST_PX   TB_BTN_X + 4, WM_DESK_H + 5, WM_FRAME, .max_bad
        ST_PX   2, WM_DESK_H + 3, 15, .max_bad
        ; ещё раз (кнопка теперь в 601..616, 5..20) — прежние место и размер
        ST_WMOUSE 605, 10, MP_LEFT, MP_LEFT
        ST_WMOUSE 605, 10, 0, MP_LEFT
        mov     esi, [st_wm_a]
        cmp     dword [esi + win.cw], 100
        jne     .max_bad
        cmp     dword [esi + win.ch], 60
        jne     .max_bad
        cmp     dword [esi + win.x], 50
        jne     .max_bad
        test    dword [esi + win.flags], WF_MAX
        jnz     .max_bad
        call    st_wm_take              ; LEAVE: указатель на заголовке
        jc      .max_fail
        cmp     dword [st_wev + wevent.type], WE_MOUSE_LEAVE
        jne     .max_bad
        call    st_wm_take              ; WE_RESIZE 100 × 60
        jc      .max_fail
        cmp     word [st_wev + wevent.x], 100
        jne     .max_bad
        mov     edi, st_ev_unmax        ; WE_STATE (0)
        call    st_wm_expect
        jmp     .max_bad
.max_fail:
        or      esp, esp                ; ZF = 0: провал
.max_bad:
        ST_CHECK "maximize: 632 x 430 above the taskbar, WE_RESIZE + WE_STATE; again - restored; focused task button pressed"
        ; «свернуть»: кнопка в (101..116, 55..70)
        ST_WMOUSE 105, 60, MP_LEFT, MP_LEFT
        ST_WMOUSE 105, 60, 0, MP_LEFT
        mov     esi, [st_wm_a]
        test    dword [esi + win.flags], WF_MIN
        jz      .min_fail
        cmp     dword [wm_focus], -1
        jne     .min_bad
        mov     eax, 80
        mov     edx, 80
        call    wm_hit
        test    esi, esi
        jnz     .min_bad
        call    wm_flush
        ST_PX   80, 80, WM_DESKTOP, .min_bad
        ; кнопка окна на панели — первая: щелчок разворачивает
        ST_WMOUSE TB_BTN_X + 10, WM_DESK_H + 12, MP_LEFT, MP_LEFT
        ST_WMOUSE TB_BTN_X + 10, WM_DESK_H + 12, 0, MP_LEFT
        mov     esi, [st_wm_a]
        test    dword [esi + win.flags], WF_MIN
        jnz     .min_bad
        mov     eax, [esi + win.slot]
        cmp     eax, [wm_focus]
        jne     .min_bad
        mov     edi, st_ev_min          ; STATE (MIN), BLUR, STATE (0), FOCUS
        call    st_wm_expect
        jne     .min_bad
        call    wm_flush
        ST_PX   60, 60, WM_ACTIVE, .min_bad
        jmp     .min_bad
.min_fail:
        or      esp, esp
.min_bad:
        ST_CHECK "minimize hides the window, WE_STATE + WE_BLUR; taskbar button restores it"
        mov     esi, [st_wm_a]
        call    wm_destroy
        ; Меню: «Пуск» открывает, щелчок мимо закрывает
        ST_WMOUSE 20, WM_DESK_H + 12, MP_LEFT, MP_LEFT
        ST_WMOUSE 20, WM_DESK_H + 12, 0, MP_LEFT
        cmp     byte [wm_menu_open], 1
        jne     .menu_bad
        ST_WMOUSE 400, 100, MP_LEFT, MP_LEFT
        ST_WMOUSE 400, 100, 0, MP_LEFT
        cmp     byte [wm_menu_open], 0
        jne     .menu_bad
        ; «Выход» — последний пункт: всегда y = 456 − 18 − 2 = 436..453
        ST_WMOUSE 20, WM_DESK_H + 12, MP_LEFT, MP_LEFT
        ST_WMOUSE 20, WM_DESK_H + 12, 0, MP_LEFT
        ST_WMOUSE 40, WM_DESK_H - 10, MP_LEFT, MP_LEFT
        ST_WMOUSE 40, WM_DESK_H - 10, 0, MP_LEFT
        cmp     byte [wm_exit], 1
        jne     .menu_bad
        mov     byte [wm_exit], 0
        cmp     byte [wm_menu_open], 0
.menu_bad:
        ST_CHECK "Start menu: opens, closes on a click elsewhere, Exit item"
        ; Пункт «Terminal» (первый): верх меню 456 − (N + 1) · 18 − 4, пункт —
        ; на 2 ниже; щёлкаем на 6 точек ниже его верха. Терминал — с диска
        ST_WMOUSE 20, WM_DESK_H + 12, MP_LEFT, MP_LEFT
        ST_WMOUSE 20, WM_DESK_H + 12, 0, MP_LEFT
        mov     eax, [wm_menu_count]
        inc     eax
        imul    eax, -WM_MENU_ITEM
        add     eax, WM_DESK_H - 4 + 2 + 6
        ST_WMOUSE 40, ax, MP_LEFT, MP_LEFT
        ST_WMOUSE 40, ax, 0, MP_LEFT
        cmp     dword [wm_launch_errors], 0
        jne     .term_bad
        mov     eax, 500
        call    timer_sleep
        call    st_wm_count
        cmp     eax, 1
        jne     .term_bad
        ; «hello»: вывод программы — через канал в окно терминала
        mov     esi, st_wm_hello
        call    st_wm_type
        mov     eax, 500
        call    timer_sleep
        ; Строка 2 (y 32..47) — «Hello from ring 3!…» цветом 7; без канала
        ; там было бы только приглашение «> » (x < 16)
        mov     ecx, [wm_focus]
        cmp     ecx, -1
        je      .term_fail
        mov     esi, [wm_windows + ecx * 4]
        mov     ebx, [esi + win.buf]
        mov     eax, [esi + win.cw]
        imul    eax, 40                 ; середина строки 2
        add     ebx, eax
        xor     eax, eax                ; точек цвета 7 в x 24..300
        mov     ecx, 24
.count:
        cmp     byte [ebx + ecx], 7
        jne     .count_next
        inc     eax
.count_next:
        inc     ecx
        cmp     ecx, 300
        jb      .count
        test    eax, eax
        jz      .term_fail
        mov     esi, st_wm_keys         ; «exit» и Enter — окну в фокусе
        call    st_wm_type
        mov     eax, 300
        call    timer_sleep
        call    st_wm_count
        test    eax, eax
        jmp     .term_bad
.term_fail:
        or      esp, esp
.term_bad:
        ST_CHECK "menu item Terminal: term runs hello (output via a pipe), exit typed"
        call    wm_stop
        cmp     byte [vga_mode], VGA_MODE_TEXT
        ST_CHECK "wm_stop: back to text"
        call    kheap_check
        mov     eax, [heap_stat_used_blocks]
        cmp     eax, [st_exec_blocks0]
        ST_CHECK "no heap blocks leaked (window and screen buffers freed)"
        mov     ebp, [st_proc_free0]
        call    st_heap_balance
        ST_CHECK "all memory returned to the PMM"
        ret

; st_wm_type: ESI -> строка — символами в wm_key (окну в фокусе)
st_wm_type:
        pushad
.next:
        movzx   eax, byte [esi]
        test    eax, eax
        jz      .done
        call    wm_key
        inc     esi
        jmp     .next
.done:
        popad
        ret

; st_wm_take: ESI -> win -> событие в st_wev; CF = 1 — пусто
st_wm_take:
        push    edi
        mov     edi, st_wev
        call    wm_take
        pop     edi
        ret

; st_wm_drain: ESI -> win — выбросить все события из очереди
st_wm_drain:
        call    st_wm_take
        jnc     st_wm_drain
        ret

; st_wm_drain_ab: очереди окон A и B — пустые
st_wm_drain_ab:
        push    esi
        mov     esi, [st_wm_a]
        call    st_wm_drain
        mov     esi, [st_wm_b]
        call    st_wm_drain
        pop     esi
        ret

; st_wm_expect: ESI -> win, EDI -> таблица ST_EV (конец — dd 0)
; ZF = 1 — в очереди ровно эти события, по порядку
st_wm_expect:
        pushad
.next:
        mov     eax, [edi]
        test    eax, eax
        jz      .end
        call    st_wm_take
        jc      .bad
        cmp     [st_wev + wevent.type], eax
        jne     .bad
        mov     eax, [st_wev + wevent.data]
        and     eax, [edi + 4]
        cmp     eax, [edi + 8]
        jne     .bad
        add     edi, 12
        jmp     .next
.end:
        call    st_wm_take
        jnc     .bad                    ; лишние события
        cmp     eax, eax                ; ZF = 1
        popad
        ret
.bad:
        or      esp, esp                ; ZF = 0
        popad
        ret

; ----------------------------------------------------------------------------
;  st_ui_step26 — шаг 26, uitest дальше: второе окно (330, 250) 220 × 100,
;  рабочая область с (334, 272): полоса меню, поле (10, 40), полоса
;  прокрутки (190, 25) 16 × 70. Потом три диалога файла (140, 90),
;  рабочая область с (144, 112)
; ----------------------------------------------------------------------------
st_ui_step26:
        pushad
        mov     eax, 400
        call    timer_sleep
        ; Меню мышью: «Файл» (заголовок с x = 2) — окно меню под ним с
        ; (336, 291); «Открыть...» — первый пункт (y 3..21)
        ST_WMOUSE 344, 281, MP_LEFT, MP_LEFT
        ST_WMOUSE 344, 281, 0, MP_LEFT
        mov     eax, 300
        call    timer_sleep
        call    wm_flush
        ST_PX   337, 292, 15, .menu_bad         ; рамка окна меню (белая)
        ST_PX   336, 273, 8, .menu_bad          ; «Файл» вдавлен (рамка в точку)
        ST_WMOUSE 360, 303, MP_LEFT, MP_LEFT
        ST_WMOUSE 360, 303, 0, MP_LEFT
        ; Щелчок по «Файл» — открыть, ещё щелчок — закрыть
        mov     eax, 200
        call    timer_sleep
        ST_WMOUSE 344, 281, MP_LEFT, MP_LEFT
        ST_WMOUSE 344, 281, 0, MP_LEFT
        mov     eax, 200
        call    timer_sleep
        ST_WMOUSE 344, 281, MP_LEFT, MP_LEFT
        ST_WMOUSE 344, 281, 0, MP_LEFT
        mov     eax, 300
        call    timer_sleep
        call    wm_flush
        ST_PX   337, 292, UI_FACE, .menu_bad    ; закрыто (там окно)
        ; Клавишами: F10, → «Правка», ← «Файл», ↓ — открыть, ↓ «Открыть...»,
        ; ↓ — мимо черты к «Выход», Enter
        mov     eax, (KEY_F1 + 9) << 8
        call    wm_key
        mov     eax, KEY_RIGHT << 8
        call    wm_key
        mov     eax, KEY_LEFT << 8
        call    wm_key
        mov     eax, KEY_DOWN << 8
        call    wm_key
        mov     eax, KEY_DOWN << 8
        call    wm_key
        mov     eax, KEY_DOWN << 8
        call    wm_key
        mov     eax, (KEY_ENTER << 8) | 13
        call    wm_key
        ; Контекстное: правая кнопка в (150, 60) — меню там же; «Два» —
        ; третий пункт (y 29..47)
        ST_WMOUSE 484, 332, MP_RIGHT, MP_RIGHT
        mov     eax, 300
        call    timer_sleep
        ST_WMOUSE 484, 332, 0, MP_RIGHT
        ST_WMOUSE 500, 370, MP_LEFT, MP_LEFT
        ST_WMOUSE 500, 370, 0, MP_LEFT
        mov     eax, 300
        call    timer_sleep
        call    wm_flush
        ST_PX   485, 333, UI_FACE, .menu_bad ; меню закрыто (там окно)
.menu_bad:
        ST_CHECK "USER library: menu bar (mouse, F10 and arrows), context menu"
        ; Автоповтор: стрелку вниз (532, 359) держат секунду
        ST_WMOUSE 532, 359, MP_LEFT, MP_LEFT
        mov     eax, 1000
        call    st_pump
        ST_WMOUSE 532, 359, 0, MP_LEFT
        ; Курсор поля: щелчок — виден; через 0,7 с — погашен; ещё 0,5 —
        ; снова виден. Курсор пустого поля: x = 348, y = 316..328
        ST_WMOUSE 384, 322, MP_LEFT, MP_LEFT
        ST_WMOUSE 384, 322, 0, MP_LEFT
        mov     eax, 100
        call    st_pump
        call    wm_flush
        ST_PX   348, 322, 0, .blink_bad
        mov     eax, 600
        call    st_pump
        call    wm_flush
        ST_PX   348, 322, 15, .blink_bad
        mov     eax, 500
        call    st_pump
        call    wm_flush
        ST_PX   348, 322, 0, .blink_bad
.blink_bad:
        ST_CHECK "USER library: window timers — caret blinks"
        ST_WMOUSE 544, 263, MP_LEFT, MP_LEFT    ; × второго окна
        ST_WMOUSE 544, 263, 0, MP_LEFT
        ; Диалоги файла
        mov     eax, 400
        call    timer_sleep
        call    wm_flush
        ST_PX   300, 100, WM_ACTIVE, .dialog_bad ; диалог — окно в фокусе
        mov     esi, st_ui_hello
        call    st_type
        mov     eax, (KEY_ENTER << 8) | 13
        call    wm_key
        mov     eax, 400                ; второй: Esc
        call    timer_sleep
        mov     eax, (KEY_ESC << 8) | 27
        call    wm_key
        mov     eax, 400                ; третий: «BIN», Enter — в папку
        call    timer_sleep
        mov     esi, st_ui_bin
        call    st_type
        mov     eax, (KEY_ENTER << 8) | 13
        call    wm_key
        mov     eax, 400
        call    timer_sleep
        call    wm_flush
        mov     eax, 154                ; надпись папки: «/BIN»
        mov     edx, 122
        mov     esi, st_ui_bin_path
        mov     bx, 0x0007
        mov     ecx, -1
        call    st_cmp_text
        jne     .dialog_bad
        mov     esi, st_ui_uitest
        call    st_type
        mov     eax, (KEY_ENTER << 8) | 13
        call    wm_key
        cmp     eax, eax
.dialog_bad:
        ST_CHECK "USER library: file dialog (file name, cancel, into a folder)"
        popad
        ret

; st_count_timer: -> EAX = сколько WE_TIMER (таймер 1) было в очереди B;
; очередь — пуста
st_count_timer:
        push    esi
        xor     eax, eax
.next:
        mov     esi, [st_wm_b]
        call    st_wm_take
        jc      .done
        cmp     dword [st_wev + wevent.type], WE_TIMER
        jne     .next
        cmp     dword [st_wev + wevent.data], 1
        jne     .next
        inc     eax
        jmp     .next
.done:
        pop     esi
        ret

; st_type: ESI -> строка — символы в оконную систему (код клавиши 0)
st_type:
        push    eax
        push    esi
.next:
        movzx   eax, byte [esi]
        test    eax, eax
        jz      .done
        call    wm_key
        inc     esi
        jmp     .next
.done:
        pop     esi
        pop     eax
        ret

; st_pump: EAX = мс — ждать, раз в 10 мс зовя wm_timers_tick (вместо wm_run)
st_pump:
        pushad
        xor     edx, edx
        mov     ecx, 10
        div     ecx
        mov     ecx, eax
        inc     ecx
.tick:
        mov     eax, 10
        call    timer_sleep
        call    wm_timers_tick
        loop    .tick
        popad
        ret

;st_cmp_text: EAX, EDX — место на экране, ESI -> строка, BH = цвет текста,
; BL = фон, ECX = x курсора (−1 — нет) -> ZF = 1 — 32 × 11 точек экрана
; совпали с той же строкой, нарисованной cv_ptext на холсте st_cv (шаг 24)
st_cmp_text:
        pushad
        push    eax
        push    edx
        push    ecx
        mov     ebp, st_cv
        mov     eax, st_cv_buf
        mov     ecx, ST_CV_W
        mov     edx, ST_CV_H
        call    cv_init
        xor     eax, eax
        xor     edx, edx
        mov     ecx, ST_CV_W
        push    esi
        mov     esi, ST_CV_H
        call    cv_fill                 ; фон
        pop     esi
        mov     cl, CV_TRANSPARENT
        call    cv_ptext
        pop     eax                     ; курсор: черта во все 11 строк
        test    eax, eax
        js      .compare
        mov     ecx, eax
        xor     edx, edx
        mov     esi, PF_HEIGHT - 1
        mov     bl, 0
        call    cv_line
.compare:
        pop     edx                     ; EDX = y, [esp] = x
        xor     edi, edi                ; EDI = строка
.row:
        xor     ecx, ecx                ; ECX = столбец
.col:
        mov     eax, [esp]
        add     eax, ecx
        push    edx
        add     edx, edi
        call    gfx_get_pixel
        pop     edx
        mov     esi, edi
        imul    esi, ST_CV_W
        cmp     al, [st_cv_buf + esi + ecx]
        jne     .done
        inc     ecx
        cmp     ecx, ST_CV_W
        jb      .col
        inc     edi
        cmp     edi, PF_HEIGHT
        jb      .row
        cmp     eax, eax                ; ZF = 1
.done:
        pop     eax
        popad
        ret

; st_wm_count: EAX = число окон
st_wm_count:
        push    ecx
        xor     eax, eax
        xor     ecx, ecx
.next:
        cmp     dword [wm_windows + ecx * 4], 0
        je      .skip
        inc     eax
.skip:
        inc     ecx
        cmp     ecx, WM_MAX_WINDOWS
        jb      .next
        pop     ecx
        ret

        section .rodata
st_wm_title_a   db 'A', 0
st_wm_title_b   db 'B', 0
st_wm_keys      db 'exit', 13, 0
st_wm_hello     db 'hello', 13, 0
st_wm_prog      db '/BIN/WINTEST.EXE', 0
st_ui_prog      db '/BIN/UITEST.EXE', 0
st_ui_xh        db 'Xh', 0
st_ui_xh_x      db 'X', 0
st_ui_one       db 'Один', 0
st_ui_two       db 'Два', 0
st_ui_hello     db 'hello.txt', 0
st_ui_bin       db 'BIN', 0
st_ui_bin_path  db '/BIN', 0
st_ui_uitest    db 'UITEST.EXE', 0
st_wm_term      db 'term', 0
; Ожидаемые очереди (шаг 20): тип, маска data, значение
st_ev_focus_a:  ST_EV WE_FOCUS, 0, 0
                ST_EV WE_BLUR, 0, 0
                ST_EV WE_FOCUS, 0, 0
                dd    0
st_ev_focus_b:  ST_EV WE_FOCUS, 0, 0
                ST_EV WE_BLUR, 0, 0
                dd    0
st_ev_close:    ST_EV WE_MOUSE_ENTER, 0, 0
                dd    0
st_ev_client:   ST_EV WE_MOUSE_UP, 0xFFFF, 1 << 8               ; кнопок уже нет
                ST_EV WE_MOUSE_LEAVE, 0, 0
                dd    0
st_ev_hover_a:  ST_EV WE_MOUSE_MOVE, 0, 0
                ST_EV WE_MOUSE_LEAVE, 0, 0
                dd    0
st_ev_hover_b:  ST_EV WE_MOUSE_ENTER, 0, 0
                ST_EV WE_MOUSE_MOVE, 0, 0
                ST_EV WE_MOUSE_LEAVE, 0, 0
                dd    0
st_ev_clicks:   ST_EV WE_MOUSE_ENTER, 0, 0
                ST_EV WE_MOUSE_DOWN, 0xFFFF, MP_LEFT | 1 << 8
                ST_EV WE_MOUSE_UP, 0xFFFF, 1 << 8
                ST_EV WE_MOUSE_DOWN, 0xFFFF, MP_LEFT | 2 << 8   ; двойной
                ST_EV WE_MOUSE_UP, 0xFFFF, 2 << 8
                ST_EV WE_MOUSE_DOWN, 0xFFFF, MP_LEFT | 1 << 8   ; на 18 правее
                ST_EV WE_MOUSE_UP, 0xFF00, 1 << 8
                ST_EV WE_MOUSE_DOWN, 0xFFFF, MP_RIGHT | 1 << 8  ; другая кнопка
                ST_EV WE_MOUSE_UP, 0xFF00, 1 << 8
                ST_EV WE_MOUSE_DOWN, 0xFFFF, MP_LEFT | 1 << 8   ; и обратно
                ST_EV WE_MOUSE_UP, 0xFF00, 1 << 8
                ST_EV WE_MOUSE_DOWN, 0xFFFF, MP_LEFT | 1 << 8   ; на 9 ниже
                ST_EV WE_MOUSE_UP, 0xFF00, 1 << 8
                ST_EV WE_MOUSE_DOWN, 0xFF00, 1 << 8             ; через 0,6 с
                ST_EV WE_MOUSE_UP, 0xFF00, 1 << 8
                ST_EV WE_MOUSE_DOWN, 0x01FF00, KMOD_SHIFT << 16 | 2 << 8
                ST_EV WE_MOUSE_UP, 0x01FF00, 2 << 8             ; Shift отпущен
                dd    0
st_ev_wheel:    ST_EV WE_WHEEL, 0xFF00, 0xFF << 8               ; −1
                ST_EV WE_MOUSE_LEAVE, 0, 0
                ST_EV WE_MOUSE_ENTER, 0, 0
                ST_EV WE_MOUSE_DOWN, 0xFF, MP_LEFT
                ST_EV WE_MOUSE_MOVE, 0, 0
                ST_EV WE_WHEEL, 0xFF00, 1 << 8
                ST_EV WE_MOUSE_UP, 0, 0
                ST_EV WE_MOUSE_LEAVE, 0, 0
                dd    0
st_ev_lost:     ST_EV WE_LOST, -1, 10
                ST_EV WE_KEY, -1, 0x1234
                dd    0
st_ev_max:      ST_EV WE_STATE, -1, WS_MAX
                ST_EV WE_MOUSE_ENTER, 0, 0
                dd    0
st_ev_unmax:    ST_EV WE_STATE, -1, 0
                dd    0
st_ev_min:      ST_EV WE_STATE, -1, WS_MIN
                ST_EV WE_BLUR, 0, 0
                ST_EV WE_STATE, -1, 0
                ST_EV WE_FOCUS, 0, 0
                dd    0
; Пропорциональный шрифт (шаг 21)
st_pf_utf8      db 'A', 0xD0, 0x81, 0xD1, 0x8F, 0xE2, 0x82, 0xAC, 0x01, 0x80
                db 0xD0, 'x', 0
st_pf_utf8_end  equ $ - 1
                align 4, db 0
st_pf_idx       dd 'A' - 32, 160, 159, PF_BAD, PF_BAD, PF_BAD, PF_BAD
                dd 'x' - 32, -1
st_pf_privet    db 'Привет', 0
st_pf_terminal  db 'Terminal', 0
st_pf_term_fit  db 'Term..', 0
st_pf_shch      db 'ЩЖ', 0
                align 4, db 0
st_pf_masks     dd 0x00000000, 0x88993000, 0x88892000, 0x88854000, 0x88854000
                dd 0x88838000, 0x88854000, 0x88892000, 0xFFD11000, 0x00400000
                dd 0x00400000
st_cv_src       db 0x00, 0x01, 0x02, 0x03
                db 0x10, 0x11, 0x12, 0x13
                db 0x20, 0x21, 0x22, 0x23
                db 0x30, 0x31, 0x32, 0x33

        section .bss
        alignb  4
st_ui_code      resd 1
st_cv           resb canvas_size
st_cv_buf       resb ST_CV_W * ST_CV_H
st_wm_ev        resb mouse_event_size
st_wev          resb wevent_size
st_wdraw        resb wdraw_size
st_pf_buf       resb 16
st_wm_id_a      resd 1
st_wm_id_b      resd 1
st_wm_a         resd 1
st_wm_b         resd 1

        section .text
