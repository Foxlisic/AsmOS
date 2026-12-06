; ============================================================================
;  AsmOS
;  include/keys.inc.asm — коды клавиш и формат события клавиатуры
;
;  Событие клавиатуры — двойное слово:
;
;    31      30..24     23..16        15..8          7..0
;   ┌────┬──────────┬────────────┬──────────────┬────────────┐
;   │ R  │    0     │модификаторы│  код клавиши │   символ   │
;   └────┴──────────┴────────────┴──────────────┴────────────┘
;
;    символ        ASCII (0 — у клавиши нет символа: стрелки, F1, Shift)
;    код клавиши   KEY_* — какая физическая клавиша
;    модификаторы  KMOD_* — состояние Shift, Ctrl, Alt и переключателей
;                  в момент события
;    R             1 — клавиша отпущена, 0 — нажата (или автоповтор)
;
;  Код клавиши — скан-код набора 1: для обычных клавиш он и есть код,
;  для клавиш с префиксом E0h (стрелки, правые Ctrl и Alt, блок
;  Insert..PgDn) — скан-код с установленным битом 7. Так коды не нужно
;  переводить по таблице, и они уникальны.
; ============================================================================

%ifndef KEYS_INC
%define KEYS_INC

; Поля события
KEV_CHAR_MASK   equ 0x000000FF
KEV_KEY_SHIFT   equ 8
KEV_MOD_SHIFT   equ 16
KEV_RELEASED    equ 0x80000000

; Модификаторы
KMOD_SHIFT      equ 0x01                ; любой Shift
KMOD_CTRL       equ 0x02                ; любой Ctrl
KMOD_ALT        equ 0x04                ; любой Alt
KMOD_CAPS       equ 0x08                ; Caps Lock включён
KMOD_NUM        equ 0x10                ; Num Lock включён
KMOD_SCROLL     equ 0x20                ; Scroll Lock включён

; Префикс E0h -> бит 7 кода клавиши
KEY_EXT         equ 0x80

; Коды клавиш (скан-коды набора 1)
KEY_ESC         equ 0x01
KEY_1           equ 0x02                ; ... KEY_0 = 0x0B
KEY_BACKSPACE   equ 0x0E
KEY_TAB         equ 0x0F
KEY_Q           equ 0x10
KEY_ENTER       equ 0x1C
KEY_LCTRL       equ 0x1D
KEY_A           equ 0x1E
KEY_LSHIFT      equ 0x2A
KEY_Z           equ 0x2C
KEY_RSHIFT      equ 0x36
KEY_KP_STAR     equ 0x37
KEY_LALT        equ 0x38
KEY_SPACE       equ 0x39
KEY_CAPSLOCK    equ 0x3A
KEY_F1          equ 0x3B                ; ... KEY_F10 = 0x44
KEY_NUMLOCK     equ 0x45
KEY_SCROLLLOCK  equ 0x46
KEY_KP7         equ 0x47                ; цифровой блок: 47h..53h
KEY_KP8         equ 0x48
KEY_KP9         equ 0x49
KEY_KP_MINUS    equ 0x4A
KEY_KP4         equ 0x4B
KEY_KP5         equ 0x4C
KEY_KP6         equ 0x4D
KEY_KP_PLUS     equ 0x4E
KEY_KP1         equ 0x4F
KEY_KP2         equ 0x50
KEY_KP3         equ 0x51
KEY_KP0         equ 0x52
KEY_KP_DOT      equ 0x53
KEY_F11         equ 0x57
KEY_F12         equ 0x58

KEY_KP_ENTER    equ KEY_EXT | 0x1C
KEY_RCTRL       equ KEY_EXT | 0x1D
KEY_KP_SLASH    equ KEY_EXT | 0x35
KEY_RALT        equ KEY_EXT | 0x38
KEY_HOME        equ KEY_EXT | 0x47
KEY_UP          equ KEY_EXT | 0x48
KEY_PAGEUP      equ KEY_EXT | 0x49
KEY_LEFT        equ KEY_EXT | 0x4B
KEY_RIGHT       equ KEY_EXT | 0x4D
KEY_END         equ KEY_EXT | 0x4F
KEY_DOWN        equ KEY_EXT | 0x50
KEY_PAGEDOWN    equ KEY_EXT | 0x51
KEY_INSERT      equ KEY_EXT | 0x52
KEY_DELETE      equ KEY_EXT | 0x53
KEY_LWIN        equ KEY_EXT | 0x5B
KEY_RWIN        equ KEY_EXT | 0x5C
KEY_MENU        equ KEY_EXT | 0x5D
KEY_PAUSE       equ KEY_EXT | 0x45      ; у Pause своя последовательность E1h

%endif
