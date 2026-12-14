/* AsmOS Basic — interp.h: интерпретатор (шаги 35–37).
 *
 * Пошаговый: bas_run(I, n) выполняет не больше n операторов и возвращается
 * — IDE тем временем обрабатывает события окна. Вывод и клавиатура — через
 * BasScreen: в IDE это окно вывода (outwin.c), в basrun — консоль. */
#ifndef INTERP_H
#define INTERP_H
#include "lexer.h"

/* Значение: число (double, тип VT_INT/LNG/SNG/DBL — для точности и
 * вывода) или строка (VT_STR; malloc, владеет тот, у кого значение) */
typedef struct {
    int t;                              /* VT_* */
    double n;
    char *s;
} Value;

/* Экран программы */
typedef struct BasScreen BasScreen;
struct BasScreen {
    void (*print)(BasScreen *, const char *s);  /* \n — новая строка */
    void (*cls)(BasScreen *);
    void (*color)(BasScreen *, int fg, int bg);  /* -1 — не менять */
    void (*locate)(BasScreen *, int row, int col); /* с 1; -1 — не менять */
    int (*col)(BasScreen *);            /* текущий столбец, с 1 */
    int (*row)(BasScreen *);
    int (*inkey)(BasScreen *);          /* нажатая клавиша или 0 (не ждать) */
    /* FUNCTION, вызванная из выражения, выполняется сразу, внутри bas_run
     * (шаг 36). Пока она работает, интерпретатор зовёт idle: block = 0 —
     * раз в 500 операторов, обработать события (Ctrl+Break -> bas_stop);
     * block = 1 — программа ждёт (BAS_INPUT, BAS_SLEEP): дождаться
     * события и передать его (bas_input, bas_wake, bas_stop). NULL — INPUT
     * и SLEEP внутри такой FUNCTION — ошибка */
    void (*idle)(BasScreen *, int block);
    /* Графика (шаг 37, graph.c). SCREEN 13: fb — 320 × 200 точек (цвет
     * 0..255, строка за строкой); set_mode(0 | 13) — сменить режим, экран
     * чистый; fb_dirty — какие точки рисовал интерпретатор (включительно).
     * set_mode = NULL — графики нет */
    int mode;
    unsigned char *fb;
    void (*set_mode)(BasScreen *, int mode);
    void (*fb_dirty)(BasScreen *, int x0, int y0, int x1, int y1);
    int gx, gy, gcolor;                 /* последняя точка, цвет по умолчанию */
    int width, height;                  /* знаков */
    void *data;
};

enum {                                  /* состояние после bas_run */
    BAS_RUNNING,                        /* ещё есть что выполнять */
    BAS_INPUT,                          /* ждёт строку: bas_input */
    BAS_SLEEP,                          /* SLEEP: до bas_wake_time или клавиши */
    BAS_DONE,                           /* программа кончилась */
    BAS_ERROR                           /* ошибка: bas_error_* */
};

enum {                                  /* ошибки (как в QBasic) */
    E_OK, E_SYNTAX, E_DIV0, E_OVERFLOW, E_TYPE, E_NEXT_FOR, E_RETURN_GOSUB,
    E_LABEL, E_ILLEGAL, E_MEMORY, E_ARGS, E_BLOCK, E_WEND, E_LOOP, E_ENDIF,
    E_UNSUPPORTED, E_STRLEN, E_DUPLABEL, E_STOP,
    E_SUBSCRIPT, E_DIMMED, E_OUTDATA, E_STACK, E_PARAM, E_SUBDEF, E_DUPDEF,
    E_NOEND, E_SELECT, E_COUNT
};

typedef struct Interp Interp;

Interp *bas_new(BasScreen *scr);
void bas_free(Interp *I);

/* Программа — строки текста (как в редакторе). Ошибка разбора — BAS_ERROR */
int bas_load(Interp *I, char **lines, int n);
int bas_run(Interp *I, int max_steps);
int bas_input(Interp *I, const char *line);     /* ответ на INPUT -> состояние */
void bas_stop(Interp *I);
int bas_state(const Interp *I);
long bas_wake_time(const Interp *I);    /* SLEEP: до какого clock() (-1 — до клавиши) */
void bas_wake(Interp *I);               /* SLEEP кончился */

int bas_error_code(const Interp *I);
int bas_error_line(const Interp *I);    /* строка текста (с 0) */
const char *bas_error_text(int code);   /* по-английски, как в QBasic */
const char *bas_error_text_ru(int code);

/* --- Для встроенных функций и операторов (builtins.c) ------------------- */
int bas_fail(Interp *I, int code);      /* запомнить ошибку -> 0 */
int bas_expr(Interp *I, Value *v);      /* выражение -> 1, ошибка -> 0 */
int bas_num(Interp *I, double *d);      /* числовое выражение */
int bas_str(Interp *I, char **s);       /* строковое (malloc) */
int bas_accept(Interp *I, int op);      /* следующая лексема — знак op? съесть */
int bas_at_end(Interp *I);              /* конец оператора (: или строки) */
int bas_accept_kw(Interp *I, int kw);   /* ключевое слово kw? съесть (шаг 37) */
int bas_peek_op(Interp *I, int op);     /* следующая лексема — знак op? */
int bas_accept_name(Interp *I, const char *name);  /* имя (заглавными)? съесть */
BasScreen *bas_screen(Interp *I);
double bas_rnd(Interp *I, double arg);
void bas_randomize(Interp *I, double seed);
void bas_sleep(Interp *I, double seconds);
int bas_to_long(Interp *I, double d, long *out);  /* с проверкой переполнения */
char *bas_strdup(const char *s);
void val_free(Value *v);

#endif
