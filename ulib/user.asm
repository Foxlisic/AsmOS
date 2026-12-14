; ============================================================================
;  AsmOS
;  ulib/user.asm — библиотека USER: элементы интерфейса (шаги 23–24)
;
;  Код кольца 3. Собирается в плоский образ build/ulib/user.bin; ядро
;  несёт его в себе и отображает в каждый процесс (kernel/ulib.inc.asm):
;
;     ULIB_BASE  заголовок, таблица функций, код, константы — общие для
;                всех процессов, только чтение
;     ULIB_DATA  данные (секция .bss) — свои у каждого процесса, обнулены
;
;  Библиотека не знает о программе ничего, кроме того, что та передаёт в
;  вызовах; окна и рисование — системными вызовами, как у программы.
;  Интерфейс — include/ui.inc.asm, описание — doc/23_controls.md,
;  doc/24_controls2.md.
;
;  Элемент — запись uie в таблице ui_elems; номер элемента = место + 1.
;  У каждого окна с элементами — запись uiw: элемент в фокусе, активно ли
;  окно, кнопка по умолчанию. Строки всех списков — в общем запасе
;  ui_items (запись uii: чей список, номер строки, текст).
;
;  Части: этот файл — заголовок, вызовы, события; ulib/draw.inc.asm —
;  рисование; ulib/edit.inc.asm — поле ввода; ulib/list.inc.asm — список.
; ============================================================================

        cpu     386
        bits    32

%include "keys.inc.asm"
%include "syscall.inc.asm"
%include "ui.inc.asm"

        section .text progbits start=0 vstart=ULIB_BASE
        section .bss  nobits start=ULIB_DATA

%macro SYSCALL 1
        mov     eax, %1
        int     SYSCALL_VECTOR
%endmacro

; Элемент (внутренняя запись)
struc uie
.type       resd 1      ; UI_* (0 — место свободно)
.win        resd 1      ; id окна
.x          resd 1
.y          resd 1
.w          resd 1
.h          resd 1
.value      resd 1      ; флажок, переключатель: 0 / 1; список: строка
.flags      resd 1      ; UIE_*
.group      resd 1      ; переключатель: номер группы
.caret      resd 1      ; поле: курсор (байт от начала текста)
.scroll     resd 1      ; поле: сдвиг текста в точках; список: первая строка
.count      resd 1      ; поле: длина текста; список: строк
.text       resb UI_TEXT_MAX
endstruc

UIE_PRESSED     equ 1   ; держат мышью (захват)
UIE_HOT         equ 2   ; ... и указатель над ним
UIE_DISABLED    equ 4   ; недоступен (шаг 24)

; Окно с элементами
struc uiw
.win        resd 1      ; id окна (0 — место свободно)
.focus      resd 1      ; номер элемента в фокусе (0 — нет)
.active     resd 1      ; 1 — окно в фокусе (было WE_FOCUS)
.default    resd 1      ; кнопка по умолчанию (0 — нет)
.timer      resd 1      ; период таймера UI_TIMER, который сейчас задан
endstruc

; Строка списка
struc uii
.owner      resd 1      ; номер списка (0 — место свободно)
.index      resd 1      ; номер строки в списке
.text       resb UI_ITEM_MAX
endstruc

UI_MAX_WIN      equ 8   ; окон с элементами в процессе

POP_COMBO       equ 1   ; ui_pop_kind: окно строк выпадающего списка
POP_MENU        equ 2   ;              окно меню (шаг 26)

BLINK_MS        equ 500 ; курсор поля мигает (шаг 26)
REPEAT_DELAY    equ 400 ; автоповтор стрелок полосы: первая пауза
REPEAT_MS       equ 50  ;                            и шаг

; Полоса прокрутки (ulib/scroll.inc.asm): место, значения, части
struc sb
.x          resd 1
.y          resd 1
.w          resd 1
.h          resd 1
.vert       resd 1      ; 1 — вертикальная
.pos        resd 1      ; значение
.max        resd 1      ; наибольшее
.page       resd 1      ; страница
.a          resd 1      ; стрелка (вдоль)
.t0         resd 1      ; начало дорожки
.tl         resd 1      ; длина дорожки
.th         resd 1      ; длина ползунка (0 — нет)
.tp         resd 1      ; начало ползунка
endstruc

PF_H            equ WD_PTEXT_H  ; высота строки (11)
BOX             equ 13          ; квадрат флажка
TEXT_DX         equ 18          ; текст флажка и переключателя — правее на
ROUND           equ 12          ; круг переключателя
ROW_H           equ 13          ; строка списка
EDIT_DX         equ 4           ; текст в поле — от левого края

; ============================================================================
;  Заголовок образа и таблица функций — по ULIB_BASE
; ============================================================================
        section .text
ulib_header_start:
        dd      ULIB_MAGIC
        dd      ULIB_VERSION
        dd      UI_FN_COUNT
        dd      ulib_bss_end - ulib_bss_start
ulib_table:
        dd      lib_create              ; UI_FN_CREATE
        dd      lib_destroy             ; UI_FN_DESTROY
        dd      lib_event               ; UI_FN_EVENT
        dd      lib_paint               ; UI_FN_PAINT
        dd      lib_get                 ; UI_FN_GET
        dd      lib_set                 ; UI_FN_SET
        dd      lib_set_text            ; UI_FN_SET_TEXT
        dd      lib_focus               ; UI_FN_FOCUS
        dd      lib_destroy_win         ; UI_FN_DESTROY_WIN
        dd      lib_enable              ; UI_FN_ENABLE        (шаг 24)
        dd      lib_set_default         ; UI_FN_SET_DEFAULT
        dd      lib_get_text            ; UI_FN_GET_TEXT
        dd      lib_list_add            ; UI_FN_LIST_ADD
        dd      lib_list_clear          ; UI_FN_LIST_CLEAR
        dd      lib_list_text           ; UI_FN_LIST_TEXT
        dd      lib_set_range           ; UI_FN_SET_RANGE     (шаг 25)
        dd      lib_menu_popup          ; UI_FN_MENU_POPUP    (шаг 26)
        dd      lib_file_dialog         ; UI_FN_FILE_DIALOG
%if ($ - ulib_table) / 4 != UI_FN_COUNT
%error "таблица функций не совпадает с UI_FN_COUNT"
%endif
%if ulib_table - ulib_header_start != ulib_header.table
%error "заголовок образа не совпадает с ulib_header"
%endif

; Выход из вызова: результат — в EAX (кадр PUSHAD)
%macro RET_EAX 1
        mov     dword [esp + 28], %1
        popad
        ret
%endmacro

; ============================================================================
;  ui_create — новый элемент
;  Вход: ESI -> uidesc
;  Выход: EAX = номер элемента (1..UI_MAX) или −E_INVAL (тип, размер),
;         −E_NOMEM (нет места), −E_BADWIN (нет такого окна)
;  Элемент сразу рисуется. Первый элемент окна, который принимает фокус,
;  получает его.
; ============================================================================
lib_create:
        pushad
        mov     ebp, esi                ; EBP -> uidesc
..@lib_create.check:
        mov     eax, [ebp + uidesc.type]
        test    eax, eax
        jz      .inval
        cmp     eax, UI_TYPES
        jae     .inval
        cmp     dword [ebp + uidesc.w], 0
        jle     .inval
        cmp     dword [ebp + uidesc.h], 0
        jle     .inval
        ; свободное место
        mov     edi, ui_elems
        mov     ecx, UI_MAX
.slot:
        cmp     dword [edi + uie.type], 0
        je      .have_slot
        add     edi, uie_size
        loop    .slot
        jmp     .nomem
