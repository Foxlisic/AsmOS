; ============================================================================
;  AsmOS
;  kernel/canvas.inc.asm — рисование в буфере в памяти («холст»)
;
;  Холст — прямоугольник точек в памяти ядра, по байту на точку (цвет
;  0..15), строка за строкой. Так устроены буферы окон и буфер экрана
;  оконной системы: в памяти рисовать проще и быстрее, чем в четырёх
;  плоскостях VGA, а на экран готовая картинка переносится одним
;  проходом (wm_blit).
;
;  У холста есть прямоугольник отсечения (clip): всё, что за ним, не
;  рисуется. Координаты — со знаком: окно может частично уйти за край
;  экрана, и его рамка тогда начинается с отрицательного x.
;
;  Все подпрограммы: EBP -> canvas, регистры сохраняются.
; ============================================================================

struc canvas
.buf        resd 1                      ; -> точки
.width      resd 1                      ; ширина = длина строки
.height     resd 1
.cx0        resd 1                      ; отсечение: [cx0, cx1) × [cy0, cy1)
.cy0        resd 1
.cx1        resd 1
.cy1        resd 1
endstruc

CV_TRANSPARENT  equ 0xFF                ; «цвет» фона текста: не рисовать

; Объёмные рамки (cv_bevel, шаг 22) — как в Windows 98: две линии,
; светлая сверху-слева и тёмная снизу-справа (выпуклая) или наоборот
CV_BEVEL_RAISED  equ 0                  ; кнопка
CV_BEVEL_PRESSED equ 1                  ; нажатая кнопка
CV_BEVEL_SUNKEN  equ 2                  ; поле ввода, список
CV_BEVEL_WINDOW  equ 3                  ; рамка окна, меню
CV_BEVEL_THIN    equ 4                  ; тонкая вдавленная (1 точка)
CV_BEVEL_COUNT   equ 5

        section .text

; cv_init: EBP -> canvas, EAX -> точки, ECX = ширина, EDX = высота.
; Отсечение — весь холст
cv_init:
        mov     [ebp + canvas.buf], eax
        mov     [ebp + canvas.width], ecx
        mov     [ebp + canvas.height], edx
        mov     dword [ebp + canvas.cx0], 0
        mov     dword [ebp + canvas.cy0], 0
        mov     [ebp + canvas.cx1], ecx
        mov     [ebp + canvas.cy1], edx
        ret

; cv_set_clip: EAX = x0, EDX = y0, ECX = x1, ESI = y1 (не включая) —
; отсечение, пересечённое с границами холста
cv_set_clip:
        push    eax
        push    ecx
        push    edx
        push    esi
        test    eax, eax
        jns     .x0
        xor     eax, eax
.x0:
        test    edx, edx
        jns     .y0
        xor     edx, edx
.y0:
        cmp     ecx, [ebp + canvas.width]
        jle     .x1
        mov     ecx, [ebp + canvas.width]
.x1:
        cmp     esi, [ebp + canvas.height]
        jle     .y1
        mov     esi, [ebp + canvas.height]
.y1:
        mov     [ebp + canvas.cx0], eax
        mov     [ebp + canvas.cy0], edx
        mov     [ebp + canvas.cx1], ecx
        mov     [ebp + canvas.cy1], esi
        pop     esi
        pop     edx
        pop     ecx
        pop     eax
        ret

; ----------------------------------------------------------------------------
;  cv_fill — прямоугольник
;  Вход: EAX = x, EDX = y, ECX = ширина, ESI = высота, BL = цвет
; ----------------------------------------------------------------------------
cv_fill:
        pushad
        add     ecx, eax                ; x1
        add     esi, edx                ; y1
        cmp     eax, [ebp + canvas.cx0] ; пересечь с отсечением (со знаком)
        jge     .a
        mov     eax, [ebp + canvas.cx0]
.a:
        cmp     edx, [ebp + canvas.cy0]
        jge     .b
        mov     edx, [ebp + canvas.cy0]
