; ============================================================================
;  AsmOS
;  user/win.inc.asm — окна для программ кольца 3
;
;  Подключается после lib.inc.asm. Обёртки над SYS_WIN_*: команда
;  рисования собирается в wd (struc wdraw), окно — текущее (win_id),
;  событие — в wev (struc wevent). Регистры сохраняются, кроме EAX
;  (результат вызова: < 0 — минус код ошибки).
;
;      mov     eax, 40                 ; x, y окна на экране
;      mov     edx, 60
;      mov     ecx, 200                ; рабочая область 200 × 100
;      mov     esi, 100
;      mov     edi, title
;      call    win_create              ; EAX = id (и в win_id)
;      ...
;      mov     edx, -1                 ; ждать события сколько угодно
;      call    win_wait                ; событие — в wev
; ============================================================================

; UI_NEW тип, x, y, ширина, высота, текст, значение — элемент интерфейса
; в окне win_id (шаг 23): uidesc собирается в стеке, ui_create.
; -> EAX = номер элемента (< 0 — ошибка). Регистры сохраняются
%macro UI_NEW 7
        push    esi
        push    dword %7                ; .value
        push    dword %6                ; .text
        push    dword %5                ; .h
        push    dword %4                ; .w
        push    dword %3                ; .y
        push    dword %2                ; .x
        push    dword [win_id]          ; .win
        push    dword %1                ; .type
        mov     esi, esp
        call    [ui_create]
        lea     esp, [esp + uidesc_size]
        pop     esi
%endmacro

        section .text

; win_create: EAX = x, EDX = y, ECX = ширина, ESI = высота, EDI -> заголовок
win_create:
        push    ebx
        push    ecx
        push    edx
        and     eax, 0xFFFF
        shl     edx, 16
        or      eax, edx
        mov     ebx, eax                ; x | y << 16
        shl     esi, 16
        and     ecx, 0xFFFF
        or      ecx, esi                ; ширина | высота << 16
        shr     esi, 16
        mov     edx, edi
        SYSCALL SYS_WIN_CREATE
        test    eax, eax
        js      .done
        mov     [win_id], eax
.done:
        pop     edx
        pop     ecx
        pop     ebx
        ret

; win_destroy: окно win_id
win_destroy:
        push    ebx
        mov     ebx, [win_id]
        SYSCALL SYS_WIN_DESTROY
        pop     ebx
        ret

; wd_fill / wd_frame: EAX = x, EDX = y, ECX = ширина, ESI = высота, BL = цвет
wd_fill:
        mov     dword [wd + wdraw.op], WD_FILL
        jmp     wd_rect
wd_frame:
        mov     dword [wd + wdraw.op], WD_FRAME
        jmp     wd_rect
; wd_bevel: EAX = x, EDX = y, ECX = ширина, ESI = высота, BL = вид WB_*
; (шаг 22) — объёмная рамка, середина не закрашивается
wd_bevel:
        mov     dword [wd + wdraw.op], WD_BEVEL
        jmp     wd_rect
; wd_line: EAX = x0, EDX = y0, ECX = x1, ESI = y1, BL = цвет
wd_line:
        mov     dword [wd + wdraw.op], WD_LINE
wd_rect:
        mov     [wd + wdraw.x], eax
        mov     [wd + wdraw.y], edx
        mov     [wd + wdraw.w], ecx
        mov     [wd + wdraw.h], esi
        jmp     wd_send

; wd_pixel: EAX = x, EDX = y, BL = цвет
wd_pixel:
        mov     dword [wd + wdraw.op], WD_PIXEL
        mov     [wd + wdraw.x], eax
        mov     [wd + wdraw.y], edx
        jmp     wd_send

; wd_ptext: то же пропорциональным шрифтом (строка UTF-8, высота
; WD_PTEXT_H = 11) -> EAX = ширина строки в точках (шаг 21)
wd_ptext:
        mov     dword [wd + wdraw.op], WD_PTEXT
        jmp     wd_text_args

; ptext_width: ESI -> строка UTF-8 -> EAX = её ширина пропорциональным
; шрифтом (не рисует; нужно своё окно win_id)
ptext_width:
        mov     dword [wd + wdraw.op], WD_PTEXT_W
        mov     [wd + wdraw.ptr], esi
        jmp     wd_send

; wd_text: EAX = x, EDX = y, ESI -> строка, BL = цвет, BH = фон
; (WD_TRANSPARENT — без фона). Шрифт 8 × 16
wd_text:
        mov     dword [wd + wdraw.op], WD_TEXT
wd_text_args:
        mov     [wd + wdraw.x], eax
        mov     [wd + wdraw.y], edx
        mov     [wd + wdraw.ptr], esi
        push    eax
        movzx   eax, bh
        mov     [wd + wdraw.color2], eax
        pop     eax
wd_send:
        push    ebx
        push    ecx
        movzx   ecx, bl
        mov     [wd + wdraw.color], ecx
        mov     ebx, [win_id]
        mov     ecx, wd
        SYSCALL SYS_WIN_DRAW
        pop     ecx
        pop     ebx
        ret

; win_wait: EDX = ожидание в мс (0 — не ждать, -1 — сколько угодно)
; -> EAX = 1 (событие в wev) / 0 (время вышло) / < 0 ошибка.
; Ждёт событий любого своего окна.
win_wait:
        push    ebx
        push    ecx
        xor     ebx, ebx
        mov     ecx, wev
        SYSCALL SYS_WIN_EVENT
        pop     ecx
        pop     ebx
        ret

; utoa: EAX = число -> строка в EDI (ASCIIZ), EDI — на нуль за ней
utoa:
        push    eax
        push    ecx
        push    edx
        push    esi
        mov     esi, esp
        mov     ecx, 10
.digit:
        xor     edx, edx
        div     ecx
        add     dl, '0'
        dec     esp
        mov     [esp], dl
        test    eax, eax
        jnz     .digit
.copy:
        mov     al, [esp]
        inc     esp
        stosb
        cmp     esp, esi
        jb      .copy
        mov     byte [edi], 0
        pop     esi
        pop     edx
        pop     ecx
        pop     eax
        ret

; Сборка строки в sbuf: str_begin; str_add (ESI -> строка); str_num (EAX);
; str_num2 (EAX — две цифры с нулём впереди). Регистры сохраняются;
; результат — sbuf
str_begin:
        mov     dword [sbuf_end], sbuf
        mov     byte [sbuf], 0
        ret
str_add:
        push    eax
        push    esi
        push    edi
        mov     edi, [sbuf_end]
.copy:
        lodsb
        stosb
        test    al, al
        jnz     .copy
        dec     edi
        mov     [sbuf_end], edi
        pop     edi
        pop     esi
        pop     eax
        ret
str_num2:
        cmp     eax, 10
        jae     str_num
        push    esi
        mov     esi, str_zero
        call    str_add
        pop     esi
str_num:
        push    edi
        mov     edi, [sbuf_end]
        call    utoa
        mov     [sbuf_end], edi
        pop     edi
        ret

        section .data
str_zero db '0', 0

        section .bss
        alignb  4
sbuf_end resd 1
sbuf    resb 128
win_id  resd 1
wd      resb wdraw_size
wev     resb wevent_size

        section .text
