/* AsmOS Basic — basic.c: IDE (шаг 33, первый каркас).
 *
 * Окно с полосой меню, полем текста программы (моноширинный шрифт 8 × 16,
 * подсветка синтаксиса, синий фон — как в QBasic), полосой прокрутки и
 * строкой состояния. Файлы .BAS — открыть, сохранить, сохранить как
 * (диалог библиотеки USER). Окно можно растягивать, разворачивать и
 * сворачивать. Интерпретатора пока нет.
 *
 *   > run basic                (или «Basic» в меню «Пуск»)
 *   > run basic /BAS/DEMO.BAS
 *
 * Собирается и gcc на хосте (/BIN/BASIC.EXE), и TCC внутри AsmOS:
 *   > cd /SRC/BASIC
 *   > run tcc -o basic.exe basic.c edit.c hilite.c
 *
 * Клавиши: стрелки, Home/End, PgUp/PgDn, Ctrl+Home/End, Insert (вставка /
 * замена), Delete, Backspace, Enter (с отступом), Tab, Ctrl+N/O/S. Уходя со
 * строки, ключевые слова становятся заглавными (как в QBasic). */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <asmosui.h>
#include "edit.h"
#include "hilite.h"

#define TITLE       "AsmOS Basic"
#define MARGIN      2                   /* слева от текста, точек */
#define STATUS_H    18
#define SB_W        16
#define BG          C_BLUE
#define PATH_MAX_   256

/* Коды клавиш букв для Ctrl+буква (набор 1) */
#define KEY_N_      0x31
#define KEY_O_      0x18
#define KEY_S_      0x1F

/* Команды меню */
enum { CMD_NEW = 1, CMD_OPEN, CMD_SAVE, CMD_SAVE_AS, CMD_EXIT = 9, CMD_ABOUT = 20 };

static const char menu_text[] =
    "Файл|Новая  Ctrl+N=1|Открыть...  Ctrl+O=2|Сохранить  Ctrl+S=3|"
        "Сохранить как...=4|-|Выход=9\0"
    "Справка|О программе=20\0";

/* Цвет класса подсветки (hilite.h) на синем фоне */
static const unsigned char hl_color[HL_COUNT] = {
    C_LGRAY,                            /* HL_TEXT */
    C_WHITE,                            /* HL_KEYWORD */
    C_LCYAN,                            /* HL_NUMBER */
    C_YELLOW,                           /* HL_STRING */
    C_LGREEN,                           /* HL_COMMENT */
    C_LGRAY,                            /* HL_OPERATOR */
    C_LMAGENTA                          /* HL_LABEL */
};

static Editor ed;
static int win, menu = -1, sbar = -1;
static int W = 600, H = 400;            /* рабочая область окна */
static int rows, cols, text_w;          /* поле текста */
static int minimized, focused = 1, caret_on = 1;
static int sb_max = -1, sb_val = -1;    /* что сейчас у полосы прокрутки */
static char path[PATH_MAX_];            /* файл программы ("" — без имени) */
static char message[80];                /* сообщение в строке состояния */
static unsigned char *cls;              /* классы знаков строки */
static int cls_cap;

/* ------------------------------------------------------------------------ */
/* Рисование                                                                 */
/* ------------------------------------------------------------------------ */

static void layout(void)
{
    text_w = W - SB_W;
    rows = (H - UI_MENU_H - STATUS_H) / FONT_H;
    cols = (text_w - MARGIN) / FONT_W;
    if (rows < 1)
        rows = 1;
    if (cols < 1)
        cols = 1;
}

static void draw_caret(int py)
{
    int x = MARGIN + (ed.cx - ed.left) * FONT_W;
    if (ed.cx < ed.left || ed.cx >= ed.left + cols)
        return;
    if (ed.insert) {
        wd_fill(win, x, py + FONT_H - 2, FONT_W, 2, C_WHITE);
    } else {                            /* замена — блок с буквой внутри */
        char ch[2];
        ch[0] = ed.cx < ed_len(&ed, ed.cy) ? ed.line[ed.cy][ed.cx] : ' ';
        ch[1] = 0;
        wd_fill(win, x, py, FONT_W, FONT_H, C_LGRAY);
        wd_text(win, x, py, ch, BG, WD_TRANSPARENT);
    }
}

