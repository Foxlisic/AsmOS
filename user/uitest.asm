; ============================================================================
;  AsmOS — user/uitest.asm
;  Проверка библиотеки USER изнутри программы (для самопроверки ядра,
;  шаги 23–25): заголовок библиотеки, ошибки, значения, текст, список,
;  переключатели; затем окно (100, 100) 300 × 200 с элементами
;
;     1 кнопка «OK»         (10, 10)   75 × 23
;     2 надпись «Привет»    (10, 45)  100 × 16
;     3 флажок «Флажок»     (10, 70)  120 × 17
;     4 кнопка «Cancel»     (100, 10)  75 × 23   — по умолчанию
;     5 поле                (10, 100) 120 × 21
;     6 список: Один, Два, Три (150, 45) 120 × 70
;     7 переключатель «Первый» (10, 130) 100 × 17, группа 1, выбран
;     8 переключатель «Второй» (10, 150) 100 × 17, группа 1
;     9 флажок «Нельзя»     (150, 130) 120 × 17  — недоступен
;    10 полоса прокрутки    (280, 10)   16 × 100 — 0..50, страница 10
;    11 выпадающий: Альфа, Бета, Гамма (150, 160) 120 × 21
;
;  и ждёт события в порядке таблицы expect: их создаёт самопроверка ядра
;  мышью и клавишами. Код возврата: 0 — всё верно, иначе номер проверки
;  (100 + n — n-е ожидаемое событие не то). Только на диске
;  (/BIN/UITEST.EXE).
;
;  Шаг 26, потом: второе окно (330, 250) 220 × 100 — полоса меню
;  (0, 0) 220 × 19, поле (10, 40) 100 × 21, полоса прокрутки (190, 25)
;  16 × 70 (0..20): меню мышью и клавишами, контекстное меню, автоповтор,
;  мигание курсора. Затем три диалога файла. Коды 200+ — эти проверки.
; ============================================================================
%define USE_USER                        ; библиотека USER — из USER.DLL (шаг 31)
%include "lib.inc.asm"
%include "win.inc.asm"

; WANT тип, элемент, чем, значение, код — следующее событие должно быть
; таким (элемент и прочее — у WE_COMMAND / WE_CHANGED), иначе выход с кодом
%macro WANT 5
        call    next_event
        cmp     dword [wev + wevent.type], %1
        jne     %%bad
        movzx   eax, word [wev + wevent.elem]
        cmp     eax, %2
        jne     %%bad
        movzx   eax, word [wev + wevent.how]
        cmp     eax, %3
        jne     %%bad
        mov     eax, [wev + wevent.data]
        cmp     eax, %4
        je      %%ok
  %%bad:                                ; код × 1000 + тип пришедшего
        mov     ebx, %5 * 1000
        add     ebx, [wev + wevent.type]
        SYSCALL SYS_EXIT
  %%ok:
%endmacro

; WANT_T тип, код — следующее событие — этого типа
%macro WANT_T 2
        call    next_event
        cmp     dword [wev + wevent.type], %1
        je      %%ok
        EXIT    %2
  %%ok:
%endmacro

%macro CHECK 2
        cmp     eax, %2
        je      %%ok
        EXIT    %1
  %%ok:
%endmacro

; GET n, номер проверки, ожидаемое — ui_get
%macro GET 3
        mov     eax, %1
        call    [ui_get]
        CHECK   %2, %3
%endmacro

; SET n, значение
%macro SET 2
        mov     eax, %1
        mov     edx, %2
        call    [ui_set]
%endmacro

; TEXT_LEN номер, строка, ожидаемая длина — ui_set_text надписи 2, длина
; сохранённого (ui_get_text с ECX = 0)
%macro TEXT_LEN 3
        mov     eax, 2
        mov     esi, %2
        call    [ui_set_text]
        mov     eax, 2
        xor     ecx, ecx
        call    [ui_get_text]
        CHECK   %1, %3
%endmacro