.have_slot:
        mov     ebx, [ebp + uidesc.win]
        call    win_find_or_add         ; ESI -> uiw
        jc      .nomem
..@lib_create.fill:
        push    edi                     ; запись — с нуля
        mov     ecx, uie_size / 4
        xor     eax, eax
        rep     stosd
        pop     edi
        mov     eax, [ebp + uidesc.type]
        mov     [edi + uie.type], eax
        mov     [edi + uie.win], ebx
        mov     eax, [ebp + uidesc.x]
        mov     [edi + uie.x], eax
        mov     eax, [ebp + uidesc.y]
        mov     [edi + uie.y], eax
        mov     eax, [ebp + uidesc.w]
        mov     [edi + uie.w], eax
        mov     eax, [ebp + uidesc.h]
        mov     [edi + uie.h], eax
        push    esi
        mov     esi, [ebp + uidesc.text]
        call    copy_text               ; поле: длина, курсор — в конце
        pop     esi
..@lib_create.value:
        mov     eax, [ebp + uidesc.text] ; полоса меню: описание — по указателю
        mov     edx, [edi + uie.type]   ; (не копия; шаг 26)
        cmp     edx, UI_MENU
        jne     .not_menu
        mov     [edi + uie.menu], eax
.not_menu:
        mov     eax, [ebp + uidesc.value]
        cmp     edx, UI_LIST
        je      .list                   ; список пуст — ничего не выбрано
        cmp     edx, UI_COMBO
        je      .list
        cmp     edx, UI_SCROLL
        je      .scroll
        cmp     edx, UI_RADIO
        jne     .norm
        movzx   ecx, ah                 ; переключатель: группа — биты 8..15
        mov     [edi + uie.group], ecx
.norm:
        and     eax, 0xFF
        call    norm_value
        mov     [edi + uie.value], eax
        jmp     .valued
.list:
        mov     dword [edi + uie.value], UI_NONE
        jmp     .valued
.scroll:                                ; полоса: 0..100, страница 10 —
        mov     dword [edi + uie.count], 100 ; пока не задали ui_set_range
        mov     dword [edi + uie.caret], 10
        call    scroll_clamp
.valued:
        call    elem_id                 ; EAX = номер
        mov     edx, eax
        cmp     dword [edi + uie.type], UI_RADIO
        jne     .focus
        cmp     dword [edi + uie.value], 0
        je      .focus
        call    radio_select            ; выбран — остальные в группе нет
..@lib_create.focus:
.focus:
        cmp     dword [esi + uiw.focus], 0
        jne     .draw
        call    focusable
        jc      .draw
        mov     [esi + uiw.focus], edx
.draw:
        call    draw_elem               ; EAX < 0 — окна нет
        test    eax, eax
        js      .bad_win
        RET_EAX edx
.bad_win:
        mov     [esp + 28], eax
        mov     eax, edx
        call    free_elem
        popad
        ret
.inval:
        RET_EAX -E_INVAL
.nomem:
        RET_EAX -E_NOMEM

; ============================================================================
;  ui_destroy — убрать элемент. Вход: EAX = номер. Выход: EAX = 0 / −E_INVAL
;  Его место в окне не закрашивается: окно — программы.
; ============================================================================
lib_destroy:
        pushad
        call    elem_ptr
        jc      .inval
        call    free_elem
        RET_EAX 0
.inval:
        RET_EAX -E_INVAL

; ============================================================================
;  ui_destroy_win — убрать все элементы окна. Вход: EBX = id окна.
;  Вызывайте перед win_destroy. Выход: EAX = 0
; ============================================================================
lib_destroy_win:
        pushad
        mov     edi, ui_elems
        mov     ecx, UI_MAX
.next:
        cmp     dword [edi + uie.type], 0
        je      .skip
        cmp     [edi + uie.win], ebx
        jne     .skip
        call    elem_id
        call    free_elem
.skip:
        add     edi, uie_size
        loop    .next
        RET_EAX 0

; ============================================================================
;  ui_paint — нарисовать заново все элементы окна. Вход: EBX = id окна
;  Нужно после WE_RESIZE: буфер окна новый, программа рисует фон и своё,
;  потом зовёт ui_paint. Выход: EAX = 0
; ============================================================================
lib_paint:
        pushad
        mov     edi, ui_elems
        mov     ecx, UI_MAX
.next:
        cmp     dword [edi + uie.type], 0
        je      .skip
        cmp     [edi + uie.win], ebx
        jne     .skip
        call    draw_elem
.skip:
        add     edi, uie_size
        loop    .next
        RET_EAX 0

; ============================================================================
;  ui_get — значение. Вход: EAX = номер.
;  Выход: EAX = флажок, переключатель — 0 / 1; список — выбранная строка
;         или UI_NONE; поле — длина текста в байтах; −E_INVAL — нет элемента
; ============================================================================
lib_get:
        pushad
        call    elem_ptr
        jc      .inval
        mov     eax, [edi + uie.value]
        cmp     dword [edi + uie.type], UI_EDIT
        jne     .done
        mov     eax, [edi + uie.count]
.done:
        RET_EAX eax
.inval:
        RET_EAX -E_INVAL

; ============================================================================
;  ui_set — новое значение, перерисовать. Событие не создаётся: его шлёт
;  только пользователь. Вход: EAX = номер, EDX = значение
;    флажок — 0 / 1 (не 0 — 1); переключатель — 1 выбирает его в группе,
;    0 снимает; список — номер строки или UI_NONE (видимой станет она)
;  Выход: EAX = 0 / −E_INVAL (нет элемента, нет такой строки)
; ============================================================================
lib_set:
        pushad
        call    elem_ptr
        jc      .inval
        mov     eax, [edi + uie.type]
        cmp     eax, UI_LIST
        je      .list
        cmp     eax, UI_COMBO
        je      .list
        cmp     eax, UI_SCROLL
        je      .scroll
        cmp     eax, UI_EDIT
        je      .done                   ; у поля значение — текст: ui_set_text
        mov     eax, edx
        call    norm_value
        cmp     dword [edi + uie.type], UI_RADIO
        jne     .store
        test    eax, eax
        jz      .store
        call    radio_select
        jmp     .done
.store:
        mov     [edi + uie.value], eax
        call    draw_elem
.done:
        RET_EAX 0
.list:
        cmp     edx, UI_NONE
        je      .list_ok
        cmp     edx, [edi + uie.count]
        jae     .inval                  ; (без знака: и отрицательные)
.list_ok:
        mov     [edi + uie.value], edx
        call    list_show
        call    draw_elem
        RET_EAX 0
.scroll:
        mov     eax, edx
        call    scroll_clamp
        call    draw_elem
        RET_EAX 0
.inval:
        RET_EAX -E_INVAL

; scroll_clamp: EDI -> полоса, EAX = значение -> в пределы [0, наибольшее]
scroll_clamp:
        test    eax, eax
        jns     .min_ok
        xor     eax, eax
.min_ok:
        cmp     eax, [edi + uie.count]
        jle     .max_ok
        mov     eax, [edi + uie.count]
.max_ok:
        mov     [edi + uie.value], eax
        ret

; ============================================================================
;  ui_set_range — пределы полосы прокрутки (шаг 25)
;  Вход: EAX = номер полосы, EDX = наибольшее значение (≥ 0; значения —
;        0..EDX), ECX = страница (на сколько сдвигает щелчок по дорожке и
;        какой длины ползунок; ≥ 1). Значение — в новые пределы.
;  Выход: EAX = 0 / −E_INVAL (не полоса)
; ============================================================================
lib_set_range:
        pushad
        call    elem_ptr
        jc      .inval
        cmp     dword [edi + uie.type], UI_SCROLL
        jne     .inval
        test    edx, edx
        jns     .max_ok
        xor     edx, edx
