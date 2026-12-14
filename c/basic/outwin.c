/* AsmOS Basic — outwin.c: окно вывода программы (шаг 35) */
#include <string.h>
#include <asmoswin.h>
#include "outwin.h"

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

static void s_cls(BasScreen *s)
{
    OutWin *o = (OutWin *)s;
    int r;
    memset(o->ch, ' ', sizeof o->ch);
    memset(o->at, o->fg | o->bg << 4, sizeof o->at);
    for (r = 0; r < OW_ROWS; r++)
        mark(o, r);
    o->row = o->col = 0;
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

void ow_flush(OutWin *o)
{
    int r;
    if (o->win < 0)
        return;
    for (r = 0; r < OW_ROWS; r++)
        if (o->dirty[r])
            draw_row(o, r);
}

void ow_redraw(OutWin *o)
{
    int r;
    if (o->win < 0)
        return;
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
