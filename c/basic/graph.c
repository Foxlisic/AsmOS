/* AsmOS Basic — graph.c: графика SCREEN 13 (шаг 37).
 *
 *   SCREEN 0 | 13
 *   PSET [STEP](x, y)[, цвет]        PRESET — то же, цвет по умолчанию 0
 *   LINE [[STEP](x1, y1)]-[STEP](x2, y2)[, [цвет][, B | BF]]
 *   CIRCLE [STEP](x, y), r[, [цвет][, [начало][, [конец][, сжатие]]]]
 *   PAINT [STEP](x, y)[, [цвет][, граница]]
 *   POINT(x, y)
 *
 * Последняя точка (для STEP и LINE -(x, y)) и цвет по умолчанию (COLOR) —
 * в BasScreen: gx, gy, gcolor. Точки вне экрана не рисуются. */
#include <math.h>
#include <stdlib.h>
#include <string.h>
#include "graph.h"

const unsigned char bas_vga16[256] = {
     0,  1,  2,  3,  4,  5,  6,  7,  8,  9, 10, 11, 12, 13, 14, 15,
     0,  0,  0,  8,  8,  8,  8,  8,  8,  7,  7,  7,  7,  7, 15, 15,
     1,  9,  9,  5, 13,  5, 12, 12,  4,  6,  6, 14, 14, 14, 10, 10,
     2, 10, 10,  3, 11,  3,  9,  9,  9,  9, 13, 13, 13, 13, 13, 12,
    12, 12, 14, 14, 14, 14, 14, 10, 10, 10, 11, 11, 11, 11, 11,  9,
     7,  7, 15, 15, 15, 15, 15,  7,  7,  7, 15, 15, 15, 15, 15,  7,
     7,  7, 15, 15, 15, 15, 15,  7,  1,  1,  1,  8,  5,  8,  4,  4,
     4,  4,  6,  6,  6,  6,  2,  2,  2,  2,  2,  8,  3,  8,  1,  1,
     8,  8,  8,  8,  8,  8,  8,  8,  8,  8,  8,  8,  8,  8,  8,  8,
     8,  8,  8,  8,  8,  8,  8,  8,  8,  8,  8,  8,  8,  8,  8,  8,
     8,  8,  8,  8,  8,  8,  8,  8,  8,  8,  8,  8,  8,  8,  8,  8,
     0,  0,  0,  0,  8,  0,  0,  0,  0,  0,  0,  0,  8,  0,  0,  0,
     0,  0,  0,  0,  8,  0,  0,  0,  8,  8,  8,  8,  8,  8,  8,  8,
     8,  8,  8,  8,  8,  8,  8,  8,  8,  8,  8,  8,  8,  8,  8,  8,
     8,  8,  8,  8,  8,  8,  8,  8,  8,  8,  8,  8,  8,  8,  8,  8,
     8,  8,  8,  8,  8,  8,  8,  8,  0,  0,  0,  0,  0,  0,  0,  0,
};

#define PI 3.14159265358979

static BasScreen *gfx(Interp *I)
{
    BasScreen *s = bas_screen(I);
    if (s->mode != 13 || !s->fb) {
        bas_fail(I, E_ILLEGAL);         /* графика — только в SCREEN 13 */
        return 0;
    }
    return s;
}

static void plot(BasScreen *s, long x, long y, int c)
{
    if (x >= 0 && x < GFX_W && y >= 0 && y < GFX_H)
        s->fb[y * GFX_W + x] = (unsigned char)c;
}

static int pixel(BasScreen *s, long x, long y)
{
    if (x < 0 || x >= GFX_W || y < 0 || y >= GFX_H)
        return -1;
    return s->fb[y * GFX_W + x];
}

/* Изменился прямоугольник (в пределы экрана) */
static void dirty(BasScreen *s, long x0, long y0, long x1, long y1)
{
    long t;
    if (x0 > x1) { t = x0; x0 = x1; x1 = t; }
    if (y0 > y1) { t = y0; y0 = y1; y1 = t; }
    if (x1 < 0 || y1 < 0 || x0 >= GFX_W || y0 >= GFX_H)
        return;
    if (x0 < 0) x0 = 0;
    if (y0 < 0) y0 = 0;
    if (x1 >= GFX_W) x1 = GFX_W - 1;
    if (y1 >= GFX_H) y1 = GFX_H - 1;
    if (s->fb_dirty)
        s->fb_dirty(s, (int)x0, (int)y0, (int)x1, (int)y1);
}

