; ============================================================================
;  AsmOS
;  include/ui.inc.asm — библиотека USER: элементы интерфейса (шаг 23)
;
;  Библиотека живёт в каждом процессе по адресу ULIB_BASE (код, общий) и
;  ULIB_DATA (данные, свои). Функции вызываются через таблицу адресов в
;  её заголовке — как через таблицу импорта:
;
;      mov     esi, button             ; -> uidesc
;      call    [ui_create]             ; EAX = номер элемента (> 0)
;      ...
;      call    win_wait                ; событие — в wev
;      mov     esi, wev
;      call    [ui_event]              ; библиотека смотрит событие первой
;      test    eax, eax
;      jz      .loop                   ; 0 — событие было для неё
;      cmp     dword [wev + wevent.type], WE_COMMAND
;      ...
;
;  Соглашение: регистры сохраняются, кроме EAX (результат; < 0 — минус
;  код ошибки E_*). Справка — doc/23_controls.md.
; ============================================================================

; --- Образ библиотеки --------------------------------------------------------
ULIB_MAGIC      equ 'ULIB'
ULIB_VERSION    equ 1

struc ulib_header
.magic      resd 1      ; 'ULIB'
.version    resd 1      ; ULIB_VERSION
.count      resd 1      ; функций в таблице
.data_size  resd 1      ; байт данных по ULIB_DATA (ядро отображает обнулёнными)
.table      resd 0      ; таблица адресов функций (UI_FN_*)
endstruc

; Номера функций — места в таблице. Номер не меняется никогда: новые
; функции — только в конец (иначе старые программы позовут не то)
UI_FN_CREATE    equ 0   ; ESI -> uidesc -> EAX = номер элемента
UI_FN_DESTROY   equ 1   ; EAX = номер -> 0
UI_FN_EVENT     equ 2   ; ESI -> wevent -> EAX = 1 — событие программе, 0 — нет
UI_FN_PAINT     equ 3   ; EBX = окно -> нарисовать его элементы заново
UI_FN_GET       equ 4   ; EAX = номер -> EAX = значение (флажок: 0 / 1)
UI_FN_SET       equ 5   ; EAX = номер, EDX = значение
UI_FN_SET_TEXT  equ 6   ; EAX = номер, ESI -> текст
UI_FN_FOCUS     equ 7   ; EAX = номер -> фокус клавиатуры ему
UI_FN_DESTROY_WIN equ 8 ; EBX = окно -> убрать все его элементы
UI_FN_COUNT     equ 9

; Адреса ячеек таблицы: call [ui_create]
ui_create       equ ULIB_BASE + ulib_header.table + UI_FN_CREATE * 4
ui_destroy      equ ULIB_BASE + ulib_header.table + UI_FN_DESTROY * 4
ui_event        equ ULIB_BASE + ulib_header.table + UI_FN_EVENT * 4
ui_paint        equ ULIB_BASE + ulib_header.table + UI_FN_PAINT * 4
ui_get          equ ULIB_BASE + ulib_header.table + UI_FN_GET * 4
ui_set          equ ULIB_BASE + ulib_header.table + UI_FN_SET * 4
ui_set_text     equ ULIB_BASE + ulib_header.table + UI_FN_SET_TEXT * 4
ui_focus        equ ULIB_BASE + ulib_header.table + UI_FN_FOCUS * 4
ui_destroy_win  equ ULIB_BASE + ulib_header.table + UI_FN_DESTROY_WIN * 4

; --- Элементы ----------------------------------------------------------------
UI_BUTTON       equ 1   ; кнопка: WE_COMMAND
UI_LABEL        equ 2   ; надпись: событий нет, фокуса нет
UI_CHECKBOX     equ 3   ; флажок: WE_CHANGED, значение 0 / 1
UI_TYPES        equ 4

UI_MAX          equ 32  ; элементов в процессе
UI_TEXT_MAX     equ 48  ; байт текста с нулём (UTF-8)
UI_FACE         equ 7   ; цвет фона под элементами (серый, как в Windows 98)

; Описание нового элемента для ui_create (координаты — в рабочей области)
struc uidesc
.type       resd 1      ; UI_*
.win        resd 1      ; id окна
.x          resd 1
.y          resd 1
.w          resd 1
.h          resd 1
.text       resd 1      ; -> текст UTF-8 (0 — без текста)
.value      resd 1      ; флажок: начальное значение
endstruc

; --- События, которые создаёт библиотека -------------------------------------
; Поля — как у wevent: .type, .win; .x — номер элемента, .y — чем
; (UI_BY_*); .data — значение (флажок — новое)
WE_COMMAND      equ 32  ; кнопку нажали (мышью или клавишей)
WE_CHANGED      equ 33  ; флажок переключили; data = новое значение
wevent.elem     equ wevent.x
wevent.how      equ wevent.y

UI_BY_MOUSE     equ 0
UI_BY_KEY       equ 1
