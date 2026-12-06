; ============================================================================
;  AsmOS
;  kernel/mousetest.inc.asm — самопроверка мыши PS/2 (часть make test)
;
;  Разбор пакетов проверяется подачей байтов прямо в mouse_byte (как
;  будто их принёс IRQ 12), а путь через железо — командой D3h
;  контроллера 8042: «положи этот байт в буфер, как будто от мыши». Так
;  настоящее прерывание IRQ 12 приносит пакет, которого мышь не посылала.
; ============================================================================

; ST_MPACKET b0, b1, b2, b3 — подать пакет (4-й байт — если мышь с колесом)
%macro ST_MPACKET 4
        mov     al, %1
        mov     ah, %2
        mov     dl, %3
        mov     dh, %4
        call    st_mouse_packet
%endmacro

; ST_MPOS x, y — поставить указатель и очистить очередь
%macro ST_MPOS 2
        mov     eax, %1
        mov     edx, %2
        call    mouse_set_pos
        call    mouse_flush
%endmacro

; ST_MEV поле, размер (b / w), значение, метка — поле события не то: переход
%macro ST_MEV 4
  %ifidni %2, b
        movsx   eax, byte [st_mev + mouse_event.%1]
  %else
        movsx   eax, word [st_mev + mouse_event.%1]
  %endif
        cmp     eax, %3
        jne     %4
%endmacro

selftest_mouse:
        KPRINTF `Self-test: PS/2 mouse\n`
        cmp     byte [mouse_present], 1
        ST_CHECK "PS/2 mouse found on the second 8042 port"
        cmp     byte [mouse_id], MOUSE_ID_WHEEL
        jne     .id_bad
        cmp     byte [mouse_packet_size], 4
.id_bad:
        ST_CHECK "IntelliMouse detected (rates 200, 100, 80 -> ID 3, 4-byte packets)"

        ; --- Разбор пакетов ---
        ST_MPOS 100, 100
        ST_MPACKET MP_ALWAYS1 | MP_LEFT, 5, 3, 0
        call    st_mouse_get
        jc      .p1_bad_f
        ST_MEV  x, w, 105, .p1_bad
        ST_MEV  y, w, 97, .p1_bad       ; у мыши вверх — плюс
        ST_MEV  dx, w, 5, .p1_bad
        ST_MEV  dy, w, -3, .p1_bad
        ST_MEV  buttons, b, MP_LEFT, .p1_bad
        ST_MEV  changed, b, MP_LEFT, .p1_bad
        jmp     .p1_bad
.p1_bad_f:
        or      esp, esp                ; ZF = 0: провал
.p1_bad:
        ST_CHECK "packet: dx +5, dy +3 (up), left pressed"
        ST_MPACKET MP_ALWAYS1 | MP_X_SIGN | MP_Y_SIGN, 0xFB, 0xFE, 0
        call    st_mouse_get
        jc      .p2_bad_f
        ST_MEV  x, w, 100, .p2_bad
        ST_MEV  y, w, 99, .p2_bad
        ST_MEV  dx, w, -5, .p2_bad
        ST_MEV  dy, w, 2, .p2_bad
        ST_MEV  buttons, b, 0, .p2_bad
        ST_MEV  changed, b, MP_LEFT, .p2_bad
        jmp     .p2_bad
.p2_bad_f:
        or      esp, esp                ; ZF = 0: провал
.p2_bad:
        ST_CHECK "packet: 9-bit negative offsets, left released"
        ST_MPOS 630, 5
        ST_MPACKET MP_ALWAYS1, 100, 100, 0
        call    st_mouse_get
        jc      .clip_bad_f
        ST_MEV  x, w, 639, .clip_bad
        ST_MEV  y, w, 0, .clip_bad
        ST_MPOS 10, 470
        ST_MPACKET MP_ALWAYS1 | MP_X_SIGN | MP_Y_SIGN, 0xEC, 0xEC, 0
        call    st_mouse_get
        jc      .clip_bad_f
        ST_MEV  x, w, 0, .clip_bad
        ST_MEV  y, w, 479, .clip_bad
        jmp     .clip_bad
.clip_bad_f:
        or      esp, esp                ; ZF = 0: провал
