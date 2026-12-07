; ============================================================================
;  AsmOS — user/welcome.asm
;  Надпись «HELLO» собственными глифами: таблица масок 5 × 7 разворачивается
;  в точки масштабом ×4 и выводится одним WD_BLIT (картинка ширина × высота
;  байт, байт = цвет 0..15). Шрифт ядра (8 × 16) для надписи не используется:
;  начертания принадлежат самой программе.
; ============================================================================
%include "lib.inc.asm"
%include "win.inc.asm"

GLYPH_W     equ 5                   ; маска глифа: 5 точек на строку
GLYPH_H     equ 7                   ; и 7 строк
GLYPH_SCALE equ 4                   ; точка маски -> квадрат 4 × 4
CELL        equ GLYPH_W * GLYPH_SCALE               ; 20 — ширина глифа
GAP         equ 4                   ; промежуток между глифами
NGLYPH      equ 5
GLYPH_STEP  equ CELL + GAP                          ; 24 — шаг глифа
BAN_W       equ NGLYPH * CELL + (NGLYPH - 1) * GAP  ; 116
BAN_H       equ GLYPH_H * GLYPH_SCALE               ; 28
FG_DWORD    equ 0x01010101          ; цвет 1 во всех байтах строки квадрата
BG_FILL     equ 0x0F0F0F0F          ; фон баннера — цвет 15, как рабочая область
BG_COLOR    equ 15
WIN_W       equ 300
WIN_H       equ 130

        section .text

start:
        call    build_banner
        mov     eax, 40
        mov     edx, 40
        mov     ecx, WIN_W
        mov     esi, WIN_H
        mov     edi, title
        call    win_create
        test    eax, eax
        js      .fail
        mov     dword [width], WIN_W
        mov     dword [height], WIN_H
        call    redraw
.loop:
        mov     edx, -1
        call    win_wait
        cmp     eax, 1
        jne     .fail
        mov     eax, [wev + wevent.type]
        cmp     eax, WE_CLOSE
        je      .close
        cmp     eax, WE_RESIZE
        je      .resize
        cmp     eax, WE_KEY
        jne     .loop
        mov     eax, [wev + wevent.data]
        test    eax, 0x80000000     ; отпускание клавиши — не нужно
        jnz     .loop
        test    al, al
        jz      .loop               ; клавиша без символа
        mov     [key], al
        call    redraw
        jmp     .loop
.resize:
        call    resize_from_event
        call    redraw
        jmp     .loop
.close:
        EXIT    0
.fail:
        EXIT    1

; resize_from_event: новый размер окна из WE_RESIZE -> width/height
resize_from_event:
        movzx   eax, word [wev + wevent.x]
        mov     [width], eax
        movzx   eax, word [wev + wevent.y]
        mov     [height], eax
        ret

; redraw: фон, рамка, надпись и подпись. Размер — из width/height.
redraw:
        pushad
        xor     eax, eax
        xor     edx, edx
        mov     ecx, [width]
        mov     esi, [height]
        mov     bl, BG_COLOR
        call    wd_fill
        mov     eax, 3
        mov     edx, 3
        mov     ecx, [width]
        mov     esi, [height]
        sub     ecx, 6
        sub     esi, 6
        mov     bl, 9
        call    wd_frame
        ; Надпись — по центру рабочей области
        mov     eax, [width]
        sub     eax, BAN_W            ; если окно уже баннера — прижать к левому краю
        jns     .fit
        xor     eax, eax
.fit:
        shr     eax, 1
        mov     edx, 24
        mov     ecx, BAN_W
        mov     esi, BAN_H
        mov     edi, banner
        call    wd_blit
        ; Подпись
        mov     eax, [width]
        sub     eax, 8 * 60
        jns     .fit2
        xor     eax, eax
.fit2:
        shr     eax, 1
        mov     edx, [height]
        sub     edx, 46
        mov     esi, caption
        mov     bx, (WD_TRANSPARENT << 8) | 1
        call    wd_text
        ; Подсказка внизу
        mov     eax, 12
        mov     edx, [height]
        sub     edx, 24
        mov     esi, hint
        mov     bx, (15 << 8) | 4
        call    wd_text
        ; Индикатор последней клавиши — в левом верхнем углу
        mov     al, [key]
        mov     [key_line + 13], al
        mov     byte [key_line + 14], 0
        mov     eax, 12
        mov     edx, 8
        mov     esi, key_line
        mov     bx, (15 << 8) | 1
        call    wd_text
        popad
        ret

