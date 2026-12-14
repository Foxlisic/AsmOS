/* AsmOS libc — asmoswin.h: окна, рисование, события для программ на Си
 * (шаг 33). Копия того, что в include/syscall.inc.asm и include/keys.inc.asm
 * (там главное), и обёртки над SYS_WIN_*. Справка — doc/aicode.md, раздел 5,
 * и doc/events.md. Окна есть, только пока работает рабочий стол (wm). */
#ifndef _ASMOSWIN_H
#define _ASMOSWIN_H
#include <asmos.h>

/* --- Рисование: команда SYS_WIN_DRAW ------------------------------------ */
struct wdraw {
    int op, x, y, w, h, color, color2;
    const void *ptr;
};

#define WD_FILL         0       /* прямоугольник x, y, w, h */
#define WD_FRAME        1       /* рамка в точку */
#define WD_LINE         2       /* отрезок (x, y) — (w, h) */
#define WD_PIXEL        3
#define WD_TEXT         4       /* ASCIIZ шрифтом 8 × 16: color, фон color2 */
#define WD_BLIT         5       /* w × h байт, строка за строкой */
#define WD_PTEXT        6       /* UTF-8 пропорциональным шрифтом -> ширина */
#define WD_PTEXT_W      7       /* только ширина */
#define WD_BEVEL        8       /* объёмная рамка: color = WB_* */
#define WD_FOCUS        9       /* пунктир фокуса */
#define WD_CLIP         10      /* отсечение для всех следующих команд */
#define WD_DITHER       11      /* клетка: color / color2 */
#define WD_PTEXT_H      11      /* высота строки пропорционального шрифта */
#define WD_TRANSPARENT  0xFF    /* фон текста: без фона */

#define WB_RAISED       0       /* виды WD_BEVEL */
#define WB_PRESSED      1
#define WB_SUNKEN       2
#define WB_WINDOW       3
#define WB_THIN         4

#define FONT_W          8       /* моноширинный шрифт WD_TEXT */
#define FONT_H          16

/* Цвета (VGA, 16) */
enum {
    C_BLACK, C_BLUE, C_GREEN, C_CYAN, C_RED, C_MAGENTA, C_BROWN, C_LGRAY,
    C_DGRAY, C_LBLUE, C_LGREEN, C_LCYAN, C_LRED, C_LMAGENTA, C_YELLOW, C_WHITE
};

/* --- События: SYS_WIN_EVENT --------------------------------------------- */
struct wevent {
    int type;
    int win;
    short x, y;                 /* мышь — в рабочей области; WE_RESIZE — размер;
                                   WE_COMMAND/WE_CHANGED — элемент, как */
    unsigned data;
};

#define WE_MOUSE_MOVE   1
#define WE_MOUSE_DOWN   2
#define WE_MOUSE_UP     3
#define WE_KEY          4
#define WE_CLOSE        5
#define WE_RESIZE       6
#define WE_FOCUS        7
#define WE_BLUR         8
#define WE_WHEEL        9
#define WE_MOUSE_ENTER  10
#define WE_MOUSE_LEAVE  11
#define WE_STATE        12      /* data = WS_* */
#define WE_LOST         13
#define WE_POPUP_END    14
#define WE_TIMER        15      /* data = номер таймера (7 — у USER) */

#define WS_MIN          1
#define WS_MAX          2

/* Мышь: байты data */
#define WEV_BUTTONS(e)  ((e)->data & 0xFF)
#define WEV_CLICKS(e)   (((e)->data >> 8) & 0xFF)
#define WEV_WHEEL(e)    ((signed char)((e)->data >> 8))
#define WEV_MODS(e)     (((e)->data >> 16) & 0xFF)
#define MB_LEFT         1
#define MB_RIGHT        2
#define MB_MIDDLE       4

/* Клавиша: data = символ | клавиша << 8 | модификаторы << 16 | отпущена */
#define KEV_CHAR(d)     ((d) & 0xFF)
#define KEV_KEY(d)      (((d) >> 8) & 0xFF)
#define KEV_MODS(d)     (((d) >> 16) & 0xFF)
#define KEV_RELEASED    0x80000000u