.clip_bad:
        ST_CHECK "pointer clipped to 640x480 at all four edges"
        ST_MPOS 200, 200
        mov     ebp, [mouse_overflows]
        ST_MPACKET MP_ALWAYS1 | MP_X_OVERFLOW, 50, 0, 0
        call    st_mouse_get
        jnc     .ovf_bad_f
        cmp     dword [mouse_x], 200
        jne     .ovf_bad
        inc     ebp
        cmp     ebp, [mouse_overflows]
        jmp     .ovf_bad
.ovf_bad_f:
        or      esp, esp                ; ZF = 0: провал
.ovf_bad:
        ST_CHECK "packet with the overflow bit is discarded"
        mov     ebp, [mouse_resyncs]
        pushfd
        cli
        mov     al, 0x05                ; бит 3 = 0 — не начало пакета
        call    mouse_byte
        popfd
        ST_MPACKET MP_ALWAYS1, 1, 0, 0
        call    st_mouse_get
        jc      .sync_bad_f
        ST_MEV  x, w, 201, .sync_bad
        inc     ebp
        cmp     ebp, [mouse_resyncs]
        jmp     .sync_bad
.sync_bad_f:
        or      esp, esp                ; ZF = 0: провал
.sync_bad:
        ST_CHECK "resync: a byte without bit 3 cannot start a packet"
        ST_MPACKET MP_ALWAYS1, 0, 0, 0x0F
        call    st_mouse_get
        jc      .wheel_bad_f
        ST_MEV  wheel, b, -1, .wheel_bad
        ST_MPACKET MP_ALWAYS1, 0, 0, 0x01
        call    st_mouse_get
        jc      .wheel_bad_f
        ST_MEV  wheel, b, 1, .wheel_bad
        jmp     .wheel_bad
.wheel_bad_f:
        or      esp, esp                ; ZF = 0: провал
.wheel_bad:
        ST_CHECK "wheel: 4-bit signed Z (-1, +1)"
        ; Склейка движения
        ST_MPOS 300, 300
        ST_MPACKET MP_ALWAYS1, 1, 0, 0
        ST_MPACKET MP_ALWAYS1, 2, 0, 0
        ST_MPACKET MP_ALWAYS1, 3, 0, 0
        ST_MPACKET MP_ALWAYS1 | MP_RIGHT, 0, 0, 0
        call    st_mouse_get
        jc      .merge_bad_f
        ST_MEV  dx, w, 6, .merge_bad
        ST_MEV  x, w, 306, .merge_bad
        call    st_mouse_get
        jc      .merge_bad_f
        ST_MEV  changed, b, MP_RIGHT, .merge_bad
        call    st_mouse_get
        jnc     .merge_bad_f
        cmp     eax, eax
        jmp     .merge_bad
.merge_bad_f:
        or      esp, esp                ; ZF = 0: провал
.merge_bad:
        ST_CHECK "pure motion is merged, a button change is a new event"
        ; Переполнение очереди: щелчки быстрее, чем их читают
        call    mouse_flush
        mov     ebp, [mouse_q_lost]
        xor     ecx, ecx
.flood:
        mov     al, cl
        and     al, MP_LEFT
        or      al, MP_ALWAYS1
        xor     ah, ah
        xor     edx, edx
        call    st_mouse_packet
        inc     ecx
        cmp     ecx, MOUSE_QUEUE_SIZE + 6
        jb      .flood
        xor     ecx, ecx
.count:
        call    st_mouse_get
        jc      .counted
        inc     ecx
        jmp     .count
.counted:
        cmp     ecx, MOUSE_QUEUE_SIZE - 1
        jne     .flood_bad
        mov     eax, [mouse_q_lost]
        sub     eax, ebp
        cmp     eax, 7
.flood_bad:
        ST_CHECK "full queue: 63 events kept, the rest counted as lost"
        ; Кнопку отпустить (после потопа она могла остаться нажатой)
        ST_MPACKET MP_ALWAYS1, 0, 0, 0
        call    mouse_flush

        ; --- Через железо: 8042, команда D3h, IRQ 12 ---
        ST_MPOS 320, 240
        mov     ebp, [mouse_packets]
        mov     al, MP_ALWAYS1 | MP_RIGHT
        call    st_kbc_aux_byte
        mov     al, 7
        call    st_kbc_aux_byte
        mov     al, 0
        call    st_kbc_aux_byte
        cmp     byte [mouse_packet_size], 4
        jne     .hw_wait
        mov     al, 0
        call    st_kbc_aux_byte
