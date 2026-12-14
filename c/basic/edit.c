/* AsmOS Basic — edit.c: текст программы, курсор, выделение, отмена, поиск
 * (шаги 33–34). Все правки идут через raw_ins / raw_del, а записываются
 * через do_ins / do_del (журнал отмены). */
#include <ctype.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "edit.h"

struct EdRec {
    int del;                            /* 0 — вставка, 1 — удаление */
    int y1, x1, y2, x2;                 /* диапазон (у вставки — что вставлено) */
    char *text;                         /* вставленное или удалённое */
    int group;                          /* команда пользователя */
    int cy, cx;                         /* курсор до этой правки */
};

/* Виды команд для склейки в одну группу */
enum { K_OTHER, K_TYPE, K_BACK, K_DEL };

static void *xalloc(size_t n)
{
    void *p = malloc(n ? n : 1);
    if (!p) {
        fputs("basic: out of memory\n", stderr);
        exit(1);
    }
    return p;
}

static char *dupn(const char *s, int n)
{
    char *p = xalloc(n + 1);
    memcpy(p, s, n);
    p[n] = 0;
    return p;
}

/* ------------------------------------------------------------------------ */
/* Строки                                                                    */
/* ------------------------------------------------------------------------ */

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

/* Вставить text (может содержать \n) в (y, x) -> конец вставки в *ey, *ex */
static void raw_ins(Editor *e, int y, int x, const char *text, int *ey, int *ex)
{
    char *old = e->line[y];
    int len = (int)strlen(old);
    const char *nl = strchr(text, '\n');
    char *p;
    if (!nl) {                          /* в пределах строки */
        int n = (int)strlen(text);
        p = xalloc(len + n + 1);
        memcpy(p, old, x);
        memcpy(p + x, text, n);
        memcpy(p + x + n, old + x, len - x + 1);
        free(old);
        e->line[y] = p;
        *ey = y;
        *ex = x + n;
        return;
    }
    /* голова строки + первая часть; средние части; последняя + хвост */
    {
        const char *tail = old + x;
        const char *part = text;
        int first = (int)(nl - text);
        p = xalloc(x + first + 1);
        memcpy(p, old, x);
        memcpy(p + x, text, first);
        p[x + first] = 0;
        e->line[y] = p;
        part = nl + 1;
        for (;;) {
            const char *next = strchr(part, '\n');
            y++;
            if (!next) {
                int n = (int)strlen(part), tl = (int)strlen(tail);
                char *q = xalloc(n + tl + 1);
                memcpy(q, part, n);
                memcpy(q + n, tail, tl + 1);
                insert_line(e, y, q);
                *ey = y;
                *ex = n;
                break;
            }
            insert_line(e, y, dupn(part, (int)(next - part)));
            part = next + 1;
        }
        free(old);
    }
}

/* Текст диапазона (y1, x1)–(y2, x2) — копия с \n между строками */
static char *range_text(const Editor *e, int y1, int x1, int y2, int x2)
{
    int y, size = 1;
    char *t, *q;
    if (y1 == y2)
        return dupn(e->line[y1] + x1, x2 - x1);
    size += (int)strlen(e->line[y1]) - x1 + 1;
    for (y = y1 + 1; y < y2; y++)
        size += (int)strlen(e->line[y]) + 1;
    size += x2;
    t = q = xalloc(size);
    strcpy(q, e->line[y1] + x1);
    q += strlen(q);
    *q++ = '\n';
    for (y = y1 + 1; y < y2; y++) {
        strcpy(q, e->line[y]);
        q += strlen(q);
        *q++ = '\n';
    }
    memcpy(q, e->line[y2], x2);
    q[x2] = 0;
    return t;
}

/* Удалить диапазон -> удалённый текст (malloc) */
static char *raw_del(Editor *e, int y1, int x1, int y2, int x2)
{
    char *t = range_text(e, y1, x1, y2, x2);
    const char *tail = e->line[y2] + x2;
    int tl = (int)strlen(tail);
    char *p = xalloc(x1 + tl + 1);
    memcpy(p, e->line[y1], x1);
    memcpy(p + x1, tail, tl + 1);
    while (y2 > y1)
        remove_line(e, y2--);
    free(e->line[y1]);
    e->line[y1] = p;
    return t;
}

/* ------------------------------------------------------------------------ */
/* Журнал отмены                                                             */
/* ------------------------------------------------------------------------ */

static int top_group(const Editor *e)
{
    return e->upos ? e->rec[e->upos - 1].group : e->base;
}