.b:
        cmp     ecx, [ebp + canvas.cx1]
        jle     .c
        mov     ecx, [ebp + canvas.cx1]
.c:
        cmp     esi, [ebp + canvas.cy1]
        jle     .d
        mov     esi, [ebp + canvas.cy1]
.d:
        sub     ecx, eax                ; ширина после отсечения
        jle     .done
        cmp     edx, esi
        jge     .done
        mov     edi, edx
        imul    edi, [ebp + canvas.width]
        add     edi, eax
        add     edi, [ebp + canvas.buf] ; EDI -> первая точка
        mov     al, bl
        mov     ebx, [ebp + canvas.width]
        sub     ebx, ecx                ; до начала следующей строки
.row:
        push    ecx
        rep     stosb
        pop     ecx
        add     edi, ebx
        inc     edx
        cmp     edx, esi
        jl      .row
.done:
        popad
        ret

; cv_frame: то же — рамка толщиной 1
cv_frame:
        pushad
        test    ecx, ecx
        jle     .done
        test    esi, esi
        jle     .done
        push    esi
        mov     esi, 1
        call    cv_fill                 ; верх
        pop     esi
        push    edx
        lea     edx, [edx + esi - 1]
        push    esi
        mov     esi, 1
        call    cv_fill                 ; низ
        pop     esi
        pop     edx
        push    ecx
        mov     ecx, 1
        call    cv_fill                 ; лево
        pop     ecx
        lea     eax, [eax + ecx - 1]
        mov     ecx, 1
        call    cv_fill                 ; право
.done:
        popad
        ret

; cv_pixel: EAX = x, EDX = y, BL = цвет
cv_pixel:
        cmp     eax, [ebp + canvas.cx0]
        jl      .done
        cmp     eax, [ebp + canvas.cx1]
        jge     .done
        cmp     edx, [ebp + canvas.cy0]
        jl      .done
        cmp     edx, [ebp + canvas.cy1]
        jge     .done
        push    edi
        mov     edi, edx
        imul    edi, [ebp + canvas.width]
        add     edi, eax
        add     edi, [ebp + canvas.buf]
        mov     [edi], bl
        pop     edi
.done:
        ret

; ----------------------------------------------------------------------------
;  cv_line — отрезок (Брезенхэм, как gfx_line)
;  Вход: EAX = x0, EDX = y0, ECX = x1, ESI = y1, BL = цвет
; ----------------------------------------------------------------------------
cv_line:
        pushad
        sub     esp, 16                 ; [esp] dx, +4 dy, +8 sx, +12 sy
        mov     edi, ecx
        sub     edi, eax
        mov     dword [esp + 8], 1
        jge     .dx
        neg     edi
        mov     dword [esp + 8], -1
.dx:
        mov     [esp], edi
        mov     edi, esi
        sub     edi, edx
        mov     dword [esp + 12], 1
        jge     .dy
        neg     edi
        mov     dword [esp + 12], -1
.dy:
        neg     edi
        mov     [esp + 4], edi          ; dy ≤ 0
        mov     edi, [esp]
        add     edi, [esp + 4]          ; err
.step:
        call    cv_pixel
        cmp     eax, ecx
        jne     .go
        cmp     edx, esi
        je      .done
.go:
        lea     ebx, [edi + edi]        ; e2 = 2·err (цвет — в [esp + 16 + ..])
        cmp     ebx, [esp + 4]
        jl      .no_x
        add     edi, [esp + 4]          ; err += dy
        add     eax, [esp + 8]          ; x += sx
.no_x:
        cmp     ebx, [esp]
        jg      .no_y
        add     edi, [esp]              ; err += dx
        add     edx, [esp + 12]         ; y += sy
.no_y:
        mov     ebx, [esp + 16 + 16]    ; цвет — из кадра PUSHAD (EBX)
        jmp     .step
.done:
        add     esp, 16
        popad
        ret