.max_ok:
        cmp     ecx, 1
        jge     .page_ok
        mov     ecx, 1
.page_ok:
        mov     [edi + uie.count], edx
        mov     [edi + uie.caret], ecx
        mov     eax, [edi + uie.value]
        call    scroll_clamp
        call    draw_elem
        RET_EAX 0
.inval:
        RET_EAX -E_INVAL

; ============================================================================
;  ui_set_text — новый текст. Вход: EAX = номер, ESI -> текст UTF-8.
;  Выход: EAX = 0 / −E_INVAL. Длиннее UI_TEXT_MAX − 1 байт — обрезается
;  (по границе символа). У поля курсор — в конец.
; ============================================================================
lib_set_text:
        pushad
        call    elem_ptr
        jc      .inval
        call    copy_text
        call    draw_elem
        RET_EAX 0
.inval:
        RET_EAX -E_INVAL

; ============================================================================
;  ui_get_text — текст элемента в буфер программы (шаг 24)
;  Вход: EAX = номер, EDI -> буфер, ECX = размер буфера (с нулём)
;  Выход: EAX = длина скопированного (не помещается — обрезано по границе
;         символа); ECX = 0 — ничего не копировать, EAX = длина текста
; ============================================================================
lib_get_text:
        pushad
        mov     ebx, edi
        call    elem_ptr
        jc      .inval
        lea     esi, [edi + uie.text]
        jecxz   .length
        mov     edi, ebx
        call    copy_str                ; EAX = длина
        RET_EAX eax
.length:
        call    str_len
        RET_EAX eax
.inval:
        RET_EAX -E_INVAL

; ============================================================================
;  ui_focus — фокус клавиатуры элементу. Вход: EAX = номер (не надпись,
;  доступный). Выход: EAX = 0 / −E_INVAL
; ============================================================================
lib_focus:
        pushad
        call    elem_ptr
        jc      .inval
        mov     edx, eax
        call    focusable
        jc      .inval
        mov     ebx, [edi + uie.win]
        call    win_find                ; ESI -> uiw
        jc      .inval
        mov     eax, edx
        call    set_focus
        RET_EAX 0
.inval:
        RET_EAX -E_INVAL

; ============================================================================
;  ui_enable — доступен ли элемент (шаг 24). Вход: EAX = номер, EDX = 1 —
;  доступен, 0 — нет. Недоступный: серый текст «с тенью», мышь и
;  клавиатура его не трогают, фокус уходит к следующему.
;  Выход: EAX = 0 / −E_INVAL
; ============================================================================
lib_enable:
        pushad
        call    elem_ptr
        jc      .inval
        mov     ecx, eax
        and     dword [edi + uie.flags], ~UIE_DISABLED
        test    edx, edx
        jnz     .draw
..@lib_enable.disable:
        or      dword [edi + uie.flags], UIE_DISABLED
        cmp     [ui_capture], ecx
        jne     .no_capture
        mov     dword [ui_capture], 0
        and     dword [edi + uie.flags], ~(UIE_PRESSED | UIE_HOT)
.no_capture:
        mov     ebx, [edi + uie.win]
        call    win_find
        jc      .draw
        cmp     [esi + uiw.focus], ecx
        jne     .draw
        mov     edx, 1                  ; фокус — следующему
        call    next_focus
        call    set_focus
.draw:
        call    draw_elem
        RET_EAX 0
.inval:
        RET_EAX -E_INVAL

; ============================================================================
;  ui_set_default — кнопка по умолчанию (шаг 24): Enter в окне нажимает её,
;  если фокус не у другой кнопки. Вход: EAX = номер кнопки.
;  Выход: EAX = 0 / −E_INVAL (не кнопка)
; ============================================================================
lib_set_default:
        pushad
        call    elem_ptr
        jc      .inval
        cmp     dword [edi + uie.type], UI_BUTTON
        jne     .inval
        mov     edx, eax
        mov     ebx, [edi + uie.win]
        call    win_find
        jc      .inval
        mov     eax, [esi + uiw.default]
        mov     [esi + uiw.default], edx
        call    draw_id                 ; прежняя — без рамки
        mov     eax, edx
        call    draw_id
        RET_EAX 0
.inval:
        RET_EAX -E_INVAL

%include "list.inc.asm"
%include "edit.inc.asm"
%include "scroll.inc.asm"
%include "combo.inc.asm"
%include "menu.inc.asm"
%include "filedlg.inc.asm"

; ============================================================================
;  ui_event — событие окна: сначала библиотеке
;  Вход: ESI -> wevent (то, что вернул SYS_WIN_EVENT)
;  Выход: EAX = 1 — событие для программы (может быть заменено на
;         WE_COMMAND / WE_CHANGED); EAX = 0 — библиотека его забрала
;
;  Мышь: нажатие левой кнопки над доступным элементом (не надписью) —
;  захват, фокус ему; кнопка, флажок, переключатель вдавлены, пока
;  указатель над ними; отпустили над ними — нажатие. Поле — курсор к месту
;  щелчка; список — выбрать строку, двойной щелчок — WE_COMMAND. Колесо
;  над списком — прокрутка.
;  Клавиатура: Tab / Shift+Tab — фокус по кругу; Enter — кнопка в фокусе
;  или кнопка по умолчанию; пробел — нажать элемент в фокусе; стрелки —
;  в группе переключателей, в списке, в поле; поле — ввод текста.
;  WE_FOCUS / WE_BLUR — рамка фокуса видна / не видна; программе тоже.
; ============================================================================
lib_event:
        pushad
        mov     ebp, esi                ; EBP -> событие
        mov     ebx, [ebp + wevent.win]
        mov     eax, [ebp + wevent.type]
..@lib_event.popup:
        mov     ecx, [ui_just_closed]   ; закрыли окно строк щелчком — помнить
        mov     [ui_prev_closed], ecx   ; одно событие (сам щелчок)
        mov     dword [ui_just_closed], 0
        cmp     eax, WE_POPUP_END
        je      ev_popup_end
        cmp     eax, WE_TIMER           ; таймер библиотеки (шаг 26)
        jne     .not_timer
        cmp     dword [ebp + wevent.data], UI_TIMER
        je      ev_timer
.not_timer:
        cmp     dword [ui_pop], 0
        je      .dispatch
        cmp     ebx, [ui_pop]
        jne     .dispatch
        cmp     dword [ui_pop_kind], POP_MENU
        je      menu_popup_event        ; событие окна меню
        jmp     popup_event             ; событие окна строк
.dispatch:
..@lib_event.dispatch:
        cmp     eax, WE_MOUSE_DOWN
        je      ev_down
        cmp     eax, WE_MOUSE_MOVE
        je      ev_move
        cmp     eax, WE_MOUSE_UP
        je      ev_up
        cmp     eax, WE_KEY
        je      ev_key
        cmp     eax, WE_WHEEL
        je      ev_wheel
        cmp     eax, WE_FOCUS
        je      ev_active
        cmp     eax, WE_BLUR
        je      ev_active
        cmp     eax, WE_LOST
        je      ev_lost
ev_pass:                                ; событие — программе
        call    ui_timer_sync
        RET_EAX 1
ev_take:                                ; событие забрала библиотека
        call    ui_timer_sync
        RET_EAX 0

