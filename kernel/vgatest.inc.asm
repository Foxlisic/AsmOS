; ============================================================================
;  AsmOS
;  kernel/vgatest.inc.asm — самопроверка VGA (часть make test)
;
;  Тест переключает видеоадаптер в графику и обратно. Удачные проверки
;  ничего не печатают, поэтому экран консоли (он на это время в теневом
;  буфере) должен вернуться в точности таким, каким был, — это тоже
;  проверяется.
; ============================================================================

; ST_PX x, y, цвет, метка — точка другого цвета: переход на метку
%macro ST_PX 4
        mov     eax, %1
        mov     edx, %2
        call    gfx_get_pixel
        cmp     al, %3
        jne     %4
%endmacro

selftest_vga:
        KPRINTF `Self-test: VGA\n`
        cmp     byte [vga_mode], VGA_MODE_TEXT
        ST_CHECK "VGA found, text 80x25 at boot"
        ; Шрифт из плоскости 2: у «A» есть точки, у пробела — нет
        mov     esi, vga_font + 'A' * VGA_FONT_STRIDE
        xor     eax, eax
        mov     ecx, VGA_FONT_HEIGHT
.font_a:
        or      al, [esi]
        inc     esi
        loop    .font_a
        test    al, al
        jnz     .font_a_ok
        or      esp, esp                ; ZF = 0 — провал
        jmp     .font_bad
.font_a_ok:
        mov     esi, vga_font + ' ' * VGA_FONT_STRIDE
        xor     eax, eax
        mov     ecx, VGA_FONT_HEIGHT
.font_sp:
        or      al, [esi]
        inc     esi
        loop    .font_sp
        test    al, al                  ; ZF = 1 — пробел пуст
.font_bad:
        ST_CHECK "BIOS font saved from plane 2 ('A' has pixels, ' ' is empty)"
        mov     esi, vga_bios_regs
        mov     edi, vga_mode_text
        call    vga_regs_diff
        test    eax, eax
        ST_CHECK "kernel text table equals the registers left by VGA BIOS (mode 03h)"
        mov     al, 7
        call    vga_set_mode
        setc    al
        cmp     al, 1
        ST_CHECK "vga_set_mode rejects an unknown mode"

        ; --- В графику ---
        mov     esi, [con_vram]         ; снимок экрана
        mov     edi, st_vga_screen
        mov     ecx, VGA_TEXT_SIZE / 4
        rep     movsd
        mov     al, VGA_MODE_GFX
        call    vga_set_mode
        jc      .gfx_bad_f
        cmp     byte [vga_mode], VGA_MODE_GFX
        jne     .gfx_bad
        cmp     dword [con_vram], vga_shadow
        jmp     .gfx_bad
.gfx_bad_f:
        or      esp, esp                ; ZF = 0: провал
.gfx_bad:
        ST_CHECK "graphics 640x480x16 on, console moved to the shadow buffer"
        mov     edi, st_vga_regs
        call    vga_read_regs
        mov     esi, edi
        mov     edi, vga_mode_gfx
        call    vga_regs_diff
        test    eax, eax
        ST_CHECK "registers read back equal the mode 12h table"
        ST_PX   0, 0, 0, .clear0_bad
        ST_PX   639, 479, 0, .clear0_bad
.clear0_bad:
        ST_CHECK "video memory cleared on entering graphics"
        mov     al, 1
        call    gfx_clear
        ST_PX   0, 0, 1, .clear_bad
        ST_PX   320, 240, 1, .clear_bad
        ST_PX   639, 479, 1, .clear_bad
.clear_bad:
        ST_CHECK "gfx_clear: all pixels get the colour"
        ; Все 16 цветов: x = цвет, y = 100
        xor     ecx, ecx
.colors:
        mov     eax, ecx
        mov     edx, 100
        call    gfx_pixel
        call    gfx_get_pixel
        cmp     al, cl
        jne     .colors_bad
        inc     ecx
        cmp     ecx, 16
        jb      .colors
        cmp     eax, eax
.colors_bad:
        ST_CHECK "16 colours written and read back through the 4 planes"
        mov     eax, 5
        mov     edx, 7
        mov     cl, 14
        call    gfx_pixel
        ST_PX   5, 7, 14, .pixel_bad
        ST_PX   4, 7, 1, .pixel_bad
        ST_PX   6, 7, 1, .pixel_bad
        ST_PX   5, 6, 1, .pixel_bad
.pixel_bad:
        ST_CHECK "gfx_pixel changes one pixel of the byte (bit mask, latches)"
        mov     eax, 3
        mov     edx, 10
        mov     ecx, 20
        mov     esi, 5
        mov     bl, 12
        call    gfx_fill
        ST_PX   3, 10, 12, .fill_bad
        ST_PX   22, 14, 12, .fill_bad
        ST_PX   8, 12, 12, .fill_bad
        ST_PX   2, 10, 1, .fill_bad
        ST_PX   23, 10, 1, .fill_bad
        ST_PX   3, 9, 1, .fill_bad
        ST_PX   3, 15, 1, .fill_bad