; ----------------------------------------------------------------------------
;  cv_char — символ 8×16 шрифтом VGA
;  Вход: EAX = x, EDX = y, BL = символ, BH = цвет, CL = фон (CV_TRANSPARENT)
; ----------------------------------------------------------------------------
cv_char:
        pushad
        movzx   esi, bl
        shl     esi, 5
        add     esi, vga_font           ; строки символа
        mov     edi, VGA_FONT_HEIGHT
.row:
        mov     ch, [esi]               ; CH = строка шрифта, CL = фон
        push    eax
        push    edi
        mov     edi, 8
.col:
        mov     bl, bh                  ; точка шрифта — цвет
        shl     ch, 1
        jc      .put
        mov     bl, cl                  ; иначе фон
        cmp     bl, CV_TRANSPARENT
        je      .next
.put:
        call    cv_pixel
.next:
        inc     eax
        dec     edi
        jnz     .col
        pop     edi
        pop     eax
        inc     esi
        inc     edx
        dec     edi
        jnz     .row
        popad
        ret

; cv_text: EAX = x, EDX = y, ESI -> строка, BH = цвет, CL = фон
cv_text:
        pushad
.next:
        mov     bl, [esi]
        test    bl, bl
        jz      .done
        call    cv_char
        add     eax, 8
        inc     esi
        jmp     .next
.done:
        popad
        ret

; ============================================================================
;  Пропорциональный шрифт (шаг 21): данные — kernel/pfont.inc.asm
;
;  Символ — PF_HEIGHT (11) строк точек; ширина своя у каждого (pf_size,
;  вместе с промежутком справа). Строки — UTF-8: ASCII 20h..7Eh, русские
;  А..я (U+0410..U+044F), Ё (U+0401), ё (U+0451); остальное — «?».
;  Номер символа в шрифте (pf_next):
;    0..94   ASCII 20h..7Eh       (код − 20h)
;    96..127 А..Я                 (U+0410..U+042F)
;    128..159 а..я                (U+0430..U+044F)
;    160, 161 Ё, ё
; ============================================================================

PF_BAD          equ '?' - 0x20          ; номер «?»: вместо неизвестных символов
PF_DOTS_W       equ 6                   ; ширина «..» (две точки по 3)

; ----------------------------------------------------------------------------
;  pf_next — следующий символ строки UTF-8
;  Вход: ESI -> строка. Выход: EAX = номер символа в шрифте, ESI — за ним;
;  конец строки (0) — EAX = −1, ESI не сдвигается.
; ----------------------------------------------------------------------------
pf_next:
        movzx   eax, byte [esi]
        test    eax, eax
        jz      .end
        inc     esi
        cmp     al, 0x80
        jae     .multi
..@pf_next.ascii:
        sub     eax, 0x20               ; управляющие (< 20h) и 7Fh — «?»
        jb      .bad
        cmp     eax, 0x7F - 0x20
        jae     .bad
        ret
.multi:
        cmp     al, 0xC0                ; продолжение без начала — «?»
        jb      .bad
        cmp     al, 0xE0                ; 3 и 4 байта — не наши символы
        jae     .long
..@pf_next.two:
        push    ecx                     ; 2 байта: 110xxxxx 10yyyyyy
        movzx   ecx, byte [esi]
        mov     ch, cl
        and     ch, 0xC0
        cmp     ch, 0x80
        jne     .bad_pop                ; нет продолжения — не съедать байт
        inc     esi
        and     eax, 0x1F
        shl     eax, 6
        and     ecx, 0x3F
        or      eax, ecx                ; EAX = номер символа Unicode
        pop     ecx
..@pf_next.cyrillic:
        cmp     eax, 0x401              ; Ё
        je      .yo_cap
        cmp     eax, 0x451              ; ё
        je      .yo
        sub     eax, 0x410              ; А..я — подряд
        jb      .bad
        cmp     eax, 64
        jae     .bad
        add     eax, 96
        ret
.yo_cap:
        mov     eax, 160
        ret
.yo:
        mov     eax, 161
        ret
