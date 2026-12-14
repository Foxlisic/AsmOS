/* AsmOS Basic — builtins.c: встроенные функции и простые операторы (шаги 35–37).
 *
 * Новая функция: процедура вида
 *     static int f_name(Interp *I, Value *a, int n, Value *r)
 * (аргументы a[0..n) уже вычислены; результат — в r: r->t = VT_INT/LNG/
 * SNG/DBL и r->n или r->t = VT_STR и r->s = malloc) и строка в bas_funcs.
 * Новый оператор: процедура static int s_name(Interp *I), которая сама
 * разбирает аргументы (bas_num, bas_str, bas_accept, bas_at_end), и строка
 * в bas_stmts. Ошибка — return bas_fail(I, E_...). */
#include <ctype.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include "builtins.h"
#include "graph.h"

/* ------------------------------------------------------------------------ */
/* Помощники                                                                 */
/* ------------------------------------------------------------------------ */

static int need_num(Interp *I, Value *a)
{
    return a->t == VT_STR ? bas_fail(I, E_TYPE) : 1;
}

static int need_str(Interp *I, Value *a)
{
    return a->t != VT_STR ? bas_fail(I, E_TYPE) : 1;
}

static int ret_num(Value *r, int t, double d)
{
    r->t = t;
    r->n = d;
    return 1;
}

/* r — строка s[0..n) */
static int ret_strn(Interp *I, Value *r, const char *s, int n)
{
    char *p = malloc(n + 1);
    if (!p)
        return bas_fail(I, E_MEMORY);
    memcpy(p, s, n);
    p[n] = 0;
    r->t = VT_STR;
    r->s = p;
    return 1;
}

static int ret_str(Interp *I, Value *r, const char *s)
{
    return ret_strn(I, r, s, (int)strlen(s));
}

/* Целый аргумент в пределах [lo, hi] */
static int int_arg(Interp *I, Value *a, long lo, long hi, long *out)
{
    if (!need_num(I, a) || !bas_to_long(I, a->n, out))
        return 0;
    if (*out < lo || *out > hi)
        return bas_fail(I, E_ILLEGAL);
    return 1;
}

static int num_type(Value *a)            /* тип результата: как у аргумента, не ниже SINGLE */
{
    return a->t > VT_SNG ? a->t : VT_SNG;
}

void bas_fmt_num(double v, int type, char *buf)
{
    char t[48], *p;
    int dbl = type == VT_DBL;
    if (v == 0) {
        strcpy(buf, "0");
        return;
    }
    if (type == VT_INT || type == VT_LNG
        || (v == floor(v) && fabs(v) < (dbl ? 1e16 : 1e7))) {
        snprintf(buf, 40, "%.0f", v);
        return;
    }
    snprintf(t, sizeof t, "%.*G", dbl ? 16 : 7, v);
    p = t;
    if (p[0] == '0' && p[1] == '.')     /* 0.5 -> .5, как в QBasic */
        p++;
    else if (p[0] == '-' && p[1] == '0' && p[2] == '.') {
        p[1] = '-';
        p++;
    }
    strcpy(buf, p);
}

/* ------------------------------------------------------------------------ */
/* Числа                                                                     */
/* ------------------------------------------------------------------------ */

static int f_abs(Interp *I, Value *a, int n, Value *r)
{
    (void)n;
    return need_num(I, a) && ret_num(r, a->t, fabs(a->n));
}

static int f_sgn(Interp *I, Value *a, int n, Value *r)
{
    (void)n;
    return need_num(I, a) && ret_num(r, VT_INT, a->n > 0 ? 1 : a->n < 0 ? -1 : 0);
}

static int f_int(Interp *I, Value *a, int n, Value *r)
{
    (void)n;
    return need_num(I, a) && ret_num(r, a->t, floor(a->n));
}

static int f_fix(Interp *I, Value *a, int n, Value *r)
{
    (void)n;
    return need_num(I, a) && ret_num(r, a->t, a->n < 0 ? ceil(a->n) : floor(a->n));
}

