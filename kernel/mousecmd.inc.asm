; ============================================================================
;  AsmOS
;  kernel/mousecmd.inc.asm — команда монитора mouse
;
;    mouse        рисовалка в графике 640×480×16: указатель, левая кнопка —
;                 рисовать, правая — стирать, средняя — очистить холст,
;                 колесо или щелчок по палитре — цвет; Esc — выход
;    mouse info   состояние драйвера: тип мыши, позиция, счётчики
; ============================================================================

PAINT_TOP       equ 20                  ; холст: строки 20..451
PAINT_BOTTOM    equ 452                 ; палитра: 452..479
PAINT_BOX       equ GFX_WIDTH / 16      ; ширина клетки палитры

        section .text

cmd_mouse:
        mov     edi, str_mouse_info
        call    kstrcmp
        jne     .demo
..@cmd_mouse.info:
        jmp     mouse_print_info
.demo:
        cmp     byte [mouse_present], 0
        jne     .present
        KPRINTF `No PS/2 mouse found\n`
        ret
.present:
        mov     al, VGA_MODE_GFX
        call    vga_set_mode
        jnc     .gfx
        KPRINTF `VGA is not available\n`
        ret
.gfx:
        mov     byte [paint_color], 0
        call    paint_screen
        call    mouse_flush
        mov     eax, [mouse_x]
        mov     edx, [mouse_y]
        mov     [paint_px], eax
        mov     [paint_py], edx
        call    paint_status
        call    cursor_show
.loop:
        cli
        call    kbd_poll                ; Esc — выход, остальные клавиши
        jz      .no_key                 ; не нужны (выбрасываем)
        test    eax, KEV_RELEASED
        jnz     .no_key
        cmp     ah, KEY_ESC
        je      .exit
.no_key:
        mov     edi, paint_event
        call    mouse_poll
        jnc     .event
..@cmd_mouse.sleep:
        mov     eax, mouse_queue        ; спать до события мыши, но не
        mov     edx, 1                  ; дольше тика: клавиатура будит
        call    sched_sleep             ; другой канал
        sti
        jmp     .loop
.event:
        sti
        call    cursor_hide
        call    paint_handle
..@cmd_mouse.status:
        movzx   eax, word [paint_event + mouse_event.x]
        movzx   edx, word [paint_event + mouse_event.y]
        mov     [paint_px], eax
        mov     [paint_py], edx
        call    paint_status
        call    cursor_show
        jmp     .loop
.exit:
        sti
        call    cursor_hide
        mov     al, VGA_MODE_TEXT
        call    vga_set_mode
        jmp     mouse_print_info

; paint_handle: обработать paint_event (указатель уже убран)
paint_handle:
        pushad
        movzx   eax, word [paint_event + mouse_event.x]
        movzx   edx, word [paint_event + mouse_event.y]
        mov     bl, [paint_event + mouse_event.buttons]
        mov     bh, [paint_event + mouse_event.changed]
        ; --- Колесо: следующий / предыдущий цвет ---
        movsx   ecx, byte [paint_event + mouse_event.wheel]
        test    ecx, ecx
        jz      .left
        add     cl, [paint_color]
        and     cl, 15
        mov     [paint_color], cl
        call    paint_palette
.left:
        test    bl, MP_LEFT
        jz      .right
        cmp     edx, PAINT_BOTTOM
        jb      .draw
        test    bh, MP_LEFT             ; нажатие на палитре — выбрать цвет
        jz      .right
        push    eax
        push    edx
        xor     edx, edx
        mov     ecx, PAINT_BOX
        div     ecx
        mov     [paint_color], al
        call    paint_palette
        pop     edx
        pop     eax
        jmp     .right
.draw:
        ; Линия от прошлой позиции, если обе — на холсте
        cmp     edx, PAINT_TOP
        jb      .right
        mov     esi, [paint_py]
        cmp     esi, PAINT_TOP
        jb      .right
        cmp     esi, PAINT_BOTTOM
        jae     .right
        mov     ecx, [paint_px]
        push    ebx
        mov     bl, [paint_color]
        call    gfx_line
        pop     ebx
.right:
        test    bl, MP_RIGHT            ; стёрка 9 × 9
        jz      .middle
        cmp     edx, PAINT_TOP + 4
        jb      .middle
        cmp     edx, PAINT_BOTTOM - 5
        jae     .middle
        push    eax
        push    edx
        push    ebx
        sub     eax, 4
        jae     .x_ok
        xor     eax, eax
.x_ok:
        sub     edx, 4
        mov     ecx, 9
        mov     esi, 9
        mov     bl, 15
        call    gfx_fill
        pop     ebx
        pop     edx
        pop     eax
