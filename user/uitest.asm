; ============================================================================
;  AsmOS — user/uitest.asm
;  Проверка библиотеки USER изнутри программы (для самопроверки ядра,
;  шаг 23): заголовок библиотеки, ошибки ui_create, значения, обрезка
;  текста; затем окно (100, 100) 220 × 120 с элементами
;
;     1 кнопка «OK»       (10, 10)  75 × 23
;     2 надпись «Привет»  (10, 45) 100 × 16
;     3 флажок «Флажок»   (10, 70) 120 × 17
;     4 кнопка «Cancel»  (100, 10)  75 × 23
;
;  и ждёт события в порядке таблицы expect: их создаёт самопроверка ядра
;  мышью и клавишами. Код возврата: 0 — всё верно, иначе номер проверки
;  (100 + n — n-е ожидаемое событие не то). Только на диске
;  (/BIN/UITEST.EXE).
; ============================================================================
%include "lib.inc.asm"
%include "win.inc.asm"

%macro CHECK 2
        cmp     eax, %2
        je      %%ok
        EXIT    %1
  %%ok:
%endmacro

; Внутреннее устройство библиотеки — только для проверки обрезки текста
; (ulib/user.asm, struc uie): запись 80 байт, текст — со смещения 32
UIE_SIZE        equ 80
UIE_TEXT        equ 32

start:
        ; 1. заголовок библиотеки на месте
        mov     eax, [ULIB_BASE + ulib_header.magic]
        CHECK   1, ULIB_MAGIC
        mov     eax, [ULIB_BASE + ulib_header.version]
        CHECK   2, ULIB_VERSION
        mov     eax, [ULIB_BASE + ulib_header.count]
        CHECK   3, UI_FN_COUNT
        ; 4..6. неверные описания
        UI_NEW  0, 0, 0, 10, 10, 0, 0
        CHECK   4, -E_INVAL
        UI_NEW  UI_TYPES, 0, 0, 10, 10, 0, 0
        CHECK   5, -E_INVAL
        UI_NEW  UI_BUTTON, 0, 0, 0, 10, 0, 0
        CHECK   6, -E_INVAL
        ; 7. окна нет: −E_BADWIN, место освобождено
        mov     dword [win_id], 0x1234
        UI_NEW  UI_BUTTON, 0, 0, 10, 10, s_ok, 0
        CHECK   7, -E_BADWIN
        mov     eax, 1
        call    [ui_get]
        CHECK   8, -E_INVAL
        ; Окно и элементы
        mov     eax, 100
        mov     edx, 100
        mov     ecx, 220
        mov     esi, 120
        mov     edi, title
        call    win_create
        test    eax, eax
        jg      .win_ok
        EXIT    9
.win_ok:
        xor     eax, eax
        xor     edx, edx
        mov     ecx, 220
        mov     esi, 120
        mov     bl, UI_FACE
        call    wd_fill
        UI_NEW  UI_BUTTON, 10, 10, 75, 23, s_ok, 0
        CHECK   10, 1
        UI_NEW  UI_LABEL, 10, 45, 100, 16, s_hello, 0
        CHECK   11, 2
        UI_NEW  UI_CHECKBOX, 10, 70, 120, 17, s_flag, 0
        CHECK   12, 3
        UI_NEW  UI_BUTTON, 100, 10, 75, 23, s_cancel, 0
        CHECK   13, 4
        ; 14..17. значения
        mov     eax, 3
        call    [ui_get]
        CHECK   14, 0
        mov     eax, 3
        mov     edx, 7                  ; не 0 — значит 1
        call    [ui_set]
        CHECK   15, 0
        mov     eax, 3
        call    [ui_get]
        CHECK   16, 1
        mov     eax, 3
        xor     edx, edx
        call    [ui_set]
        mov     eax, 99
        call    [ui_get]
        CHECK   17, -E_INVAL
        ; 18. надпись фокус не принимает
        mov     eax, 2
        call    [ui_focus]
        CHECK   18, -E_INVAL
        ; 19..21. обрезка текста до 47 байт по границе символа UTF-8
        mov     esi, s_ya30             ; 30 × «Я» (60 байт): 23 буквы = 46
        mov     ecx, 46
        mov     edx, 19
        call    text_len
        mov     esi, s_a_ya30           ; «A» + 30 × «Я»: 1 + 46 = 47 ровно
        mov     ecx, 47
        mov     edx, 20
        call    text_len
        mov     esi, s_hello            ; короткий — как есть (12 байт)
        mov     ecx, 12
        mov     edx, 21
        call    text_len

        ; --- События: по таблице ---
        mov     ebp, expect
        mov     dword [n_ev], 1