static int f_cint(Interp *I, Value *a, int n, Value *r)
{
    long x;
    (void)n;
    if (!need_num(I, a) || !bas_to_long(I, a->n, &x))
        return 0;
    if (x < -32768 || x > 32767)
        return bas_fail(I, E_OVERFLOW);
    return ret_num(r, VT_INT, (double)x);
}

static int f_clng(Interp *I, Value *a, int n, Value *r)
{
    long x;
    (void)n;
    return need_num(I, a) && bas_to_long(I, a->n, &x) && ret_num(r, VT_LNG, (double)x);
}

static int f_csng(Interp *I, Value *a, int n, Value *r)
{
    (void)n;
    return need_num(I, a) && ret_num(r, VT_SNG, a->n);
}

static int f_cdbl(Interp *I, Value *a, int n, Value *r)
{
    (void)n;
    return need_num(I, a) && ret_num(r, VT_DBL, a->n);
}

static int f_sqr(Interp *I, Value *a, int n, Value *r)
{
    (void)n;
    if (!need_num(I, a))
        return 0;
    if (a->n < 0)
        return bas_fail(I, E_ILLEGAL);
    return ret_num(r, num_type(a), sqrt(a->n));
}

static int f_sin(Interp *I, Value *a, int n, Value *r) { (void)n; return need_num(I, a) && ret_num(r, num_type(a), sin(a->n)); }
static int f_cos(Interp *I, Value *a, int n, Value *r) { (void)n; return need_num(I, a) && ret_num(r, num_type(a), cos(a->n)); }
static int f_tan(Interp *I, Value *a, int n, Value *r) { (void)n; return need_num(I, a) && ret_num(r, num_type(a), tan(a->n)); }
static int f_atn(Interp *I, Value *a, int n, Value *r) { (void)n; return need_num(I, a) && ret_num(r, num_type(a), atan(a->n)); }
static int f_exp(Interp *I, Value *a, int n, Value *r) { (void)n; return need_num(I, a) && ret_num(r, num_type(a), exp(a->n)); }

static int f_log(Interp *I, Value *a, int n, Value *r)
{
    (void)n;
    if (!need_num(I, a))
        return 0;
    if (a->n <= 0)
        return bas_fail(I, E_ILLEGAL);
    return ret_num(r, num_type(a), log(a->n));
}

static int f_rnd(Interp *I, Value *a, int n, Value *r)
{
    if (n && !need_num(I, a))
        return 0;
    return ret_num(r, VT_SNG, bas_rnd(I, n ? a->n : 1));
}

static int f_timer(Interp *I, Value *a, int n, Value *r)
{
    time_t t = time(0);
    (void)I; (void)a; (void)n;
    return ret_num(r, VT_SNG, (double)(t % 86400) + (double)(clock() % CLOCKS_PER_SEC) / CLOCKS_PER_SEC);
}

/* ------------------------------------------------------------------------ */
/* Строки                                                                    */
/* ------------------------------------------------------------------------ */

static int f_len(Interp *I, Value *a, int n, Value *r)
{
    (void)n;
    return need_str(I, a) && ret_num(r, VT_LNG, (double)strlen(a->s));
}

static int f_left(Interp *I, Value *a, int n, Value *r)
{
    long k;
    int len;
    (void)n;
    if (!need_str(I, a) || !int_arg(I, &a[1], 0, 32767, &k))
        return 0;
    len = (int)strlen(a->s);
    return ret_strn(I, r, a->s, k < len ? (int)k : len);
}

static int f_right(Interp *I, Value *a, int n, Value *r)
{
    long k;
    int len;
    (void)n;
    if (!need_str(I, a) || !int_arg(I, &a[1], 0, 32767, &k))
        return 0;
    len = (int)strlen(a->s);
    if (k > len)
        k = len;
    return ret_strn(I, r, a->s + len - k, (int)k);
}

static int f_mid(Interp *I, Value *a, int n, Value *r)
{
    long start, k = 32767;
    int len;
    if (!need_str(I, a) || !int_arg(I, &a[1], 1, 32767, &start)
        || (n > 2 && !int_arg(I, &a[2], 0, 32767, &k)))
        return 0;
    len = (int)strlen(a->s);
    if (start > len)
        return ret_str(I, r, "");
    if (k > len - start + 1)
        k = len - start + 1;
    return ret_strn(I, r, a->s + start - 1, (int)k);
}