start:
        ; 1..3. библиотека — USER.DLL (шаг 31): по ULIB_BASE — её заголовки
        ; (место свободно — DLL по своему ImageBase), ячейки IAT
        ; заполнены адресами внутри неё, разными
        movzx   eax, word [ULIB_BASE]
        CHECK   1, MZ_MAGIC
        mov     eax, [ui_create]
        sub     eax, ULIB_BASE
        cmp     eax, 0x100000
        setb    al
        movzx   eax, al
        CHECK   2, 1
        mov     eax, [ui_file_dialog]
        sub     eax, [ui_create]
        setnz   al
        movzx   eax, al
        CHECK   3, 1
        ; 4..6. неверные описания
        UI_NEW  0, 0, 0, 10, 10, 0, 0
        CHECK   4, -E_INVAL
        UI_NEW  UI_TYPES, 0, 0, 10, 10, 0, 0
        CHECK   5, -E_INVAL
        UI_NEW  UI_BUTTON, 0, 0, 0, 10, 0, 0
        CHECK   6, -E_INVAL
        ; 7, 8. окна нет: −E_BADWIN, место освобождено
        mov     dword [win_id], 0x1234
        UI_NEW  UI_BUTTON, 0, 0, 10, 10, s_ok, 0
        CHECK   7, -E_BADWIN
        GET     1, 8, -E_INVAL
        ; Окно и элементы
        mov     eax, 100
        mov     edx, 100
        mov     ecx, 300
        mov     esi, 200
        mov     edi, title
        call    win_create
        test    eax, eax
        jg      .win_ok
        EXIT    9
.win_ok:
        xor     eax, eax
        xor     edx, edx
        mov     ecx, 300
        mov     esi, 200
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
        UI_NEW  UI_EDIT, 10, 100, 120, 21, 0, 0
        CHECK   14, 5
        UI_NEW  UI_LIST, 150, 45, 120, 70, 0, 0
        CHECK   15, 6
        UI_NEW  UI_RADIO, 10, 130, 100, 17, s_first, UI_GROUP(1) | 1
        CHECK   16, 7
        UI_NEW  UI_RADIO, 10, 150, 100, 17, s_second, UI_GROUP(1)
        CHECK   17, 8
        UI_NEW  UI_CHECKBOX, 150, 130, 120, 17, s_no, 0
        CHECK   18, 9
        UI_NEW  UI_SCROLL, 280, 10, 16, 100, 0, 5
        CHECK   60, 10
        UI_NEW  UI_COMBO, 150, 160, 120, 21, 0, 0
        CHECK   61, 11
        ; 19..23. значения
        GET     3, 19, 0
        SET     3, 7                    ; не 0 — значит 1
        CHECK   20, 0
        GET     3, 21, 1
        SET     3, 0
        GET     99, 22, -E_INVAL
        mov     eax, 2                  ; надпись фокус не принимает
        call    [ui_focus]
        CHECK   23, -E_INVAL
        ; 24..28. текст: до 63 байт по границе символа; копия в буфер
        TEXT_LEN 24, s_ya40, 62         ; 40 × «Я»: 31 буква = 62 байта
        TEXT_LEN 25, s_a_ya40, 63       ; «A» + 31 «Я» = 63 ровно
        TEXT_LEN 26, s_hello, 12
        mov     eax, 2                  ; в буфер 4 байта: «П» + нуль
        mov     edi, buf
        mov     ecx, 4
        call    [ui_get_text]
        CHECK   27, 2
        movzx   eax, word [buf]
        CHECK   28, 'П'
        ; 29..38. список
        mov     eax, 6
        mov     esi, s_one
        call    [ui_list_add]
        CHECK   29, 0
        mov     eax, 6
        mov     esi, s_two
        call    [ui_list_add]
        CHECK   30, 1
        GET     6, 31, UI_NONE
        mov     eax, 6
        mov     edx, 1
        mov     edi, buf
        mov     ecx, 40
        call    [ui_list_text]
        CHECK   32, 6                   ; «Два» — 6 байт
        SET     6, 5                    ; нет такой строки
        CHECK   33, -E_INVAL
        SET     6, 1
        GET     6, 34, 1
        mov     eax, 6
        call    [ui_list_clear]
        GET     6, 35, UI_NONE
        mov     eax, 6
        xor     edx, edx
        xor     ecx, ecx
        call    [ui_list_text]
        CHECK   36, -E_INVAL
        mov     eax, 2                  ; в надпись строку не добавить
        mov     esi, s_one
        call    [ui_list_add]
        CHECK   37, -E_INVAL
        mov     eax, 6
        mov     esi, s_one
        call    [ui_list_add]
        mov     eax, 6
        mov     esi, s_two
        call    [ui_list_add]
        mov     eax, 6
        mov     esi, s_three
        call    [ui_list_add]
        CHECK   38, 2
        mov     esi, s_more             ; ещё 5 строк: 8 > 5 видно —