static void forget_redo(Editor *e)
{
    while (e->nrec > e->upos)
        free(e->rec[--e->nrec].text);
}

static void journal_reset(Editor *e)
{
    e->upos = 0;
    forget_redo(e);
    free(e->rec);
    e->rec = 0;
    e->caprec = 0;
    e->group = 0;
    e->typing = K_OTHER;
    e->clean = 0;
    e->base = 0;
}

static void push(Editor *e, int del, int y1, int x1, int y2, int x2, char *text)
{
    EdRec *r;
    forget_redo(e);
    if (e->nrec >= ED_UNDO_MAX) {       /* выбросить самую старую группу */
        int g = e->rec[0].group, k = 0;
        while (k < e->nrec && e->rec[k].group == g)
            free(e->rec[k++].text);
        memmove(e->rec, e->rec + k, (e->nrec - k) * sizeof *e->rec);
        e->nrec -= k;
        e->upos -= k;
        e->base = g;
    }
    if (e->nrec == e->caprec) {
        int cap = e->caprec ? e->caprec * 2 : 64;
        EdRec *p = realloc(e->rec, cap * sizeof *p);
        if (!p) {
            fputs("basic: out of memory\n", stderr);
            exit(1);
        }
        e->rec = p;
        e->caprec = cap;
    }
    r = &e->rec[e->nrec++];
    r->del = del;
    r->y1 = y1; r->x1 = x1; r->y2 = y2; r->x2 = x2;
    r->text = text;
    r->group = e->group;
    r->cy = e->cy;
    r->cx = e->cx;
    e->upos = e->nrec;
}

static void do_ins(Editor *e, int y, int x, const char *text, int *ey, int *ex)
{
    int y2, x2;
    raw_ins(e, y, x, text, &y2, &x2);
    push(e, 0, y, x, y2, x2, dupn(text, (int)strlen(text)));
    if (ey) {
        *ey = y2;
        *ex = x2;
    }
}

static void do_del(Editor *e, int y1, int x1, int y2, int x2)
{
    char *t = raw_del(e, y1, x1, y2, x2);
    push(e, 1, y1, x1, y2, x2, t);
}

/* Начало команды: новая группа, если только это не продолжение набора (или
 * Backspace / Delete подряд) с того же места */
static void begin(Editor *e, int kind)
{
    int merge = 0;
    if (kind != K_OTHER && e->typing == kind && e->upos == e->nrec && e->upos > 0
        && e->rec[e->upos - 1].group == e->group) {
        const EdRec *r = &e->rec[e->upos - 1];
        if (kind == K_TYPE)
            merge = !r->del && r->y2 == e->cy && r->x2 == e->cx;
        else
            merge = r->del && r->y1 == e->cy && r->x1 == e->cx;
    }
    if (!merge)
        e->group++;
    e->typing = kind;
}

int ed_undo(Editor *e)
{
    int g;
    if (e->upos == 0)
        return 0;
    g = e->rec[e->upos - 1].group;
    while (e->upos > 0 && e->rec[e->upos - 1].group == g) {
        EdRec *r = &e->rec[--e->upos];
        int y, x;
        if (r->del)
            raw_ins(e, r->y1, r->x1, r->text, &y, &x);
        else
            free(raw_del(e, r->y1, r->x1, r->y2, r->x2));
        e->cy = r->cy;
        e->cx = r->cx;
    }
    if (e->cy >= e->n)
        e->cy = e->n - 1;
    if (e->cx > ed_len(e, e->cy))
        e->cx = ed_len(e, e->cy);
    e->want = e->cx;
    e->sel = 0;
    e->typing = K_OTHER;
    return 1;
}

int ed_redo(Editor *e)
{
    int g;
    if (e->upos == e->nrec)
        return 0;
    g = e->rec[e->upos].group;
    while (e->upos < e->nrec && e->rec[e->upos].group == g) {
        EdRec *r = &e->rec[e->upos++];
        if (r->del) {
            free(raw_del(e, r->y1, r->x1, r->y2, r->x2));
            e->cy = r->y1;
            e->cx = r->x1;
        } else {
            int y, x;
            raw_ins(e, r->y1, r->x1, r->text, &y, &x);
            e->cy = y;
            e->cx = x;
        }
    }
    e->want = e->cx;
    e->sel = 0;
    e->typing = K_OTHER;
    return 1;
}

int ed_modified(const Editor *e)
{
    return top_group(e) != e->clean;
}