static int f_instr(Interp *I, Value *a, int n, Value *r)
{
    long start = 1;
    const char *s, *what, *p;
    if (n == 3) {
        if (!int_arg(I, a, 1, 32767, &start))
            return 0;
        a++;
    }
    if (!need_str(I, &a[0]) || !need_str(I, &a[1]))
        return 0;
    s = a[0].s;
    what = a[1].s;
    if (start > (long)strlen(s) + 1)
        return ret_num(r, VT_INT, 0);
    p = strstr(s + start - 1, what);
    return ret_num(r, VT_INT, p ? (double)(p - s + 1) : 0);
}

static int f_chr(Interp *I, Value *a, int n, Value *r)
{
    long c;
    char ch;
    (void)n;
    if (!int_arg(I, a, 0, 255, &c))
        return 0;
    ch = (char)c;
    return ret_strn(I, r, &ch, 1);
}

static int f_asc(Interp *I, Value *a, int n, Value *r)
{
    (void)n;
    if (!need_str(I, a))
        return 0;
    if (!a->s[0])
        return bas_fail(I, E_ILLEGAL);
    return ret_num(r, VT_INT, (unsigned char)a->s[0]);
}

static int f_str(Interp *I, Value *a, int n, Value *r)
{
    char buf[48];
    (void)n;
    if (!need_num(I, a))
        return 0;
    buf[0] = a->n >= 0 ? ' ' : 0;
    bas_fmt_num(a->n, a->t, buf + (a->n >= 0));
    return ret_str(I, r, buf);
}

static int f_val(Interp *I, Value *a, int n, Value *r)
{
    const char *p;
    (void)n;
    if (!need_str(I, a))
        return 0;
    p = a->s;
    while (*p == ' ')
        p++;
    if (p[0] == '&' && (p[1] == 'H' || p[1] == 'h'))
        return ret_num(r, VT_DBL, (double)strtol(p + 2, 0, 16));
    return ret_num(r, VT_DBL, strtod(p, 0));
}

static int f_hex(Interp *I, Value *a, int n, Value *r)
{
    long x;
    char buf[16];
    (void)n;
    if (!need_num(I, a) || !bas_to_long(I, a->n, &x))
        return 0;
    if (x >= -32768 && x < 0)
        x &= 0xFFFF;                    /* как в QBasic: HEX$(-1) = FFFF */
    snprintf(buf, sizeof buf, "%lX", (unsigned long)x);
    return ret_str(I, r, buf);
}

static int f_oct(Interp *I, Value *a, int n, Value *r)
{
    long x;
    char buf[16];
    (void)n;
    if (!need_num(I, a) || !bas_to_long(I, a->n, &x))
        return 0;
    if (x >= -32768 && x < 0)
        x &= 0xFFFF;
    snprintf(buf, sizeof buf, "%lo", (unsigned long)x);
    return ret_str(I, r, buf);
}

static int f_ucase(Interp *I, Value *a, int n, Value *r)
{
    char *p;
    (void)n;
    if (!need_str(I, a) || !ret_str(I, r, a->s))
        return 0;
    for (p = r->s; *p; p++)
        *p = (char)toupper((unsigned char)*p);
    return 1;
}

static int f_lcase(Interp *I, Value *a, int n, Value *r)
{
    char *p;
    (void)n;
    if (!need_str(I, a) || !ret_str(I, r, a->s))
        return 0;
    for (p = r->s; *p; p++)
        *p = (char)tolower((unsigned char)*p);
    return 1;
}

static int f_ltrim(Interp *I, Value *a, int n, Value *r)
{
    const char *p;
    (void)n;
    if (!need_str(I, a))
        return 0;
    for (p = a->s; *p == ' '; p++)
        ;
    return ret_str(I, r, p);
}