.more:                                  ; у списка полоса прокрутки
        mov     eax, 6
        call    [ui_list_add]
        add     esi, 8
        cmp     byte [esi], 0
        jne     .more
        ; 62..70. полоса и выпадающий (шаг 25)
        GET     10, 62, 5
        mov     eax, 2
        call    [ui_set_range]
        CHECK   63, -E_INVAL
        mov     eax, 10
        mov     edx, 50
        mov     ecx, 10
        call    [ui_set_range]
        CHECK   64, 0
        SET     10, 70                  ; больше наибольшего — 50
        GET     10, 65, 50
        SET     10, 5
        mov     eax, 11
        mov     esi, s_alpha
        call    [ui_list_add]
        CHECK   66, 0
        mov     eax, 11
        mov     esi, s_beta
        call    [ui_list_add]
        mov     eax, 11
        mov     esi, s_gamma
        call    [ui_list_add]
        CHECK   67, 2
        GET     11, 68, UI_NONE
        SET     11, 9
        CHECK   69, -E_INVAL
        SET     11, 1
        GET     11, 70, 1
        ; 39..43. переключатели: в группе выбран один
        GET     7, 39, 1
        GET     8, 40, 0
        SET     8, 1
        GET     7, 41, 0
        SET     7, 1
        GET     8, 42, 0
        GET     7, 43, 1
        ; 44..47. недоступный, по умолчанию
        mov     eax, 9
        xor     edx, edx
        call    [ui_enable]
        CHECK   44, 0
        mov     eax, 99
        call    [ui_enable]
        CHECK   45, -E_INVAL
        mov     eax, 2
        call    [ui_set_default]
        CHECK   46, -E_INVAL
        mov     eax, 4
        call    [ui_set_default]
        CHECK   47, 0
        ; 48, 49. поле
        mov     eax, 5
        mov     esi, s_ab
        call    [ui_set_text]
        GET     5, 48, 2
        mov     eax, 5
        mov     esi, s_empty
        call    [ui_set_text]
        GET     5, 49, 0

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
        mov     eax, [n_ev]             ; 100 + n; + тип пришедшего × 1000,
        add     eax, 100                ; + его .x × 100000 — для поиска
        imul    ebx, [wev + wevent.type], 1000
        add     eax, ebx
        movzx   ebx, word [wev + wevent.x]
        imul    ebx, 100000
        add     eax, ebx
        mov     ebx, eax
        SYSCALL SYS_EXIT
.all:
        ; 50..55. что получилось
        GET     3, 50, 0                ; флажок — дважды
        GET     7, 51, 1                ; «Первый» — снова выбран
        GET     8, 52, 0
        GET     6, 53, 0                ; список — первая строка
        GET     10, 71, 47
        GET     11, 72, 2
        mov     eax, 5                  ; поле: «Xh»
        mov     edi, buf
        mov     ecx, 40
        call    [ui_get_text]
        CHECK   54, 2
        movzx   eax, word [buf]
        CHECK   55, 'Xh'
        ; 56, 57. убрать элементы окна, потом окно
        mov     ebx, [win_id]
        call    [ui_destroy_win]
        GET     1, 56, -E_INVAL
        call    win_destroy
        CHECK   57, 0

        ; --- Шаг 26: меню, контекстное меню, автоповтор, курсор ---
        mov     eax, 330
        mov     edx, 250
        mov     ecx, 220
        mov     esi, 100
        mov     edi, title2
        call    win_create
        test    eax, eax
        jg      .win2_ok
        EXIT    200
.win2_ok:
        xor     eax, eax
        xor     edx, edx
        mov     ecx, 220
        mov     esi, 100
        mov     bl, UI_FACE
        call    wd_fill
        UI_NEW  UI_MENU, 0, 0, 220, 19, menus, 0
        mov     [bar], eax
        UI_NEW  UI_EDIT, 10, 40, 100, 21, 0, 0
        UI_NEW  UI_SCROLL, 190, 25, 16, 70, 0, 0
        mov     [sc2], eax
        mov     edx, 20
        mov     ecx, 5
        call    [ui_set_range]
        CHECK   201, 0
        WANT    WE_COMMAND, [bar], UI_BY_MOUSE, 1, 202 ; Файл → Открыть...
        WANT    WE_COMMAND, [bar], UI_BY_KEY, 9, 203   ; F10 → ← ↓ ↓ ↓ Выход
        call    next_event              ; правая кнопка — контекстное меню
        cmp     dword [wev + wevent.type], WE_MOUSE_DOWN
        jne     .ctx_bad
        test    byte [wev + WEV_BUTTONS], 2
        jnz     .ctx