/* ------------------------------------------------------------------------ */
/* Текст целиком и файлы                                                     */
/* ------------------------------------------------------------------------ */

void ed_init(Editor *e)
{
    memset(e, 0, sizeof *e);
    e->insert = 1;
    insert_line(e, 0, dupn("", 0));
    journal_reset(e);
}

void ed_free(Editor *e)
{
    while (e->n > 0)
        remove_line(e, e->n - 1);
    free(e->line);
    e->line = 0;
    e->cap = 0;
    journal_reset(e);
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
    p = q = xalloc(n + tabs * ED_TAB + 1);
    for (i = 0; i < n; i++) {
        if (s[i] == '\t') {
            do {
                *q++ = ' ';
                col++;
            } while (col % ED_TAB);
        } else if ((unsigned char)s[i] >= ' ') {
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
    int insert = e->insert;
    ed_free(e);
    memset(e, 0, sizeof *e);
    e->insert = insert;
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
    journal_reset(e);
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
    e->clean = top_group(e);
    return 0;
}

/* ------------------------------------------------------------------------ */
/* Выделение                                                                 */
/* ------------------------------------------------------------------------ */

int ed_sel_range(const Editor *e, int *y1, int *x1, int *y2, int *x2)
{
    if (!e->sel || (e->sy == e->cy && e->sx == e->cx))
        return 0;
    if (e->sy < e->cy || (e->sy == e->cy && e->sx < e->cx)) {
        *y1 = e->sy; *x1 = e->sx; *y2 = e->cy; *x2 = e->cx;
    } else {
        *y1 = e->cy; *x1 = e->cx; *y2 = e->sy; *x2 = e->sx;
    }
    return 1;
}

char *ed_sel_text(const Editor *e)
{
    int y1, x1, y2, x2;
    if (!ed_sel_range(e, &y1, &x1, &y2, &x2))
        return 0;
    return range_text(e, y1, x1, y2, x2);
}

void ed_sel_none(Editor *e)
{
    e->sel = 0;
}

void ed_select_all(Editor *e)
{
    e->sel = 1;
    e->sy = e->sx = 0;
    e->cy = e->n - 1;
    e->cx = e->want = ed_len(e, e->cy);
    e->typing = K_OTHER;
}

static int is_word(int c)
{
    return isalnum(c) || c == '_' || c == '$' || c == '%' || c == '&'
        || c == '!' || c == '#' || c == '.';
}

void ed_select_word(Editor *e)
{
    const char *s = e->line[e->cy];
    int len = (int)strlen(s), a = e->cx, b = e->cx;
    if (a >= len || !is_word((unsigned char)s[a])) {
        if (a > 0 && is_word((unsigned char)s[a - 1]))
            a = b = a - 1;              /* сразу за словом */
        else {
            e->sel = 0;
            return;
        }
    }
    while (a > 0 && is_word((unsigned char)s[a - 1]))
        a--;
    while (b < len && is_word((unsigned char)s[b]))
        b++;
    e->sel = 1;
    e->sy = e->cy;
    e->sx = a;
    e->cx = e->want = b;
    e->typing = K_OTHER;
}

void ed_select_line(Editor *e)
{
    e->sel = 1;
    e->sy = e->cy;
    e->sx = 0;
    if (e->cy + 1 < e->n) {
        e->cy++;
        e->cx = 0;
    } else {
        e->cx = ed_len(e, e->cy);
    }
    e->want = e->cx;
    e->typing = K_OTHER;
}

/* Удалить выделенное (в текущей группе) */
static int delete_sel(Editor *e)
{
    int y1, x1, y2, x2;
    if (!ed_sel_range(e, &y1, &x1, &y2, &x2)) {
        e->sel = 0;
        return 0;
    }
    do_del(e, y1, x1, y2, x2);
    e->cy = y1;
    e->cx = e->want = x1;
    e->sel = 0;
    return 1;
}

int ed_delete_sel(Editor *e)
{
    int y1, x1, y2, x2;
    if (!ed_sel_range(e, &y1, &x1, &y2, &x2))
        return 0;
    begin(e, K_OTHER);
    return delete_sel(e);
}

/* ------------------------------------------------------------------------ */
/* Правка                                                                    */
/* ------------------------------------------------------------------------ */

void ed_char(Editor *e, int c)
{
    char ch[2];
    int y1, x1, y2, x2, has = ed_sel_range(e, &y1, &x1, &y2, &x2);
    ch[0] = (char)c;
    ch[1] = 0;
    begin(e, has ? K_OTHER : K_TYPE);
    if (has)
        delete_sel(e);
    else if (!e->insert && e->cx < ed_len(e, e->cy))
        do_del(e, e->cy, e->cx, e->cy, e->cx + 1);
    e->sel = 0;
    do_ins(e, e->cy, e->cx, ch, &e->cy, &e->cx);
    e->want = e->cx;
}

/* Строки, которых касается выделение (или текущая) */
static void sel_lines(const Editor *e, int *a, int *b)
{
    int y1, x1, y2, x2;
    if (ed_sel_range(e, &y1, &x1, &y2, &x2)) {
        *a = y1;
        *b = (x2 == 0 && y2 > y1) ? y2 - 1 : y2;
    } else {
        *a = *b = e->cy;
    }
}

/* После отступа строк a..b: выделить их целиком */
static void select_lines(Editor *e, int a, int b)
{
    e->sel = 1;
    e->sy = a;
    e->sx = 0;
    e->cy = b;
    e->cx = e->want = ed_len(e, b);
}

void ed_tab(Editor *e)
{
    static const char spaces[ED_TAB + 1] = "    ";
    int a, b, y;
    sel_lines(e, &a, &b);
    if (e->sel && a != b) {             /* несколько строк — сдвинуть вправо */
        begin(e, K_OTHER);
        for (y = a; y <= b; y++)
            if (e->line[y][0])
                do_ins(e, y, 0, spaces, 0, 0);
        select_lines(e, a, b);
        return;
    }
    begin(e, K_OTHER);
    delete_sel(e);
    do_ins(e, e->cy, e->cx, spaces + e->cx % ED_TAB, &e->cy, &e->cx);
    e->want = e->cx;
}

void ed_untab(Editor *e)
{
    int a, b, y, multi = e->sel;
    sel_lines(e, &a, &b);
    begin(e, K_OTHER);
    for (y = a; y <= b; y++) {
        int n = 0;
        while (n < ED_TAB && e->line[y][n] == ' ')
            n++;
        if (n) {
            do_del(e, y, 0, y, n);
            if (y == e->cy)
                e->cx = e->cx > n ? e->cx - n : 0;
        }
    }
    if (multi && a != b)
        select_lines(e, a, b);
    else
        e->sel = 0;
    e->want = e->cx;
}

void ed_enter(Editor *e)
{
    char buf[256];
    const char *cur;
    int indent = 0, len;
    begin(e, K_OTHER);
    delete_sel(e);
    cur = e->line[e->cy];
    len = (int)strlen(cur);
    while (indent < len && cur[indent] == ' ' && indent < (int)sizeof buf - 2)
        indent++;
    if (indent > e->cx)
        indent = e->cx;                 /* Enter внутри отступа — без нового */
    buf[0] = '\n';
    memset(buf + 1, ' ', indent);
    buf[indent + 1] = 0;
    do_ins(e, e->cy, e->cx, buf, &e->cy, &e->cx);
    e->want = e->cx;
}

void ed_backspace(Editor *e)
{
    if (e->sel && ed_delete_sel(e))
        return;
    e->sel = 0;
    if (e->cx > 0) {
        begin(e, K_BACK);
        do_del(e, e->cy, e->cx - 1, e->cy, e->cx);
        e->cx--;
    } else if (e->cy > 0) {
        int plen = ed_len(e, e->cy - 1);
        begin(e, K_BACK);
        do_del(e, e->cy - 1, plen, e->cy, 0);
        e->cy--;
        e->cx = plen;
    }
    e->want = e->cx;
}

void ed_delete(Editor *e)
{
    int len;
    if (e->sel && ed_delete_sel(e))
        return;
    e->sel = 0;
    len = ed_len(e, e->cy);
    if (e->cx < len) {
        begin(e, K_DEL);
        do_del(e, e->cy, e->cx, e->cy, e->cx + 1);
    } else if (e->cy + 1 < e->n) {
        begin(e, K_DEL);
        do_del(e, e->cy, len, e->cy + 1, 0);
    }
    e->want = e->cx;
}

void ed_insert_text(Editor *e, const char *text)
{
    char *clean, *q;
    const char *p;
    begin(e, K_OTHER);
    delete_sel(e);
    clean = q = xalloc(strlen(text) * ED_TAB + 1);  /* \r и табуляции — прочь */
    for (p = text; *p; p++) {
        if (*p == '\t') {
            int k;
            for (k = 0; k < ED_TAB; k++)
                *q++ = ' ';
        } else if (*p == '\n' || (unsigned char)*p >= ' ') {
            *q++ = *p;
        }
    }
    *q = 0;
    if (*clean)
        do_ins(e, e->cy, e->cx, clean, &e->cy, &e->cx);
    free(clean);
    e->want = e->cx;
}

void ed_replace_line(Editor *e, int y, const char *text)
{
    int len = ed_len(e, y);
    const EdRec *r = e->upos ? &e->rec[e->upos - 1] : 0;
    if (strcmp(e->line[y], text) == 0)
        return;
    /* заглавные ключевые слова — в группу последней правки этой строки */
    if (!(r && e->upos == e->nrec && (r->y1 == y || (!r->del && r->y2 == y))))
        e->group++;
    e->typing = K_OTHER;
    if (len)
        do_del(e, y, 0, y, len);
    if (*text)
        do_ins(e, y, 0, text, 0, 0);
    len = ed_len(e, y);
    if (e->cy == y && e->cx > len)
        e->cx = e->want = len;
}

/* ------------------------------------------------------------------------ */
/* Курсор                                                                    */
/* ------------------------------------------------------------------------ */

/* Перед движением: Shift — начать выделение, без Shift — снять */
static void moving(Editor *e, int extend)
{
    e->typing = K_OTHER;
    if (extend) {
        if (!e->sel) {
            e->sel = 1;
            e->sy = e->cy;
            e->sx = e->cx;
        }
    } else {
        e->sel = 0;
    }
}

void ed_left(Editor *e, int extend)
{
    int y1, x1, y2, x2;
    if (!extend && ed_sel_range(e, &y1, &x1, &y2, &x2)) {
        e->sel = 0;                     /* без Shift — к началу выделения */
        e->cy = y1;
        e->cx = e->want = x1;
        return;
    }
    moving(e, extend);
    if (e->cx > 0)
        e->cx--;
    else if (e->cy > 0) {
        e->cy--;
        e->cx = ed_len(e, e->cy);
    }
    e->want = e->cx;
}

void ed_right(Editor *e, int extend)
{
    int y1, x1, y2, x2;
    if (!extend && ed_sel_range(e, &y1, &x1, &y2, &x2)) {
        e->sel = 0;                     /* к концу выделения */
        e->cy = y2;
        e->cx = e->want = x2;
        return;
    }
    moving(e, extend);
    if (e->cx < ed_len(e, e->cy))
        e->cx++;
    else if (e->cy + 1 < e->n) {
        e->cy++;
        e->cx = 0;
    }
    e->want = e->cx;
}

void ed_word_left(Editor *e, int extend)
{
    const char *s;
    moving(e, extend);
    if (e->cx == 0) {
        if (e->cy > 0) {
            e->cy--;
            e->cx = ed_len(e, e->cy);
        }
    } else {
        s = e->line[e->cy];
        while (e->cx > 0 && s[e->cx - 1] == ' ')
            e->cx--;
        if (e->cx > 0 && is_word((unsigned char)s[e->cx - 1]))
            while (e->cx > 0 && is_word((unsigned char)s[e->cx - 1]))
                e->cx--;
        else if (e->cx > 0)
            e->cx--;
    }
    e->want = e->cx;
}

void ed_word_right(Editor *e, int extend)
{
    const char *s = e->line[e->cy];
    int len = (int)strlen(s);
    moving(e, extend);
    if (e->cx >= len) {
        if (e->cy + 1 < e->n) {
            e->cy++;
            e->cx = 0;
        }
    } else {
        if (is_word((unsigned char)s[e->cx]))
            while (e->cx < len && is_word((unsigned char)s[e->cx]))
                e->cx++;
        else
            e->cx++;
        while (e->cx < len && s[e->cx] == ' ')
            e->cx++;
    }
    e->want = e->cx;
}

static void fit_x(Editor *e)
{
    int len = ed_len(e, e->cy);
    e->cx = e->want < len ? e->want : len;
}

void ed_up(Editor *e, int count, int extend)
{
    moving(e, extend);
    e->cy -= count;
    if (e->cy < 0)
        e->cy = 0;
    fit_x(e);
}

void ed_down(Editor *e, int count, int extend)
{
    moving(e, extend);
    e->cy += count;
    if (e->cy >= e->n)
        e->cy = e->n - 1;
    fit_x(e);
}

void ed_home(Editor *e, int extend)
{
    const char *s = e->line[e->cy];
    int first = 0;
    moving(e, extend);
    while (s[first] == ' ')
        first++;
    e->cx = e->cx == first ? 0 : first;
    e->want = e->cx;
}

void ed_end(Editor *e, int extend)
{
    moving(e, extend);
    e->cx = e->want = ed_len(e, e->cy);
}

void ed_goto(Editor *e, int y, int x, int extend)
{
    moving(e, extend);
    if (y >= e->n)
        y = e->n - 1;
    if (y < 0)
        y = 0;
    e->cy = y;
    e->want = x < 0 ? 0 : x;
    fit_x(e);
}

/* ------------------------------------------------------------------------ */
/* Поиск и замена                                                            */
/* ------------------------------------------------------------------------ */

static int same(const char *a, const char *b, int n, int match_case)
{
    int i;
    for (i = 0; i < n; i++) {
        int x = (unsigned char)a[i], y = (unsigned char)b[i];
        if (!match_case) {
            x = toupper(x);
            y = toupper(y);
        }
        if (x != y)
            return 0;
    }
    return 1;
}

/* Первое вхождение в строке s с позиции from (последнее — до limit) */
static int find_in(const char *s, const char *what, int n, int match_case,
                   int from, int limit, int backward)
{
    int len = (int)strlen(s), i;
    if (backward) {
        for (i = (limit < len ? limit : len) - n; i >= 0; i--)
            if (same(s + i, what, n, match_case))
                return i;
        return -1;
    }
    for (i = from; i + n <= len; i++)
        if (same(s + i, what, n, match_case))
            return i;
    return -1;
}

int ed_find(Editor *e, const char *what, int match_case, int backward)
{
    int n = (int)strlen(what), k, y, pos;
    int y1, x1, y2, x2, sy = e->cy, sx = e->cx;
    if (n == 0 || strchr(what, '\n'))
        return 0;
    if (backward && ed_sel_range(e, &y1, &x1, &y2, &x2)) {
        sy = y1;                        /* назад — от начала выделенного */
        sx = x1;
    }
    for (k = 0; k <= e->n; k++) {
        if (backward) {
            y = ((sy - k) % e->n + e->n) % e->n;
            pos = find_in(e->line[y], what, n, match_case, 0,
                          k == 0 ? sx + n - 1 : 1 << 30, 1);
            if (k == 0 && pos >= sx)
                pos = -1;
            if (k == e->n && pos >= 0 && pos < sx)
                pos = -1;
        } else {
            y = (sy + k) % e->n;
            pos = find_in(e->line[y], what, n, match_case, k == 0 ? sx : 0, 0, 0);
            if (k == e->n && pos >= 0 && pos + n > sx)
                pos = -1;               /* круг замкнулся */
        }
        if (pos >= 0) {
            e->sel = 1;
            e->sy = y;
            e->sx = pos;
            e->cy = y;
            e->cx = e->want = pos + n;
            e->typing = K_OTHER;
            return 1;
        }
    }
    return 0;
}

int ed_sel_is(const Editor *e, const char *what, int match_case)
{
    int y1, x1, y2, x2, n = (int)strlen(what);
    if (!ed_sel_range(e, &y1, &x1, &y2, &x2) || y1 != y2 || x2 - x1 != n)
        return 0;
    return same(e->line[y1] + x1, what, n, match_case);
}

int ed_replace_sel(Editor *e, const char *with)
{
    int y1, x1, y2, x2;
    if (!ed_sel_range(e, &y1, &x1, &y2, &x2))
        return 0;
    begin(e, K_OTHER);
    delete_sel(e);
    if (*with)
        do_ins(e, e->cy, e->cx, with, &e->cy, &e->cx);
    e->want = e->cx;
    return 1;
}

int ed_replace_all(Editor *e, const char *what, const char *with, int match_case)
{
    int n = (int)strlen(what), m = (int)strlen(with), y, count = 0;
    if (n == 0 || strchr(what, '\n') || strchr(with, '\n'))
        return 0;
    begin(e, K_OTHER);                  /* всё — одной группой */
    e->sel = 0;
    for (y = 0; y < e->n; y++) {
        int from = 0, pos;
        while ((pos = find_in(e->line[y], what, n, match_case, from, 0, 0)) >= 0) {
            do_del(e, y, pos, y, pos + n);
            if (m)
                do_ins(e, y, pos, with, 0, 0);
            from = pos + m;
            count++;
        }
    }
    if (e->cx > ed_len(e, e->cy))
        e->cx = ed_len(e, e->cy);
    e->want = e->cx;
    return count;
}

/* ------------------------------------------------------------------------ */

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