/* Строка текста y (за концом текста — пустая) на своём месте поля */
static void draw_line(int y)
{
    int row = y - ed.top, py, len, i, end;
    char seg[256];
    if (row < 0 || row >= rows || minimized)
        return;
    py = UI_MENU_H + row * FONT_H;
    wd_fill(win, 0, py, text_w, FONT_H, BG);
    if (y < ed.n) {
        const char *s = ed.line[y];
        len = (int)strlen(s);
        if (len > cls_cap) {
            cls_cap = len + 64;
            cls = realloc(cls, cls_cap);
        }
        hl_line(s, len, cls);
        i = ed.left;
        end = len < ed.left + cols ? len : ed.left + cols;
        while (i < end) {               /* участки одного цвета — одной командой */
            int c = cls[i], j = i, n;
            while (j < end && cls[j] == c && j - i < (int)sizeof seg - 1)
                j++;
            n = j - i;
            memcpy(seg, s + i, n);
            seg[n] = 0;
            wd_text(win, MARGIN + (i - ed.left) * FONT_W, py, seg, hl_color[c], WD_TRANSPARENT);
            i = j;
        }
    }
    if (y == ed.cy && caret_on && focused)
        draw_caret(py);
}

static void draw_text(void)
{
    int y, gap;
    if (minimized)
        return;
    for (y = ed.top; y < ed.top + rows; y++)
        draw_line(y);
    gap = H - STATUS_H - (UI_MENU_H + rows * FONT_H);
    if (gap > 0)
        wd_fill(win, 0, UI_MENU_H + rows * FONT_H, text_w, gap, BG);
}

static const char *base_name(const char *p)
{
    const char *b = p, *s;
    for (s = p; *s; s++)
        if (*s == '/' || *s == '\\')
            b = s + 1;
    return b;
}

static void draw_status(void)
{
    int sy = H - STATUS_H, w;
    char left[PATH_MAX_ + 16], right[64];
    if (minimized)
        return;
    wd_fill(win, 0, sy, W, STATUS_H, UI_FACE);
    wd_bevel(win, 2, sy + 2, W - 4, STATUS_H - 3, WB_THIN);
    if (message[0])
        snprintf(left, sizeof left, "%s", message);
    else
        snprintf(left, sizeof left, "%s%s", path[0] ? base_name(path) : "Без имени",
                 ed.modified ? " *" : "");
    snprintf(right, sizeof right, "Стр %d  Поз %d  %s", ed.cy + 1, ed.cx + 1,
             ed.insert ? "ВСТ" : "ЗАМ");
    w = wd_ptext_w(win, right);
    wd_ptext(win, 6, sy + 4, left, C_BLACK, WD_TRANSPARENT);
    wd_ptext(win, W - 8 - w, sy + 4, right, C_BLACK, WD_TRANSPARENT);
}

static void update_scrollbar(void)
{
    int max = ed.n - rows;
    if (max < 0)
        max = 0;
    if (max != sb_max) {
        ui_set_range(sbar, max, rows);
        sb_max = max;
        sb_val = -1;
    }
    if (ed.top != sb_val) {
        ui_set(sbar, ed.top < max ? ed.top : max);
        sb_val = ed.top;
    }
}

/* Меню и полоса прокрутки: у элементов USER нет «сдвинуть», поэтому при
 * новом размере окна они создаются заново */
static void create_controls(void)
{
    if (menu >= 0)
        ui_destroy(menu);
    if (sbar >= 0)
        ui_destroy(sbar);
    menu = ui_new(UI_MENU, win, 0, 0, W, UI_MENU_H, menu_text, 0);
    sbar = ui_new(UI_SCROLL, win, text_w, UI_MENU_H, SB_W, H - UI_MENU_H - STATUS_H, 0, 0);
    sb_max = sb_val = -1;
}