.ctx_bad:
        EXIT    204
.ctx:
        movsx   eax, word [wev + wevent.x]
        movsx   edx, word [wev + wevent.y]
        mov     ebx, [win_id]
        mov     esi, ctx_menu
        call    [ui_menu_popup]
        CHECK   205, 0
        WANT_T  WE_MOUSE_UP, 206
        WANT    WE_COMMAND, 0, UI_BY_MOUSE, 12, 207    ; «Два»
        ; автоповтор: стрелку держат — значение растёт само
        WANT    WE_CHANGED, [sc2], UI_BY_MOUSE, 1, 208
.repeat:
        call    next_event
        cmp     dword [wev + wevent.type], WE_CHANGED
        jne     .repeat_done
        mov     eax, [wev + wevent.data]
        mov     [rep_max], eax
        jmp     .repeat
.repeat_done:
        cmp     dword [wev + wevent.type], WE_CLOSE ; (курсор — без событий)
        je      .closed2
        EXIT    209
.closed2:
        cmp     dword [rep_max], 5      ; за секунду — не меньше 5 шагов
        jge     .repeat_ok
        EXIT    210
.repeat_ok:
        mov     ebx, [win_id]
        call    [ui_destroy_win]
        call    win_destroy

        ; --- Шаг 26: диалоги файла ---
        mov     byte [path], 0          ; 1: «hello.txt», Enter
        mov     esi, s_open_t
        mov     edi, path
        mov     ecx, 64
        mov     edx, UI_FILE_OPEN
        call    [ui_file_dialog]
        CHECK   211, 1
        mov     esi, s_want1
        call    path_is
        CHECK   212, 0
        mov     esi, s_start2           ; 2: «/BIN/x», Esc — отмена
        mov     edi, path
        mov     ecx, 16
        rep     movsb
        mov     esi, s_save_t
        mov     edi, path
        mov     ecx, 64
        mov     edx, UI_FILE_SAVE
        call    [ui_file_dialog]
        CHECK   213, 0
        mov     byte [path], 0          ; 3: «BIN», Enter — в папку;
        mov     esi, s_open_t           ; «UITEST.EXE», Enter
        mov     edi, path
        mov     ecx, 64
        mov     edx, UI_FILE_OPEN
        call    [ui_file_dialog]
        CHECK   214, 1
        mov     esi, s_want3
        call    path_is
        CHECK   215, 0
        EXIT    0

; path_is: ESI -> ожидаемая строка -> EAX = 0 — path такой же
path_is:
        mov     edi, path
.next:
        mov     al, [esi]
        cmp     al, [edi]
        jne     .diff
        test    al, al
        jz      .same
        inc     esi
        inc     edi
        jmp     .next
.same:
        xor     eax, eax
        ret
.diff:
        mov     eax, 1
        ret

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

        section .data