; ui_timer_sync: EBP -> событие — таймер библиотеки окна события (шаг 26):
; держат стрелку или дорожку полосы — автоповтор (сначала REPEAT_DELAY,
; потом REPEAT_MS); фокус у поля в активном окне — мигание (BLINK_MS);
; иначе выключен. Задан другой (или курсор перезапущен) — SYS_WIN_TIMER
ui_timer_sync:
        pushad
        mov     ebx, [ebp + wevent.win]
        call    win_find                ; ESI -> uiw
        jc      .done
        xor     edx, edx                ; EDX = нужный период
..@ui_timer_sync.repeat:
        call    capture_elem            ; EDI -> захваченный в этом окне
        jc      .blink
        mov     eax, [ui_cap_part]
        test    eax, eax
        jz      .blink
        cmp     eax, SB_THUMB
        je      .blink
        mov     edx, REPEAT_DELAY
        cmp     dword [ui_rep_fast], 0
        je      .set
        mov     edx, REPEAT_MS
        jmp     .set
.blink:
        cmp     dword [esi + uiw.active], 0
        je      .set
        mov     eax, [esi + uiw.focus]
        call    elem_ptr
        jc      .set
        cmp     dword [edi + uie.type], UI_EDIT
        jne     .set
        mov     edx, BLINK_MS
.set:
        cmp     dword [ui_timer_force], 0
        jne     .call
        cmp     edx, [esi + uiw.timer]
        je      .done
.call:
        mov     dword [ui_timer_force], 0
        mov     [esi + uiw.timer], edx
        mov     ecx, UI_TIMER
        SYSCALL SYS_WIN_TIMER
.done:
        popad
        ret

; caret_reset: курсор поля — виден, мигание — сначала
caret_reset:
        mov     dword [ui_caret_off], 0
        mov     dword [ui_timer_force], 1
        ret

; WE_TIMER библиотеки (шаг 26): держат стрелку или дорожку полосы —
; шаг (автоповтор; дорожка — пока ползунок не дошёл до указателя); иначе
; курсор поля в фокусе — мигнуть
ev_timer:
        call    capture_elem
        jc      .blink
        mov     eax, [ui_cap_part]
        test    eax, eax
        jz      .blink
        cmp     eax, SB_THUMB
        je      ev_take
..@ev_timer.repeat:
        cmp     dword [ui_cap_hot], 0   ; указатель ушёл со стрелки — ждать
        je      ev_take
        mov     dword [ui_rep_fast], 1
        call    sb_load
        call    sb_step                 ; EAX = 1 — сдвинулось
        push    eax
        call    sb_load                 ; ползунок дошёл до указателя —
        mov     eax, [ui_cap_x]         ; дорожка больше не та часть
        mov     edx, [ui_cap_y]
        call    sb_inside
        jc      .same_part
        call    sb_part
        cmp     eax, [ui_cap_part]
        je      .same_part
        mov     dword [ui_cap_hot], 0
.same_part:
        pop     eax
        mov     dword [ebp + wevent.type], WE_MOUSE_MOVE ; (для rewrite)
        jmp     scroll_changed
.blink:
        xor     dword [ui_caret_off], 1
        call    win_find
        jc      ev_take
        mov     eax, [esi + uiw.focus]
        call    elem_ptr
        jc      ev_take
        cmp     dword [edi + uie.type], UI_EDIT
        jne     ev_take
        call    draw_elem
        jmp     ev_take

; WE_POPUP_END (шаг 25): щёлкнули мимо окна строк — закрыть. Если щелчок
; пришёлся на сам выпадающий список, ev_down его не откроет снова
ev_popup_end:
        mov     eax, [ebp + wevent.data]
        cmp     eax, [ui_pop]
        jne     ev_take                 ; (уже закрыто)
        cmp     dword [ui_pop_kind], POP_MENU
        jne     .combo
        mov     eax, [ui_menu_title]    ; меню: какое закрыли — щелчок по
        mov     [ui_closed_title], eax  ; тому же заголовку не откроет снова
        mov     eax, [ui_pop_elem]
        mov     [ui_just_closed], eax
        call    menu_end
        jmp     ev_take
.combo:
        mov     eax, [ui_pop_elem]
        mov     [ui_just_closed], eax
        call    combo_close
        jmp     ev_take

; WE_FOCUS / WE_BLUR: окно активно или нет — перерисовать элемент в фокусе
ev_active:
        cmp     eax, WE_BLUR            ; окно ушло из фокуса — окно строк
        jne     .find                   ; закрыть
        cmp     dword [ui_pop], 0
        je      .find
        push    eax
        mov     eax, [ui_pop_elem]
        call    elem_ptr
        pop     eax
        jc      .find
        cmp     [edi + uie.win], ebx
        jne     .find
        call    combo_close
.find:
        call    win_find
        jc      ev_pass
        xor     edx, edx
        cmp     eax, WE_FOCUS
        sete    dl
        mov     [esi + uiw.active], edx
        mov     eax, [esi + uiw.focus]
        call    draw_id
        jmp     ev_pass

; WE_LOST: могли пропасть отпускание кнопки — захват сбросить
ev_lost:
        call    drop_capture
        jmp     ev_pass

; WE_MOUSE_DOWN
ev_down:
        movsx   eax, word [ebp + wevent.x] ; (для автоповтора)
        mov     [ui_cap_x], eax
        movsx   eax, word [ebp + wevent.y]
        mov     [ui_cap_y], eax
        mov     dword [ui_rep_fast], 0
        mov     dword [ui_timer_force], 1
        cmp     dword [ui_menu_bar], 0  ; полоса включена клавишами, меню не
        je      .capture                ; открыто — щелчок её выключает
        cmp     dword [ui_pop], 0
        jne     .capture
        call    menu_end
.capture:
..@ev_down.capture:
        cmp     dword [ui_capture], 0   ; уже держат элемент — другие кнопки
        jne     ev_take                 ; мыши ему не мешают
        test    byte [ebp + WEV_BUTTONS], 1
        jz      ev_pass                 ; не левая
        movsx   eax, word [ebp + wevent.x]
        movsx   edx, word [ebp + wevent.y]
        call    elem_at                 ; EDI -> элемент
        jc      ev_pass
        mov     dword [ui_cap_part], 0
        push    eax
        call    elem_id
        mov     [ui_capture], eax       ; захват: движения и отпускание — нам
        push    eax
        call    focusable
        pop     eax
        jc      .focused                ; (полоса прокрутки, меню — без фокуса)
        call    win_find                ; ESI -> uiw (EBX = окно)
        jc      .focused
        call    set_focus               ; фокус — нажатому
.focused:
        pop     eax
        mov     ecx, [edi + uie.type]
        cmp     ecx, UI_EDIT
        je      .edit
        cmp     ecx, UI_LIST
        je      .list
        cmp     ecx, UI_SCROLL
        je      .scroll
        cmp     ecx, UI_COMBO
        je      .combo
        cmp     ecx, UI_MENU
        je      menu_down
        mov     dword [edi + uie.flags], UIE_PRESSED | UIE_HOT
        call    draw_elem
        jmp     ev_take
.edit:
        call    edit_click              ; курсор — к месту щелчка
        jmp     ev_take
.list:
        call    list_click              ; CF = 1 — событие забрать
        jc      ev_take
        jmp     ev_pass
.scroll:
..@ev_down.scroll:
        call    sb_load
        call    sb_down                 ; EAX = 1 — значение сдвинулось
        jmp     scroll_changed
.combo:
..@ev_down.combo:
        call    combo_is_open           ; открыт — закрыть
        jne     .closed
        call    combo_close
        jmp     ev_take