; build_banner: собрать баннер из масок глифов (GLYPH_W бит на GLYPH_H строк).
; Каждый бит маски -> квадрат GLYPH_SCALE × GLYPH_SCALE. Все смещения кратны 4,
; поэтому строка квадрата — ровно одно mov dword. Счётчики — в памяти:
; bh/bl заняли бы ebx.
build_banner:
        pushad
        mov     edi, banner
        mov     eax, BG_FILL
        mov     ecx, (BAN_W * BAN_H) / 4
        rep     stosd                   ; фон баннера — цвет 15, как окно
        mov     esi, glyphs_H           ; начертания идут подряд
        mov     dword [b_glyph], 0      ; номер глифа
.glyph:
        mov     eax, [b_glyph]
        imul    eax, GLYPH_STEP         ; x0 глифа
        mov     [b_x0], eax
        mov     dword [b_row], 0        ; номер строки маски
.row:
        movzx   eax, byte [esi]
        inc     esi
        shl     eax, 32 - GLYPH_W       ; левая точка — в старший бит
        ; edx = смещение верхнего левого угла этой строки глифа
        mov     edx, [b_row]
        imul    edx, GLYPH_SCALE
        imul    edx, BAN_W
        add     edx, [b_x0]
        mov     [b_ofs], edx
        mov     dword [b_col], 0        ; номер точки глифа
.cpx:
        rol     eax, 1                  ; CF = точка, ушедшая за старший бит
        jnc     .cnext
        mov     edi, [b_col]
        imul    edi, GLYPH_SCALE
        add     edi, [b_ofs]
        add     edi, banner
        mov     dword [edi], FG_DWORD
        add     edi, BAN_W
        mov     dword [edi], FG_DWORD
        add     edi, BAN_W
        mov     dword [edi], FG_DWORD
        add     edi, BAN_W
        mov     dword [edi], FG_DWORD
.cnext:
        inc     dword [b_col]
        cmp     dword [b_col], GLYPH_W
        jb      .cpx
        inc     dword [b_row]
        cmp     dword [b_row], GLYPH_H
        jb      .row
        inc     dword [b_glyph]
        cmp     dword [b_glyph], NGLYPH
        jb      .glyph
        popad
        ret
        section .data
title       db 'Welcome', 0
caption     db 'from glyph masks, not from a font', 0
hint        db 'resize, press a key, click - banner stays', 0
key         db '-'
key_line    db 'key pressed: ', 0, 0, 0

; Начертания: 5 бит на строку (1 = точка), 7 строк на глиф.
glyphs_H:
        db 0x11       ; 1...1
        db 0x11       ; 1...1
        db 0x11       ; 1...1
        db 0x1F       ; 11111
        db 0x11       ; 1...1
        db 0x11       ; 1...1
        db 0x11       ; 1...1

glyphs_E:
        db 0x1F       ; 11111
        db 0x10       ; 1....
        db 0x10       ; 1....
        db 0x1E       ; 1111.
        db 0x10       ; 1....
        db 0x10       ; 1....
        db 0x1F       ; 11111

glyphs_L1:
        db 0x10       ; 1....
        db 0x10       ; 1....
        db 0x10       ; 1....
        db 0x10       ; 1....
        db 0x10       ; 1....
        db 0x10       ; 1....
        db 0x1F       ; 11111

glyphs_L2:
        db 0x10       ; 1....
        db 0x10       ; 1....
        db 0x10       ; 1....
        db 0x10       ; 1....
        db 0x10       ; 1....
        db 0x10       ; 1....
        db 0x1F       ; 11111

glyphs_O:
; конец начертаний
        db 0x0E       ; .111.
        db 0x11       ; 1...1
        db 0x11       ; 1...1
        db 0x11       ; 1...1
        db 0x11       ; 1...1
        db 0x11       ; 1...1
        db 0x0E       ; .111.

        section .bss
        alignb  4
width       resd 1
height      resd 1
b_glyph     resd 1
b_row       resd 1
b_x0        resd 1
b_ofs       resd 1
b_col       resd 1
banner      resb BAN_W * BAN_H

        PE_END