.long:
        mov     al, [esi]               ; пропустить байты продолжения
        and     al, 0xC0
        cmp     al, 0x80
        jne     .bad
        inc     esi
        jmp     .long
.bad_pop:
        pop     ecx
.bad:
        mov     eax, PF_BAD
        ret
.end:
        mov     eax, -1
        ret

; pf_width: ESI -> строка UTF-8 -> EAX = ширина в точках
pf_width:
        push    ecx
        push    esi
        xor     ecx, ecx
.next:
        call    pf_next
        test    eax, eax
        js      .done
        movzx   eax, byte [pf_size + eax]
        add     ecx, eax
        jmp     .next
.done:
        mov     eax, ecx
        pop     esi
        pop     ecx
        ret

; ----------------------------------------------------------------------------
;  pf_glyph — один символ
;  Вход: EBP -> canvas, EAX = x, EDX = y, EDI = номер символа, BH = цвет
;
;  Строка символа берётся тремя байтами картинки (24 точки): символ шире
;  11 точек не бывает, а начинаться он может с любого бита байта (до 7 —
;  итого 18 точек). Байты собираются старшим вперёд, и строка сдвигается
;  так, чтобы первая точка символа оказалась в бите 31.
; ----------------------------------------------------------------------------
pf_glyph:
        pushad
        movzx   ecx, word [pf_offset + edi * 2]
        mov     esi, ecx
        shr     esi, 3
        add     esi, pf_bitmap          ; ESI -> байт строки 0
        and     cl, 7                   ; CL = с какого бита
        mov     bl, bh                  ; BL = цвет (для cv_pixel)
        mov     bh, [pf_size + edi]     ; BH = ширина
        push    dword PF_HEIGHT         ; [esp] — строк осталось
.row:
        push    eax
        mov     ax, [esi + 1]
        xchg    al, ah                  ; AX = байт 1 << 8 | байт 2
        movzx   edi, byte [esi]
        shl     edi, 16
        mov     di, ax                  ; EDI = байты 0, 1, 2
        pop     eax
        shl     edi, 8
        shl     edi, cl                 ; первая точка символа — бит 31
        mov     ch, bh
        push    eax
.col:
        shl     edi, 1
        jnc     .skip
        call    cv_pixel
.skip:
        inc     eax
        dec     ch
        jnz     .col
        pop     eax
        add     esi, PF_STRIDE
        inc     edx
        dec     dword [esp]
        jnz     .row
        add     esp, 4
        popad
        ret

; ----------------------------------------------------------------------------
;  cv_ptext — строка пропорциональным шрифтом
;  Вход: EBP -> canvas, EAX = x, EDX = y (верх строки), ESI -> строка UTF-8,
;        BH = цвет, CL = фон (CV_TRANSPARENT — без фона)
;  Фон — прямоугольник: ширина строки × PF_HEIGHT.
; ----------------------------------------------------------------------------
cv_ptext:
        pushad
        cmp     cl, CV_TRANSPARENT
        je      .next
..@cv_ptext.background:
        push    eax
        call    pf_width
        mov     ecx, eax                ; ширина фона
        pop     eax
        push    esi
        mov     bl, [esp + 4 + 24]      ; цвет фона — CL из кадра PUSHAD
        mov     esi, PF_HEIGHT
        call    cv_fill
        pop     esi
.next:
        push    eax
        call    pf_next
        mov     edi, eax
        pop     eax
        test    edi, edi
        js      .done
        call    pf_glyph
        movzx   ecx, byte [pf_size + edi]
        add     eax, ecx
        jmp     .next
.done:
        popad
        ret

; ----------------------------------------------------------------------------
;  cv_ptext_up — строка пропорциональным шрифтом снизу вверх (повёрнута на
;  90° против часовой стрелки), без фона (шаг 22: полоса меню «Пуск»)
;  Вход: EBP -> canvas, EAX = x (левый край — верх букв), EDX = y (низ
;        строки — начало первой буквы), ESI -> строка UTF-8, BH = цвет
;  Точка символа (столбец c, строка r) ложится в (x + r, y − c).
; ----------------------------------------------------------------------------
cv_ptext_up:
        pushad
        mov     bl, bh                  ; BL = цвет (для cv_pixel)