static int num_long(Interp *I, long *out)
{
    double d;
    return bas_num(I, &d) && bas_to_long(I, d, out);
}

/* [STEP](x, y) -> *x, *y (STEP — от последней точки) */
static int coords(Interp *I, BasScreen *s, long *x, long *y)
{
    int step = bas_accept_kw(I, KW_STEP);
    if (!bas_accept(I, '('))
        return bas_fail(I, E_SYNTAX);
    if (!num_long(I, x) || !bas_accept(I, ',') || !num_long(I, y) || !bas_accept(I, ')'))
        return bas_fail(I, E_SYNTAX);
    if (step) {
        *x += s->gx;
        *y += s->gy;
    }
    return 1;
}

/* Необязательный цвет: «, цвет» или «,» (пропущен) — def */
static int opt_color(Interp *I, int def, int *c)
{
    long v;
    *c = def;
    if (bas_at_end(I) || !bas_accept(I, ','))
        return 1;
    if (bas_at_end(I) || bas_peek_op(I, ','))
        return 1;
    if (!num_long(I, &v))
        return 0;
    if (v < 0 || v > 255)
        return bas_fail(I, E_ILLEGAL);
    *c = (int)v;
    return 1;
}

int g_screen(Interp *I)
{
    BasScreen *s = bas_screen(I);
    long m;
    if (!num_long(I, &m))
        return 0;
    if ((m != 0 && m != 13) || !s->set_mode)
        return bas_fail(I, E_ILLEGAL);
    s->set_mode(s, (int)m);
    s->gx = GFX_W / 2;                  /* как в QBasic: последняя точка — центр */
    s->gy = GFX_H / 2;
    s->gcolor = 15;
    return 1;
}

static int pset(Interp *I, int def)
{
    BasScreen *s = gfx(I);
    long x, y;
    int c;
    if (!s || !coords(I, s, &x, &y) || !opt_color(I, def < 0 ? s->gcolor : def, &c))
        return 0;
    plot(s, x, y, c);
    dirty(s, x, y, x, y);
    s->gx = x;
    s->gy = y;
    return 1;
}

int g_pset(Interp *I) { return pset(I, -1); }
int g_preset(Interp *I) { return pset(I, 0); }

static void line(BasScreen *s, long x0, long y0, long x1, long y1, int c)
{
    long dx = labs(x1 - x0), dy = -labs(y1 - y0), sx = x0 < x1 ? 1 : -1, sy = y0 < y1 ? 1 : -1;
    long err = dx + dy;
    for (;;) {                          /* Брезенхем */
        long e2;
        plot(s, x0, y0, c);
        if (x0 == x1 && y0 == y1)
            break;
        e2 = 2 * err;
        if (e2 >= dy) { err += dy; x0 += sx; }
        if (e2 <= dx) { err += dx; y0 += sy; }
    }
}

int g_line(Interp *I)
{
    BasScreen *s = gfx(I);
    long x0, y0, x1, y1;
    int c, box = 0;
    if (!s)
        return 0;
    x0 = s->gx;
    y0 = s->gy;
    if (!bas_peek_op(I, '-') && !coords(I, s, &x0, &y0))
        return 0;
    if (!bas_accept(I, '-'))
        return bas_fail(I, E_SYNTAX);
    s->gx = x0;                         /* STEP второй точки — от первой */
    s->gy = y0;
    if (!coords(I, s, &x1, &y1) || !opt_color(I, s->gcolor, &c))
        return 0;
    if (bas_accept(I, ',')) {
        if (bas_accept_name(I, "B"))
            box = 1;
        else if (bas_accept_name(I, "BF"))
            box = 2;
        else
            return bas_fail(I, E_SYNTAX);
    }
    if (box == 2) {
        long y, x, xa = x0 < x1 ? x0 : x1, xb = x0 < x1 ? x1 : x0;
        long ya = y0 < y1 ? y0 : y1, yb = y0 < y1 ? y1 : y0;
        for (y = ya; y <= yb; y++)
            for (x = xa; x <= xb; x++)
                plot(s, x, y, c);
    } else if (box == 1) {
        line(s, x0, y0, x1, y0, c);
        line(s, x1, y0, x1, y1, c);
        line(s, x1, y1, x0, y1, c);
        line(s, x0, y1, x0, y0, c);
    } else {
        line(s, x0, y0, x1, y1, c);
    }
    dirty(s, x0, y0, x1, y1);
    s->gx = x1;
    s->gy = y1;
    return 1;
}