static int f_rtrim(Interp *I, Value *a, int n, Value *r)
{
    int len;
    (void)n;
    if (!need_str(I, a))
        return 0;
    len = (int)strlen(a->s);
    while (len > 0 && a->s[len - 1] == ' ')
        len--;
    return ret_strn(I, r, a->s, len);
}

static int fill(Interp *I, Value *r, long k, char c)
{
    char *p = malloc(k + 1);
    if (!p)
        return bas_fail(I, E_MEMORY);
    memset(p, c, k);
    p[k] = 0;
    r->t = VT_STR;
    r->s = p;
    return 1;
}

static int f_space(Interp *I, Value *a, int n, Value *r)
{
    long k;
    (void)n;
    return int_arg(I, a, 0, 32767, &k) && fill(I, r, k, ' ');
}

static int f_string(Interp *I, Value *a, int n, Value *r)
{
    long k, c;
    (void)n;
    if (!int_arg(I, a, 0, 32767, &k))
        return 0;
    if (a[1].t == VT_STR) {
        if (!a[1].s[0])
            return bas_fail(I, E_ILLEGAL);
        c = (unsigned char)a[1].s[0];
    } else if (!int_arg(I, &a[1], 0, 255, &c)) {
        return 0;
    }
    return fill(I, r, k, (char)c);
}

/* ------------------------------------------------------------------------ */
/* Экран и клавиатура                                                        */
/* ------------------------------------------------------------------------ */

static int f_inkey(Interp *I, Value *a, int n, Value *r)
{
    BasScreen *s = bas_screen(I);
    int k = s->inkey ? s->inkey(s) : 0;
    char buf[2];
    (void)a; (void)n;
    if (k == 0)
        return ret_str(I, r, "");
    if (k > 255) {                      /* особая клавиша: CHR$(0) + код */
        buf[0] = 0;
        buf[1] = (char)(k >> 8);
        return ret_strn(I, r, buf, 2);
    }
    buf[0] = (char)k;
    return ret_strn(I, r, buf, 1);
}

static int f_csrlin(Interp *I, Value *a, int n, Value *r)
{
    BasScreen *s = bas_screen(I);
    (void)a; (void)n;
    return ret_num(r, VT_INT, s->row(s));
}

static int f_pos(Interp *I, Value *a, int n, Value *r)
{
    BasScreen *s = bas_screen(I);
    (void)a; (void)n;
    return ret_num(r, VT_INT, s->col(s));
}

const BasFunc bas_funcs[] = {
    { "ABS", 1, 1, f_abs },       { "ASC", 1, 1, f_asc },       { "ATN", 1, 1, f_atn },
    { "CDBL", 1, 1, f_cdbl },     { "CHR$", 1, 1, f_chr },      { "CINT", 1, 1, f_cint },
    { "CLNG", 1, 1, f_clng },     { "COS", 1, 1, f_cos },       { "CSNG", 1, 1, f_csng },
    { "CSRLIN", 0, 0, f_csrlin }, { "EXP", 1, 1, f_exp },       { "FIX", 1, 1, f_fix },
    { "HEX$", 1, 1, f_hex },      { "INKEY$", 0, 0, f_inkey },  { "INSTR", 2, 3, f_instr },
    { "INT", 1, 1, f_int },       { "LCASE$", 1, 1, f_lcase },  { "LEFT$", 2, 2, f_left },
    { "LEN", 1, 1, f_len },       { "LOG", 1, 1, f_log },       { "LTRIM$", 1, 1, f_ltrim },
    { "MID$", 2, 3, f_mid },      { "OCT$", 1, 1, f_oct },      { "POINT", 2, 2, g_point },
    { "POS", 1, 1, f_pos },
    { "RIGHT$", 2, 2, f_right },  { "RND", 0, 1, f_rnd },       { "RTRIM$", 1, 1, f_rtrim },
    { "SGN", 1, 1, f_sgn },       { "SIN", 1, 1, f_sin },       { "SPACE$", 1, 1, f_space },
    { "SQR", 1, 1, f_sqr },       { "STR$", 1, 1, f_str },      { "STRING$", 2, 2, f_string },
    { "TAN", 1, 1, f_tan },       { "TIMER", 0, 0, f_timer },   { "UCASE$", 1, 1, f_ucase },
    { "VAL", 1, 1, f_val },
    { 0, 0, 0, 0 }
};

