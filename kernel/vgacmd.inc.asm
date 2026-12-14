; ============================================================================
;  AsmOS
;  kernel/vgacmd.inc.asm — команды монитора для видеоадаптера
;
;    gfx    графика 640×480×16: тестовая картинка, любая клавиша — назад
;    vga    регистры VGA: прочитанные сейчас и оставленные BIOS
; ============================================================================

        section .text

; gfx — демонстрация графического режима
cmd_gfx:
        mov     al, VGA_MODE_GFX
        call    vga_set_mode
..@cmd_gfx.enabled:
        jnc     .draw
..@cmd_gfx.no_vga:
        KPRINTF `VGA is not available (needs a colour 80x25 text mode at boot)\n`
        ret
.draw:
        call    gfx_demo
..@cmd_gfx.wait_key:
        call    kbd_wait_event          ; любая клавиша (отпускание тоже
.wait:                                  ; событие — ждём нажатия)
        test    eax, KEV_RELEASED
        jz      .back
        call    kbd_wait_event
        jmp     .wait
.back:
        mov     al, VGA_MODE_TEXT
        call    vga_set_mode
        KPRINTF `Back in text mode: registers, font and screen restored.\n`
        ret

; ----------------------------------------------------------------------------
;  gfx_demo — тестовая картинка
; ----------------------------------------------------------------------------
gfx_demo:
        pushad
        mov     al, 1                   ; фон — синий
        call    gfx_clear
        ; Заголовок
        xor     eax, eax
        xor     edx, edx
        mov     ecx, GFX_WIDTH
        mov     esi, 20
        mov     bl, 7
        call    gfx_fill
        mov     eax, 8
        mov     edx, 2
        mov     esi, str_gfx_title
        mov     bh, 0
        mov     cl, GFX_TRANSPARENT
        call    gfx_text
        ; 16 цветов: полосы с рамкой и номером
        xor     ebp, ebp
.bar:
        imul    eax, ebp, 38
        add     eax, 18
        mov     edx, 36
        mov     ecx, 34
        mov     esi, 110
        mov     ebx, ebp
        call    gfx_fill
        mov     bl, 15
        call    gfx_frame
        KSPRINTF gfx_label, `%u`, ebp
        add     eax, 9
        mov     edx, 150
        mov     esi, gfx_label
        mov     bh, 15
        mov     cl, GFX_TRANSPARENT
        call    gfx_text
        inc     ebp
        cmp     ebp, 16
        jb      .bar
        ; Веер линий (Брезенхэм) — слева
        xor     ebp, ebp
.line:
        mov     eax, 20
        mov     edx, 440
        imul    ecx, ebp, 9
        add     ecx, 20
        mov     esi, 180
        mov     ebx, ebp
        and     ebx, 7
        add     ebx, 8                  ; яркие цвета 8..15
        call    gfx_line
        mov     ecx, 300                ; и к правому краю
        imul    esi, ebp, 8
        add     esi, 180
        call    gfx_line
        inc     ebp
        cmp     ebp, 32
        jbe     .line
        ; Шрифт из плоскости 2: все 256 символов, 32 × 8
        mov     eax, 340
        mov     edx, 180
        mov     ecx, 272
        mov     esi, 144
        mov     bl, 0
        call    gfx_fill
        mov     bl, 14
        call    gfx_frame
        xor     ebp, ebp
.char:
        mov     eax, ebp
        and     eax, 31
        shl     eax, 3
        add     eax, 348
        mov     edx, ebp
        shr     edx, 5
        shl     edx, 4
        add     edx, 188
        mov     ebx, ebp
        mov     bh, 10
        mov     cl, GFX_TRANSPARENT
        call    gfx_char
        inc     ebp
        cmp     ebp, 256
        jb      .char
        ; Вложенные рамки и символ не по границе байта
        xor     ebp, ebp
