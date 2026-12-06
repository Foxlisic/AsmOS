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