.hw_wait:
        mov     eax, 30
        call    timer_sleep
        call    st_mouse_get
        jc      .hw_bad_f
        ST_MEV  x, w, 327, .hw_bad
        ST_MEV  buttons, b, MP_RIGHT, .hw_bad
        inc     ebp
        cmp     ebp, [mouse_packets]
        jmp     .hw_bad
.hw_bad_f:
        or      esp, esp                ; ZF = 0: провал
.hw_bad:
        ST_CHECK "IRQ 12: packet injected through the 8042 (command D3h)"
        mov     al, MP_ALWAYS1          ; отпустить
        call    st_kbc_aux_byte
        xor     al, al
        call    st_kbc_aux_byte
        call    st_kbc_aux_byte
        cmp     byte [mouse_packet_size], 4
        jne     .hw_rel
        call    st_kbc_aux_byte
.hw_rel:
        mov     eax, 30
        call    timer_sleep
        call    mouse_flush
        ; Байт клавиатуры (D2h) — в клавиатуру, не в мышь
        call    st_kbd_drain
        mov     ebp, [mouse_packets]
        mov     al, KBC_CMD_WRITE_KBD_OUT
        call    kbc_command
        mov     al, 0x1E                ; нажатие A
        call    kbc_write_data
        mov     eax, 30
        call    timer_sleep
        call    kbd_poll
        jz      .sep_bad_f
        cmp     al, 'a'
        jne     .sep_bad
        call    st_mouse_get
        jnc     .sep_bad_f
        cmp     ebp, [mouse_packets]
        jmp     .sep_bad
.sep_bad_f:
        or      esp, esp                ; ZF = 0: провал
.sep_bad:
        ST_CHECK "keyboard byte via the 8042 (D2h) reaches the keyboard, not the mouse"
        call    st_kbd_drain
        mov     al, KBC_CMD_WRITE_KBD_OUT
        call    kbc_command
        mov     al, 0x9E                ; отпускание A — чтобы не «залипло»
        call    kbc_write_data
        mov     eax, 30
        call    timer_sleep
        call    st_kbd_drain

        ; Байт мыши, когда первым спохватился обработчик клавиатуры: IRQ 12
        ; замаскировано, kbd_irq вызывается сам — байт с битом AUX он
        ; должен оставить в порту
        mov     eax, IRQ_MOUSE
        call    pic_mask
        mov     al, KBC_CMD_WRITE_AUX_OUT
        call    kbc_command
        mov     al, MP_ALWAYS1 | MP_MIDDLE
        call    kbc_write_data
        mov     ecx, KBC_WAIT_LOOPS     ; дождаться байта в буфере
.aux_wait:
        in      al, KBC_STATUS_PORT
        test    al, KBC_ST_OBF
        jnz     .aux_ready
        loop    .aux_wait
.aux_ready:
        pushfd
        cli
        call    kbd_irq
        popfd
        in      al, KBC_STATUS_PORT
        and     al, KBC_ST_OBF | KBC_ST_AUX
        cmp     al, KBC_ST_OBF | KBC_ST_AUX
        pushfd
        mov     eax, IRQ_MOUSE          ; теперь его заберёт IRQ 12
        call    pic_unmask
        mov     eax, 20
        call    timer_sleep
        popfd
        ST_CHECK "kbd_irq leaves a mouse byte (AUX bit) in port 60h for IRQ 12"
        cmp     byte [mouse_cycle], 1   ; IRQ 12 забрал его: байт 0 пакета
        ST_CHECK "IRQ 12 then takes the byte as the start of a packet"
        mov     al, 0                   ; дослать пакет до конца
        call    st_kbc_aux_byte
        call    st_kbc_aux_byte
        cmp     byte [mouse_packet_size], 4
        jne     .aux_done
        call    st_kbc_aux_byte
.aux_done:
        mov     al, MP_ALWAYS1          ; и отпустить среднюю
        call    st_kbc_aux_byte
        xor     al, al
        call    st_kbc_aux_byte
        call    st_kbc_aux_byte
        cmp     byte [mouse_packet_size], 4
        jne     .aux_rel
        call    st_kbc_aux_byte
