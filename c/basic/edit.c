/* AsmOS Basic — edit.c: текст программы и курсор (шаг 33) */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "edit.h"

static char *dupn(const char *s, int n)
{
    char *p = malloc(n + 1);
    if (!p) {
        fputs("basic: out of memory\n", stderr);
        exit(1);
    }
    memcpy(p, s, n);
    p[n] = 0;
    return p;
}

/* Вставить строку s (уже в куче) перед номером at */
static void insert_line(Editor *e, int at, char *s)
{
    if (e->n == e->cap) {
        int cap = e->cap ? e->cap * 2 : 64;
        char **p = realloc(e->line, cap * sizeof *p);
        if (!p) {
            fputs("basic: out of memory\n", stderr);
            exit(1);
        }
        e->line = p;
        e->cap = cap;
    }
    memmove(e->line + at + 1, e->line + at, (e->n - at) * sizeof *e->line);
    e->line[at] = s;
    e->n++;
}

static void remove_line(Editor *e, int at)
{
    free(e->line[at]);
    memmove(e->line + at, e->line + at + 1, (e->n - at - 1) * sizeof *e->line);
    e->n--;
}

int ed_len(const Editor *e, int y)
{
    return (int)strlen(e->line[y]);
}

void ed_init(Editor *e)
{
    memset(e, 0, sizeof *e);
    e->insert = 1;
    insert_line(e, 0, dupn("", 0));
}

void ed_free(Editor *e)
{
    while (e->n > 0)
        remove_line(e, e->n - 1);
    free(e->line);
    e->line = 0;
    e->cap = 0;
}

void ed_clear(Editor *e)
{
    int insert = e->insert;
    ed_free(e);
    ed_init(e);
    e->insert = insert;
}

/* Добавить в конец строку s[0..n): табуляции — пробелами */
static void append_raw(Editor *e, const char *s, int n)
{
    int i, tabs = 0, col = 0;
    char *p, *q;
    for (i = 0; i < n; i++)
        if (s[i] == '\t')
            tabs++;
    p = q = malloc(n + tabs * ED_TAB + 1);
    if (!p) {
        fputs("basic: out of memory\n", stderr);
        exit(1);
    }
    for (i = 0; i < n; i++) {
        if (s[i] == '\t') {
            do {
                *q++ = ' ';
                col++;
            } while (col % ED_TAB);
        } else if ((unsigned char)s[i] >= ' ' || s[i] < 0) {
            *q++ = s[i];
            col++;
        }                               /* прочие управляющие — выбросить */
    }
    *q = 0;
    insert_line(e, e->n, p);
}

int ed_set_text(Editor *e, const char *text)
{
    const char *p = text;
    ed_free(e);
    e->n = 0;
    while (*p) {
        const char *nl = strchr(p, '\n');
        int n = nl ? (int)(nl - p) : (int)strlen(p);
        int m = n;
        if (m > 0 && p[m - 1] == '\r')
            m--;
        append_raw(e, p, m);
        p += n;
        if (*p == '\n')
            p++;
    }
    if (e->n == 0)
        insert_line(e, 0, dupn("", 0));
    e->cy = e->cx = e->want = e->top = e->left = 0;
    e->modified = 0;
    return 0;
}

int ed_load(Editor *e, const char *path)
{
    FILE *f = fopen(path, "r");
    char *buf;
    long size;
    if (!f)
        return -1;
    fseek(f, 0, SEEK_END);
    size = ftell(f);
    fseek(f, 0, SEEK_SET);
    buf = malloc(size + 1);
    if (!buf) {
        fclose(f);
        return -1;
    }
    size = (long)fread(buf, 1, size, f);
    buf[size] = 0;
    fclose(f);
    ed_set_text(e, buf);
    free(buf);
    return 0;
}

int ed_save(Editor *e, const char *path)
{
    FILE *f = fopen(path, "w");
    int i, n = e->n, bad = 0;
    if (!f)
        return -1;
    while (n > 1 && e->line[n - 1][0] == 0)  /* пустые строки в конце — не писать */
        n--;
    for (i = 0; i < n; i++)
        if (fputs(e->line[i], f) < 0 || fputc('\n', f) < 0)
            bad = 1;
    if (fclose(f) != 0)
        bad = 1;
    if (bad)
        return -1;
    e->modified = 0;
    return 0;
}

/* Строка y с вставкой n знаков s в позицию x (старая освобождается) */
static void splice(Editor *e, int y, int x, int del, const char *s, int n)
{
    char *old = e->line[y];
    int len = (int)strlen(old);
    char *p = malloc(len - del + n + 1);
    if (!p) {
        fputs("basic: out of memory\n", stderr);
        exit(1);
    }
    memcpy(p, old, x);
    memcpy(p + x, s, n);
    memcpy(p + x + n, old + x + del, len - x - del + 1);
    free(old);
    e->line[y] = p;
    e->modified = 1;
}