.next:
        cmp     dword [ebp], 0
        je      .all
        call    next_event
        mov     eax, [wev + wevent.type]
        cmp     eax, [ebp]
        jne     .bad
        cmp     eax, WE_COMMAND
        je      .elem
        cmp     eax, WE_CHANGED
        je      .elem
        cmp     eax, WE_KEY
        jne     .ok
        movzx   eax, byte [wev + wevent.data]
        cmp     eax, [ebp + 4]          ; символ
        jne     .bad
        jmp     .ok
.elem:
        movzx   eax, word [wev + wevent.elem]
        cmp     eax, [ebp + 4]
        jne     .bad
        movzx   eax, word [wev + wevent.how]
        cmp     eax, [ebp + 8]
        jne     .bad
        mov     eax, [wev + wevent.data]
        cmp     eax, [ebp + 12]
        jne     .bad
.ok:
        add     ebp, 16
        inc     dword [n_ev]
        jmp     .next
.bad:
        mov     eax, [n_ev]
        add     eax, 100
        mov     ebx, eax
        SYSCALL SYS_EXIT
.all:
        ; 22. значение флажка после двух переключений
        mov     eax, 3
        call    [ui_get]
        CHECK   22, 0
        ; 23, 24. убрать элементы окна, потом окно
        mov     ebx, [win_id]
        call    [ui_destroy_win]
        mov     eax, 1
        call    [ui_get]
        CHECK   23, -E_INVAL
        call    win_destroy
        CHECK   24, 0
        EXIT    0

; next_event: следующее событие для программы (то, что пропустила
; библиотека), без движения мыши, входа / выхода и фокуса окна.
; Нет 5 с — выход с кодом 99
next_event:
        mov     edx, 5000
        call    win_wait
        cmp     eax, 1
        je      .got
        EXIT    99
.got:
        mov     esi, wev
        call    [ui_event]
        test    eax, eax
        jz      next_event
        mov     eax, [wev + wevent.type]
        cmp     eax, WE_MOUSE_MOVE
        je      next_event
        cmp     eax, WE_MOUSE_ENTER
        je      next_event
        cmp     eax, WE_MOUSE_LEAVE
        je      next_event
        cmp     eax, WE_FOCUS
        je      next_event
        cmp     eax, WE_BLUR
        je      next_event
        ret

; text_len: ESI -> текст, ECX = ожидаемая длина, EDX = номер проверки —
; ui_set_text надписи 2, длина сохранённого текста должна быть ECX
text_len:
        mov     eax, 2
        call    [ui_set_text]
        mov     esi, ULIB_DATA + UIE_SIZE + UIE_TEXT ; элемент 2 — место 1
        xor     eax, eax
.count:
        cmp     byte [esi + eax], 0
        je      .done
        inc     eax
        jmp     .count
.done:
        cmp     eax, ecx
        je      .ok
        mov     ebx, edx
        SYSCALL SYS_EXIT
.ok:
        ret

        section .data
; Ожидаемые события: тип, элемент (WE_KEY — символ), чем, значение
expect:
        dd      WE_CHANGED, 3, UI_BY_MOUSE, 1   ; щелчок по флажку
        dd      WE_CHANGED, 3, UI_BY_KEY, 0     ; OK нажали и увели; Tab; пробел
        dd      WE_KEY, 13, 0, 0                ; Enter флажку — не нажатие
        dd      WE_COMMAND, 4, UI_BY_KEY, 0     ; Tab — Cancel; Enter
        dd      WE_COMMAND, 1, UI_BY_KEY, 0     ; Shift+Tab ×2 — OK; пробел
        dd      WE_KEY, 'z', 0, 0               ; другая клавиша — программе
        dd      WE_MOUSE_DOWN, 0, 0, 0          ; щелчок по надписи —
        dd      WE_MOUSE_UP, 0, 0, 0            ; программе
        dd      WE_COMMAND, 1, UI_BY_MOUSE, 0   ; щелчок по OK
        dd      WE_CLOSE, 0, 0, 0
        dd      0

title           db 'uitest', 0
s_ok            db 'OK', 0
s_cancel        db 'Cancel', 0
s_hello         db 'Привет', 0
s_flag          db 'Флажок', 0
s_ya30          times 30 db 'Я'
                db 0
s_a_ya30        db 'A'
                times 30 db 'Я'
                db 0

        section .bss
n_ev            resd 1

        PE_END