static void redraw_all(void)
{
    if (minimized)
        return;
    draw_text();
    draw_status();
    update_scrollbar();
    ui_paint(win);
}

static void say(const char *fmt, const char *arg)
{
    snprintf(message, sizeof message, fmt, arg);
    draw_status();
}

/* ------------------------------------------------------------------------ */
/* Окно-вопрос (модальное): 1 — да, 0 — нет, -1 — отмена                    */
/* ------------------------------------------------------------------------ */

static int ask(const char *line1, const char *line2, int yes_no_cancel)
{
    int dw = 300, dh = line2 ? 112 : 96, d, b_yes, b_no = -100, b_cancel = -100, r = -1;
    struct wevent e;
    d = win_create((640 - 8 - dw) / 2, (456 - 26 - dh) / 2, dw, dh, TITLE);
    if (d < 0)
        return -1;
    wd_fill(d, 0, 0, dw, dh, UI_FACE);
    ui_new(UI_LABEL, d, 16, 14, dw - 32, 16, line1, 0);
    if (line2)
        ui_new(UI_LABEL, d, 16, 32, dw - 32, 16, line2, 0);
    if (yes_no_cancel) {
        b_yes = ui_new(UI_BUTTON, d, 24, dh - 38, 75, 23, "Да", 0);
        b_no = ui_new(UI_BUTTON, d, 112, dh - 38, 75, 23, "Нет", 0);
        b_cancel = ui_new(UI_BUTTON, d, 200, dh - 38, 75, 23, "Отмена", 0);
    } else {
        b_yes = ui_new(UI_BUTTON, d, (dw - 75) / 2, dh - 38, 75, 23, "OK", 0);
    }
    ui_set_default(b_yes);
    ui_focus(b_yes);
    ui_paint(d);
    for (;;) {
        if (win_event(d, &e, -1) <= 0 || !ui_event(&e))
            continue;
        if (e.type == WE_COMMAND) {
            if (e.x == b_yes) { r = 1; break; }
            if (e.x == b_no) { r = 0; break; }
            if (e.x == b_cancel) { r = -1; break; }
        } else if (e.type == WE_CLOSE) {
            r = yes_no_cancel ? -1 : 1;
            break;
        } else if (e.type == WE_KEY && !(e.data & KEV_RELEASED) && KEV_KEY(e.data) == KEY_ESC) {
            r = yes_no_cancel ? -1 : 1;
            break;
        }
    }
    ui_destroy_win(d);
    win_destroy(d);
    return r;
}

/* ------------------------------------------------------------------------ */
/* Файлы                                                                     */
/* ------------------------------------------------------------------------ */

static void reset_view(void)
{
    ed.cy = ed.cx = ed.want = ed.top = ed.left = 0;
}

static int save_as(void);

static int save(void)
{
    if (!path[0])
        return save_as();
    if (ed_save(&ed, path) != 0) {
        say("Не удалось записать %s", base_name(path));
        return 0;
    }
    say("Сохранено: %s", base_name(path));
    return 1;
}

static int save_as(void)
{
    char buf[PATH_MAX_];
    const char *b;
    snprintf(buf, sizeof buf, "%s", path[0] ? path : "/BAS/");
    if (!ui_file_dialog("Сохранить программу", buf, sizeof buf, UI_FILE_SAVE)) {
        redraw_all();
        return 0;
    }
    b = base_name(buf);
    if (*b && !strchr(b, '.') && strlen(buf) + 4 < sizeof buf)
        strcat(buf, ".BAS");
    snprintf(path, sizeof path, "%s", buf);
    redraw_all();
    return save();
}

/* Есть правки — спросить. 1 — можно продолжать, 0 — отмена */
static int may_discard(void)
{
    int r;
    if (!ed.modified)
        return 1;
    r = ask("Программа изменена.", "Сохранить изменения?", 1);
    redraw_all();
    if (r < 0)
        return 0;
    if (r == 0)
        return 1;
    return save();
}

