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
ULIB_VERSION    equ 4   ; 1 — шаг 23; 2 — шаг 24: поле, список, переключатели,
                        ; недоступные элементы, кнопка по умолчанию; 3 — шаг
                        ; 25: полоса прокрутки, выпадающий список; 4 — шаг 26:
                        ; мигающий курсор, автоповтор, меню, диалог файла

struc ulib_header
.magic      resd 1      ; 'ULIB'
.version    resd 1      ; ULIB_VERSION
.count      resd 1      ; функций в таблице (по нему видно, какие есть)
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
; --- шаг 24 ---
UI_FN_ENABLE    equ 9   ; EAX = номер, EDX = 1 / 0 — доступен / недоступен
UI_FN_SET_DEFAULT equ 10 ; EAX = номер кнопки -> кнопка по умолчанию окна
UI_FN_GET_TEXT  equ 11  ; EAX = номер, EDI -> буфер, ECX = размер -> EAX = длина
UI_FN_LIST_ADD  equ 12  ; EAX = номер списка, ESI -> строка -> EAX = номер строки
UI_FN_LIST_CLEAR equ 13 ; EAX = номер списка -> строк нет
UI_FN_LIST_TEXT equ 14  ; EAX = список, EDX = строка, EDI -> буфер, ECX = размер
; --- шаг 25 ---
UI_FN_SET_RANGE equ 15  ; EAX = полоса, EDX = наибольшее значение, ECX = страница
; --- шаг 26 ---
UI_FN_MENU_POPUP equ 16 ; EBX = окно, EAX = x, EDX = y, ESI -> строки меню
UI_FN_FILE_DIALOG equ 17 ; ESI -> заголовок, EDI -> путь, ECX = размер,
                        ; EDX = UI_FILE_OPEN / UI_FILE_SAVE -> EAX = 1 / 0
UI_FN_COUNT     equ 18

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
ui_enable       equ ULIB_BASE + ulib_header.table + UI_FN_ENABLE * 4
ui_set_default  equ ULIB_BASE + ulib_header.table + UI_FN_SET_DEFAULT * 4
ui_get_text     equ ULIB_BASE + ulib_header.table + UI_FN_GET_TEXT * 4
ui_list_add     equ ULIB_BASE + ulib_header.table + UI_FN_LIST_ADD * 4
ui_list_clear   equ ULIB_BASE + ulib_header.table + UI_FN_LIST_CLEAR * 4
ui_list_text    equ ULIB_BASE + ulib_header.table + UI_FN_LIST_TEXT * 4
ui_set_range    equ ULIB_BASE + ulib_header.table + UI_FN_SET_RANGE * 4
ui_menu_popup   equ ULIB_BASE + ulib_header.table + UI_FN_MENU_POPUP * 4
ui_file_dialog  equ ULIB_BASE + ulib_header.table + UI_FN_FILE_DIALOG * 4

; --- Элементы ----------------------------------------------------------------
UI_BUTTON       equ 1   ; кнопка: WE_COMMAND
UI_LABEL        equ 2   ; надпись: событий нет, фокуса нет
UI_CHECKBOX     equ 3   ; флажок: WE_CHANGED, значение 0 / 1
UI_EDIT         equ 4   ; поле ввода (шаг 24): WE_CHANGED на каждую правку,
                        ; значение — длина текста в байтах
UI_LIST         equ 5   ; список (шаг 24): WE_CHANGED — выбрана строка,
                        ; WE_COMMAND — двойной щелчок; значение — номер строки
UI_RADIO        equ 6   ; переключатель (шаг 24): в группе выбран один;
                        ; значение 0 / 1
UI_SCROLL       equ 7   ; полоса прокрутки (шаг 25): высота > ширины —
                        ; вертикальная; значение 0..наибольшее (ui_set_range),
                        ; WE_CHANGED при каждом сдвиге
UI_COMBO        equ 8   ; выпадающий список (шаг 25): строки — ui_list_add;
                        ; WE_CHANGED — выбрана строка; значение — её номер
UI_MENU         equ 9   ; полоса меню (шаг 26): uidesc.text -> описание меню
                        ; (строка должна жить, пока жив элемент); выбран
                        ; пункт — WE_COMMAND, data = номер команды
UI_TYPES        equ 10

; Описание меню: меню подряд, каждое — строка с нулём, в конце пустая:
;     db 'Файл|Открыть...=1|Сохранить=2|-|Выход=9', 0
;     db 'Справка|О программе=20', 0, 0
; до первой | — заголовок; дальше пункты «текст=номер», «-» — черта.
; Контекстное меню (ui_menu_popup) — одни пункты: 'Копировать=1|Вставить=2'

UI_TIMER        equ 7   ; таймер окна, который занимает библиотека (шаг 26)
UI_FILE_OPEN    equ 0   ; ui_file_dialog: открыть
UI_FILE_SAVE    equ 1   ;                 сохранить

UI_MAX          equ 32  ; элементов в процессе
UI_TEXT_MAX     equ 64  ; байт текста с нулём (UTF-8); у поля ввода — 63 байта
UI_ITEMS        equ 128 ; строк во всех списках процесса
UI_ITEM_MAX     equ 40  ; байт строки списка с нулём
UI_NONE         equ -1  ; у списка: ни одна строка не выбрана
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
.value      resd 1      ; флажок: 0 / 1; список, выпадающий: выбранная строка
                        ; (UI_NONE); переключатель: UI_GROUP(n) | 0 или 1;
                        ; полоса: начальное значение
endstruc

; Переключатели с одинаковым номером группы в одном окне — одна группа:
; UI_NEW UI_RADIO, x, y, w, h, текст, UI_GROUP(1) | 1   ; выбран
%define UI_GROUP(n) ((n) << 8)

; --- События, которые создаёт библиотека -------------------------------------
; Поля — как у wevent: .type, .win; .x — номер элемента, .y — чем
; (UI_BY_*); .data — значение (флажок — новое)
WE_COMMAND      equ 32  ; кнопку нажали (мышью или клавишей)
WE_CHANGED      equ 33  ; флажок переключили; data = новое значение
wevent.elem     equ wevent.x
wevent.how      equ wevent.y

UI_BY_MOUSE     equ 0
UI_BY_KEY       equ 1