.next:
        push    eax
        call    pf_next
        mov     edi, eax
        pop     eax
        test    edi, edi
        js      .done
        push    eax
        push    edx
        push    esi
        movzx   ecx, word [pf_offset + edi * 2]
        mov     esi, ecx
        shr     esi, 3
        add     esi, pf_bitmap
        and     cl, 7
        mov     bh, [pf_size + edi]
        push    dword PF_HEIGHT
.row:
        push    eax
        mov     ax, [esi + 1]
        xchg    al, ah
        push    edi
        movzx   edi, byte [esi]
        shl     edi, 16
        mov     di, ax
        shl     edi, 8
        shl     edi, cl
        mov     eax, edi
        pop     edi
        xchg    eax, [esp]              ; [esp] = точки, EAX = x
        push    edx
        mov     ch, bh
.col:
        shl     dword [esp + 4], 1
        jnc     .skip
        call    cv_pixel
.skip:
        dec     edx                     ; следующий столбец символа — выше
        dec     ch
        jnz     .col
        pop     edx
        add     esp, 4
        inc     eax                     ; следующая строка символа — правее
        add     esi, PF_STRIDE
        dec     dword [esp]
        jnz     .row
        add     esp, 4
        pop     esi
        pop     edx
        pop     eax
        movzx   ecx, byte [pf_size + edi]
        sub     edx, ecx
        jmp     .next
.done:
        popad
        ret

; ----------------------------------------------------------------------------
;  pf_fit — строка, урезанная по ширине
;  Вход: ESI -> строка UTF-8, EDI -> куда, ECX = не шире (точек)
;  Влезает целиком — копия; иначе — столько целых символов, сколько влезет
;  вместе с «..» в конце. Куда — не меньше длины строки + 3 байта.
; ----------------------------------------------------------------------------
pf_fit:
        pushad
        call    pf_width
        cmp     eax, ecx
        jle     .all
        sub     ecx, PF_DOTS_W          ; место для «..»
        xor     edx, edx                ; ширина набранного
.next:
        mov     ebx, esi                ; начало символа
        call    pf_next
        test    eax, eax
        js      .dots
        movzx   eax, byte [pf_size + eax]
        add     edx, eax
        cmp     edx, ecx
        jg      .dots                   ; этот уже не влезает
.copy:
        mov     al, [ebx]               ; все байты символа
        mov     [edi], al
        inc     ebx
        inc     edi
        cmp     ebx, esi
        jb      .copy
        jmp     .next
.dots:
        mov     word [edi], '..'
        mov     byte [edi + 2], 0
        popad
        ret
.all:
        lodsb
        stosb
        test    al, al
        jnz     .all
        popad
        ret

; ----------------------------------------------------------------------------
;  cv_bevel — объёмная рамка (шаг 22). Внутренность не закрашивает.
;  Вход: EBP -> canvas, EAX = x, EDX = y, ECX = ширина, ESI = высота,
;        BL = вид CV_BEVEL_*
;
;  Две линии по краю: внешняя и внутренняя (на точку внутри). У каждой —
;  цвет верхнего и левого края (свет) и нижнего и правого (тень):
;
;     ┌─────────────┐   свет: верх — ширина − 1, лево — высота − 1
;     │┌───────────┐│   тень: низ и право — во всю длину
;     ││           ││   (угол снизу-слева и сверху-справа — тени)
;     │└───────────┘│
;     └─────────────┘
; ----------------------------------------------------------------------------
cv_bevel:
        pushad
        movzx   edi, bl
        cmp     edi, CV_BEVEL_COUNT
        jae     .done
        lea     edi, [cv_bevel_colors + edi * 4]
        mov     bl, [edi]               ; внешняя линия
        mov     bh, [edi + 1]
        call    .edge
        mov     bl, [edi + 2]           ; внутренняя
        cmp     bl, CV_TRANSPARENT
        je      .done
        mov     bh, [edi + 3]
        inc     eax
        inc     edx
        sub     ecx, 2
        sub     esi, 2
        call    .edge
