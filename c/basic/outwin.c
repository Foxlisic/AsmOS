/* AsmOS Basic — outwin.c: окно вывода программы (шаги 35, 37) */
#include <string.h>
#include <asmoswin.h>
#include "outwin.h"
#include "graph.h"

#define OW_TITLE "Экран программы"
#define OW_X     300                    /* место окна на рабочем столе */
#define OW_Y     210

static void mark(OutWin *o, int r)
{
    o->dirty[r] = 1;
}

static void scroll_up(OutWin *o)
{
    int r;
    memmove(o->ch[0], o->ch[1], (OW_ROWS - 1) * OW_COLS);
    memmove(o->at[0], o->at[1], (OW_ROWS - 1) * OW_COLS);
    memset(o->ch[OW_ROWS - 1], ' ', OW_COLS);
    memset(o->at[OW_ROWS - 1], o->fg | o->bg << 4, OW_COLS);
    for (r = 0; r < OW_ROWS; r++)
        mark(o, r);
}

static void newline(OutWin *o)
{
    o->col = 0;
    if (++o->row == OW_ROWS) {
        scroll_up(o);
        o->row = OW_ROWS - 1;
    }
}

static void put(OutWin *o, int c)
{
    if (c == '\n') {
        newline(o);
        return;
    }
    if ((unsigned char)c < ' ')
        c = ' ';
    o->ch[o->row][o->col] = (unsigned char)c;
    o->at[o->row][o->col] = (unsigned char)(o->fg | o->bg << 4);
    mark(o, o->row);
    if (++o->col == OW_COLS)            /* перенос на следующую строку */
        newline(o);
}

/* --- BasScreen ----------------------------------------------------------- */

static void s_print(BasScreen *s, const char *str)
{
    OutWin *o = (OutWin *)s;
    while (*str)
        put(o, *str++);
}

static void s_fb_dirty(BasScreen *s, int x0, int y0, int x1, int y1)
{
    OutWin *o = (OutWin *)s;
    if (o->dx0 > o->dx1) {
        o->dx0 = x0; o->dy0 = y0; o->dx1 = x1; o->dy1 = y1;
        return;
    }
    if (x0 < o->dx0) o->dx0 = x0;
    if (y0 < o->dy0) o->dy0 = y0;
    if (x1 > o->dx1) o->dx1 = x1;
    if (y1 > o->dy1) o->dy1 = y1;
}

static void s_cls(BasScreen *s)
{
    OutWin *o = (OutWin *)s;
    int r;
    memset(o->ch, ' ', sizeof o->ch);
    memset(o->at, o->fg | o->bg << 4, sizeof o->at);
    for (r = 0; r < OW_ROWS; r++)
        mark(o, r);
    o->row = o->col = 0;
    if (s->mode == 13) {                /* SCREEN 13: и рисунок */
        memset(o->fb, 0, sizeof o->fb);
        s_fb_dirty(s, 0, 0, OW_W - 1, OW_H - 1);
    }
}

/* SCREEN 0 | 13 (шаг 37): экран чистый, цвета — по умолчанию */
static void s_set_mode(BasScreen *s, int mode)
{
    OutWin *o = (OutWin *)s;
    s->mode = mode;
    s->fb = mode == 13 ? o->fb : 0;
    o->fg = mode == 13 ? C_WHITE : C_LGRAY;
    o->bg = C_BLACK;
    memset(o->fb, 0, sizeof o->fb);
    s_cls(s);
    ow_redraw(o);
}

static void s_color(BasScreen *s, int fg, int bg)
{
    OutWin *o = (OutWin *)s;
    if (fg >= 0)
        o->fg = fg & 15;
    if (bg >= 0)
        o->bg = bg & 15;
}

static void s_locate(BasScreen *s, int row, int col)
{
    OutWin *o = (OutWin *)s;
    if (row > 0)
        o->row = row - 1;
    if (col > 0)
        o->col = col - 1;
}

static int s_col(BasScreen *s) { return ((OutWin *)s)->col + 1; }
static int s_row(BasScreen *s) { return ((OutWin *)s)->row + 1; }

static int s_inkey(BasScreen *s)
{
    OutWin *o = (OutWin *)s;
    int k;
    if (o->khead == o->ktail)
        return 0;
    k = o->keys[o->khead];
    o->khead = (o->khead + 1) % OW_KEYS;
    return k;
}

/* ------------------------------------------------------------------------ */

void ow_init(OutWin *o)
{
    memset(o, 0, sizeof *o);
    o->win = -1;
    o->fg = C_LGRAY;
    o->bg = C_BLACK;
    o->scr.print = s_print;
    o->scr.cls = s_cls;
    o->scr.color = s_color;
    o->scr.locate = s_locate;
    o->scr.col = s_col;
    o->scr.row = s_row;
    o->scr.inkey = s_inkey;
    o->scr.set_mode = s_set_mode;
    o->scr.fb_dirty = s_fb_dirty;
    o->dx0 = 1;                         /* изменённых точек нет */
    o->scr.width = OW_COLS;
    o->scr.height = OW_ROWS;
    o->scr.data = o;
    s_cls(&o->scr);
}

int ow_open(OutWin *o)
{
    ow_close(o);
    o->fg = C_LGRAY;
    o->bg = C_BLACK;
    o->scr.mode = 0;
    o->scr.fb = 0;
    o->dx0 = 1;
    o->dx1 = 0;
    s_cls(&o->scr);
    o->inputting = 0;
    o->khead = o->ktail = 0;
    o->win = win_create(OW_X, OW_Y, OW_W, OW_H, OW_TITLE);
    if (o->win < 0)
        return -1;
    win_timer(o->win, 0, 500);          /* курсор ввода мигает */
    ow_redraw(o);
    return 0;
}