.fill_bad:
        ST_CHECK "gfx_fill: edges inside a byte, full bytes in between"
        mov     eax, 5
        mov     edx, 30
        mov     ecx, 2                  ; внутри одного байта
        mov     esi, 1
        mov     bl, 11
        call    gfx_fill
        ST_PX   4, 30, 1, .narrow_bad
        ST_PX   5, 30, 11, .narrow_bad
        ST_PX   6, 30, 11, .narrow_bad
        ST_PX   7, 30, 1, .narrow_bad
.narrow_bad:
        ST_CHECK "gfx_fill: rectangle inside one byte"
        mov     eax, 630
        mov     edx, 470
        mov     ecx, 100
        mov     esi, 100
        mov     bl, 13
        call    gfx_fill
        ST_PX   639, 479, 13, .clip_bad
        ST_PX   629, 479, 1, .clip_bad
        ST_PX   0, 0, 1, .clip_bad      ; переполнения на 0-й строке нет
.clip_bad:
        ST_CHECK "gfx_fill clips at the screen edge"
        mov     eax, 0
        mov     edx, 200
        mov     ecx, 10
        mov     esi, 205
        mov     bl, 9
        call    gfx_line
        ST_PX   0, 200, 9, .line_bad
        ST_PX   10, 205, 9, .line_bad
        mov     eax, 5                  ; середина (5; 202,5): 202 или 203
        mov     edx, 202
        call    gfx_get_pixel
        cmp     al, 9
        je      .line_mid
        ST_PX   5, 203, 9, .line_bad
.line_mid:
        cmp     eax, eax
.line_bad:
        ST_CHECK "gfx_line draws both endpoints and the middle"
        ; Символ не по границе байта: каждая точка 8×16 — по шрифту
        mov     eax, 13
        mov     edx, 300
        mov     bl, 'A'
        mov     bh, 15
        mov     cl, 2
        call    gfx_char
        mov     esi, vga_font + 'A' * VGA_FONT_STRIDE
        mov     edx, 300
.char_row:
        mov     bl, [esi]               ; строка шрифта
        mov     eax, 13
.char_col:
        shl     bl, 1
        mov     bh, 15
        jc      .char_px
        mov     bh, 2
.char_px:
        push    eax
        call    gfx_get_pixel
        cmp     al, bh
        pop     eax
        jne     .char_bad
        inc     eax
        cmp     eax, 21
        jb      .char_col
        inc     esi
        inc     edx
        cmp     edx, 316
        jb      .char_row
        ST_PX   12, 300, 1, .char_bad
        ST_PX   21, 300, 1, .char_bad
.char_bad:
        ST_CHECK "gfx_char at x = 13: 128 pixels match the font, neighbours intact"
        ; Вывод консоли в графике — в теневой буфер
        xor     eax, eax
        mov     edx, VGA_TEXT_COLS - 8
        mov     esi, st_vga_note
        mov     bl, 0x1E
        call    con_write_at
        mov     esi, vga_shadow + (VGA_TEXT_COLS - 8) * 2
        mov     edi, st_vga_screen + (VGA_TEXT_COLS - 8) * 2
        mov     ecx, 8 * 2
        rep     movsb                   ; в снимке — то же, что ждём после
        cmp     byte [vga_shadow + (VGA_TEXT_COLS - 8) * 2], 'V'

        ; --- Обратно в текст ---
        pushfd
        mov     al, VGA_MODE_TEXT
        call    vga_set_mode
        popfd
        ST_CHECK "console output in graphics goes to the shadow buffer"
        cmp     byte [vga_mode], VGA_MODE_TEXT
        jne     .text_bad
        cmp     dword [con_vram], VRAM_COLOR
.text_bad:
        ST_CHECK "back to text 80x25, console back in B8000h"
        mov     edi, st_vga_regs
        call    vga_read_regs
        mov     esi, edi
        mov     edi, vga_mode_text
        call    vga_regs_diff
        test    eax, eax
        ST_CHECK "registers read back equal the mode 03h table"
        mov     esi, st_vga_screen
        mov     edi, VRAM_COLOR
        mov     ecx, VGA_TEXT_SIZE
        repe    cmpsb
        ST_CHECK "text screen restored (plus what was printed in graphics)"
        ; Шрифт в плоскости 2 — тот же, что сохранили
        call    vga_plane2_open
        mov     esi, GFX_VRAM
        mov     edi, vga_font
        mov     ecx, VGA_FONT_CHARS * VGA_FONT_STRIDE
        repe    cmpsb
        call    vga_plane2_close        ; флаги — от CMPSB (PUSHAD/POPAD,
        ST_CHECK "font reloaded into plane 2"   ; OUT их не трогают)
        ; Второй круг: состояние не накапливает ошибок
        mov     al, VGA_MODE_GFX
        call    vga_set_mode
        mov     al, VGA_MODE_TEXT
        call    vga_set_mode
        mov     edi, st_vga_regs
        call    vga_read_regs
        mov     esi, edi
        mov     edi, vga_mode_text
        call    vga_regs_diff
        test    eax, eax
        ST_CHECK "second round trip: text registers still exact"
        ret

        section .rodata
st_vga_note     db 'VGATEST ', 0

        section .bss
st_vga_screen   resb VGA_TEXT_SIZE
st_vga_regs     resb VGA_REGS_SIZE

        section .text