.done:
        popad
        ret
; .edge: прямоугольник EAX, EDX, ECX, ESI; BL — свет, BH — тень
.edge:
        pushad
        test    ecx, ecx
        jle     .edge_done
        test    esi, esi
        jle     .edge_done
        push    ecx
        push    esi
        dec     ecx
        mov     esi, 1
        call    cv_fill                 ; верх
        pop     esi
        push    esi
        mov     ecx, 1
        dec     esi
        call    cv_fill                 ; лево
        pop     esi
        pop     ecx
        mov     bl, bh
        push    edx
        lea     edx, [edx + esi - 1]
        push    esi
        mov     esi, 1
        call    cv_fill                 ; низ
        pop     esi
        pop     edx
        lea     eax, [eax + ecx - 1]
        mov     ecx, 1
        call    cv_fill                 ; право
.edge_done:
        popad
        ret

; ----------------------------------------------------------------------------
;  cv_dotframe — пунктирная рамка: рамка фокуса, как в Windows (шаг 23)
;  Вход: EBP -> canvas, EAX = x, EDX = y, ECX = ширина, ESI = высота,
;        BL = цвет. Точки рамки — только с чётной x + y (через одну);
;  остальные не трогаются.
; ----------------------------------------------------------------------------
cv_dotframe:
        pushad
        test    ecx, ecx
        jle     .done
        test    esi, esi
        jle     .done
        lea     edi, [eax + ecx - 1]    ; EDI = x1 (последний столбец)
        lea     ebp, [edx + esi - 1]    ; EBP = y1 — после .row EBP вернём
        push    edx
        call    .row                    ; верх
        mov     edx, ebp
        call    .row                    ; низ
        pop     edx
        mov     ecx, ebp                ; ECX = y1
        mov     ebp, [esp + 8]          ; EBP -> canvas (из кадра PUSHAD)
        push    eax
        call    .column                 ; лево
        mov     eax, edi
        call    .column                 ; право
        pop     eax
.done:
        popad
        ret
; .row: строка EDX, столбцы EAX..EDI (EBP = y1 — сохранить)
.row:
        push    eax
        push    ebp
        mov     ebp, [esp + 24]         ; EBP -> canvas: EBP, EAX, возврат,
                                        ; EDX, кадр PUSHAD (EDI, ESI, EBP)
.row_dot:
        push    eax
        add     eax, edx
        test    al, 1
        pop     eax
        jnz     .row_next
        call    cv_pixel
.row_next:
        inc     eax
        cmp     eax, edi
        jle     .row_dot
        pop     ebp
        pop     eax
        ret
; .column: столбец EAX, строки EDX..ECX (EBP -> canvas)
.column:
        push    edx
.col_dot:
        push    eax
        add     eax, edx
        test    al, 1
        pop     eax
        jnz     .col_next
        call    cv_pixel
.col_next:
        inc     edx
        cmp     edx, ecx
        jle     .col_dot
        pop     edx
        ret

; ----------------------------------------------------------------------------
;  cv_dither — прямоугольник в шахматную клетку из двух цветов (шаг 22)
;  Вход: EBP -> canvas, EAX = x, EDX = y, ECX = ширина, ESI = высота,
;        BL = цвет клеток с чётной x + y, BH = с нечётной
;  Так Windows 98 рисует нажатую кнопку окна на панели задач: 16 цветов
;  не дают «светло-серого посветлее», а клетка из белого и серого — даёт.
; ----------------------------------------------------------------------------
cv_dither:
        pushad
        push    ebx
        mov     bl, bh
        call    cv_fill                 ; всё — нечётным цветом
        pop     ebx
        test    ecx, ecx
        jle     .done
        test    esi, esi
        jle     .done
        lea     ecx, [eax + ecx]        ; ECX = x1, ESI = y1
        add     esi, edx