.middle:
        test    bh, MP_MIDDLE           ; нажатие средней — чистый холст
        jz      .done
        test    bl, MP_MIDDLE
        jz      .done
        call    paint_canvas
.done:
        popad
        ret

; paint_screen: заголовок, холст, палитра
paint_screen:
        pushad
        xor     eax, eax
        xor     edx, edx
        mov     ecx, GFX_WIDTH
        mov     esi, PAINT_TOP
        mov     bl, 1
        call    gfx_fill
        mov     eax, 4
        mov     edx, 2
        mov     esi, str_paint_title
        mov     bh, 15
        mov     cl, GFX_TRANSPARENT
        call    gfx_text
        call    paint_canvas
        call    paint_palette
        popad
        ret

paint_canvas:
        pushad
        xor     eax, eax
        mov     edx, PAINT_TOP
        mov     ecx, GFX_WIDTH
        mov     esi, PAINT_BOTTOM - PAINT_TOP
        mov     bl, 15
        call    gfx_fill
        popad
        ret

; paint_palette: 16 клеток, выбранная — в двойной рамке
paint_palette:
        pushad
        xor     ebp, ebp
.box:
        imul    eax, ebp, PAINT_BOX
        mov     edx, PAINT_BOTTOM
        mov     ecx, PAINT_BOX
        mov     esi, GFX_HEIGHT - PAINT_BOTTOM
        mov     ebx, ebp
        call    gfx_fill
        mov     bl, 8
        push    eax
        movzx   eax, byte [paint_color]
        cmp     ebp, eax
        pop     eax                     ; POP флагов не меняет
        jne     .frame
        mov     bl, 14
        call    gfx_frame
        inc     eax
        inc     edx
        sub     ecx, 2
        sub     esi, 2
        mov     bl, 0
.frame:
        call    gfx_frame
        inc     ebp
        cmp     ebp, 16
        jb      .box
        popad
        ret

; paint_status: координаты и кнопки в правой части заголовка
paint_status:
        pushad
        mov     al, [paint_event + mouse_event.buttons]
        mov     byte [paint_buttons], '-'
        mov     byte [paint_buttons + 1], '-'
        mov     byte [paint_buttons + 2], '-'
        mov     byte [paint_buttons + 3], 0
        test    al, MP_LEFT
        jz      .m
        mov     byte [paint_buttons], 'L'
.m:
        test    al, MP_MIDDLE
        jz      .r
        mov     byte [paint_buttons + 1], 'M'
.r:
        test    al, MP_RIGHT
        jz      .fmt
        mov     byte [paint_buttons + 2], 'R'
.fmt:
        movzx   ecx, byte [paint_color]
        KSPRINTF paint_text, `x=%3u y=%3u %s colour %2u `, \
                dword [paint_px], dword [paint_py], paint_buttons, ecx
        mov     eax, GFX_WIDTH - 27 * 8
        mov     edx, 2
        mov     esi, paint_text
        mov     bh, 14
        mov     cl, 1                   ; фон заголовка — стирает старое
        call    gfx_text
        popad
        ret

; mouse info
mouse_print_info:
        cmp     byte [mouse_present], 0
        jne     .present
        KPRINTF `No PS/2 mouse found\n`
        ret
.present:
        movzx   eax, byte [mouse_id]
        movzx   ecx, byte [mouse_packet_size]
        mov     edx, str_mouse_std
        cmp     eax, MOUSE_ID_WHEEL
        jne     .print
        mov     edx, str_mouse_wheel
.print:
        KPRINTF `PS/2 mouse: ID %u (%s), %u-byte packets, IRQ 12\n`, eax, edx, ecx
        movzx   eax, byte [mouse_buttons]
        KPRINTF `  pointer %u,%u, buttons %x\n`, dword [mouse_x], dword [mouse_y], eax
        KPRINTF `  packets %u, overflow %u, resync %u, lost events %u, spurious IRQ %u\n`, \
                dword [mouse_packets], dword [mouse_overflows], \
                dword [mouse_resyncs], dword [mouse_q_lost], dword [mouse_spurious]
        ret

        section .rodata
str_mouse_info  db 'info', 0
str_mouse_std   db 'standard, 3 buttons', 0
str_mouse_wheel db 'IntelliMouse, wheel', 0
str_paint_title db 'L draw  R erase  M clear  wheel colour  Esc exit', 0

        section .bss
        alignb  4
paint_event     resb mouse_event_size
paint_px        resd 1
paint_py        resd 1
paint_text      resb 48
paint_buttons   resb 4
paint_color     resb 1

        section .text