void ow_close(OutWin *o)
{
    if (o->win >= 0)
        win_destroy(o->win);
    o->win = -1;
    o->inputting = 0;
}

/* Строка экрана r: участки одного цвета — одной командой */
static void draw_row(OutWin *o, int r)
{
    int c = 0, y = r * FONT_H;
    char seg[OW_COLS + 1];
    while (c < OW_COLS) {
        int a = o->at[r][c], j = c, n;
        while (j < OW_COLS && o->at[r][j] == a)
            j++;
        n = j - c;
        memcpy(seg, o->ch[r] + c, n);
        seg[n] = 0;
        wd_fill(o->win, c * FONT_W, y, n * FONT_W, FONT_H, a >> 4);
        wd_text(o->win, c * FONT_W, y, seg, a & 15, WD_TRANSPARENT);
        c = j;
    }
    if (o->inputting && o->caret_on && r == o->row)
        wd_fill(o->win, o->col * FONT_W, y + FONT_H - 2, FONT_W, 2, o->fg);
    o->dirty[r] = 0;
}

/* SCREEN 13: строки точек y0..y1 — из fb (цвет -> ближайший из 16), поверх
 * — знаки текста, которые на них попадают (пробелы не закрывают рисунок) */
static void draw13(OutWin *o, int y0, int y1)
{
    static unsigned char buf[OW_W * OW_H];
    int i, r, n = (y1 - y0 + 1) * OW_W;
    const unsigned char *src = o->fb + y0 * OW_W;
    for (i = 0; i < n; i++)
        buf[i] = bas_vga16[src[i]];
    wd_cmd(o->win, WD_BLIT, 0, y0, OW_W, y1 - y0 + 1, 0, 0, buf);
    for (r = y0 / FONT_H; r < OW_ROWS && r * FONT_H <= y1; r++) {
        int c;
        for (c = 0; c < OW_COLS; c++) {
            char s[2];
            int a = o->at[r][c];
            if (o->ch[r][c] == ' ')
                continue;
            s[0] = (char)o->ch[r][c];
            s[1] = 0;
            wd_text(o->win, c * FONT_W, r * FONT_H, s, a & 15, a >> 4);
        }
        if (o->inputting && o->caret_on && r == o->row)
            wd_fill(o->win, o->col * FONT_W, r * FONT_H + FONT_H - 2, FONT_W, 2, o->fg);
        o->dirty[r] = 0;
    }
}

void ow_flush(OutWin *o)
{
    int r;
    if (o->win < 0)
        return;
    if (o->scr.mode == 13) {
        int y0 = o->dx0 <= o->dx1 ? o->dy0 : OW_H, y1 = o->dx0 <= o->dx1 ? o->dy1 : -1;
        for (r = 0; r < OW_ROWS; r++)
            if (o->dirty[r]) {
                if (r * FONT_H < y0) y0 = r * FONT_H;
                if (r * FONT_H + FONT_H - 1 > y1) y1 = r * FONT_H + FONT_H - 1;
            }
        if (y0 <= y1)
            draw13(o, y0, y1);
        o->dx0 = 1;
        o->dx1 = 0;
        return;
    }
    for (r = 0; r < OW_ROWS; r++)
        if (o->dirty[r])
            draw_row(o, r);
}

void ow_redraw(OutWin *o)
{
    int r;
    if (o->win < 0)
        return;
    if (o->scr.mode == 13) {
        draw13(o, 0, OW_H - 1);
        o->dx0 = 1;
        o->dx1 = 0;
        return;
    }
    for (r = 0; r < OW_ROWS; r++)
        draw_row(o, r);
    wd_fill(o->win, 0, OW_ROWS * FONT_H, OW_W, OW_H - OW_ROWS * FONT_H, C_BLACK);
}

void ow_begin_input(OutWin *o)
{
    o->inputting = 1;
    o->len = 0;
    o->line[0] = 0;
    o->caret_on = 1;
    mark(o, o->row);
    ow_flush(o);
}

int ow_input_key(OutWin *o, unsigned kev)
{
    int ch = KEV_CHAR(kev), key = KEV_KEY(kev);
    if (kev & KEV_RELEASED)
        return 0;
    o->caret_on = 1;
    if (key == KEY_ENTER || key == KEY_KP_ENTER) {
        o->inputting = 0;
        mark(o, o->row);
        put(o, '\n');
        ow_flush(o);
        return 1;
    }
    if (key == KEY_BACKSPACE) {
        if (o->len > 0) {
            o->line[--o->len] = 0;
            mark(o, o->row);
            if (o->col > 0)
                o->col--;
            else if (o->row > 0) {
                o->row--;
                o->col = OW_COLS - 1;
            }
            o->ch[o->row][o->col] = ' ';
            mark(o, o->row);
        }
    } else if (ch >= ' ' && ch < 127 && o->len < OW_LINE) {
        o->line[o->len++] = (char)ch;
        o->line[o->len] = 0;
        mark(o, o->row);
        put(o, ch);
    }
    ow_flush(o);
    return 0;
}

void ow_push_key(OutWin *o, unsigned kev)
{
    int ch = KEV_CHAR(kev), key = KEV_KEY(kev), k, next;
    if (kev & KEV_RELEASED)
        return;
    if (ch)
        k = ch;
    else if (key)
        k = (key & 0x7F) << 8;          /* особая клавиша: CHR$(0) + код */
    else
        return;
    next = (o->ktail + 1) % OW_KEYS;
    if (next == o->khead)
        return;                         /* очередь полна */
    o->keys[o->ktail] = k;
    o->ktail = next;
}

void ow_blink(OutWin *o)
{
    if (!o->inputting)
        return;
    o->caret_on = !o->caret_on;
    mark(o, o->row);
    ow_flush(o);
}
