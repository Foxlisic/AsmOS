; ============================================================================
;  AsmOS — user/wpaint.asm
;  Рисовалка в окне: палитра сверху (щелчок — цвет), левая кнопка рисует,
;  колесо — следующий или прошлый цвет (шаг 20), клавиша C — очистить,
;  × — закрыть. Изменение размера очищает холст.
;  Только на диске (/BIN/WPAINT.EXE).
; ============================================================================
%include "lib.inc.asm"
%include "win.inc.asm"

PALETTE_H   equ 14
BOX         equ 16

start:
        mov     eax, 150
        mov     edx, 220
        mov     ecx, 320
        mov     esi, 200
        mov     edi, title
        call    win_create
        test    eax, eax
        js      .fail
        mov     dword [width], 320
        mov     dword [height], 200
        call    clear
.loop:
        mov     edx, -1
        call    win_wait
        cmp     eax, 1
        jne     .fail
        movzx   eax, word [wev + wevent.x]
        movsx   eax, ax
        movzx   edx, word [wev + wevent.y]
        movsx   edx, dx
        mov     ecx, [wev + wevent.type]
        cmp     ecx, WE_MOUSE_DOWN
        je      .down
        cmp     ecx, WE_MOUSE_MOVE
        je      .move
        cmp     ecx, WE_MOUSE_UP
        je      .up
        cmp     ecx, WE_KEY
        je      .key
        cmp     ecx, WE_RESIZE
        je      .resize
        cmp     ecx, WE_CLOSE
        je      .close
        cmp     ecx, WE_WHEEL
        je      .wheel
        cmp     ecx, WE_LOST
        je      .up                     ; события терялись — возможно, и
        jmp     .loop                   ; WE_MOUSE_UP: перестать рисовать
..@user_wpaint.wheel:
.wheel:                                 ; колесо — следующий/прошлый цвет
        movsx   eax, byte [wev + WEV_WHEEL]
        add     eax, [color]
        and     eax, 15
        mov     [color], eax
        call    palette
        jmp     .loop
.down:
        cmp     edx, PALETTE_H
        jge     .start_line
        push    edx                     ; щелчок по палитре: цвет
        xor     edx, edx
        mov     ecx, BOX
        div     ecx
        pop     edx
        and     eax, 15
        mov     [color], eax
        call    palette
        jmp     .loop
.start_line:
        mov     byte [drawing], 1
        mov     [last_x], eax
        mov     [last_y], edx
        mov     bl, [color]
        call    wd_pixel
        jmp     .loop
.move:
        cmp     byte [drawing], 0
        je      .loop
        cmp     edx, PALETTE_H          ; на палитру не рисуем
        jl      .loop
        mov     ecx, [last_x]
        mov     esi, [last_y]
        mov     [last_x], eax
        mov     [last_y], edx
        mov     bl, [color]
        call    wd_line
        jmp     .loop
.up:
        mov     byte [drawing], 0
        jmp     .loop
.key:
        mov     eax, [wev + wevent.data]
        test    eax, 0x80000000
        jnz     .loop
        or      al, 0x20                ; c или C
        cmp     al, 'c'
        jne     .loop
        call    clear
        jmp     .loop
.resize:
        mov     [width], eax
        mov     [height], edx
        call    clear
        jmp     .loop
.close:
        EXIT    0
.fail:
        EXIT    1

; clear: белый холст и палитра
clear:
        pushad
        xor     eax, eax
        xor     edx, edx
        mov     ecx, [width]
        mov     esi, [height]
        mov     bl, 15
        call    wd_fill
        call    palette
        popad
        ret

; palette: 16 клеток, выбранная — в рамке
palette:
        pushad
        xor     edi, edi
.box:
        imul    eax, edi, BOX
        xor     edx, edx
        mov     ecx, BOX
        mov     esi, PALETTE_H
        mov     ebx, edi
        call    wd_fill
        mov     bl, 8
        cmp     edi, [color]
        jne     .frame
        mov     bl, 14
        call    wd_frame
        inc     eax
        inc     edx
        sub     ecx, 2
        sub     esi, 2
        mov     bl, 0
.frame:
        call    wd_frame
        inc     edi
        cmp     edi, 16
        jb      .box
        popad
        ret

        section .data
title       db 'Paint', 0

        section .bss
        alignb  4
width       resd 1
height      resd 1
color       resd 1
last_x      resd 1
last_y      resd 1
drawing     resb 1

        PE_END