#define KMOD_SHIFT      0x01
#define KMOD_CTRL       0x02
#define KMOD_ALT        0x04
#define KMOD_CAPS       0x08
#define KMOD_NUM        0x10

#define KEY_EXT         0x80
#define KEY_ESC         0x01
#define KEY_BACKSPACE   0x0E
#define KEY_TAB         0x0F
#define KEY_ENTER       0x1C
#define KEY_A           0x1E
#define KEY_SPACE       0x39
#define KEY_F1          0x3B    /* ... KEY_F10 = 0x44 */
#define KEY_F11         0x57
#define KEY_F12         0x58
#define KEY_KP_ENTER    (KEY_EXT | 0x1C)
#define KEY_HOME        (KEY_EXT | 0x47)
#define KEY_UP          (KEY_EXT | 0x48)
#define KEY_PAGEUP      (KEY_EXT | 0x49)
#define KEY_LEFT        (KEY_EXT | 0x4B)
#define KEY_RIGHT       (KEY_EXT | 0x4D)
#define KEY_END         (KEY_EXT | 0x4F)
#define KEY_DOWN        (KEY_EXT | 0x50)
#define KEY_PAGEDOWN    (KEY_EXT | 0x51)
#define KEY_INSERT      (KEY_EXT | 0x52)
#define KEY_DELETE      (KEY_EXT | 0x53)

/* --- Вызовы ------------------------------------------------------------- */
#define WIN_MIN_W       64      /* рабочая область окна */
#define WIN_MIN_H       16
#define WIN_MAX_W       632
#define WIN_MAX_H       430

/* Окно: рабочая область w × h, на экране — с (x + 4, y + 22) -> id */
static inline int win_create(int x, int y, int w, int h, const char *title)
{
    return __asmos_call(SYS_WIN_CREATE, (x & 0xFFFF) | (y << 16),
                        (w & 0xFFFF) | (h << 16), (int)title);
}
static inline int win_destroy(int win) { return __asmos_call(SYS_WIN_DESTROY, win, 0, 0); }
static inline int win_draw(int win, const struct wdraw *d) { return __asmos_call(SYS_WIN_DRAW, win, (int)d, 0); }
/* Ждать событие окна win (0 — любого своего) до ms (-1 — всегда, 0 — нет):
 * 1 — есть (в *e), 0 — нет, < 0 — ошибка */
static inline int win_event(int win, struct wevent *e, int ms) { return __asmos_call(SYS_WIN_EVENT, win, (int)e, ms); }
static inline int win_timer(int win, int timer, int ms) { return __asmos_call(SYS_WIN_TIMER, win, timer, ms); }

static inline int wd_cmd(int win, int op, int x, int y, int w, int h, int c, int c2, const void *p)
{
    struct wdraw d;
    d.op = op; d.x = x; d.y = y; d.w = w; d.h = h; d.color = c; d.color2 = c2; d.ptr = p;
    return win_draw(win, &d);
}
static inline void wd_fill(int win, int x, int y, int w, int h, int c) { wd_cmd(win, WD_FILL, x, y, w, h, c, 0, 0); }
static inline void wd_frame(int win, int x, int y, int w, int h, int c) { wd_cmd(win, WD_FRAME, x, y, w, h, c, 0, 0); }
static inline void wd_line(int win, int x0, int y0, int x1, int y1, int c) { wd_cmd(win, WD_LINE, x0, y0, x1, y1, c, 0, 0); }
static inline void wd_text(int win, int x, int y, const char *s, int fg, int bg) { wd_cmd(win, WD_TEXT, x, y, 0, 0, fg, bg, s); }
static inline int wd_ptext(int win, int x, int y, const char *s, int fg, int bg) { return wd_cmd(win, WD_PTEXT, x, y, 0, 0, fg, bg, s); }
static inline int wd_ptext_w(int win, const char *s) { return wd_cmd(win, WD_PTEXT_W, 0, 0, 0, 0, 0, 0, s); }
static inline void wd_bevel(int win, int x, int y, int w, int h, int kind) { wd_cmd(win, WD_BEVEL, x, y, w, h, kind, 0, 0); }
static inline void wd_clip(int win, int x, int y, int w, int h) { wd_cmd(win, WD_CLIP, x, y, w, h, 0, 0, 0); }

#endif