/* ------------------------------------------------------------------------ */
/* Простые операторы                                                         */
/* ------------------------------------------------------------------------ */

static int s_cls(Interp *I)
{
    BasScreen *s = bas_screen(I);
    s->cls(s);
    return 1;
}

/* COLOR [fg][, bg] */
static int s_color(Interp *I)
{
    BasScreen *s = bas_screen(I);
    double fg = -1, bg = -1;
    if (!bas_at_end(I) && !bas_accept(I, ',')) {
        if (!bas_num(I, &fg))
            return 0;
        if (bas_accept(I, ',') && !bas_num(I, &bg))
            return 0;
    } else if (!bas_at_end(I) && !bas_num(I, &bg)) {
        return 0;
    }
    if (s->mode == 13) {                /* SCREEN 13 (шаг 37): COLOR цвет 0..255 */
        if (bg != -1 || fg > 255 || (fg < 0 && fg != -1))
            return bas_fail(I, E_ILLEGAL);
        if (fg >= 0) {
            s->gcolor = (int)fg;
            s->color(s, bas_vga16[(int)fg], -1);
        }
        return 1;
    }
    if (fg > 31 || bg > 15 || (fg < 0 && fg != -1) || (bg < 0 && bg != -1))
        return bas_fail(I, E_ILLEGAL);
    s->color(s, fg >= 0 ? (int)fg & 15 : -1, (int)bg);
    return 1;
}

/* LOCATE [row][, col] */
static int s_locate(Interp *I)
{
    BasScreen *s = bas_screen(I);
    double row = -1, col = -1;
    if (!bas_at_end(I) && !bas_accept(I, ',')) {
        if (!bas_num(I, &row))
            return 0;
        if (bas_accept(I, ',') && !bas_at_end(I) && !bas_num(I, &col))
            return 0;
    } else if (!bas_at_end(I) && !bas_num(I, &col)) {
        return 0;
    }
    while (bas_accept(I, ',')) {        /* курсор, его вид — не нужны */
        double ignore;
        if (!bas_at_end(I) && !bas_num(I, &ignore))
            return 0;
    }
    if ((row != -1 && (row < 1 || row > s->height)) || (col != -1 && (col < 1 || col > s->width)))
        return bas_fail(I, E_ILLEGAL);
    s->locate(s, (int)row, (int)col);
    return 1;
}

static int s_beep(Interp *I)
{
    (void)I;                            /* звука пока нет */
    return 1;
}

static int s_randomize(Interp *I)
{
    double seed;
    if (bas_at_end(I))
        seed = (double)(clock() % 65536);
    else if (!bas_num(I, &seed))
        return 0;
    bas_randomize(I, seed);
    return 1;
}

/* SLEEP [секунды]: без числа — до клавиши */
static int s_sleep(Interp *I)
{
    double sec = 0;
    if (!bas_at_end(I) && !bas_num(I, &sec))
        return 0;
    bas_sleep(I, sec);
    return 1;
}

const BasStmt bas_stmts[] = {
    { "BEEP", s_beep },
    { "CIRCLE", g_circle },
    { "CLS", s_cls },
    { "COLOR", s_color },
    { "LOCATE", s_locate },
    { "PAINT", g_paint },
    { "PRESET", g_preset },
    { "PSET", g_pset },
    { "RANDOMIZE", s_randomize },
    { "SCREEN", g_screen },
    { "SLEEP", s_sleep },
    { 0, 0 }
};

int bi_find_func(const char *name)
{
    int i;
    for (i = 0; bas_funcs[i].name; i++)
        if (strcmp(bas_funcs[i].name, name) == 0)
            return i;
    return -1;
}

int bi_find_stmt(const char *name)
{
    int i;
    for (i = 0; bas_stmts[i].name; i++)
        if (strcmp(bas_stmts[i].name, name) == 0)
            return i;
    return -1;
}