.row:
        push    eax
        mov     edi, eax                ; первая точка с чётной x + y
        add     edi, edx
        and     edi, 1
        add     eax, edi
.col:
        cmp     eax, ecx
        jge     .row_end
        call    cv_pixel
        add     eax, 2
        jmp     .col
.row_end:
        pop     eax
        inc     edx
        cmp     edx, esi
        jl      .row
.done:
        popad
        ret

; ----------------------------------------------------------------------------
;  cv_blit — скопировать прямоугольник точек
;  Вход: EAX = x, EDX = y, ECX = ширина, ESI = высота, EDI -> источник,
;        EBX = длина строки источника
;  Отсекается так же, как cv_fill; из источника берётся соответствующая
;  часть.
; ----------------------------------------------------------------------------
cv_blit:
        pushad
        sub     esp, 8                  ; [esp] = длина строки, +4 = источник
        mov     [esp], ebx
        add     ecx, eax                ; x1
        add     esi, edx                ; y1
        ; Сдвиг источника, если левый/верхний край отсечён
        mov     ebx, [ebp + canvas.cx0]
        sub     ebx, eax
        jle     .no_left
        add     edi, ebx
        add     eax, ebx
.no_left:
        mov     ebx, [ebp + canvas.cy0]
        sub     ebx, edx
        jle     .no_top
        imul    ebx, [esp]
        add     edi, ebx
        mov     edx, [ebp + canvas.cy0]
.no_top:
        cmp     ecx, [ebp + canvas.cx1]
        jle     .c
        mov     ecx, [ebp + canvas.cx1]
.c:
        cmp     esi, [ebp + canvas.cy1]
        jle     .d
        mov     esi, [ebp + canvas.cy1]
.d:
        sub     ecx, eax
        jle     .done
        cmp     edx, esi
        jge     .done
        mov     [esp + 4], edi
        mov     edi, edx
        imul    edi, [ebp + canvas.width]
        add     edi, eax
        add     edi, [ebp + canvas.buf]
        mov     ebx, esi                ; EBX = y1
.row:
        push    ecx
        push    edi
        mov     esi, [esp + 8 + 4]
        rep     movsb
        pop     edi
        pop     ecx
        add     edi, [ebp + canvas.width]
        mov     esi, [esp]
        add     [esp + 4], esi
        inc     edx
        cmp     edx, ebx
        jl      .row
.done:
        add     esp, 8
        popad
        ret

; ----------------------------------------------------------------------------
;  cv_mask — точки по маскам строк (указатель мыши)
;  Вход: EAX = x, EDX = y, ESI -> строки (по 4 байта: маска чёрных, маска
;        белых; бит 15 — левая точка), ECX = строк, EDI = 0 / 2 — какая
;        маска, BL = цвет
; ----------------------------------------------------------------------------
cv_mask:
        pushad
.row:
        push    eax
        push    ecx
        mov     cx, [esi + edi]
.col:
        test    cx, cx
        jz      .row_done
        shl     cx, 1
        jnc     .skip
        call    cv_pixel
.skip:
        inc     eax
        jmp     .col
.row_done:
        pop     ecx
        pop     eax
        add     esi, 4
        inc     edx
        loop    .row
        popad
        ret

        section .rodata
; Цвета cv_bevel: внешняя линия (свет, тень), внутренняя (свет, тень);
; 0FFh — внутренней нет. 0 — чёрный, 7 — серый, 8 — тёмно-серый, 15 — белый
cv_bevel_colors:
        db      15, 0, 7, 8             ; CV_BEVEL_RAISED
        db      0, 15, 8, 7             ; CV_BEVEL_PRESSED
        db      8, 15, 0, 7             ; CV_BEVEL_SUNKEN
        db      7, 0, 15, 8             ; CV_BEVEL_WINDOW
        db      8, 15, 0xFF, 0xFF       ; CV_BEVEL_THIN
        section .text