; Ожидаемые события: тип, элемент (WE_KEY — символ), чем, значение
expect:
        dd      WE_CHANGED, 3, UI_BY_MOUSE, 1   ; щелчок по флажку
        dd      WE_CHANGED, 3, UI_BY_KEY, 0     ; OK нажали и увели; Tab; пробел
        dd      WE_COMMAND, 4, UI_BY_KEY, 0     ; Enter (фокус у флажка) —
                                                ; кнопка по умолчанию
        dd      WE_COMMAND, 4, UI_BY_KEY, 0     ; Tab — Cancel; Enter
        dd      WE_COMMAND, 1, UI_BY_KEY, 0     ; Shift+Tab ×2 — OK; пробел
        dd      WE_KEY, 'z', 0, 0               ; другая клавиша — программе
        dd      WE_MOUSE_DOWN, 0, 0, 0          ; щелчок по надписи —
        dd      WE_MOUSE_UP, 0, 0, 0            ; программе
        dd      WE_COMMAND, 1, UI_BY_MOUSE, 0   ; щелчок по OK
        dd      WE_CHANGED, 5, UI_BY_KEY, 1     ; поле: щелчок, «h»
        dd      WE_CHANGED, 5, UI_BY_KEY, 2     ; «i»
        dd      WE_CHANGED, 5, UI_BY_KEY, 1     ; Backspace
        dd      WE_CHANGED, 5, UI_BY_KEY, 2     ; ←, «X»
        dd      WE_COMMAND, 4, UI_BY_KEY, 0     ; Enter в поле — по умолчанию
        dd      WE_CHANGED, 6, UI_BY_MOUSE, 1   ; список: щелчок по строке 1
        dd      WE_CHANGED, 6, UI_BY_KEY, 2     ; ↓
        dd      WE_CHANGED, 6, UI_BY_MOUSE, 0   ; двойной щелчок по строке 0:
        dd      WE_COMMAND, 6, UI_BY_MOUSE, 0   ; выбрать, потом команда
        dd      WE_CHANGED, 8, UI_BY_MOUSE, 1   ; щелчок по «Второй»
        dd      WE_CHANGED, 7, UI_BY_KEY, 1     ; ↓ — по кругу к «Первый»
        dd      WE_KEY, ' ', 0, 0               ; Tab — мимо «Второй»,
                                                ; недоступного и полосы — к
                                                ; выпадающему; пробел ему не
                                                ; нужен — программе
        dd      WE_CHANGED, 10, UI_BY_MOUSE, 6  ; полоса: стрелка вниз
        dd      WE_CHANGED, 10, UI_BY_MOUSE, 16 ; дорожка под ползунком
        dd      WE_CHANGED, 10, UI_BY_MOUSE, 50 ; ползунок — до конца
        dd      WE_CHANGED, 10, UI_BY_MOUSE, 47 ; колесо: 3 шага вверх
        dd      WE_CHANGED, 11, UI_BY_MOUSE, 2  ; выпадающий: открыть, «Гамма»
        dd      WE_CHANGED, 11, UI_BY_KEY, 1    ; ↑
        dd      WE_CHANGED, 11, UI_BY_KEY, 2    ; F4, ↓, Enter
        dd      WE_MOUSE_DOWN, 0, 0, 0          ; F4, щелчок мимо окна строк:
        dd      WE_MOUSE_UP, 0, 0, 0            ; оно закрыто, щелчок — нам
        dd      WE_MOUSE_DOWN, 0, 0, 0          ; щелчок по недоступному —
        dd      WE_MOUSE_UP, 0, 0, 0            ; программе
        dd      WE_CLOSE, 0, 0, 0
        dd      0

title           db 'uitest', 0
title2          db 'uitest 2', 0
menus           db 'Файл|Открыть...=1|-|Выход=9', 0
                db 'Правка|Копировать=5|Вставить=6', 0, 0
ctx_menu        db 'Один=11|-|Два=12', 0
s_open_t        db 'Открыть файл', 0
s_save_t        db 'Сохранить файл', 0
s_want1         db '/hello.txt', 0
s_start2        db '/BIN/x', 0
                times 9 db 0
s_want3         db '/BIN/UITEST.EXE', 0
s_ok            db 'OK', 0
s_cancel        db 'Cancel', 0
s_hello         db 'Привет', 0
s_flag          db 'Флажок', 0
s_first         db 'Первый', 0
s_second        db 'Второй', 0
s_no            db 'Нельзя', 0
s_one           db 'Один', 0
s_two           db 'Два', 0
s_three         db 'Три', 0
s_more          db 'Item4', 0, 0, 0     ; по 8 байт на строку
                db 'Item5', 0, 0, 0
                db 'Item6', 0, 0, 0
                db 'Item7', 0, 0, 0
                db 'Item8', 0, 0, 0
                db 0
s_alpha         db 'Альфа', 0
s_beta          db 'Бета', 0
s_gamma         db 'Гамма', 0
s_ab            db 'ab', 0
s_empty         db 0
s_ya40          times 40 db 'Я'
                db 0
s_a_ya40        db 'A'
                times 40 db 'Я'
                db 0

        section .bss
n_ev            resd 1
bar             resd 1
sc2             resd 1
rep_max         resd 1
path            resb 64
buf             resb 40

        PE_END
