/* AsmOS Basic — graph.h: графика SCREEN 13 (шаг 37).
 *
 * SCREEN 13 — 320 × 200 точек, цвет 0..255. Точки — в BasScreen.fb (их
 * держит хозяин экрана: окно вывода или basrun); рисует интерпретатор, а
 * хозяин показывает изменённое (fb_dirty). Экран AsmOS — 16 цветов, поэтому
 * цвет 0..255 показывается ближайшим из 16 (bas_vga16), а POINT
 * возвращает тот, что был задан. */
#ifndef GRAPH_H
#define GRAPH_H
#include "interp.h"

#define GFX_W 320
#define GFX_H 200

/* Палитра VGA по умолчанию (256) -> ближайший из 16 цветов AsmOS */
extern const unsigned char bas_vga16[256];

/* Операторы (таблица bas_stmts в builtins.c); LINE зовёт interp.c */
int g_screen(Interp *I);
int g_pset(Interp *I);
int g_preset(Interp *I);
int g_line(Interp *I);
int g_circle(Interp *I);
int g_paint(Interp *I);
/* POINT(x, y): цвет точки, -1 — за экраном (таблица bas_funcs) */
int g_point(Interp *I, Value *a, int n, Value *r);

#endif