static void cmd_new(void)
{
    if (!may_discard())
        return;
    ed_clear(&ed);
    path[0] = 0;
    message[0] = 0;
    redraw_all();
}

static void cmd_open(void)
{
    char buf[PATH_MAX_];
    if (!may_discard())
        return;
    snprintf(buf, sizeof buf, "%s", path[0] ? path : "/BAS/");
    if (ui_file_dialog("Открыть программу", buf, sizeof buf, UI_FILE_OPEN)) {
        if (ed_load(&ed, buf) == 0) {
            snprintf(path, sizeof path, "%s", buf);
            message[0] = 0;
            reset_view();
        } else {
            snprintf(message, sizeof message, "Не удалось открыть %s", base_name(buf));
        }
    }
    redraw_all();
}

static void cmd_exit(void)
{
    if (!may_discard())
        return;
    ui_destroy_win(win);
    win_destroy(win);
    exit(0);
}

static void cmd_about(void)
{
    ask("AsmOS Basic: редактор программ", "(шаг 33; интерпретатор — впереди)", 0);
    redraw_all();
}

static void command(int cmd)
{
    switch (cmd) {
    case CMD_NEW: cmd_new(); break;
    case CMD_OPEN: cmd_open(); break;
    case CMD_SAVE: save(); break;
    case CMD_SAVE_AS: save_as(); break;
    case CMD_EXIT: cmd_exit(); break;
    case CMD_ABOUT: cmd_about(); break;
    }
}

/* ------------------------------------------------------------------------ */
/* Клавиатура и мышь                                                         */
/* ------------------------------------------------------------------------ */

/* После правки или движения: ключевые слова покинутой строки, прокрутка,
 * перерисовать только то, что изменилось */
static void after_change(int old_cy, int old_n, int old_top, int old_left)
{
    if (ed.cy != old_cy && ed.n == old_n && hl_fix_case(ed.line[old_cy]))
        ed.modified = 1;
    caret_on = 1;
    ed_scroll_to_cursor(&ed, rows, cols);
    if (ed.n != old_n || ed.top != old_top || ed.left != old_left) {
        draw_text();
    } else {
        if (old_cy != ed.cy)
            draw_line(old_cy);
        draw_line(ed.cy);
    }
    update_scrollbar();
    draw_status();
}

static void on_key(unsigned d)
{
    int ch = KEV_CHAR(d), key = KEV_KEY(d), mods = KEV_MODS(d);
    int old_cy = ed.cy, old_n = ed.n, old_top = ed.top, old_left = ed.left;
    if (d & KEV_RELEASED)
        return;
    message[0] = 0;
    if (ch == 0 && !(key & KEY_EXT)) {  /* цифровой блок без Num Lock */
        static const unsigned char kp[] = {
            KEY_HOME, KEY_UP, KEY_PAGEUP, 0, KEY_LEFT, 0, KEY_RIGHT, 0,
            KEY_END, KEY_DOWN, KEY_PAGEDOWN, KEY_INSERT, KEY_DELETE
        };
        if (key >= 0x47 && key <= 0x53 && kp[key - 0x47])
            key = kp[key - 0x47];
    }
    if (mods & KMOD_CTRL) {
        switch (key) {
        case KEY_N_: cmd_new(); return;
        case KEY_O_: cmd_open(); return;
        case KEY_S_: save(); return;
        case KEY_HOME: ed_goto(&ed, 0, 0); break;
        case KEY_END: ed_goto(&ed, ed.n - 1, 1 << 30); break;
        default: return;
        }
        after_change(old_cy, old_n, old_top, old_left);
        return;
    }
    switch (key) {
    case KEY_LEFT: ed_left(&ed); break;
    case KEY_RIGHT: ed_right(&ed); break;
    case KEY_UP: ed_up(&ed, 1); break;
    case KEY_DOWN: ed_down(&ed, 1); break;
    case KEY_HOME: ed_home(&ed); break;
    case KEY_END: ed_end(&ed); break;
    case KEY_PAGEUP:
        ed.top -= rows - 1;
        if (ed.top < 0)
            ed.top = 0;
        ed_up(&ed, rows - 1);
        break;
    case KEY_PAGEDOWN:
        ed.top += rows - 1;
        if (ed.top > ed.n - 1)
            ed.top = ed.n - 1;
        ed_down(&ed, rows - 1);
        break;
    case KEY_INSERT: ed.insert = !ed.insert; break;
    case KEY_DELETE: ed_delete(&ed); break;
    case KEY_BACKSPACE: ed_backspace(&ed); break;
    case KEY_ENTER:
    case KEY_KP_ENTER:
        if (hl_fix_case(ed.line[ed.cy]))
            ed.modified = 1;
        ed_enter(&ed);
        break;
    case KEY_TAB: ed_tab(&ed); break;
    case KEY_ESC: break;
    default:
        if (ch >= ' ' && ch < 127)
            ed_char(&ed, ch);
        else
            return;
    }
    after_change(old_cy, old_n, old_top, old_left);
}