.closed:
        call    elem_id                 ; этим щелчком только что закрыли —
        cmp     eax, [ui_prev_closed]   ; не открывать снова
        je      ev_take
        call    combo_open
        jmp     ev_take

; scroll_changed: EDI -> элемент, EAX = 1 — значение полосы изменилось:
; перерисовать; у UI_SCROLL — событие WE_CHANGED (мышь)
scroll_changed:
        push    eax                     ; (draw_elem возвращает своё в EAX)
        call    draw_elem
        pop     eax
        test    eax, eax
        jz      ev_take
        cmp     dword [edi + uie.type], UI_SCROLL
        jne     ev_take
        mov     eax, WE_CHANGED
        mov     ecx, UI_BY_MOUSE
        mov     edx, [edi + uie.value]
        call    rewrite
        jmp     ev_pass

; WE_MOUSE_MOVE: держим элемент — вдавлен, пока указатель над ним
ev_move:
        movsx   eax, word [ebp + wevent.x] ; (для автоповтора)
        mov     [ui_cap_x], eax
        movsx   eax, word [ebp + wevent.y]
        mov     [ui_cap_y], eax
        cmp     dword [ui_pop], 0       ; меню открыто — следовать по
        je      .capture                ; заголовкам полосы
        call    menu_hover
.capture:
        call    capture_elem            ; EDI -> элемент этого окна
        jc      ev_pass
        cmp     dword [ui_cap_part], 0
        je      .element
..@ev_move.scroll:
        movsx   eax, word [ebp + wevent.x] ; держим часть полосы
        movsx   edx, word [ebp + wevent.y]
        call    sb_load
        call    sb_move
        jmp     scroll_changed
.element:
        call    pressable
        jc      ev_take
        movsx   eax, word [ebp + wevent.x]
        movsx   edx, word [ebp + wevent.y]
        call    set_hot
        jmp     ev_take

; WE_MOUSE_UP
ev_up:
        call    capture_elem
        jc      ev_pass
        test    byte [ebp + WEV_BUTTONS], 1
        jnz     ev_take                 ; отпустили не левую — держим дальше
        mov     dword [ui_capture], 0
        cmp     dword [ui_cap_part], 0
        je      .element
        mov     dword [ui_cap_part], 0  ; часть полосы — отпустить
        call    draw_elem
        jmp     ev_take
.element:
        call    pressable
        jc      ev_take                 ; поле, список: только отпустить
        movsx   eax, word [ebp + wevent.x]
        movsx   edx, word [ebp + wevent.y]
        call    set_hot
        mov     ecx, [edi + uie.flags]
        and     dword [edi + uie.flags], ~(UIE_PRESSED | UIE_HOT)
..@ev_up.over:
        test    ecx, UIE_HOT
        jz      .away
        mov     ecx, UI_BY_MOUSE
        call    activate                ; событие заменено
        jc      ev_take
        jmp     ev_pass
.away:
        call    draw_elem               ; увели и отпустили — ничего
        jmp     ev_take

; WE_WHEEL над списком — прокрутка
ev_wheel:
        movsx   eax, word [ebp + wevent.x]
        movsx   edx, word [ebp + wevent.y]
        call    elem_at
        jc      ev_pass
        cmp     dword [edi + uie.type], UI_SCROLL
        je      .scroll
        cmp     dword [edi + uie.type], UI_LIST
        jne     ev_pass
        movsx   eax, byte [ebp + WEV_WHEEL]
        call    list_scroll
        jmp     ev_take
.scroll:                                ; колесо над полосой — сдвиг
        call    sb_load
        movsx   eax, byte [ebp + WEV_WHEEL]
        add     eax, [ui_sb + sb.pos]
        call    sb_set
        jmp     scroll_changed

; WE_KEY
ev_key:
        mov     ecx, [ebp + wevent.data]
..@ev_key.menu:
        cmp     ch, KEY_F1 + 9          ; F10 — полоса меню
        je      .f10
        cmp     ch, KEY_LALT            ; Alt, нажатый и отпущенный один, —
        jne     .not_alt                ; тоже
        test    ecx, KEV_RELEASED
        jz      .alt_down
        cmp     dword [ui_alt_alone], 0
        je      .menu_keys
        mov     dword [ui_alt_alone], 0
        jmp     .toggle
.alt_down:
        mov     dword [ui_alt_alone], 1
        jmp     .menu_keys
.not_alt:
        test    ecx, KEV_RELEASED
        jnz     .menu_keys
        mov     dword [ui_alt_alone], 0 ; Alt+клавиша — не «один Alt»
        jmp     .menu_keys
.f10:
        test    ecx, KEV_RELEASED
        jnz     ev_take
.toggle:
        call    menu_toggle             ; CF = 1 — у окна полосы нет
        jnc     ev_take
.menu_keys:
        cmp     dword [ui_menu_bar], 0  ; полоса включена или меню открыто —
        jne     menu_key                ; клавиши им
        cmp     dword [ui_pop], 0
        je      .elements
        cmp     dword [ui_pop_kind], POP_MENU
        je      menu_key
.elements:
        call    win_find                ; ESI -> uiw
        jc      ev_pass
..@ev_key.popup:
        cmp     dword [ui_pop], 0       ; окно строк открыто — клавиши ему
        je      .keys
        mov     eax, [ui_pop_elem]
        call    elem_ptr
        jc      .keys
        mov     ecx, [ebp + wevent.data]
        cmp     ch, KEY_TAB
        jne     combo_key_open
        call    combo_close             ; Tab — закрыть и дальше, как обычно
.keys:
        mov     eax, [ebp + wevent.data]
..@ev_key.tab:
        cmp     ah, KEY_TAB
        jne     .not_tab
        test    eax, KEV_RELEASED
        jnz     ev_take
        mov     edx, 1                  ; вперёд; с Shift — назад
        test    eax, KMOD_SHIFT << 16
        jz      .move
        mov     edx, -1
.move:
        call    next_focus              ; EAX = номер (0 — некуда)
        test    eax, eax
        jz      ev_pass                 ; в окне нет элементов с фокусом
        call    set_focus
        jmp     ev_take
.not_tab:
        mov     ecx, eax                ; ECX = клавиша
..@ev_key.enter:
        cmp     ch, KEY_ENTER
        jne     .focus
        call    enter_target            ; EDI -> кнопка; CF = 1 — нет
        jc      .focus                  ; (поле, список — тоже не нажимают)
        test    ecx, KEV_RELEASED
        jnz     ev_take
        mov     ecx, UI_BY_KEY
        call    activate
        jmp     ev_pass
.focus:
        mov     eax, [esi + uiw.focus]
        test    eax, eax
        jz      ev_pass
        call    elem_ptr                ; EDI -> элемент в фокусе
        jc      ev_pass
        mov     eax, [edi + uie.type]
        cmp     eax, UI_EDIT
        je      edit_key
        cmp     eax, UI_LIST
        je      list_key
        cmp     eax, UI_COMBO
        je      combo_key
        cmp     eax, UI_RADIO
        jne     .space
..@ev_key.radio:
        mov     edx, -1                 ; стрелки — по группе переключателей
        cmp     ch, KEY_UP
        je      .radio
        cmp     ch, KEY_LEFT
        je      .radio
        mov     edx, 1
        cmp     ch, KEY_DOWN
        je      .radio
        cmp     ch, KEY_RIGHT
        jne     .space
.radio:
        test    ecx, KEV_RELEASED
        jnz     ev_take
        call    radio_move              ; CF = 1 — событие забрать
        jc      ev_take
        jmp     ev_pass