.aux_rel:
        mov     eax, 30
        call    timer_sleep
        call    mouse_flush

        ; --- Указатель в графике ---
        mov     al, VGA_MODE_GFX
        call    vga_set_mode
        mov     al, 3
        call    gfx_clear
        mov     eax, 90                 ; узор, чтобы фон был неоднородным
        mov     edx, 95
        mov     ecx, 140
        mov     esi, 125
        mov     bl, 12
        call    gfx_line
        mov     eax, 600
        mov     edx, 450
        mov     ecx, 639
        mov     esi, 479
        call    gfx_line
        mov     eax, 103                ; x не кратно 8
        mov     edx, 100
        mov     edi, st_cursor_bg
        call    st_snap
        call    cursor_show
        cmp     byte [cursor_visible], 1
        jne     .cur_bad
        ST_PX   103, 100, 0, .cur_bad   ; кончик — чёрный
        ST_PX   104, 102, 15, .cur_bad  ; внутри — белый
        ST_PX   103, 120, 3, .cur_bad   ; ниже стрелки — фон
        call    cursor_hide
        mov     eax, 103
        mov     edx, 100
        mov     edi, st_cursor_bg
        call    st_snap_cmp
.cur_bad:
        ST_CHECK "cursor drawn (black outline, white fill), background restored exactly"
        mov     eax, 633                ; у правого нижнего угла: обрезка
        mov     edx, 470
        mov     edi, st_cursor_bg
        call    st_snap
        call    cursor_show
        ST_PX   633, 470, 0, .edge_bad
        call    cursor_hide
        mov     eax, 633
        mov     edx, 470
        mov     edi, st_cursor_bg
        call    st_snap_cmp
.edge_bad:
        ST_CHECK "cursor clipped at the screen corner, background restored"
        mov     eax, 50                 ; show дважды — двигает
        mov     edx, 50
        call    cursor_show
        mov     eax, 51
        call    cursor_show
        call    cursor_hide
        ST_PX   50, 50, 3, .move_bad
        ST_PX   51, 50, 3, .move_bad
.move_bad:
        ST_CHECK "cursor_show on a visible cursor moves it"
        mov     al, VGA_MODE_TEXT
        call    vga_set_mode
        ST_MPOS 320, 240
        ret

; st_mouse_packet: AL, AH, DL, DH = байты 0..3 -> в mouse_byte
st_mouse_packet:
        pushfd
        cli
        push    eax
        call    mouse_byte
        mov     al, ah
        call    mouse_byte
        mov     al, dl
        call    mouse_byte
        cmp     byte [mouse_packet_size], 4
        jne     .done
        mov     al, dh
        call    mouse_byte
.done:
        pop     eax
        popfd
        ret

; st_mouse_get: событие -> st_mev; CF = 1 — очередь пуста
st_mouse_get:
        push    edi
        mov     edi, st_mev
        call    mouse_poll
        pop     edi
        ret

; st_kbc_aux_byte: AL -> в буфер 8042 «как от мыши» (D3h)
st_kbc_aux_byte:
        push    eax
        mov     al, KBC_CMD_WRITE_AUX_OUT
        call    kbc_command
        pop     eax
        call    kbc_write_data
        push    eax                     ; дать IRQ 12 забрать байт, прежде
        mov     eax, 10                 ; чем класть следующий
        call    timer_sleep
        pop     eax
        ret

; st_snap: EAX = x, EDX = y, EDI -> буфер 24 × 24: точки экрана
; st_snap_cmp: то же — сравнить, ZF = 1 — совпадает (за краем — не считать)
ST_SNAP         equ 24

st_snap:
        pushad
        mov     ebp, 0
        jmp     st_snap_walk
st_snap_cmp:
        pushad
        mov     ebp, 1
st_snap_walk:
        mov     ebx, eax                ; EBX = x0
        mov     ecx, ST_SNAP
.row:
        push    ecx
        mov     ecx, ST_SNAP
        mov     eax, ebx
.col:
        push    eax
        call    gfx_get_pixel
        test    ebp, ebp
        jnz     .cmp
        mov     [edi], al
        jmp     .next
.cmp:
        cmp     [edi], al
        jne     .differ
.next:
        pop     eax
        inc     edi
        inc     eax
        loop    .col
        pop     ecx
        inc     edx
        loop    .row
        popad
        cmp     eax, eax                ; ZF = 1
        ret
.differ:
        pop     eax
        pop     ecx
        popad
        or      esp, esp                ; ZF = 0
        ret

        section .bss
        alignb  4
st_mev          resb mouse_event_size
st_cursor_bg    resb ST_SNAP * ST_SNAP

        section .text