static void on_mouse_down(const struct wevent *e)
{
    int old_cy = ed.cy, old_n = ed.n, old_top = ed.top, old_left = ed.left;
    if (!(WEV_BUTTONS(e) & MB_LEFT) || e->y < UI_MENU_H || e->x >= text_w
        || e->y >= UI_MENU_H + rows * FONT_H)
        return;
    message[0] = 0;
    ed_goto(&ed, ed.top + (e->y - UI_MENU_H) / FONT_H,
            ed.left + (e->x - MARGIN + FONT_W / 2) / FONT_W);
    after_change(old_cy, old_n, old_top, old_left);
}

static void scroll_to(int top)
{
    int max = ed.n - rows;
    if (top > max)
        top = max;
    if (top < 0)
        top = 0;
    if (top != ed.top) {
        ed.top = top;
        draw_text();
        update_scrollbar();
    }
}

/* ------------------------------------------------------------------------ */

int main(int argc, char **argv)
{
    struct wevent e;
    ed_init(&ed);
    if (argc > 1) {
        snprintf(path, sizeof path, "%s", argv[1]);
        if (ed_load(&ed, path) != 0)
            snprintf(message, sizeof message, "Новый файл: %s", base_name(path));
    }
    win = win_create(16, 8, W, H, TITLE);
    if (win < 0) {
        fprintf(stderr, "basic: no desktop (start it with wm)\n");
        return 1;
    }
    layout();
    create_controls();
    win_timer(win, 0, 500);             /* мигание курсора */
    redraw_all();
    for (;;) {
        if (win_event(0, &e, -1) <= 0)
            continue;
        if (!ui_event(&e))
            continue;                   /* забрала библиотека */
        if (e.type == WE_COMMAND && e.x == menu) {
            command((int)e.data);
            continue;
        }
        if (e.win != win)
            continue;
        switch (e.type) {
        case WE_KEY:
            on_key(e.data);
            break;
        case WE_MOUSE_DOWN:
            on_mouse_down(&e);
            break;
        case WE_WHEEL:
            scroll_to(ed.top + 3 * WEV_WHEEL(&e));
            break;
        case WE_CHANGED:
            if (e.x == sbar)
                scroll_to((int)e.data);
            break;
        case WE_TIMER:
            if (e.data == 0 && focused) {
                caret_on = !caret_on;
                draw_line(ed.cy);
            }
            break;
        case WE_FOCUS:
        case WE_BLUR:
            focused = e.type == WE_FOCUS;
            caret_on = 1;
            draw_line(ed.cy);
            break;
        case WE_RESIZE:
            W = e.x;
            H = e.y;
            layout();
            create_controls();
            ed_scroll_to_cursor(&ed, rows, cols);
            redraw_all();
            break;
        case WE_STATE:
            minimized = (e.data & WS_MIN) != 0;
            redraw_all();
            break;
        case WE_CLOSE:
            cmd_exit();
            break;
        }
    }
}