/* Угол точки (dx, dy) от центра: 0..2π, против часовой, y — вверх */
static double angle(long dx, long dy)
{
    double a = atan2((double)-dy, (double)dx);
    return a < 0 ? a + 2 * PI : a;
}

static double arc_eps;                  /* полточки в радианах: концы дуги — с запасом */

/* Точка дуги: угол в [a0, a1] (a0 > a1 — дуга через 0) */
static void arc_plot(BasScreen *s, long cx, long cy, long dx, long dy, int c,
                     int arc, double a0, double a1)
{
    if (arc) {
        double a = angle(dx, dy), e = arc_eps;
        if (a0 <= a1 ? (a < a0 - e || a > a1 + e)
                     : (a < a0 - e && a > a1 + e && a > e && a < 2 * PI - e))
            return;
    }
    plot(s, cx + dx, cy + dy, c);
}

int g_circle(Interp *I)
{
    BasScreen *s = gfx(I);
    long cx, cy, rx, ry, x, y;
    double r, aspect = 1, a0 = 0, a1 = 2 * PI, d;
    int c, arc = 0, k, line0 = 0, line1 = 0;
    if (!s || !coords(I, s, &cx, &cy) || !bas_accept(I, ',') || !bas_num(I, &r))
        return s ? bas_fail(I, E_SYNTAX) : 0;
    if (!opt_color(I, s->gcolor, &c))
        return 0;
    for (k = 0; k < 3 && bas_accept(I, ','); k++) {     /* начало, конец, сжатие */
        if (bas_at_end(I) || bas_peek_op(I, ','))
            continue;
        if (!bas_num(I, &d))
            return 0;
        if (k == 2) {
            if (d <= 0)
                return bas_fail(I, E_ILLEGAL);
            aspect = d;
            continue;
        }
        if (fabs(d) > 2 * PI + 1e-9)
            return bas_fail(I, E_ILLEGAL);
        arc = 1;
        if (k == 0) { a0 = fabs(d); line0 = d < 0; }
        else { a1 = fabs(d); line1 = d < 0; }
    }
    rx = (long)floor((aspect <= 1 ? r : r / aspect) + 0.5);
    ry = (long)floor((aspect <= 1 ? r * aspect : r) + 0.5);
    if (rx < 0 || ry < 0)
        return bas_fail(I, E_ILLEGAL);
    arc_eps = 0.5 / (rx > ry ? (rx > 0 ? rx : 1) : (ry > 0 ? ry : 1));
    /* Эллипс средней точкой (при rx = ry — окружность) */
    {
        double rx2 = (double)rx * rx, ry2 = (double)ry * ry, p;
        x = 0;
        y = ry;
        p = ry2 - rx2 * ry + 0.25 * rx2;
        while (ry2 * x <= rx2 * y) {
            arc_plot(s, cx, cy, x, -y, c, arc, a0, a1);
            arc_plot(s, cx, cy, -x, -y, c, arc, a0, a1);
            arc_plot(s, cx, cy, x, y, c, arc, a0, a1);
            arc_plot(s, cx, cy, -x, y, c, arc, a0, a1);
            x++;
            if (p < 0)
                p += ry2 * (2 * x + 1);
            else {
                y--;
                p += ry2 * (2 * x + 1) - 2 * rx2 * y;
            }
        }
        p = ry2 * (x + 0.5) * (x + 0.5) + rx2 * (y - 1.0) * (y - 1.0) - rx2 * ry2;
        while (y >= 0) {
            arc_plot(s, cx, cy, x, -y, c, arc, a0, a1);
            arc_plot(s, cx, cy, -x, -y, c, arc, a0, a1);
            arc_plot(s, cx, cy, x, y, c, arc, a0, a1);
            arc_plot(s, cx, cy, -x, y, c, arc, a0, a1);
            y--;
            if (p > 0)
                p += rx2 * (1 - 2 * y);
            else {
                x++;
                p += 2 * ry2 * x + rx2 * (1 - 2 * y);
            }
        }
    }
    if (line0)                          /* отрицательный угол — радиус к концу дуги */
        line(s, cx, cy, cx + (long)floor(rx * cos(a0) + 0.5), cy - (long)floor(ry * sin(a0) + 0.5), c);
    if (line1)
        line(s, cx, cy, cx + (long)floor(rx * cos(a1) + 0.5), cy - (long)floor(ry * sin(a1) + 0.5), c);
    dirty(s, cx - rx, cy - ry, cx + rx, cy + ry);
    s->gx = cx;
    s->gy = cy;
    return 1;
}