.frame:
        mov     eax, 340
        add     eax, ebp
        mov     edx, 336
        add     edx, ebp
        mov     ecx, 272
        sub     ecx, ebp
        sub     ecx, ebp
        mov     esi, 104
        sub     esi, ebp
        sub     esi, ebp
        mov     ebx, ebp
        shr     ebx, 2
        add     ebx, 9
        call    gfx_frame
        add     ebp, 4
        cmp     ebp, 48
        jb      .frame
        mov     eax, 437                ; x = 437: не кратно 8
        mov     edx, 380
        mov     esi, str_gfx_unaligned
        mov     bh, 15
        mov     cl, 4
        call    gfx_text
        ; Подсказка
        mov     eax, 8
        mov     edx, 458
        mov     esi, str_gfx_press
        mov     bh, 14
        mov     cl, GFX_TRANSPARENT
        call    gfx_text
        popad
        ret

; vga — регистры
cmd_vga:
        cmp     byte [vga_mode], VGA_MODE_NONE
        jne     .ok
        KPRINTF `VGA is not available\n`
        ret
.ok:
        KPRINTF `Mode: text 80x25 (the kernel switches to 640x480x16 with 'gfx')\n`
        mov     edi, vga_cmd_regs
        call    vga_read_regs
        KPRINTF `Registers now (read back):\n`
        mov     esi, vga_cmd_regs
        call    vga_print_regs
        KPRINTF `Left by BIOS at boot:\n`
        mov     esi, vga_bios_regs
        call    vga_print_regs
        ; Сравнение с таблицей текстового режима (кроме позиции курсора)
        mov     esi, vga_cmd_regs
        mov     edi, vga_mode_text
        call    vga_regs_diff
        KPRINTF `Differences from the kernel table vga_mode_text: now %u, `, eax
        mov     esi, vga_bios_regs
        call    vga_regs_diff
        KPRINTF `BIOS %u (cursor position not counted)\n`, eax
        ret

; vga_print_regs: ESI -> регистры в формате таблицы режима
vga_print_regs:
        pushad
        movzx   eax, byte [esi + VGA_T_MISC]
        KPRINTF `  MISC %02x\n  SEQ `, eax
        mov     ecx, VGA_SEQ_COUNT
        lea     ebx, [esi + VGA_T_SEQ]
        call    .bytes
        KPRINTF `  CRTC`
        mov     ecx, 13
        lea     ebx, [esi + VGA_T_CRTC]
        call    .bytes
        KPRINTF `      `
        mov     ecx, VGA_CRTC_COUNT - 13
        lea     ebx, [esi + VGA_T_CRTC + 13]
        call    .bytes
        KPRINTF `  GC  `
        mov     ecx, VGA_GC_COUNT
        lea     ebx, [esi + VGA_T_GC]
        call    .bytes
        KPRINTF `  AC  `
        mov     ecx, VGA_AC_COUNT
        lea     ebx, [esi + VGA_T_AC]
        call    .bytes
        popad
        ret
.bytes:
        movzx   eax, byte [ebx]
        KPRINTF ` %02x`, eax
        inc     ebx
        loop    .bytes
        KPRINTF `\n`
        ret

; ----------------------------------------------------------------------------
;  vga_regs_diff — сколько регистров отличается
;  Вход: ESI, EDI -> два набора. Выход: EAX = число отличий
;  Позиция курсора (CRTC 0Eh, 0Fh) не считается: её меняет консоль.
; ----------------------------------------------------------------------------
vga_regs_diff:
        push    ecx
        push    edx
        xor     eax, eax
        xor     ecx, ecx
.next:
        cmp     ecx, VGA_T_CRTC + CRTC_CURSOR_HI
        je      .skip
        cmp     ecx, VGA_T_CRTC + CRTC_CURSOR_LO
        je      .skip
        mov     dl, [esi + ecx]
        cmp     dl, [edi + ecx]
        je      .skip
        inc     eax
%ifdef VGA_DIFF_DEBUG
        pushad
        movzx   edx, dl
        movzx   ebx, byte [edi + ecx]
        KPRINTF `[diff @%u: %02x vs %02x]`, ecx, edx, ebx
        popad
%endif
.skip:
        inc     ecx
        cmp     ecx, VGA_REGS_SIZE
        jb      .next
        pop     edx
        pop     ecx
        ret

        section .rodata
str_gfx_title       db 'AsmOS - VGA 640x480x16, mode set by programming the registers', 0
str_gfx_unaligned   db ' x = 437 ', 0
str_gfx_press       db 'Press any key to return to text mode', 0

        section .bss
gfx_label       resb 8
vga_cmd_regs    resb VGA_REGS_SIZE

        section .text
