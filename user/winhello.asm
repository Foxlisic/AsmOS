; ============================================================================
;  AsmOS — user/winhello.asm
;  Первая оконная программа: окно с текстом. Показывает размер окна (после
;  изменения — новый), последнюю нажатую клавишу и место щелчка; две
;  строки — пропорциональным шрифтом (шаг 21), по-русски. Кнопка ×
;  закрывает. Только на диске (/BIN/WINHELLO.EXE).
; ============================================================================
%include "lib.inc.asm"
%include "win.inc.asm"

start:
        mov     eax, 40
        mov     edx, 50
        mov     ecx, 300
        mov     esi, 130
        mov     edi, title
        call    win_create
        test    eax, eax
        js      .fail
        mov     dword [width], 300
        mov     dword [height], 130
        call    redraw
.loop:
        mov     edx, -1
        call    win_wait
        cmp     eax, 1
        jne     .fail
..@user_winhello.dispatch:
        mov     eax, [wev + wevent.type]
        cmp     eax, WE_CLOSE
        je      .close
        cmp     eax, WE_RESIZE
        je      .resize
        cmp     eax, WE_KEY
        je      .key
        cmp     eax, WE_MOUSE_DOWN
        jne     .loop
        movzx   eax, word [wev + wevent.x]
        mov     [click_x], eax
        movzx   eax, word [wev + wevent.y]
        mov     [click_y], eax
        mov     byte [clicked], 1
        call    redraw_status
        jmp     .loop
.key:
        mov     eax, [wev + wevent.data]
        test    eax, 0x80000000         ; отпускание — не нужно
        jnz     .loop
        test    al, al
        jz      .loop                   ; клавиша без символа
        mov     [key], al
        call    redraw_status
        jmp     .loop
.resize:
        movzx   eax, word [wev + wevent.x]
        mov     [width], eax
        movzx   eax, word [wev + wevent.y]
        mov     [height], eax
        call    redraw
        jmp     .loop
.close:
        EXIT    0
.fail:
        EXIT    1

; redraw: всё окно
redraw:
        pushad
        xor     eax, eax
        xor     edx, edx
        mov     ecx, [width]
        mov     esi, [height]
        mov     bl, 15
        call    wd_fill
        mov     eax, 3
        mov     edx, 3
        sub     ecx, 6
        sub     esi, 6
        mov     bl, 9
        call    wd_frame
        mov     eax, 12
        mov     edx, 10
        mov     esi, hello
        mov     bx, (WD_TRANSPARENT << 8) | 1
        call    wd_text
        call    str_begin
        mov     esi, str_pid
        call    str_add
        SYSCALL SYS_GETPID
        call    str_num
        mov     eax, 12
        mov     edx, 32
        mov     esi, sbuf
        mov     bx, (WD_TRANSPARENT << 8) | 0
        call    wd_text
        call    str_begin
        mov     esi, str_size
        call    str_add
        mov     eax, [width]
        call    str_num
        mov     esi, str_x
        call    str_add
        mov     eax, [height]
        call    str_num
        mov     eax, 12
        mov     edx, 52
        mov     esi, sbuf
        mov     bx, (WD_TRANSPARENT << 8) | 0
        call    wd_text
..@user_winhello.ptext:
        ; Пропорциональный шрифт: строка UTF-8; вызов возвращает её ширину
        mov     eax, 12
        mov     edx, 72
        mov     esi, str_prop
        mov     bx, (WD_TRANSPARENT << 8) | 2
        call    wd_ptext                ; EAX = ширина в точках
        call    str_begin
        mov     esi, str_prop_w
        call    str_add
        call    str_num
        mov     esi, str_dots
        call    str_add
        mov     eax, 12
        mov     edx, 85
        mov     esi, sbuf
        mov     bx, (WD_TRANSPARENT << 8) | 8
        call    wd_ptext
        call    redraw_status
        popad
        ret

; redraw_status: строка внизу — клавиша и щелчок (с фоном: стирает старое)
redraw_status:
        pushad
        call    str_begin
        mov     esi, str_key
        call    str_add
        mov     al, [key]
        mov     [key_str], al
        mov     esi, key_str
        call    str_add
        cmp     byte [clicked], 0
        je      .pad
        mov     esi, str_click
        call    str_add
        mov     eax, [click_x]
        call    str_num
        mov     esi, str_comma
        call    str_add
        mov     eax, [click_y]
        call    str_num
.pad:
        mov     esi, str_spaces
        call    str_add
        mov     eax, 12
        mov     edx, [height]
        sub     edx, 26
        mov     esi, sbuf
        mov     bx, (15 << 8) | 4
        call    wd_text
        popad
        ret

        section .data
title       db 'Hello, windows', 0
hello       db 'Hello from ring 3!', 0
str_pid     db 'This window belongs to process ', 0
str_size    db 'Client area: ', 0
str_x       db ' x ', 0
str_key     db 'Key: ', 0
str_click   db '   click: ', 0
str_comma   db ',', 0
str_spaces  db '        ', 0
str_prop    db 'Пропорциональный шрифт: съешь ещё булок, Ёё', 0
str_prop_w  db 'Ширина строки выше: ', 0
str_dots    db ' точек', 0
key         db '-'
key_str     db 0, 0

        section .bss
        alignb  4
width       resd 1
height      resd 1
click_x     resd 1
click_y     resd 1
clicked     resb 1

        PE_END