/* PAINT: заливка строками от точки до цвета границы */
int g_paint(Interp *I)
{
    BasScreen *s = gfx(I);
    long x, y, *stack, n = 0, cap = 1024, minx, maxx, miny, maxy;
    int c, border;
    if (!s || !coords(I, s, &x, &y) || !opt_color(I, s->gcolor, &c) || !opt_color(I, c, &border))
        return 0;
    s->gx = x;
    s->gy = y;
    if (pixel(s, x, y) < 0 || pixel(s, x, y) == border || pixel(s, x, y) == c)
        return 1;
    if (!(stack = malloc(cap * 2 * sizeof *stack)))
        return bas_fail(I, E_MEMORY);
    minx = maxx = x;
    miny = maxy = y;
    stack[n * 2] = x;
    stack[n * 2 + 1] = y;
    n++;
    while (n > 0) {
        long l, r, sy, i;
        n--;
        x = stack[n * 2];
        y = stack[n * 2 + 1];
        if (pixel(s, x, y) == border || pixel(s, x, y) == c || pixel(s, x, y) < 0)
            continue;
        for (l = x; l > 0 && pixel(s, l - 1, y) != border && pixel(s, l - 1, y) != c; l--)
            ;
        for (r = x; r < GFX_W - 1 && pixel(s, r + 1, y) != border && pixel(s, r + 1, y) != c; r++)
            ;
        for (i = l; i <= r; i++)
            plot(s, i, y, c);
        if (l < minx) minx = l;
        if (r > maxx) maxx = r;
        if (y < miny) miny = y;
        if (y > maxy) maxy = y;
        for (sy = y - 1; sy <= y + 1; sy += 2) {        /* строки выше и ниже */
            int in = 0;
            if (sy < 0 || sy >= GFX_H)
                continue;
            for (i = l; i <= r; i++) {
                int p = pixel(s, i, sy), ok = p != border && p != c;
                if (ok && !in) {
                    if (n == cap) {
                        long *ns = realloc(stack, cap * 4 * sizeof *stack);
                        if (!ns) {
                            free(stack);
                            return bas_fail(I, E_MEMORY);
                        }
                        stack = ns;
                        cap *= 2;
                    }
                    stack[n * 2] = i;
                    stack[n * 2 + 1] = sy;
                    n++;
                }
                in = ok;
            }
        }
    }
    free(stack);
    dirty(s, minx, miny, maxx, maxy);
    return 1;
}

int g_point(Interp *I, Value *a, int n, Value *r)
{
    BasScreen *s = gfx(I);
    long x, y;
    (void)n;
    if (!s || a[0].t == VT_STR || a[1].t == VT_STR)
        return s ? bas_fail(I, E_TYPE) : 0;
    if (!bas_to_long(I, a[0].n, &x) || !bas_to_long(I, a[1].n, &y))
        return 0;
    r->t = VT_INT;
    r->n = pixel(s, x, y);
    return 1;
}
