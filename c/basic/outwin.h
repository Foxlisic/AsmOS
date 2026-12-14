/* AsmOS Basic — outwin.h: окно вывода программы (шаг 35).
 * SCREEN 0: рабочая область 320 × 200, системный шрифт 8 × 16 — 40 × 12
 * знаков, 16 цветов (COLOR). Это BasScreen для интерпретатора и строка
 * ввода для INPUT. */
#ifndef OUTWIN_H
#define OUTWIN_H
#include "interp.h"

#define OW_COLS 40
#define OW_ROWS 12
#define OW_W    320
#define OW_H    200
#define OW_KEYS 32                      /* очередь клавиш для INKEY$ */
#define OW_LINE 255                     /* строка ввода */

typedef struct {
    BasScreen scr;                      /* первым: (BasScreen *) == (OutWin *) */
    int win;                            /* окно (-1 — закрыто) */
    unsigned char ch[OW_ROWS][OW_COLS]; /* знак */
    unsigned char at[OW_ROWS][OW_COLS]; /* цвет: текст | фон << 4 */
    unsigned char dirty[OW_ROWS];
    int row, col;                       /* курсор, с 0 */
    int fg, bg;
    int inputting;                      /* идёт ввод строки (INPUT) */
    char line[OW_LINE + 1];
    int len;
    int caret_on;
    int keys[OW_KEYS], khead, ktail;    /* для INKEY$ */
} OutWin;

void ow_init(OutWin *o);
int ow_open(OutWin *o);                 /* новое окно (фокус — ему), чистый экран */
void ow_close(OutWin *o);
void ow_flush(OutWin *o);               /* нарисовать изменённые строки */
void ow_redraw(OutWin *o);
void ow_begin_input(OutWin *o);
/* Клавиша при вводе: 1 — Enter, строка готова (o->line) */
int ow_input_key(OutWin *o, unsigned kev);
void ow_push_key(OutWin *o, unsigned kev);
void ow_blink(OutWin *o);

#endif