.space:
..@ev_key.press:
        cmp     ch, KEY_SPACE           ; пробел — кнопке, флажку,
        jne     ev_pass                 ; переключателю
        test    ecx, KEV_RELEASED
        jnz     ev_take
        mov     ecx, UI_BY_KEY
        call    activate
        jc      ev_take
        jmp     ev_pass

; ============================================================================
;  Внутренние подпрограммы
; ============================================================================

; enter_target: ESI -> uiw -> EDI -> кнопка, которую нажимает Enter: в
; фокусе (доступная) или по умолчанию (доступная); CF = 1 — нет
enter_target:
        push    eax
        mov     eax, [esi + uiw.focus]
        call    elem_ptr
        jc      .default
        cmp     dword [edi + uie.type], UI_BUTTON
        jne     .default
        test    dword [edi + uie.flags], UIE_DISABLED
        jz      .yes
.default:
        mov     eax, [esi + uiw.default]
        call    elem_ptr
        jc      .no
        test    dword [edi + uie.flags], UIE_DISABLED
        jnz     .no
.yes:
        pop     eax
        clc
        ret
.no:
        pop     eax
        stc
        ret

; activate: EDI -> элемент, ECX = UI_BY_*, EBP -> событие — нажать
; элемент: кнопка — WE_COMMAND; флажок — переключить, WE_CHANGED;
; переключатель — выбрать, WE_CHANGED (уже выбран — CF = 1, события нет).
; Событие в буфере программы заменяется
activate:
        push    eax
        push    edx
        mov     eax, WE_COMMAND
        xor     edx, edx
        cmp     dword [edi + uie.type], UI_CHECKBOX
        je      .checkbox
        cmp     dword [edi + uie.type], UI_RADIO
        jne     .post
..@activate.radio:
        cmp     dword [edi + uie.value], 0
        jne     .nothing
        call    radio_select
        mov     eax, WE_CHANGED
        mov     edx, 1
        jmp     .post
.checkbox:
        xor     dword [edi + uie.value], 1
        mov     eax, WE_CHANGED
        mov     edx, [edi + uie.value]
.post:
        call    rewrite
        call    draw_elem
        pop     edx
        pop     eax
        clc
        ret
.nothing:
        call    draw_elem
        pop     edx
        pop     eax
        stc
        ret

; rewrite: EBP -> событие, EAX = тип, EDI -> элемент, ECX = UI_BY_*,
; EDX = data — событие в буфере программы заменить событием элемента
rewrite:
        push    eax
        mov     [ebp + wevent.type], eax
        mov     [ebp + wevent.data], edx
        call    elem_id
        mov     [ebp + wevent.elem], ax
        mov     [ebp + wevent.how], cx
        pop     eax
        ret

; radio_select: EDI -> переключатель — выбрать: остальные в его группе
; (то же окно, тот же номер группы) — сняты; все изменённые перерисовать
radio_select:
        pushad
        mov     ebx, edi
        mov     esi, ui_elems
        mov     ecx, UI_MAX
.next:
        cmp     esi, ebx
        je      .skip
        call    same_group
        jne     .skip
        cmp     dword [esi + uie.value], 0
        je      .skip
        mov     dword [esi + uie.value], 0
        push    edi
        mov     edi, esi
        call    draw_elem
        pop     edi
.skip:
        add     esi, uie_size
        loop    .next
        mov     dword [ebx + uie.value], 1
        mov     edi, ebx
        call    draw_elem
        popad
        ret

; same_group: ESI -> элемент, EBX -> переключатель -> ZF = 1 — ESI тоже
; переключатель того же окна и той же группы
same_group:
        push    eax
        cmp     dword [esi + uie.type], UI_RADIO
        jne     .done
        mov     eax, [ebx + uie.win]
        cmp     [esi + uie.win], eax
        jne     .done
        mov     eax, [ebx + uie.group]
        cmp     [esi + uie.group], eax
.done:
        pop     eax
        ret

; radio_move: EDI -> переключатель в фокусе, EDX = 1 / −1, ESI -> uiw,
; ECX = UI_BY_KEY... — следующий (предыдущий) доступный в группе по
; кругу: фокус ему и выбрать (WE_CHANGED). CF = 1 — событие забрать
radio_move:
        push    eax
        push    ebx
        push    ecx
        mov     ebx, edi
        call    elem_id                 ; место = номер − 1
        dec     eax
        mov     ecx, UI_MAX
.step:
        add     eax, edx
        jns     .not_neg
        add     eax, UI_MAX
.not_neg:
        cmp     eax, UI_MAX
        jb      .in_range
        sub     eax, UI_MAX
.in_range:
        push    esi
        imul    esi, eax, uie_size
        add     esi, ui_elems
        call    same_group
        jne     .no
        test    dword [esi + uie.flags], UIE_DISABLED
        jnz     .no
        mov     edi, esi
        pop     esi
        jmp     .found
.no:
        pop     esi
        loop    .step
        mov     edi, ebx                ; одни недоступные — на месте
.found:
        inc     eax
        call    set_focus
        mov     ecx, UI_BY_KEY
        call    activate                ; уже выбран — CF = 1
        pop     ecx
        pop     ebx
        pop     eax
        ret

; capture_elem: EBX = окно -> EDI -> захваченный элемент этого окна;
; CF = 1 — захвата нет (или он у другого окна)
capture_elem:
        push    eax
        mov     eax, [ui_capture]
        test    eax, eax
        jz      .no
        call    elem_ptr
        jc      .no
        cmp     [edi + uie.win], ebx
        jne     .no
        pop     eax
        clc
        ret
.no:
        pop     eax
        stc
        ret

; drop_capture: захват сбросить, элемент перерисовать выпуклым
drop_capture:
        push    eax
        push    edi
        mov     eax, [ui_capture]
        test    eax, eax
        jz      .done
        mov     dword [ui_capture], 0
        call    elem_ptr
        jc      .done
        and     dword [edi + uie.flags], ~(UIE_PRESSED | UIE_HOT)
        call    draw_elem
.done:
        pop     edi
        pop     eax
        ret

; set_hot: EDI -> элемент, EAX, EDX — указатель: UIE_HOT = указатель над
; элементом; изменилось — перерисовать
set_hot:
        push    ecx
        mov     ecx, [edi + uie.flags]
        and     dword [edi + uie.flags], ~UIE_HOT
        call    inside
        jc      .out
        or      dword [edi + uie.flags], UIE_HOT
.out:
        cmp     ecx, [edi + uie.flags]
        je      .same
        call    draw_elem
.same:
        pop     ecx
        ret

; inside: EDI -> элемент, EAX, EDX — точка -> CF = 0 — внутри
inside:
        push    ecx
        mov     ecx, eax
        sub     ecx, [edi + uie.x]
        jl      .no
        cmp     ecx, [edi + uie.w]
        jge     .no
        mov     ecx, edx
        sub     ecx, [edi + uie.y]
        jl      .no
        cmp     ecx, [edi + uie.h]
        jge     .no
        pop     ecx
        clc
        ret
.no:
        pop     ecx
        stc
        ret

; elem_at: EBX = окно, EAX, EDX — точка -> EDI -> доступный элемент (не
; надпись) под ней (последний созданный — сверху); CF = 1 — нет. Полоса
; прокрутки тоже: она щёлкается, хоть фокуса и не принимает
elem_at:
        push    ecx
        mov     edi, ui_elems + (UI_MAX - 1) * uie_size
        mov     ecx, UI_MAX