void ed_char(Editor *e, int c)
{
    char ch = (char)c;
    int len = ed_len(e, e->cy);
    if (!e->insert && e->cx < len)
        splice(e, e->cy, e->cx, 1, &ch, 1);
    else
        splice(e, e->cy, e->cx, 0, &ch, 1);
    e->cx++;
    e->want = e->cx;
}

void ed_tab(Editor *e)
{
    static const char spaces[ED_TAB] = { ' ', ' ', ' ', ' ' };
    int n = ED_TAB - e->cx % ED_TAB;
    splice(e, e->cy, e->cx, 0, spaces, n);
    e->cx += n;
    e->want = e->cx;
}

void ed_enter(Editor *e)
{
    char *cur = e->line[e->cy];
    int len = (int)strlen(cur), indent = 0, x = e->cx;
    char *tail;
    while (indent < len && cur[indent] == ' ')
        indent++;
    if (indent > x)
        indent = x;                     /* Enter внутри отступа — без нового */
    tail = malloc(indent + len - x + 1);
    if (!tail) {
        fputs("basic: out of memory\n", stderr);
        exit(1);
    }
    memset(tail, ' ', indent);
    memcpy(tail + indent, cur + x, len - x + 1);
    cur[x] = 0;                         /* голова — на месте, хвост — новая строка */
    insert_line(e, e->cy + 1, tail);
    e->cy++;
    e->cx = e->want = indent;
    e->modified = 1;
}

void ed_backspace(Editor *e)
{
    if (e->cx > 0) {
        splice(e, e->cy, e->cx - 1, 1, "", 0);
        e->cx--;
    } else if (e->cy > 0) {
        int plen = ed_len(e, e->cy - 1);
        char *cur = e->line[e->cy];
        splice(e, e->cy - 1, plen, 0, cur, (int)strlen(cur));
        remove_line(e, e->cy);
        e->cy--;
        e->cx = plen;
    }
    e->want = e->cx;
}

void ed_delete(Editor *e)
{
    int len = ed_len(e, e->cy);
    if (e->cx < len) {
        splice(e, e->cy, e->cx, 1, "", 0);
    } else if (e->cy + 1 < e->n) {
        char *next = e->line[e->cy + 1];
        splice(e, e->cy, len, 0, next, (int)strlen(next));
        remove_line(e, e->cy + 1);
    }
    e->want = e->cx;
}

void ed_left(Editor *e)
{
    if (e->cx > 0)
        e->cx--;
    else if (e->cy > 0) {
        e->cy--;
        e->cx = ed_len(e, e->cy);
    }
    e->want = e->cx;
}

void ed_right(Editor *e)
{
    if (e->cx < ed_len(e, e->cy))
        e->cx++;
    else if (e->cy + 1 < e->n) {
        e->cy++;
        e->cx = 0;
    }
    e->want = e->cx;
}

static void fit_x(Editor *e)
{
    int len = ed_len(e, e->cy);
    e->cx = e->want < len ? e->want : len;
}

void ed_up(Editor *e, int count)
{
    e->cy -= count;
    if (e->cy < 0)
        e->cy = 0;
    fit_x(e);
}

void ed_down(Editor *e, int count)
{
    e->cy += count;
    if (e->cy >= e->n)
        e->cy = e->n - 1;
    fit_x(e);
}

void ed_home(Editor *e)
{
    const char *s = e->line[e->cy];
    int first = 0;
    while (s[first] == ' ')
        first++;
    e->cx = e->cx == first ? 0 : first;
    e->want = e->cx;
}

void ed_end(Editor *e)
{
    e->cx = e->want = ed_len(e, e->cy);
}

void ed_goto(Editor *e, int y, int x)
{
    if (y >= e->n)
        y = e->n - 1;
    if (y < 0)
        y = 0;
    e->cy = y;
    e->want = x < 0 ? 0 : x;
    fit_x(e);
}

void ed_scroll_to_cursor(Editor *e, int rows, int cols)
{
    if (rows < 1)
        rows = 1;
    if (cols < 1)
        cols = 1;
    if (e->cy < e->top)
        e->top = e->cy;
    if (e->cy >= e->top + rows)
        e->top = e->cy - rows + 1;
    if (e->top > e->n - 1)
        e->top = e->n - 1;
    if (e->top < 0)
        e->top = 0;
    if (e->cx < e->left)
        e->left = e->cx;
    if (e->cx >= e->left + cols)
        e->left = e->cx - cols + 1;
}