.next:
        cmp     [edi + uie.win], ebx
        jne     .skip
        push    eax
        call    clickable               ; (свободное место — тоже CF = 1)
        pop     eax
        jc      .skip
        call    inside
        jnc     .found
.skip:
        sub     edi, uie_size
        loop    .next
        pop     ecx
        stc
        ret
.found:
        pop     ecx
        clc
        ret

; focusable: EDI -> элемент -> CF = 0 — может принять фокус: доступный, не
; надпись и не полоса прокрутки. Портит EAX
focusable:
        call    clickable
        jc      .no
        cmp     dword [edi + uie.type], UI_SCROLL
        je      .no
        cmp     dword [edi + uie.type], UI_MENU
        je      .no
        clc
        ret
.no:
        stc
        ret

; clickable: EDI -> элемент -> CF = 0 — замечает мышь: доступный и не
; надпись. Портит EAX
clickable:
        mov     eax, [edi + uie.type]
        test    eax, eax
        jz      .no
        cmp     eax, UI_LABEL
        je      .no
        test    dword [edi + uie.flags], UIE_DISABLED
        jnz     .no
        clc
        ret
.no:
        stc
        ret

; pressable: EDI -> элемент -> CF = 0 — нажимается (кнопка, флажок,
; переключатель)
pressable:
        push    eax
        mov     eax, [edi + uie.type]
        cmp     eax, UI_BUTTON
        je      .yes
        cmp     eax, UI_CHECKBOX
        je      .yes
        cmp     eax, UI_RADIO
        je      .yes
        pop     eax
        stc
        ret
.yes:
        pop     eax
        clc
        ret

; tab_stop: EDI -> элемент -> CF = 0 — на нём останавливается Tab:
; принимает фокус, а переключатель — только выбранный в группе (если в
; группе никто не выбран — первый доступный)
tab_stop:
        push    eax
        call    focusable
        jc      .done
        cmp     dword [edi + uie.type], UI_RADIO
        jne     .yes
        cmp     dword [edi + uie.value], 0
        jne     .yes
..@tab_stop.group:
        push    ebx
        push    ecx
        push    edx
        push    esi
        mov     ebx, edi
        xor     edx, edx                ; EDX -> первый доступный в группе
        mov     esi, ui_elems
        mov     ecx, UI_MAX
.scan:
        call    same_group
        jne     .next
        test    dword [esi + uie.flags], UIE_DISABLED
        jnz     .next
        cmp     dword [esi + uie.value], 0
        jne     .other                  ; выбран другой — Tab идёт к нему
        test    edx, edx
        jnz     .next
        mov     edx, esi
.next:
        add     esi, uie_size
        loop    .scan
        cmp     edx, edi                ; никто не выбран: этот — первый?
        pop     esi
        pop     edx
        pop     ecx
        pop     ebx
        je      .yes
        stc
        jmp     .done
.other:
        pop     esi
        pop     edx
        pop     ecx
        pop     ebx
        stc
        jmp     .done
.yes:
        clc
.done:
        pop     eax
        ret

; next_focus: ESI -> uiw, EDX = 1 / −1 -> EAX = номер следующего
; (предыдущего) элемента окна, на котором останавливается Tab; по кругу.
; Фокуса нет — первый (последний). 0 — таких элементов нет
next_focus:
        push    ecx
        push    edi
        mov     eax, [esi + uiw.focus]  ; место = номер − 1; нет фокуса —
        dec     eax                     ; начинаем «до первого» / «за
        jns     .start                  ; последним»
        mov     eax, UI_MAX
        cmp     edx, 1
        jne     .start
        mov     eax, -1
.start:
        mov     ecx, UI_MAX
.step:
        add     eax, edx
        jns     .not_neg
        add     eax, UI_MAX
.not_neg:
        cmp     eax, UI_MAX
        jb      .in_range
        sub     eax, UI_MAX
.in_range:
        imul    edi, eax, uie_size
        add     edi, ui_elems
        push    eax
        mov     eax, [esi + uiw.win]
        cmp     [edi + uie.win], eax
        jne     .no
        call    tab_stop
        jc      .no
        pop     eax
        inc     eax                     ; номер = место + 1
        jmp     .done
.no:
        pop     eax
        loop    .step
        xor     eax, eax
.done:
        pop     edi
        pop     ecx
        ret

; set_focus: ESI -> uiw, EAX = номер — фокус ему; прежний, новый и кнопку
; по умолчанию (её рамка зависит от фокуса) перерисовать
set_focus:
        call    caret_reset             ; новому полю — курсор сразу виден
        push    eax
        push    edx
        mov     edx, [esi + uiw.focus]
        mov     [esi + uiw.focus], eax
        cmp     edx, eax
        je      .same
        xchg    eax, edx
        call    draw_id                 ; прежний — без рамки фокуса
        xchg    eax, edx
        call    draw_id
        mov     eax, [esi + uiw.default]
        cmp     eax, edx
        je      .same
        call    draw_id
.same:
        pop     edx
        pop     eax
        ret

; free_elem: EAX = номер — освободить место; фокус, захват, кнопку по
; умолчанию, строки списка — сбросить. Окно без элементов — убрать из
; списка окон
free_elem:
        pushad
        call    elem_ptr
        jc      .done
        mov     edx, eax
        cmp     [ui_capture], eax
        jne     .no_capture
        mov     dword [ui_capture], 0
.no_capture:
        call    combo_is_open           ; окно строк этого — закрыть
        jne     .no_popup
        call    combo_close
.no_popup:
        cmp     [ui_menu_bar], eax      ; полоса меню (шаг 26) — выключить
        jne     .no_menu
        call    menu_end
.no_menu:
        call    list_free_items         ; строки (у списка и выпадающего)

        mov     ebx, [edi + uie.win]
        mov     dword [edi + uie.type], 0
        mov     dword [edi + uie.win], 0
        call    win_find                ; ESI -> uiw
        jc      .done
        cmp     [esi + uiw.default], edx
        jne     .not_default
        mov     dword [esi + uiw.default], 0
.not_default:
        cmp     [esi + uiw.focus], edx
        jne     .gc
        mov     dword [esi + uiw.focus], 0
        mov     edx, 1                  ; фокус — следующему
        call    next_focus
        mov     [esi + uiw.focus], eax
        call    draw_id
.gc:
        ; остались ли у окна элементы?
        mov     edi, ui_elems
        mov     ecx, UI_MAX
.any:
        cmp     dword [edi + uie.type], 0
        je      .skip
        cmp     [edi + uie.win], ebx
        je      .done
.skip:
        add     edi, uie_size
        loop    .any
        mov     dword [esi + uiw.win], 0
.done:
        popad
        ret

; elem_ptr: EAX = номер -> EDI -> элемент; CF = 1 — нет такого
elem_ptr:
        push    eax
        dec     eax
        cmp     eax, UI_MAX
        jae     .bad
        imul    edi, eax, uie_size
        add     edi, ui_elems
        cmp     dword [edi + uie.type], 0
        je      .bad
        pop     eax
        clc
        ret
.bad:
        pop     eax
        stc
        ret

; elem_id: EDI -> элемент -> EAX = номер
elem_id:
        push    edx
        push    ecx
        mov     eax, edi
        sub     eax, ui_elems
        xor     edx, edx
        mov     ecx, uie_size
        div     ecx
        inc     eax
        pop     ecx
        pop     edx
        ret

; win_find: EBX = id окна -> ESI -> uiw; CF = 1 — у окна нет элементов
win_find:
        push    ecx
        test    ebx, ebx                ; окно 0 — свободное место, не окно
        jz      .none
        mov     esi, ui_wins
        mov     ecx, UI_MAX_WIN
.next:
        cmp     [esi + uiw.win], ebx
        je      .found
        add     esi, uiw_size
        loop    .next
.none:
        pop     ecx
        stc
        ret
.found:
        pop     ecx
        clc
        ret

; win_find_or_add: EBX = id окна -> ESI -> uiw (новая — пустая, окно
; неактивно до WE_FOCUS); CF = 1 — мест нет
win_find_or_add:
        call    win_find
        jnc     .done
        push    ecx
        mov     esi, ui_wins
        mov     ecx, UI_MAX_WIN
.free:
        cmp     dword [esi + uiw.win], 0
        je      .take
        add     esi, uiw_size
        loop    .free
        pop     ecx
        stc
        ret
.take:
        mov     [esi + uiw.win], ebx
        mov     dword [esi + uiw.focus], 0
        mov     dword [esi + uiw.active], 0
        mov     dword [esi + uiw.default], 0
        pop     ecx
        clc
.done:
        ret

; norm_value: EAX -> 0 или 1
norm_value:
        neg     eax
        sbb     eax, eax
        neg     eax
        ret

; copy_text: ESI -> текст (0 — пусто), EDI -> элемент — текст элемента;
; у поля ввода — длина, курсор в конец, сдвиг 0
copy_text:
        pushad
        mov     ebx, edi
        lea     edi, [ebx + uie.text]
        mov     ecx, UI_TEXT_MAX
        call    copy_str
        cmp     dword [ebx + uie.type], UI_EDIT
        jne     .done
        mov     [ebx + uie.count], eax
        mov     [ebx + uie.caret], eax
        mov     dword [ebx + uie.scroll], 0
.done:
        popad
        ret

; copy_str: ESI -> строка UTF-8 (0 — пусто), EDI -> буфер, ECX = размер
; буфера с нулём (≥ 1) -> EAX = длина скопированного. Не влезает —
; обрезается по границе символа: недописанный символ в конце убирается
copy_str:
        push    ebx
        push    ecx
        push    edx
        push    esi
        push    edi
        mov     ebx, edi                ; EBX -> начало буфера
        dec     ecx                     ; место под нуль
        jz      .end
        test    esi, esi
        jz      .end
.copy:
        lodsb
        test    al, al
        jz      .end
        stosb
        loop    .copy
        cmp     byte [esi], 0           ; влезло ровно — не обрезано
        je      .end
..@copy_str.utf8:
        ; Обрезано: назад по байтам продолжения (10xxxxxx) до начала
        ; символа; по нему — сколько байт должно быть
        mov     edx, edi
.back:
        cmp     edx, ebx
        je      .cut                    ; одни продолжения — убрать всё
        mov     al, [edx - 1]
        and     al, 0xC0
        cmp     al, 0x80
        jne     .lead
        dec     edx
        jmp     .back
.lead:
        dec     edx                     ; EDX -> начальный байт символа
        mov     al, [edx]
        cmp     al, 0xC0
        jb      .end                    ; ASCII — хвост цел
        mov     ecx, 2                  ; 110xxxxx — 2 байта, 1110xxxx — 3,
        cmp     al, 0xE0                ; 11110xxx — 4
        jb      .need
        inc     ecx
        cmp     al, 0xF0
        jb      .need
        inc     ecx
.need:
        mov     eax, edi
        sub     eax, edx                ; сколько байт символа влезло
        cmp     eax, ecx
        jae     .end
.cut:
        mov     edi, edx                ; не целиком — убрать символ
.end:
        mov     byte [edi], 0
        mov     eax, edi
        sub     eax, ebx
        pop     edi
        pop     esi
        pop     edx
        pop     ecx
        pop     ebx
        ret

; str_len: ESI -> строка -> EAX = длина
str_len:
        xor     eax, eax
.next:
        cmp     byte [esi + eax], 0
        je      .done
        inc     eax
        jmp     .next
.done:
        ret

%include "draw.inc.asm"

; ============================================================================
;  Данные — по ULIB_DATA, свои у каждого процесса
; ============================================================================
        section .bss
ulib_bss_start:
        alignb  4
ui_elems        resb UI_MAX * uie_size
ui_wins         resb UI_MAX_WIN * uiw_size
ui_items        resb UI_ITEMS * uii_size ; строки всех списков
ui_capture      resd 1                  ; номер элемента, который держат мышью
ui_dwin         resd 1                  ; окно для d_*
ui_dfocus       resd 1                  ; рисуемый элемент — в фокусе
ui_dres         resd 1                  ; результат последней команды d_*
ui_ddis         resd 1                  ; рисуемый элемент недоступен
ui_dframe       resd 1                  ; кнопке — чёрная рамка
ui_dtext        resd 1                  ; строка списка / x курсора поля
ui_sb           resb sb_size            ; полоса прокрутки (sb_load)
ui_cap_part     resd 1                  ; держат часть полосы (SB_*), 0 — нет
ui_cap_hot      resd 1                  ; ... и указатель над ней
ui_cap_off      resd 1                  ; ползунок: где за него взялись
ui_pop          resd 1                  ; id окна строк выпадающего (0 — нет)
ui_pop_elem     resd 1                  ; чьё оно
ui_pop_rows     resd 1                  ; строк в окне
ui_pop_h        resd 1                  ; высота окна
ui_pop_top      resd 1                  ; первая видимая строка
ui_pop_hot      resd 1                  ; подсвеченная строка
ui_pop_cap      resd 1                  ; держат полосу окна строк
ui_just_closed  resd 1                  ; закрыли окно строк щелчком мимо
ui_prev_closed  resd 1                  ; ... (для следующего события)
ui_pop_kind     resd 1                  ; POP_COMBO / POP_MENU (шаг 26)
ui_closed_title resd 1                  ; меню: какое закрыли щелчком
ui_menu_bar     resd 1                  ; полоса меню включена / меню открыто
ui_menu_title   resd 1                  ; её заголовок
ui_menu_str     resd 1                  ; -> пункты открытого меню
ui_menu_owner   resd 1                  ; окно, которому меню
ui_menu_hot     resd 1                  ; подсвеченный пункт (−1 — нет)
ui_menu_w       resd 1                  ; размер окна меню
ui_menu_h       resd 1
ui_alt_alone    resd 1                  ; Alt нажат, других клавиш не было
ui_caret_off    resd 1                  ; курсор поля погашен (мигание)
ui_timer_force  resd 1                  ; задать таймер заново
ui_rep_fast     resd 1                  ; автоповтор уже идёт: шаг быстрый
ui_cap_x        resd 1                  ; последнее место указателя
ui_cap_y        resd 1
; диалог файла (ulib/filedlg.inc.asm)
fd_buf          resd 1
fd_size         resd 1
fd_mode         resd 1
fd_title        resd 1
fd_name_ptr     resd 1
fd_win          resd 1
fd_label        resd 1
fd_list         resd 1
fd_edit         resd 1
fd_ok           resd 1
fd_cancel       resd 1
fd_n            resd 1
fd_result       resd 1
fd_index        resd FD_ROWS            ; строка списка -> номер в каталоге
fd_desc         resb uidesc_size
fd_ev           resb wevent_size
fd_dirent       resb dirent_size
fd_dir          resb FD_PATH
fd_path         resb FD_PATH
fd_name         resb UI_TEXT_MAX
fd_tmp          resb UI_ITEM_MAX
ui_wd           resb wdraw_size
ui_tmp          resb UI_TEXT_MAX        ; начало текста поля (ширина до курсора)
ui_img          resb ROUND * ROUND      ; картинка переключателя
ulib_bss_end:
