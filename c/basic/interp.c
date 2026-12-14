/* AsmOS Basic — interp.c: интерпретатор (шаги 35–37).
 *
 * Программа перед запуском разобрана на лексемы (lexer.c). Счётчик
 * команд — (строка, лексема). Один шаг — один оператор. Стеки FOR, GOSUB и
 * вызовов SUB — свои, в данных интерпретатора, а не стек процессора: между
 * шагами интерпретатор отдаёт управление IDE. Парные конструкции
 * (WHILE/WEND, DO/LOOP, блочный IF, FOR/NEXT при пропуске) ищутся
 * просмотром лексем.
 *
 * Типы — как в QBasic: % INTEGER, & LONG, ! SINGLE (по умолчанию), #
 * DOUBLE, $ STRING. Числа хранятся в double; у SINGLE точность float;
 * INTEGER, вышедший за 16 бит в выражении, становится LONG; за 32 бита —
 * ошибка Overflow.
 *
 * Шаг 37: PRINT USING, SELECT CASE; графика SCREEN 13 — в graph.c.
 *
 * Шаг 36: массивы, DATA/READ, SUB и FUNCTION.
 *   - Значение переменной или элемента массива — ячейка Cell. Параметр,
 *     переданный по ссылке, — переменная процедуры, чья ячейка — чужая.
 *   - Переменные — в областях (Scope): общая (модуль), у каждого вызова —
 *     своя, у STATIC-процедуры — ещё постоянная. Имя ищется в своей
 *     области, потом среди SHARED и CONST модуля.
 *   - CALL / END SUB — кадр в стеке вызовов, как GOSUB / RETURN.
 *   - FUNCTION из выражения выполняется сразу (run_nested): выражение
 *     вычисляется рекурсией Си и не может прерваться посередине. */
#include <ctype.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include "interp.h"
#include "builtins.h"
#include "graph.h"

#define FOR_MAX    64
#define GOSUB_MAX  256
#define HASH       128
#define STR_MAX    32767                /* длина строки Бейсика */
#define DIM_MAX    8                    /* измерений массива */
#define PARAM_MAX  16                   /* параметров процедуры */
#define FRAME_MAX  2000                 /* вложенных вызовов SUB/FUNCTION */
#define NEST_MAX   200                  /* FUNCTION из выражения — рекурсия Си */
#define ELEM_MAX   4000000L             /* элементов массива */
#define KEY_MAX    48                   /* имя с суффиксом и «(» */
#define IDLE_STEPS 500                  /* FUNCTION: idle(0) раз в столько */

typedef struct { int line, tok; } Pos;

typedef struct {                        /* значение переменной / элемента */
    double n;
    char *s;                            /* строка (NULL = ""), владеет хозяин */
} Cell;

enum {
    V_ARRAY = 1,                        /* массив (имя с «(») */
    V_SHARED = 2,                       /* DIM SHARED: видна в процедурах */
    V_CONST = 4,                        /* CONST */
    V_REF = 8                           /* c — чужая ячейка (параметр по ссылке) */
};

typedef struct Var {
    struct Var *next;
    char *name;                         /* заглавными, с суффиксом; массив — «A!(» */
    int t;                              /* VT_* */
    int flags;
    struct Var *alias;                  /* SHARED, STATIC, параметр-массив: настоящая */
    Cell own, *c;                       /* простая: c = &own или чужая (V_REF) */
    int nd;                             /* массив: измерений (0 — ещё нет) */
    long lb[DIM_MAX], ub[DIM_MAX];
    long cnt;
    Cell *elem;
    int locks;                          /* элемент передан по ссылке: нельзя ERASE */
} Var;

typedef struct Decl {                   /* DIM x AS тип: x без суффикса — этот тип */
    struct Decl *next;
    char *name;
    int t;
} Decl;

typedef struct {
    Var *vars[HASH];
    Decl *decls;
} Scope;

typedef struct {
    char *base;                         /* имя без суффикса */
    char suffix;                        /* суффикс или 0 */
    int t;                              /* AS тип или -1 */
    int array;                          /* a() */
} Param;

typedef struct {
    char *name;                         /* без суффикса, заглавными */
    int func;                           /* FUNCTION */
    int t;                              /* тип результата */
    int line, end;                      /* строки заголовка и END SUB/FUNCTION */
    int np;
    Param p[PARAM_MAX];
    int stat;                           /* SUB x STATIC: переменные — постоянные */
    Scope statics;                      /* переменные STATIC */
} Proc;

typedef struct {
    int proc;
    Scope sc;                           /* локальные переменные и параметры */
    Pos ret;                            /* куда вернуться */
    int nfor0, ngosub0;                 /* глубина стеков FOR/GOSUB при входе */
    int nested;                         /* FUNCTION из выражения */
    Cell result;                        /* значение FUNCTION */
    Var *locked[PARAM_MAX];             /* массивы, чей элемент передан по ссылке */
    int nlocked;
} Frame;

typedef struct {
    Cell *c;
    int t;
    double limit, step;
    Pos body;                           /* после оператора FOR */
} ForFrame;

typedef struct {                        /* значение из DATA */
    char *text;
    int line;
} DataItem;

typedef struct {                        /* ссылка на ячейку: присвоение, INPUT, READ */
    Cell *c;
    int t;
    Var *var;                           /* чья (NULL — результат FUNCTION) */
} LVal;

struct Interp {
    BasScreen *scr;
    Line *lines;
    int *lproc;                         /* строка -> процедура или -1 (модуль) */
    int n;
    Pos pc;
    int state;
    int err, err_line;
    Scope global;
    int deftype[26];                    /* DEFINT A-Z ...: тип имени без суффикса */
    int base;                           /* OPTION BASE */
    Proc *procs;
    int nproc;
    Frame **frames;
    int nframe, capframe;
    int nest;                           /* глубина FUNCTION из выражений */
    Value fret;                         /* результат последней FUNCTION */
    ForFrame fors[FOR_MAX];
    int nfor;
    Pos gosubs[GOSUB_MAX];
    int ngosub;
    DataItem *data;
    int ndata, data_pos;
    Pos input_at;                       /* INPUT: начало оператора */
    Pos input_vars;                     /* INPUT: список переменных */
    int input_whole;                    /* LINE INPUT */
    int inline_then;                    /* строчный IF: дальше — оператор без «:» */
    long wake;
    unsigned long seed;
    double last_rnd;
};

static const char *const err_en[E_COUNT] = {
    "No error", "Syntax error", "Division by zero", "Overflow", "Type mismatch",
    "NEXT without FOR", "RETURN without GOSUB", "Label not defined",
    "Illegal function call", "Out of memory", "Wrong number of arguments",
    "Block structure error", "WHILE without WEND", "DO without LOOP",
    "IF without END IF", "Not supported yet", "String too long",
    "Duplicate label", "Stopped",
    "Subscript out of range", "Array already dimensioned", "Out of DATA",
    "Out of stack space", "Parameter type mismatch", "Subprogram not defined",
    "Duplicate definition", "SUB or FUNCTION without END",
    "SELECT without END SELECT"
};

static const char *const err_ru[E_COUNT] = {
    "Нет ошибки", "Синтаксическая ошибка", "Деление на ноль", "Переполнение",
    "Несоответствие типов", "NEXT без FOR", "RETURN без GOSUB",
    "Метка не найдена", "Недопустимый вызов функции", "Не хватает памяти",
    "Неверное число аргументов", "Ошибка в структуре блоков", "WHILE без WEND",
    "DO без LOOP", "IF без END IF", "Пока не поддерживается", "Слишком длинная строка",
    "Метка определена дважды", "Остановлено",
    "Индекс вне границ массива", "Массив уже объявлен", "Кончились DATA",
    "Слишком глубокая рекурсия", "Тип параметра не совпадает",
    "Процедура не найдена", "Имя уже определено", "SUB или FUNCTION без END",
    "SELECT без END SELECT"
};

const char *bas_error_text(int code)
{
    return code >= 0 && code < E_COUNT ? err_en[code] : "?";
}

const char *bas_error_text_ru(int code)
{
    return code >= 0 && code < E_COUNT ? err_ru[code] : "?";
}

char *bas_strdup(const char *s)
{
    size_t n = strlen(s);
    char *p = malloc(n + 1);
    if (p)
        memcpy(p, s, n + 1);
    return p;
}

void val_free(Value *v)
{
    if (v->t == VT_STR) {
        free(v->s);
        v->s = 0;
    }
}

/* ------------------------------------------------------------------------ */
/* Лексемы                                                                   */
/* ------------------------------------------------------------------------ */

static Tok *cur(Interp *I)
{
    return &I->lines[I->pc.line].t[I->pc.tok];
}

static Tok *peek(Interp *I, int k)
{
    Line *l = &I->lines[I->pc.line];
    int i = I->pc.tok + k;
    return &l->t[i < l->nt ? i : l->nt - 1];
}

static void adv(Interp *I)
{
    if (cur(I)->type != T_END)
        I->pc.tok++;
}

static int is_kw(Tok *t, int kw) { return t->type == T_KW && t->idx == kw; }
static int is_op(Tok *t, int op) { return t->type == T_OP && t->idx == op; }

/* Ошибка запоминается, только пока программа работает: после Ctrl+Break
 * (BAS_DONE) выражения просто сворачиваются */
int bas_fail(Interp *I, int code)
{
    if (I->state == BAS_RUNNING) {
        I->state = BAS_ERROR;
        I->err = code;
        I->err_line = I->pc.line < I->n ? I->lines[I->pc.line].src : -1;
    }
    return 0;
}

int bas_accept(Interp *I, int op)
{
    if (is_op(cur(I), op)) {
        adv(I);
        return 1;
    }
    return 0;
}

static int accept_kw(Interp *I, int kw)
{
    if (is_kw(cur(I), kw)) {
        adv(I);
        return 1;
    }
    return 0;
}

int bas_at_end(Interp *I)
{
    Tok *t = cur(I);
    return t->type == T_END || t->type == T_COLON || is_kw(t, KW_ELSE);
}

int bas_accept_kw(Interp *I, int kw)
{
    return accept_kw(I, kw);
}

int bas_peek_op(Interp *I, int op)
{
    return is_op(cur(I), op);
}

int bas_accept_name(Interp *I, const char *name)
{
    if (cur(I)->type == T_NAME && strcmp(cur(I)->str, name) == 0) {
        adv(I);
        return 1;
    }
    return 0;
}

static int expect(Interp *I, int op)
{
    return bas_accept(I, op) ? 1 : bas_fail(I, E_SYNTAX);
}

static int expect_kw(Interp *I, int kw)
{
    return accept_kw(I, kw) ? 1 : bas_fail(I, E_SYNTAX);
}

BasScreen *bas_screen(Interp *I)
{
    return I->scr;
}

/* Пропустить остаток оператора (до «:» или конца строки) */
static void skip_statement(Interp *I)
{
    while (cur(I)->type != T_END && cur(I)->type != T_COLON)
        adv(I);
}

/* ------------------------------------------------------------------------ */
/* Переменные и массивы                                                      */
/* ------------------------------------------------------------------------ */

static int suffix_type(const char *name)
{
    switch (name[strlen(name) - 1]) {
    case '%': return VT_INT;
    case '&': return VT_LNG;
    case '!': return VT_SNG;
    case '#': return VT_DBL;
    case '$': return VT_STR;
    }
    return -1;
}

static char type_suffix(int t) { return "%&!#$"[t]; }

static unsigned hash(const char *s)
{
    unsigned h = 0;
    while (*s)
        h = h * 31 + (unsigned char)*s++;
    return h % HASH;
}

static const char *cell_str(const Cell *c) { return c->s ? c->s : ""; }

static Scope *cur_scope(Interp *I)
{
    return I->nframe ? &I->frames[I->nframe - 1]->sc : &I->global;
}

static Frame *top_frame(Interp *I)
{
    return I->nframe ? I->frames[I->nframe - 1] : 0;
}

static Decl *find_decl(Scope *sc, const char *name)
{
    Decl *d;
    for (d = sc->decls; d; d = d->next)
        if (strcmp(d->name, name) == 0)
            return d;
    return 0;
}

/* DIM x AS тип, параметр x AS тип: имя без суффикса -> тип */
static int add_decl(Interp *I, Scope *sc, const char *name, int t)
{
    Decl *d = find_decl(sc, name);
    if (d)
        return d->t == t ? 1 : bas_fail(I, E_DUPDEF);
    d = malloc(sizeof *d);
    if (!d || !(d->name = bas_strdup(name))) {
        free(d);
        return bas_fail(I, E_MEMORY);
    }
    d->t = t;
    d->next = sc->decls;
    sc->decls = d;
    return 1;
}

/* Тип имени без суффикса в области sc: AS, иначе DEFtype */
static int name_type(Interp *I, Scope *sc, const char *name)
{
    Decl *d = find_decl(sc, name);
    int c = toupper((unsigned char)name[0]);
    if (d)
        return d->t;
    return c >= 'A' && c <= 'Z' ? I->deftype[c - 'A'] : VT_SNG;
}

/* Ключ переменной: имя с суффиксом, у массива ещё «(» */
static void make_key(Interp *I, Scope *sc, const char *name, int array, char *key)
{
    int n = (int)strlen(name);
    if (n > KEY_MAX - 3)
        n = KEY_MAX - 3;
    memcpy(key, name, n);
    if (suffix_type(name) < 0)
        key[n++] = type_suffix(name_type(I, sc, name));
    if (array)
        key[n++] = '(';
    key[n] = 0;
}

static Var *find_var(Scope *sc, const char *key)
{
    Var *v;
    for (v = sc->vars[hash(key)]; v; v = v->next)
        if (strcmp(v->name, key) == 0)
            return v;
    return 0;
}

static Var *new_var(Interp *I, Scope *sc, const char *key)
{
    Var *v = calloc(1, sizeof *v);
    unsigned h = hash(key);
    int n = (int)strlen(key);
    if (!v || !(v->name = bas_strdup(key))) {
        free(v);
        bas_fail(I, E_MEMORY);
        return 0;
    }
    if (key[n - 1] == '(') {
        v->flags = V_ARRAY;
        v->name[n - 1] = 0;
        v->t = suffix_type(v->name);
        v->name[n - 1] = '(';
    } else {
        v->t = suffix_type(key);
    }
    v->c = &v->own;
    v->next = sc->vars[h];
    sc->vars[h] = v;
    return v;
}

static Var *resolve(Var *v)
{
    while (v && v->alias)
        v = v->alias;
    return v;
}

/* Переменная (array = 1 — массив) по имени из программы. Порядок поиска:
 * своя область; у STATIC-процедуры — её постоянные; SHARED и CONST
 * модуля. Нет — создать (create) в своей области */
static Var *lookup(Interp *I, const char *name, int array, int create)
{
    char key[KEY_MAX];
    Scope *sc = cur_scope(I);
    Var *v;
    make_key(I, sc, name, array, key);
    if ((v = find_var(sc, key)))
        return resolve(v);
    if (I->nframe) {
        Proc *p = &I->procs[top_frame(I)->proc];
        char gkey[KEY_MAX];
        if (p->stat && (v = find_var(&p->statics, key)))
            return resolve(v);
        make_key(I, &I->global, name, array, gkey);
        v = find_var(&I->global, gkey);
        if (v && (v->flags & (V_SHARED | V_CONST)))
            return resolve(v);
        if (p->stat)
            sc = &p->statics;
    }
    return create ? new_var(I, sc, key) : 0;
}

static void free_array(Var *a)
{
    long i;
    if (a->elem && a->t == VT_STR)
        for (i = 0; i < a->cnt; i++)
            free(a->elem[i].s);
    free(a->elem);
    a->elem = 0;
    a->cnt = 0;
    a->nd = 0;
}

static int dim_array(Interp *I, Var *a, int nd, const long *lb, const long *ub)
{
    long cnt = 1;
    int i;
    for (i = 0; i < nd; i++) {
        if (ub[i] < lb[i])
            return bas_fail(I, E_SUBSCRIPT);
        if (ub[i] - lb[i] + 1 > ELEM_MAX || cnt * (ub[i] - lb[i] + 1) > ELEM_MAX)
            return bas_fail(I, E_MEMORY);
        cnt *= ub[i] - lb[i] + 1;
    }
    a->elem = calloc((size_t)cnt, sizeof *a->elem);
    if (!a->elem)
        return bas_fail(I, E_MEMORY);
    a->nd = nd;
    a->cnt = cnt;
    for (i = 0; i < nd; i++) {
        a->lb[i] = lb[i];
        a->ub[i] = ub[i];
    }
    return 1;
}

/* Элемент a(idx...); массив без DIM — как в QBasic, (base TO 10) */
static Cell *array_cell(Interp *I, Var *a, int nidx, const long *idx)
{
    long off = 0;
    int i;
    if (a->nd == 0) {
        long lb[DIM_MAX], ub[DIM_MAX];
        for (i = 0; i < nidx; i++) {
            lb[i] = I->base;
            ub[i] = 10;
        }
        if (!dim_array(I, a, nidx, lb, ub))
            return 0;
    }
    if (nidx != a->nd) {
        bas_fail(I, E_SUBSCRIPT);
        return 0;
    }
    for (i = 0; i < nidx; i++) {
        if (idx[i] < a->lb[i] || idx[i] > a->ub[i]) {
            bas_fail(I, E_SUBSCRIPT);
            return 0;
        }
        off = off * (a->ub[i] - a->lb[i] + 1) + (idx[i] - a->lb[i]);
    }
    return &a->elem[off];
}

static void free_var(Var *v)
{
    if (!v->alias) {
        if (v->flags & V_ARRAY)
            free_array(v);
        else if (!(v->flags & V_REF))
            free(v->own.s);
    }
    free(v->name);
    free(v);
}

static void free_scope(Scope *sc)
{
    int i;
    for (i = 0; i < HASH; i++) {
        while (sc->vars[i]) {
            Var *v = sc->vars[i];
            sc->vars[i] = v->next;
            free_var(v);
        }
    }
    while (sc->decls) {
        Decl *d = sc->decls;
        sc->decls = d->next;
        free(d->name);
        free(d);
    }
}

int bas_to_long(Interp *I, double d, long *out)
{
    double r = rint(d);
    if (r < -2147483648.0 || r > 2147483647.0)
        return bas_fail(I, E_OVERFLOW);
    *out = (long)r;
    return 1;
}

/* Число — к типу t (с проверкой диапазона) */
static int to_type(Interp *I, double d, int t, double *out)
{
    double r;
    switch (t) {
    case VT_INT:
        r = rint(d);
        if (r < -32768.0 || r > 32767.0)
            return bas_fail(I, E_OVERFLOW);
        *out = r;
        return 1;
    case VT_LNG:
        r = rint(d);
        if (r < -2147483648.0 || r > 2147483647.0)
            return bas_fail(I, E_OVERFLOW);
        *out = r;
        return 1;
    case VT_SNG:
        if (fabs(d) > 3.402823e38 && d == d && d - d == 0)
            return bas_fail(I, E_OVERFLOW);
        *out = (float)d;
        return 1;
    default:
        *out = d;
        return 1;
    }
}

/* Присвоить ячейке типа t: она забирает строку значения val */
static int assign(Interp *I, Cell *c, int t, Value *val)
{
    if ((t == VT_STR) != (val->t == VT_STR)) {
        val_free(val);
        return bas_fail(I, E_TYPE);
    }
    if (t == VT_STR) {
        free(c->s);
        c->s = val->s;
        val->s = 0;
        return 1;
    }
    return to_type(I, val->n, t, &c->n);
}

/* Значение ячейки (строка — копия) */
static int cell_value(Interp *I, const Cell *c, int t, Value *v)
{
    v->t = t;
    v->n = c->n;
    v->s = 0;
    if (t == VT_STR && !(v->s = bas_strdup(cell_str(c))))
        return bas_fail(I, E_MEMORY);
    return 1;
}

/* ------------------------------------------------------------------------ */
/* Выражения                                                                 */
/* ------------------------------------------------------------------------ */

static int expr(Interp *I, Value *v);

static int num_value(Value *v, int t, double d)
{
    v->t = t;
    v->n = d;
    v->s = 0;
    return 1;
}

/* Тип результата: INTEGER, вышедший за 16 бит, — LONG; LONG за 32 —
 * переполнение; SINGLE — точность float */
static int fix(Interp *I, Value *v)
{
    if (v->t == VT_INT && (v->n < -32768.0 || v->n > 32767.0))
        v->t = VT_LNG;
    if (v->t == VT_LNG && (v->n < -2147483648.0 || v->n > 2147483647.0))
        return bas_fail(I, E_OVERFLOW);
    if (v->t == VT_SNG)
        return to_type(I, v->n, VT_SNG, &v->n);
    if (v->t == VT_DBL && v->n - v->n != 0 && v->n == v->n)
        return bas_fail(I, E_OVERFLOW);
    return 1;
}

static int max_type(int a, int b) { return a > b ? a : b; }

static int func_call(Interp *I, Value *v)
{
    const BasFunc *f = &bas_funcs[cur(I)->idx];
    Value args[8];
    int n = 0, ok, i;
    adv(I);
    if (bas_accept(I, '(')) {
        if (!bas_accept(I, ')')) {
            do {
                if (n == 8 || !expr(I, &args[n])) {
                    for (i = 0; i < n; i++)
                        val_free(&args[i]);
                    return n == 8 ? bas_fail(I, E_ARGS) : 0;
                }
                n++;
            } while (bas_accept(I, ','));
            if (!expect(I, ')')) {
                for (i = 0; i < n; i++)
                    val_free(&args[i]);
                return 0;
            }
        }
    }
    if (n < f->min_args || n > f->max_args) {
        for (i = 0; i < n; i++)
            val_free(&args[i]);
        return bas_fail(I, E_ARGS);
    }
    memset(v, 0, sizeof *v);
    ok = f->fn(I, args, n, v);
    for (i = 0; i < n; i++)
        val_free(&args[i]);
    return ok ? fix(I, v) : 0;
}

static int call_func(Interp *I, int pi, Value *v);

/* (i, j, ...) — индексы массива; pc на «(» */
static int parse_indices(Interp *I, long *idx, int *n)
{
    *n = 0;
    if (!expect(I, '('))
        return 0;
    do {
        double d;
        if (*n == DIM_MAX)
            return bas_fail(I, E_SUBSCRIPT);
        if (!bas_num(I, &d) || !bas_to_long(I, d, &idx[*n]))
            return 0;
        (*n)++;
    } while (bas_accept(I, ','));
    return expect(I, ')');
}

/* LBOUND(a [, измерение]), UBOUND(...) */
static int bounds(Interp *I, int upper, Value *v)
{
    Var *a;
    double d = 1;
    const char *name;
    adv(I);
    adv(I);
    if (cur(I)->type != T_NAME)
        return bas_fail(I, E_SYNTAX);
    name = cur(I)->str;
    adv(I);
    if (is_op(cur(I), '(') && is_op(peek(I, 1), ')')) {   /* a() */
        adv(I);
        adv(I);
    }
    if (bas_accept(I, ',') && !bas_num(I, &d))
        return 0;
    if (!expect(I, ')'))
        return 0;
    a = lookup(I, name, 1, 0);
    if (!a || a->nd == 0 || d < 1 || d > a->nd)
        return bas_fail(I, E_SUBSCRIPT);
    num_value(v, VT_INT, (double)(upper ? a->ub[(int)d - 1] : a->lb[(int)d - 1]));
    return fix(I, v);
}

/* Куда присваивать: переменная, элемент массива или (в FUNCTION) её имя */
static int lvalue(Interp *I, LVal *lv)
{
    Tok *t = cur(I);
    if (t->type != T_NAME)
        return bas_fail(I, E_SYNTAX);
    if (t->idx > 0) {
        Frame *f = top_frame(I);
        Proc *p = &I->procs[t->idx - 1];
        if (!p->func || !f || f->proc != t->idx - 1 || is_op(peek(I, 1), '('))
            return bas_fail(I, E_DUPDEF);
        adv(I);
        lv->c = &f->result;
        lv->t = p->t;
        lv->var = 0;
        return 1;
    }
    adv(I);
    if (is_op(cur(I), '(')) {
        long idx[DIM_MAX];
        int n;
        Var *a;
        if (!parse_indices(I, idx, &n) || !(a = lookup(I, t->str, 1, 1))
            || !(lv->c = array_cell(I, a, n, idx)))
            return 0;
        lv->t = a->t;
        lv->var = a;
        return 1;
    }
    if (!(lv->var = lookup(I, t->str, 0, 1)))
        return 0;
    lv->c = lv->var->c;
    lv->t = lv->var->t;
    return 1;
}

/* То же для записи: CONST менять нельзя */
static int lvalue_w(Interp *I, LVal *lv)
{
    if (!lvalue(I, lv))
        return 0;
    if (lv->var && (lv->var->flags & V_CONST))
        return bas_fail(I, E_DUPDEF);
    return 1;
}

static int primary(Interp *I, Value *v)
{
    Tok *t = cur(I);
    switch (t->type) {
    case T_NUM:
        adv(I);
        return num_value(v, t->ntype, t->num);
    case T_STR:
        adv(I);
        v->t = VT_STR;
        v->s = bas_strdup(t->str);
        return v->s ? 1 : bas_fail(I, E_MEMORY);
    case T_NAME:
        if (t->idx > 0) {               /* процедура */
            Proc *p = &I->procs[t->idx - 1];
            Frame *f = top_frame(I);
            if (!p->func)
                return bas_fail(I, E_SYNTAX);
            if (f && f->proc == t->idx - 1 && !is_op(peek(I, 1), '(')) {
                adv(I);                 /* в своей FUNCTION имя без скобок — её значение */
                return cell_value(I, &f->result, p->t, v);
            }
            return call_func(I, t->idx - 1, v);
        }
        if ((strcmp(t->str, "LBOUND") == 0 || strcmp(t->str, "UBOUND") == 0)
            && is_op(peek(I, 1), '('))
            return bounds(I, t->str[0] == 'U', v);
        adv(I);
        if (is_op(cur(I), '(')) {       /* элемент массива */
            long idx[DIM_MAX];
            int n;
            Var *a;
            Cell *c;
            if (!parse_indices(I, idx, &n) || !(a = lookup(I, t->str, 1, 1))
                || !(c = array_cell(I, a, n, idx)))
                return 0;
            return cell_value(I, c, a->t, v);
        } else {
            Var *var = lookup(I, t->str, 0, 1);
            return var ? cell_value(I, var->c, var->t, v) : 0;
        }
    case T_FUNC:
        return func_call(I, v);
    case T_OP:
        if (t->idx == '(') {
            adv(I);
            if (!expr(I, v))
                return 0;
            if (!expect(I, ')')) {
                val_free(v);
                return 0;
            }
            return 1;
        }
        break;
    }
    return bas_fail(I, E_SYNTAX);
}

static int need_num(Interp *I, Value *v)
{
    if (v->t == VT_STR) {
        val_free(v);
        return bas_fail(I, E_TYPE);
    }
    return 1;
}

/* ^ — выше унарного минуса: -2^2 = -4 */
static int power(Interp *I, Value *v)
{
    if (!primary(I, v))
        return 0;
    while (is_op(cur(I), '^')) {
        Value b;
        adv(I);
        if (!need_num(I, v) || !primary(I, &b) || !need_num(I, &b))
            return 0;
        if (v->n == 0 && b.n < 0)
            return bas_fail(I, E_DIV0);
        if (v->n < 0 && b.n != floor(b.n))
            return bas_fail(I, E_ILLEGAL);
        v->n = pow(v->n, b.n);
        v->t = max_type(max_type(v->t, b.t), VT_SNG);
        if (!fix(I, v))
            return 0;
    }
    return 1;
}

static int unary(Interp *I, Value *v)
{
    if (bas_accept(I, '-')) {
        if (!unary(I, v) || !need_num(I, v))
            return 0;
        v->n = -v->n;
        return fix(I, v);
    }
    if (bas_accept(I, '+'))
        return unary(I, v) && need_num(I, v);
    return power(I, v);
}

static int mul(Interp *I, Value *v)
{
    if (!unary(I, v))
        return 0;
    while (is_op(cur(I), '*') || is_op(cur(I), '/')) {
        int op = cur(I)->idx;
        Value b;
        adv(I);
        if (!need_num(I, v) || !unary(I, &b) || !need_num(I, &b))
            return 0;
        if (op == '*') {
            v->n *= b.n;
            v->t = max_type(v->t, b.t);
        } else {
            if (b.n == 0)
                return bas_fail(I, E_DIV0);
            v->n /= b.n;
            v->t = max_type(max_type(v->t, b.t), VT_SNG);
        }
        if (!fix(I, v))
            return 0;
    }
    return 1;
}

/* Целые операнды \ и MOD: округление до LONG */
static int int_args(Interp *I, Value *a, Value *b, long *x, long *y)
{
    return bas_to_long(I, a->n, x) && bas_to_long(I, b->n, y);
}

static int idiv(Interp *I, Value *v)
{
    if (!mul(I, v))
        return 0;
    while (is_op(cur(I), '\\')) {
        Value b;
        long x, y;
        adv(I);
        if (!need_num(I, v) || !mul(I, &b) || !need_num(I, &b) || !int_args(I, v, &b, &x, &y))
            return 0;
        if (y == 0)
            return bas_fail(I, E_DIV0);
        v->n = (double)(x / y);
        v->t = (v->t == VT_LNG || b.t == VT_LNG || v->t > VT_LNG || b.t > VT_LNG) ? VT_LNG : VT_INT;
        if (!fix(I, v))
            return 0;
    }
    return 1;
}

static int mod(Interp *I, Value *v)
{
    if (!idiv(I, v))
        return 0;
    while (is_kw(cur(I), KW_MOD)) {
        Value b;
        long x, y;
        adv(I);
        if (!need_num(I, v) || !idiv(I, &b) || !need_num(I, &b) || !int_args(I, v, &b, &x, &y))
            return 0;
        if (y == 0)
            return bas_fail(I, E_DIV0);
        v->n = (double)(x % y);
        v->t = (v->t == VT_INT && b.t == VT_INT) ? VT_INT : VT_LNG;
        if (!fix(I, v))
            return 0;
    }
    return 1;
}

static char *concat(const char *a, const char *b)
{
    size_t na = strlen(a), nb = strlen(b);
    char *p = malloc(na + nb + 1);
    if (p) {
        memcpy(p, a, na);
        memcpy(p + na, b, nb + 1);
    }
    return p;
}

static int add(Interp *I, Value *v)
{
    if (!mod(I, v))
        return 0;
    while (is_op(cur(I), '+') || is_op(cur(I), '-')) {
        int op = cur(I)->idx;
        Value b;
        adv(I);
        if (!mod(I, &b)) {
            val_free(v);
            return 0;
        }
        if (v->t == VT_STR || b.t == VT_STR) {
            char *s;
            if (op != '+' || v->t != b.t) {
                val_free(v);
                val_free(&b);
                return bas_fail(I, E_TYPE);
            }
            s = concat(v->s, b.s);
            val_free(v);
            val_free(&b);
            if (!s)
                return bas_fail(I, E_MEMORY);
            if (strlen(s) > STR_MAX) {
                free(s);
                return bas_fail(I, E_STRLEN);
            }
            v->t = VT_STR;
            v->s = s;
            continue;
        }
        v->n = op == '+' ? v->n + b.n : v->n - b.n;
        v->t = max_type(v->t, b.t);
        if (!fix(I, v))
            return 0;
    }
    return 1;
}

static int relation(Interp *I, Value *v)
{
    if (!add(I, v))
        return 0;
    for (;;) {
        Tok *t = cur(I);
        int op, r;
        Value b;
        if (t->type != T_OP || !(t->idx == '=' || t->idx == '<' || t->idx == '>'
            || t->idx == OP_NE || t->idx == OP_LE || t->idx == OP_GE))
            return 1;
        op = t->idx;
        adv(I);
        if (!add(I, &b)) {
            val_free(v);
            return 0;
        }
        if ((v->t == VT_STR) != (b.t == VT_STR)) {
            val_free(v);
            val_free(&b);
            return bas_fail(I, E_TYPE);
        }
        if (v->t == VT_STR)
            r = strcmp(v->s, b.s);
        else
            r = v->n < b.n ? -1 : v->n > b.n ? 1 : 0;
        val_free(v);
        val_free(&b);
        switch (op) {
        case '=': r = r == 0; break;
        case '<': r = r < 0; break;
        case '>': r = r > 0; break;
        case OP_NE: r = r != 0; break;
        case OP_LE: r = r <= 0; break;
        default: r = r >= 0; break;
        }
        num_value(v, VT_INT, r ? -1 : 0);
    }
}

static int logic_not(Interp *I, Value *v)
{
    if (accept_kw(I, KW_NOT)) {
        long x;
        if (!logic_not(I, v) || !need_num(I, v) || !bas_to_long(I, v->n, &x))
            return 0;
        v->n = (double)~x;
        v->t = v->t == VT_INT ? VT_INT : VT_LNG;
        return fix(I, v);
    }
    return relation(I, v);
}

/* AND, OR, XOR — побитовые над LONG; уровень: 0 — XOR, 1 — OR, 2 — AND */
static int logic(Interp *I, Value *v, int level)
{
    static const int kws[3] = { KW_XOR, KW_OR, KW_AND };
    if (!(level == 2 ? logic_not(I, v) : logic(I, v, level + 1)))
        return 0;
    while (is_kw(cur(I), kws[level])) {
        Value b;
        long x, y;
        adv(I);
        if (!need_num(I, v) || !(level == 2 ? logic_not(I, &b) : logic(I, &b, level + 1))
            || !need_num(I, &b) || !int_args(I, v, &b, &x, &y))
            return 0;
        v->n = (double)(level == 0 ? x ^ y : level == 1 ? x | y : x & y);
        v->t = (v->t == VT_INT && b.t == VT_INT) ? VT_INT : VT_LNG;
        if (!fix(I, v))
            return 0;
    }
    return 1;
}

static int expr(Interp *I, Value *v)
{
    memset(v, 0, sizeof *v);
    return logic(I, v, 0);
}

int bas_expr(Interp *I, Value *v)
{
    return expr(I, v);
}

int bas_num(Interp *I, double *d)
{
    Value v;
    if (!expr(I, &v) || !need_num(I, &v))
        return 0;
    *d = v.n;
    return 1;
}

int bas_str(Interp *I, char **s)
{
    Value v;
    if (!expr(I, &v))
        return 0;
    if (v.t != VT_STR)
        return bas_fail(I, E_TYPE);
    *s = v.s;
    return 1;
}

/* ------------------------------------------------------------------------ */
/* Переходы и поиск парных конструкций                                       */
/* ------------------------------------------------------------------------ */

static int find_label(Interp *I, Tok *t, int *line)
{
    int i, scope = I->pc.line < I->n ? I->lproc[I->pc.line] : -1;
    for (i = 0; i < I->n; i++) {
        if (I->lproc[i] != scope)
            continue;                   /* метки — только своей процедуры */
        if (t->type == T_NUM && I->lines[i].number == (long)t->num && t->num >= 0)
            break;
        if (t->type == T_NAME && I->lines[i].label && strcmp(I->lines[i].label, t->str) == 0)
            break;
    }
    if (i == I->n)
        return bas_fail(I, E_LABEL);
    *line = i;
    return 1;
}

static void jump_line(Interp *I, int line)
{
    I->pc.line = line;
    I->pc.tok = 0;
}

/* Следующая лексема в программе (через строки); 0 — конец программы */
static int next_tok(Interp *I, Pos *p)
{
    if (I->lines[p->line].t[p->tok].type != T_END) {
        p->tok++;
        return 1;
    }
    if (p->line + 1 >= I->n)
        return 0;
    p->line++;
    p->tok = 0;
    return 1;
}

static int prev_tok(Interp *I, Pos *p)
{
    if (p->tok > 0) {
        p->tok--;
        return 1;
    }
    if (p->line == 0)
        return 0;
    p->line--;
    p->tok = I->lines[p->line].nt - 1;
    return 1;
}

static Tok *tok_at(Interp *I, Pos p)
{
    return &I->lines[p.line].t[p.tok];
}

/* Лексема p начинает оператор? (после «:», начала строки) */
static int stmt_start(Interp *I, Pos p)
{
    Tok *pr;
    if (p.tok == 0)
        return 1;
    pr = &I->lines[p.line].t[p.tok - 1];
    return pr->type == T_COLON || is_kw(pr, KW_THEN) || is_kw(pr, KW_ELSE);
}

/* Вперёд от pc до парного close (open увеличивает глубину); EXIT open и
 * END open не считаются. Найдено — pc за ним */
static int skip_to(Interp *I, int open, int close, int err)
{
    Pos p = I->pc;
    int depth = 1;
    while (next_tok(I, &p)) {
        Tok *t = tok_at(I, p);
        if (t->type != T_KW || !stmt_start(I, p))
            continue;
        if (t->idx == open)
            depth++;
        else if (t->idx == close && --depth == 0) {
            I->pc = p;
            adv(I);
            return 1;
        }
    }
    return bas_fail(I, err);
}

/* Назад от pc до парного open (close увеличивает глубину); pc — на нём */
static int back_to(Interp *I, int open, int close, int err)
{
    Pos p = I->pc;
    int depth = 1;
    while (prev_tok(I, &p)) {
        Tok *t = tok_at(I, p);
        if (t->type != T_KW || !stmt_start(I, p))
            continue;
        if (t->idx == close)
            depth++;
        else if (t->idx == open && --depth == 0) {
            I->pc = p;
            return 1;
        }
    }
    return bas_fail(I, err);
}

/* FOR без входа в тело или EXIT FOR: за парный NEXT (NEXT i, j закрывает
 * сразу несколько) */
static int skip_to_next(Interp *I)
{
    Pos p = I->pc;
    int depth = 1;
    while (next_tok(I, &p)) {
        Tok *t = tok_at(I, p);
        if (t->type != T_KW || !stmt_start(I, p))
            continue;
        if (t->idx == KW_FOR)
            depth++;
        else if (t->idx == KW_NEXT) {
            int k = 1;
            Pos q = p;
            next_tok(I, &q);
            if (tok_at(I, q)->type == T_NAME)
                while (next_tok(I, &q) && is_op(tok_at(I, q), ','))
                    if (next_tok(I, &q))
                        k++;
            depth -= k;
            if (depth <= 0) {
                I->pc = p;
                adv(I);
                skip_statement(I);
                return 1;
            }
        }
    }
    return bas_fail(I, E_NEXT_FOR);
}

/* Строка — начало блочного IF («IF ... THEN» и конец строки)? */
static int block_if_line(Interp *I, int li)
{
    Line *l = &I->lines[li];
    return l->nt >= 3 && is_kw(&l->t[0], KW_IF) && is_kw(&l->t[l->nt - 2], KW_THEN);
}

static int line_is(Interp *I, int li, int kw)
{
    return is_kw(&I->lines[li].t[0], kw);
}

static int end_if_line(Interp *I, int li)
{
    Line *l = &I->lines[li];
    return l->nt >= 2 && is_kw(&l->t[0], KW_END) && is_kw(&l->t[1], KW_IF);
}

/* Ложный блочный IF (или ELSEIF): искать ELSEIF / ELSE / END IF своей
 * глубины со строки after */
static int false_block(Interp *I, int after)
{
    int li, depth = 0;
    for (li = after; li < I->n; li++) {
        if (block_if_line(I, li)) {
            depth++;
        } else if (end_if_line(I, li)) {
            if (depth-- == 0) {
                jump_line(I, li + 1);
                return 1;
            }
        } else if (depth == 0 && line_is(I, li, KW_ELSEIF)) {
            double c;
            I->pc.line = li;
            I->pc.tok = 1;
            if (!bas_num(I, &c) || !expect_kw(I, KW_THEN))
                return 0;
            if (c != 0) {
                jump_line(I, li + 1);
                return 1;
            }
        } else if (depth == 0 && line_is(I, li, KW_ELSE)) {
            I->pc.line = li;
            I->pc.tok = 1;              /* операторы после ELSE — тоже */
            return 1;
        }
    }
    return bas_fail(I, E_ENDIF);
}

/* Истинная ветвь блока дошла до ELSE / ELSEIF: за END IF */
static int skip_block_rest(Interp *I)
{
    int li, depth = 0;
    for (li = I->pc.line + 1; li < I->n; li++) {
        if (block_if_line(I, li))
            depth++;
        else if (end_if_line(I, li) && depth-- == 0) {
            jump_line(I, li + 1);
            return 1;
        }
    }
    return bas_fail(I, E_ENDIF);
}

/* ------------------------------------------------------------------------ */
/* Операторы                                                                 */
/* ------------------------------------------------------------------------ */

static void out(Interp *I, const char *s)
{
    I->scr->print(I->scr, s);
}

static void print_value(Interp *I, Value *v)
{
    if (v->t == VT_STR) {
        out(I, v->s);
    } else {
        char buf[48];
        buf[0] = v->n >= 0 ? ' ' : 0;
        bas_fmt_num(v->n, v->t, buf + (v->n >= 0));
        strcat(buf, " ");
        out(I, buf);
    }
}

static void spaces(Interp *I, int n)
{
    char buf[64];
    while (n > 0) {
        int k = n < 63 ? n : 63;
        memset(buf, ' ', k);
        buf[k] = 0;
        out(I, buf);
        n -= k;
    }
}

static int st_print(Interp *I)
{
    int newline = 1;
    while (!bas_at_end(I)) {
        Tok *t = cur(I);
        newline = 1;
        if (bas_accept(I, ';')) {
            newline = 0;
            continue;
        }
        if (bas_accept(I, ',')) {       /* следующая зона по 14 знаков */
            int col = I->scr->col(I->scr), next = ((col - 1) / 14 + 1) * 14 + 1;
            if (next > I->scr->width)
                out(I, "\n");
            else
                spaces(I, next - col);
            newline = 0;
            continue;
        }
        if (t->type == T_NAME && (strcmp(t->str, "TAB") == 0 || strcmp(t->str, "SPC") == 0)
            && is_op(peek(I, 1), '(')) {
            int tab = t->str[0] == 'T';
            double d;
            adv(I);
            adv(I);
            if (!bas_num(I, &d) || !expect(I, ')'))
                return 0;
            if (tab) {
                int col = I->scr->col(I->scr), to = (int)d;
                if (to < 1)
                    to = 1;
                if (to < col)
                    out(I, "\n"), col = 1;
                spaces(I, to - col);
            } else {
                spaces(I, (int)d);
            }
            newline = 0;
            if (bas_at_end(I))
                break;
            continue;
        }
        {
            Value v;
            if (!expr(I, &v))
                return 0;
            print_value(I, &v);
            val_free(&v);
        }
    }
    if (newline)
        out(I, "\n");
    return 1;
}

/* ------------------------------------------------------------------------ */
/* PRINT USING (шаг 37)                                                      */
/* ------------------------------------------------------------------------ */

enum { U_FIRST, U_ALL, U_CHARS, U_NUM };

typedef struct {
    int kind, len;                      /* вид поля, длина в формате */
    int n;                              /* U_CHARS: знаков */
    int w, decs, dot;                   /* позиций до точки, после точки */
    int comma, dollar, star, plus, trail, expo;
} UField;

static int num_start(const char *p)
{
    return *p == '#' || (p[0] == '.' && p[1] == '#') || (p[0] == '$' && p[1] == '$')
           || (p[0] == '*' && p[1] == '*');
}

/* Поле формата с f? 1 — да, u заполнено */
static int using_field(const char *f, UField *u)
{
    const char *p = f;
    memset(u, 0, sizeof *u);
    if (*p == '!') {
        u->kind = U_FIRST;
        u->len = 1;
        return 1;
    }
    if (*p == '&') {
        u->kind = U_ALL;
        u->len = 1;
        return 1;
    }
    if (*p == '\\') {                   /* \   \ — столько знаков, сколько всего */
        const char *q = p + 1;
        while (*q == ' ')
            q++;
        if (*q != '\\')
            return 0;
        u->kind = U_CHARS;
        u->len = u->n = (int)(q - p) + 1;
        return 1;
    }
    u->kind = U_NUM;
    if (*p == '+' && num_start(p + 1)) {
        u->plus = 1;
        u->w++;
        p++;
    }
    if (!num_start(p))
        return 0;
    if (p[0] == '*' && p[1] == '*') {   /* ** — заполнить звёздочками */
        u->star = 1;
        u->w += 2;
        p += 2;
        if (*p == '$') {
            u->dollar = 1;
            u->w++;
            p++;
        }
    } else if (p[0] == '$' && p[1] == '$') {
        u->dollar = 1;
        u->w += 2;
        p += 2;
    }
    while (*p == '#' || *p == ',') {
        if (*p == ',')
            u->comma = 1;
        u->w++;
        p++;
    }
    if (*p == '.') {
        u->dot = 1;
        p++;
        while (*p == '#') {
            u->decs++;
            p++;
        }
    }
    if (strncmp(p, "^^^^^", 5) == 0) {
        u->expo = 5;
        p += 5;
    } else if (strncmp(p, "^^^^", 4) == 0) {
        u->expo = 4;
        p += 4;
    }
    if (!u->plus && (*p == '+' || *p == '-'))
        u->trail = *p++;
    u->len = (int)(p - f);
    return 1;
}

/* Округлить до decs знаков, половину — вверх (как PRINT USING в QBasic;
 * printf округляет к чётному) */
static double half_up(double a, int decs)
{
    double k = pow(10, decs), r;
    if (a * k > 1e15)
        return a;
    r = floor(a * k + 0.5) / k;
    return r;
}

/* Число по полю u -> out */
static void using_num(const UField *u, double v, char *out)
{
    char num[400], left[440], *dot;
    int neg = v < 0, n, i;
    double a = fabs(v);
    if (u->expo) {
        int mi = u->trail ? u->w : u->w - 1, e = 0, k;
        double m;
        if (mi < 0)
            mi = 0;
        if (a != 0)
            e = (int)floor(log10(a)) - (mi > 0 ? mi - 1 : -1);
        for (k = 0; k < 2; k++) {       /* округление может дать лишнюю цифру */
            m = a / pow(10, e);
            snprintf(num, sizeof num, "%.*f", u->decs, half_up(m, u->decs));
            if (a != 0 && (dot = strchr(num, '.'), (int)(dot ? dot - num : (long)strlen(num)) > (mi > 0 ? mi : 0))
                && !(mi == 0 && num[0] == '0'))
                e++;
            else
                break;
        }
        if (mi == 0 && num[0] == '0')   /* .12E+04: целой части нет */
            memmove(num, num + 1, strlen(num));
        n = 0;
        if (!u->trail)
            left[n++] = neg ? '-' : u->plus ? '+' : ' ';
        dot = strchr(num, '.');
        for (i = (int)(dot ? dot - num : (long)strlen(num)); i < mi; i++)
            left[n++] = ' ';
        snprintf(left + n, sizeof left - n, "%sE%c%0*d", num, e < 0 ? '-' : '+',
                 u->expo == 5 ? 3 : 2, e < 0 ? -e : e);
        strcpy(out, left);
        if (u->trail == '+')
            strcat(out, neg ? "-" : "+");
        else if (u->trail == '-')
            strcat(out, neg ? "-" : " ");
        return;
    }
    snprintf(num, sizeof num, "%.*f", u->decs, half_up(a, u->decs));
    if (strtod(num, 0) == 0)
        neg = 0;                        /* -0.001 с двумя знаками — «0.00» */
    dot = strchr(num, '.');
    {
        char ip[400], digits[440];
        int il = dot ? (int)(dot - num) : (int)strlen(num), d = 0;
        memcpy(ip, num, il);
        ip[il] = 0;
        for (i = 0; i < il; i++) {      /* разряды через запятую */
            if (u->comma && i > 0 && (il - i) % 3 == 0)
                digits[d++] = ',';
            digits[d++] = ip[i];
        }
        digits[d] = 0;
        n = 0;
        if (u->plus)
            left[n++] = neg ? '-' : '+';
        else if (neg && !u->trail)
            left[n++] = '-';
        if (u->dollar)
            left[n++] = '$';
        strcpy(left + n, digits);
        /* «0» перед точкой — только если влезает */
        if (strcmp(digits, "0") == 0 && u->dot && (int)strlen(left) > u->w)
            left[n] = 0;
    }
    if ((int)strlen(left) > u->w) {     /* не влезло: % и число целиком */
        out[0] = '%';
        strcpy(out + 1, left);
    } else {
        n = u->w - (int)strlen(left);
        memset(out, u->star ? '*' : ' ', n);
        strcpy(out + n, left);
    }
    if (u->dot)
        strcat(out, dot ? dot : ".");
    if (u->trail == '+')
        strcat(out, neg ? "-" : "+");
    else if (u->trail == '-')
        strcat(out, neg ? "-" : " ");
}

/* Вывести текст формата с *pos до поля (поле — в u). wrap: дойдя до конца,
 * начать сначала (значения ещё есть). 0 — поля нет */
static int using_text(Interp *I, const char *f, int *pos, UField *u, int wrap)
{
    char buf[2] = { 0, 0 };
    int wrapped = 0;
    for (;;) {
        if (!f[*pos]) {
            if (!wrap || wrapped)
                return 0;
            *pos = 0;
            wrapped = 1;
            continue;
        }
        if (f[*pos] == '_' && f[*pos + 1]) {    /* _ — следующий знак как есть */
            buf[0] = f[*pos + 1];
            out(I, buf);
            *pos += 2;
            continue;
        }
        if (using_field(f + *pos, u))
            return 1;
        buf[0] = f[(*pos)++];
        out(I, buf);
    }
}

/* PRINT USING формат$; значения [; | ,] */
static int st_print_using(Interp *I)
{
    char *f;
    int pos = 0, newline = 1, i;
    UField u;
    if (!bas_str(I, &f))
        return 0;
    for (i = 0; f[i] && !using_field(f + i, &u); i += f[i] == '_' && f[i + 1] ? 2 : 1)
        ;
    if (!f[i]) {
        free(f);
        return bas_fail(I, E_ILLEGAL);  /* в формате нет ни одного поля */
    }
    if (!expect(I, ';')) {
        free(f);
        return 0;
    }
    while (!bas_at_end(I)) {
        Value v;
        char buf[512];
        if (bas_accept(I, ';') || bas_accept(I, ',')) {
            newline = 0;
            continue;
        }
        if (!expr(I, &v)) {
            free(f);
            return 0;
        }
        using_text(I, f, &pos, &u, 1);
        pos += u.len;
        if ((u.kind == U_NUM) != (v.t != VT_STR)) {
            val_free(&v);
            free(f);
            return bas_fail(I, E_TYPE);
        }
        if (u.kind == U_NUM) {
            using_num(&u, v.n, buf);
        } else if (u.kind == U_FIRST) {
            buf[0] = v.s[0] ? v.s[0] : ' ';
            buf[1] = 0;
        } else if (u.kind == U_ALL) {
            out(I, v.s);
            buf[0] = 0;
        } else {
            int k, len = (int)strlen(v.s);
            for (k = 0; k < u.n; k++)
                buf[k] = k < len ? v.s[k] : ' ';
            buf[u.n] = 0;
        }
        out(I, buf);
        val_free(&v);
        newline = 1;
    }
    using_text(I, f, &pos, &u, 0);      /* текст после последнего поля */
    free(f);
    if (newline)
        out(I, "\n");
    return 1;
}

/* ------------------------------------------------------------------------ */
/* SELECT CASE (шаг 37)                                                      */
/* ------------------------------------------------------------------------ */

static int select_line(Interp *I, int li) { return line_is(I, li, KW_SELECT); }

static int end_select_line(Interp *I, int li)
{
    Line *l = &I->lines[li];
    return l->nt >= 2 && is_kw(&l->t[0], KW_END) && is_kw(&l->t[1], KW_SELECT);
}

/* За END SELECT своей глубины, искать со строки from */
static int skip_select(Interp *I, int from)
{
    int li, depth = 0;
    for (li = from; li < I->n; li++) {
        if (select_line(I, li))
            depth++;
        else if (end_select_line(I, li) && depth-- == 0) {
            jump_line(I, li + 1);
            return 1;
        }
    }
    return bas_fail(I, E_SELECT);
}

/* Сравнить значение выбора с v: <0, 0, >0 */
static int case_cmp(Interp *I, const Value *sel, Value *v, int *r)
{
    if ((sel->t == VT_STR) != (v->t == VT_STR)) {
        val_free(v);
        return bas_fail(I, E_TYPE);
    }
    if (sel->t == VT_STR)
        *r = strcmp(sel->s, v->s);
    else
        *r = sel->n < v->n ? -1 : sel->n > v->n ? 1 : 0;
    val_free(v);
    return 1;
}

/* Список CASE с pc: 1 и *hit — совпало ли */
static int case_list(Interp *I, const Value *sel, int *hit)
{
    *hit = 0;
    do {
        Value v;
        int r, h = 0;
        if (accept_kw(I, KW_IS)) {      /* IS > 5 */
            Tok *t = cur(I);
            int op;
            if (t->type != T_OP)
                return bas_fail(I, E_SYNTAX);
            op = t->idx;
            adv(I);
            if (!expr(I, &v) || !case_cmp(I, sel, &v, &r))
                return 0;
            switch (op) {
            case '=': h = r == 0; break;
            case '<': h = r < 0; break;
            case '>': h = r > 0; break;
            case OP_NE: h = r != 0; break;
            case OP_LE: h = r <= 0; break;
            case OP_GE: h = r >= 0; break;
            default: return bas_fail(I, E_SYNTAX);
            }
        } else {
            if (!expr(I, &v) || !case_cmp(I, sel, &v, &r))
                return 0;
            if (accept_kw(I, KW_TO)) {  /* 1 TO 5 */
                int r2;
                if (!expr(I, &v) || !case_cmp(I, sel, &v, &r2))
                    return 0;
                h = r >= 0 && r2 <= 0;
            } else {
                h = r == 0;
            }
        }
        if (h)
            *hit = 1;
    } while (bas_accept(I, ','));
    return 1;
}

/* SELECT CASE выражение: к первой подходящей ветви CASE (или CASE ELSE),
 * нет такой — за END SELECT. Ветвь кончается на следующем CASE */
static int st_select(Interp *I)
{
    Value sel;
    int li, depth = 0;
    if (!expect_kw(I, KW_CASE) || !expr(I, &sel))
        return 0;
    if (!bas_at_end(I)) {
        val_free(&sel);
        return bas_fail(I, E_SYNTAX);
    }
    for (li = I->pc.line + 1; li < I->n; li++) {
        if (select_line(I, li)) {
            depth++;
        } else if (end_select_line(I, li)) {
            if (depth-- == 0) {
                jump_line(I, li + 1);
                val_free(&sel);
                return 1;
            }
        } else if (depth == 0 && line_is(I, li, KW_CASE)) {
            int hit;
            I->pc.line = li;
            I->pc.tok = 1;
            if (accept_kw(I, KW_ELSE))
                hit = 1;
            else if (!case_list(I, &sel, &hit)) {
                val_free(&sel);
                return 0;
            }
            if (hit) {                  /* дальше — операторы ветви (и после «:») */
                val_free(&sel);
                if (!bas_at_end(I))
                    return bas_fail(I, E_SYNTAX);
                return 1;
            }
        }
    }
    val_free(&sel);
    return bas_fail(I, E_SELECT);
}

/* INPUT [;] ["подсказка" ;|,] переменные; LINE INPUT [;] ["подсказка" ;] перем$ */
static int st_input(Interp *I, int whole)
{
    int question = 1;
    I->input_at = I->pc;
    bas_accept(I, ';');
    if (cur(I)->type == T_STR) {
        out(I, cur(I)->str);
        adv(I);
        if (bas_accept(I, ','))
            question = 0;
        else if (!expect(I, ';'))
            return 0;
    }
    if (question && !whole)
        out(I, "? ");
    if (cur(I)->type != T_NAME)
        return bas_fail(I, E_SYNTAX);
    I->input_vars = I->pc;
    I->input_whole = whole;
    I->state = BAS_INPUT;
    return 1;
}

/* Значение из ответа на INPUT: число или строка (в кавычках или до запятой) */
static const char *input_item(const char *p, char *buf, int size, int whole)
{
    int n = 0;
    while (*p == ' ' && !whole)
        p++;
    if (*p == '"' && !whole) {
        p++;
        while (*p && *p != '"' && n < size - 1)
            buf[n++] = *p++;
        if (*p == '"')
            p++;
        while (*p == ' ')
            p++;
    } else {
        while (*p && (whole || *p != ',') && n < size - 1)
            buf[n++] = *p++;
        if (!whole)
            while (n > 0 && buf[n - 1] == ' ')
                n--;
    }
    buf[n] = 0;
    return p;
}

int bas_input(Interp *I, const char *line)
{
    const char *p = line;
    int redo = 0;
    if (I->state != BAS_INPUT)
        return I->state;
    I->pc = I->input_vars;
    I->state = BAS_RUNNING;
    for (;;) {
        char buf[256];
        LVal lv;
        Value val;
        if (!lvalue_w(I, &lv))
            return I->state;
        p = input_item(p, buf, sizeof buf, I->input_whole);
        if (lv.t == VT_STR) {
            val.t = VT_STR;
            val.s = bas_strdup(buf);
        } else {
            char *end;
            val.t = VT_DBL;
            val.n = strtod(buf, &end);
            while (*end == ' ')
                end++;
            if (*end || end == buf) {
                if (buf[0] == 0)
                    val.n = 0;          /* пусто — 0, как в QBasic */
                else {
                    redo = 1;
                    break;
                }
            }
            if ((lv.t == VT_INT && (val.n < -32768 || val.n > 32767))
                || (lv.t == VT_LNG && fabs(val.n) > 2147483647.0)) {
                redo = 1;
                break;
            }
        }
        if (!assign(I, lv.c, lv.t, &val))
            return I->state;
        if (!bas_accept(I, ','))
            break;
        if (*p != ',') {
            redo = 1;                   /* значений меньше, чем переменных */
            break;
        }
        p++;
    }
    if (!redo && *p == ',')
        redo = 1;                       /* лишние значения */
    if (redo) {
        out(I, "Redo from start\n");
        I->pc = I->input_at;
        return st_input(I, I->input_whole) ? I->state : I->state;
    }
    skip_statement(I);
    return I->state;
}

static int st_assign(Interp *I)
{
    LVal lv;
    Value val;
    if (!lvalue_w(I, &lv) || !expect(I, '=') || !expr(I, &val))
        return 0;
    return assign(I, lv.c, lv.t, &val);
}

/* CONST имя = выражение [, ...] */
static int st_const(Interp *I)
{
    do {
        Var *v;
        Value val;
        if (cur(I)->type != T_NAME || cur(I)->idx > 0 || is_op(peek(I, 1), '('))
            return bas_fail(I, E_SYNTAX);
        if (!(v = lookup(I, cur(I)->str, 0, 1)))
            return 0;
        adv(I);
        if (!expect(I, '=') || !expr(I, &val) || !assign(I, v->c, v->t, &val))
            return 0;
        v->flags |= V_CONST;
    } while (bas_accept(I, ','));
    return 1;
}

static int st_if(Interp *I)
{
    double c;
    if (!bas_num(I, &c))
        return 0;
    if (!accept_kw(I, KW_THEN) && !is_kw(cur(I), KW_GOTO))
        return bas_fail(I, E_SYNTAX);
    if (cur(I)->type == T_END) {        /* блочный IF */
        if (c != 0)
            return 1;
        return false_block(I, I->pc.line + 1);
    }
    if (c != 0) {
        if (cur(I)->type == T_NUM) {    /* IF ... THEN 100 */
            int li;
            if (!find_label(I, cur(I), &li))
                return 0;
            jump_line(I, li);
        } else {
            I->inline_then = 1;         /* за THEN — сразу оператор */
        }
        return 1;
    }
    /* ложь: к ELSE этой строки или к её концу */
    while (cur(I)->type != T_END && !is_kw(cur(I), KW_ELSE))
        adv(I);
    if (accept_kw(I, KW_ELSE)) {
        if (cur(I)->type == T_NUM) {
            int li;
            if (!find_label(I, cur(I), &li))
                return 0;
            jump_line(I, li);
        } else {
            I->inline_then = 1;
        }
    }
    return 1;
}

static int for_base(Interp *I) { return I->nframe ? top_frame(I)->nfor0 : 0; }
static int gosub_base(Interp *I) { return I->nframe ? top_frame(I)->ngosub0 : 0; }

static int st_for(Interp *I)
{
    Var *var;
    Cell *v;
    Value a;
    double limit, step = 1;
    int i, t;
    if (cur(I)->type != T_NAME || cur(I)->idx > 0 || is_op(peek(I, 1), '('))
        return bas_fail(I, E_SYNTAX);
    if (!(var = lookup(I, cur(I)->str, 0, 1)))
        return 0;
    if (var->flags & V_CONST)
        return bas_fail(I, E_DUPDEF);
    v = var->c;
    t = var->t;
    if (t == VT_STR)
        return bas_fail(I, E_TYPE);
    adv(I);
    if (!expect(I, '=') || !expr(I, &a) || !assign(I, v, t, &a) || !expect_kw(I, KW_TO)
        || !bas_num(I, &limit))
        return 0;
    if (accept_kw(I, KW_STEP) && !bas_num(I, &step))
        return 0;
    if (!bas_at_end(I))
        return bas_fail(I, E_SYNTAX);
    for (i = I->nfor - 1; i >= for_base(I); i--)  /* та же переменная — старый цикл прочь */
        if (I->fors[i].c == v) {
            I->nfor = i;
            break;
        }
    if ((step >= 0 && v->n > limit) || (step < 0 && v->n < limit))
        return skip_to_next(I);
    if (I->nfor == FOR_MAX)
        return bas_fail(I, E_MEMORY);
    I->fors[I->nfor].c = v;
    I->fors[I->nfor].t = t;
    I->fors[I->nfor].limit = limit;
    I->fors[I->nfor].step = step;
    I->fors[I->nfor].body = I->pc;
    I->nfor++;
    return 1;
}

static int st_next(Interp *I)
{
    int base = for_base(I);
    do {
        ForFrame *f;
        int i;
        if (cur(I)->type == T_NAME) {
            Var *v = lookup(I, cur(I)->str, 0, 1);
            if (!v)
                return 0;
            adv(I);
            for (i = I->nfor - 1; i >= base && I->fors[i].c != v->c; i--)
                ;
            if (i < base)
                return bas_fail(I, E_NEXT_FOR);
            I->nfor = i + 1;
        } else if (I->nfor == base) {
            return bas_fail(I, E_NEXT_FOR);
        }
        f = &I->fors[I->nfor - 1];
        if (!to_type(I, f->c->n + f->step, f->t, &f->c->n))
            return 0;
        if ((f->step >= 0 && f->c->n <= f->limit) || (f->step < 0 && f->c->n >= f->limit)) {
            I->pc = f->body;
            return 1;
        }
        I->nfor--;
    } while (bas_accept(I, ','));
    return 1;
}

static int st_while(Interp *I)
{
    double c;
    if (!bas_num(I, &c))
        return 0;
    if (c != 0)
        return 1;
    return skip_to(I, KW_WHILE, KW_WEND, E_WEND);
}

/* DO [WHILE|UNTIL c]: c ложно — за LOOP */
static int st_do(Interp *I)
{
    int w = is_kw(cur(I), KW_WHILE), u = is_kw(cur(I), KW_UNTIL);
    double c;
    if (w || u) {
        adv(I);
        if (!bas_num(I, &c))
            return 0;
        if ((w && c == 0) || (u && c != 0)) {
            if (!skip_to(I, KW_DO, KW_LOOP, E_LOOP))
                return 0;
            skip_statement(I);
        }
    }
    return 1;
}

static int st_loop(Interp *I)
{
    int w = is_kw(cur(I), KW_WHILE), u = is_kw(cur(I), KW_UNTIL);
    double c = 0;
    if (w || u) {
        adv(I);
        if (!bas_num(I, &c))
            return 0;
        if ((w && c == 0) || (u && c != 0))
            return 1;                   /* выйти */
    }
    /* к своему DO (он проверит своё условие) */
    while (prev_tok(I, &I->pc) && !is_kw(cur(I), KW_LOOP))
        ;
    return back_to(I, KW_DO, KW_LOOP, E_LOOP);
}

/* AS тип -> VT_* (pc на имени типа) */
static int as_type(Interp *I, int *t)
{
    static const char *const types[] = { "INTEGER", "LONG", "SINGLE", "DOUBLE", "STRING" };
    int k;
    if (cur(I)->type != T_NAME)
        return bas_fail(I, E_SYNTAX);
    for (k = 0; k < 5 && strcmp(cur(I)->str, types[k]) != 0; k++)
        ;
    if (k == 5)
        return bas_fail(I, E_SYNTAX);
    adv(I);
    *t = k;
    return 1;
}

/* DIM / REDIM [SHARED] имя[(границы)] [AS тип], ...
 * Границы: верхняя или «нижняя TO верхняя» на каждое измерение */
static int st_dim(Interp *I, int redim)
{
    int shared = accept_kw(I, KW_SHARED);
    if (shared && I->nframe)
        return bas_fail(I, E_SYNTAX);   /* DIM SHARED — только в модуле */
    do {
        Tok *t = cur(I);
        long lb[DIM_MAX], ub[DIM_MAX];
        int nd = 0, array = 0, type;
        Var *v;
        if (t->type != T_NAME || t->idx > 0)
            return bas_fail(I, E_SYNTAX);
        adv(I);
        if (bas_accept(I, '(')) {
            array = 1;
            if (!bas_accept(I, ')')) {  /* a() — объявить без размера */
                do {
                    double d;
                    if (nd == DIM_MAX)
                        return bas_fail(I, E_SUBSCRIPT);
                    if (!bas_num(I, &d) || !bas_to_long(I, d, &ub[nd]))
                        return 0;
                    lb[nd] = I->base;
                    if (accept_kw(I, KW_TO)) {
                        lb[nd] = ub[nd];
                        if (!bas_num(I, &d) || !bas_to_long(I, d, &ub[nd]))
                            return 0;
                    }
                    nd++;
                } while (bas_accept(I, ','));
                if (!expect(I, ')'))
                    return 0;
            }
        }
        if (accept_kw(I, KW_AS)) {
            if (suffix_type(t->str) >= 0)
                return bas_fail(I, E_SYNTAX);
            if (!as_type(I, &type) || !add_decl(I, cur_scope(I), t->str, type))
                return 0;
        }
        if (!(v = lookup(I, t->str, array, 1)))
            return 0;
        if (shared)
            v->flags |= V_SHARED;
        if (array && nd > 0) {
            if (v->nd > 0) {
                if (!redim)
                    return bas_fail(I, E_DIMMED);
                if (v->locks)
                    return bas_fail(I, E_ILLEGAL);
                free_array(v);
            }
            if (!dim_array(I, v, nd, lb, ub))
                return 0;
        }
    } while (bas_accept(I, ','));
    return 1;
}

/* ERASE a, b: массив освобождается; при следующем обращении — снова DIM */
static int st_erase(Interp *I)
{
    do {
        Var *a;
        if (cur(I)->type != T_NAME)
            return bas_fail(I, E_SYNTAX);
        a = lookup(I, cur(I)->str, 1, 0);
        adv(I);
        if (!a)
            return bas_fail(I, E_ILLEGAL);
        if (a->locks)
            return bas_fail(I, E_ILLEGAL);
        free_array(a);
    } while (bas_accept(I, ','));
    return 1;
}

/* DEFINT A-Z, I-N ... */
static int st_deftype(Interp *I, int t)
{
    do {
        int from, to;
        Tok *k = cur(I);
        if (k->type != T_NAME || strlen(k->str) != 1)
            return bas_fail(I, E_SYNTAX);
        from = to = k->str[0] - 'A';
        adv(I);
        if (bas_accept(I, '-')) {
            k = cur(I);
            if (k->type != T_NAME || strlen(k->str) != 1)
                return bas_fail(I, E_SYNTAX);
            to = k->str[0] - 'A';
            adv(I);
        }
        if (from < 0 || to > 25 || from > to)
            return bas_fail(I, E_SYNTAX);
        while (from <= to)
            I->deftype[from++] = t;
    } while (bas_accept(I, ','));
    return 1;
}

static int st_swap(Interp *I)
{
    LVal a, b;
    Cell tmp;
    if (!lvalue_w(I, &a) || !expect(I, ',') || !lvalue_w(I, &b))
        return 0;
    if (a.t != b.t)
        return bas_fail(I, E_TYPE);
    tmp = *a.c;
    a.c->n = b.c->n;
    a.c->s = b.c->s;
    b.c->n = tmp.n;
    b.c->s = tmp.s;
    return 1;
}

static int st_goto(Interp *I, int gosub)
{
    int li;
    Tok *t = cur(I);
    if (t->type != T_NUM && t->type != T_NAME)
        return bas_fail(I, E_SYNTAX);
    if (!find_label(I, t, &li))
        return 0;
    adv(I);
    if (gosub) {
        if (I->ngosub == GOSUB_MAX)
            return bas_fail(I, E_STACK);
        I->gosubs[I->ngosub++] = I->pc;
    }
    jump_line(I, li);
    return 1;
}

/* ------------------------------------------------------------------------ */
/* DATA / READ / RESTORE                                                     */
/* ------------------------------------------------------------------------ */

/* Значения DATA строки li (текст после DATA) — в конец I->data */
static int add_data(Interp *I, const char *p, int li)
{
    for (;;) {
        char buf[256];
        int n = 0;
        DataItem *d;
        while (*p == ' ' || *p == '\t')
            p++;
        if (*p == '"') {                /* в кавычках — как есть */
            p++;
            while (*p && *p != '"' && n < 255)
                buf[n++] = *p++;
            if (*p == '"')
                p++;
            while (*p && *p != ',')
                p++;
        } else {
            while (*p && *p != ',' && n < 255)
                buf[n++] = *p++;
            while (n > 0 && (buf[n - 1] == ' ' || buf[n - 1] == '\t'))
                n--;
        }
        buf[n] = 0;
        d = realloc(I->data, (I->ndata + 1) * sizeof *d);
        if (!d)
            return 0;
        I->data = d;
        if (!(d[I->ndata].text = bas_strdup(buf)))
            return 0;
        d[I->ndata].line = li;
        I->ndata++;
        if (*p != ',')
            return 1;
        p++;
    }
}

static int st_read(Interp *I)
{
    do {
        LVal lv;
        Value val;
        DataItem *d;
        if (!lvalue_w(I, &lv))
            return 0;
        if (I->data_pos >= I->ndata)
            return bas_fail(I, E_OUTDATA);
        d = &I->data[I->data_pos++];
        if (lv.t == VT_STR) {
            val.t = VT_STR;
            if (!(val.s = bas_strdup(d->text)))
                return bas_fail(I, E_MEMORY);
        } else {
            char *end;
            const char *p = d->text;
            int radix = 0;
            val.t = VT_DBL;
            val.s = 0;
            if (p[0] == '&') {          /* &H10, &O17, &B101 */
                int c = toupper((unsigned char)p[1]);
                radix = c == 'H' ? 16 : c == 'O' ? 8 : c == 'B' ? 2 : 0;
            }
            if (radix)
                val.n = (double)strtol(p + 2, &end, radix);
            else
                val.n = strtod(p, &end);
            if (*end || (radix && end == p + 2)) {  /* не число: ошибка — в строке DATA */
                bas_fail(I, E_SYNTAX);
                I->err_line = I->lines[d->line].src;
                return 0;
            }
        }
        if (!assign(I, lv.c, lv.t, &val))
            return 0;
    } while (bas_accept(I, ','));
    return 1;
}

/* RESTORE [метка]: READ снова с первого DATA (с метки) */
static int st_restore(Interp *I)
{
    int li = 0;
    if (!bas_at_end(I)) {
        if (!find_label(I, cur(I), &li))
            return 0;
        adv(I);
    }
    for (I->data_pos = 0; I->data_pos < I->ndata && I->data[I->data_pos].line < li;
         I->data_pos++)
        ;
    return 1;
}

/* ------------------------------------------------------------------------ */
/* SUB и FUNCTION                                                            */
/* ------------------------------------------------------------------------ */

static int param_type(Interp *I, Scope *sc, const Param *pa)
{
    if (pa->suffix) {
        char s[2] = { pa->suffix, 0 };
        return suffix_type(s);
    }
    return pa->t >= 0 ? pa->t : name_type(I, sc, pa->base);
}

static void free_frame(Frame *f)
{
    int i;
    for (i = 0; i < f->nlocked; i++)
        f->locked[i]->locks--;
    free_scope(&f->sc);
    free(f->result.s);
    free(f);
}

static Frame *new_frame(Interp *I, int pi)
{
    Proc *p = &I->procs[pi];
    Frame *f = calloc(1, sizeof *f);
    int i;
    if (!f) {
        bas_fail(I, E_MEMORY);
        return 0;
    }
    f->proc = pi;
    for (i = 0; i < p->np; i++)         /* x AS тип -> x без суффикса этого типа */
        if (p->p[i].t >= 0 && !add_decl(I, &f->sc, p->p[i].base, p->p[i].t)) {
            free_frame(f);
            return 0;
        }
    return f;
}

/* Переменная-параметр в области вызова */
static Var *param_var(Interp *I, Frame *f, const Param *pa)
{
    char key[KEY_MAX], name[KEY_MAX];
    snprintf(name, sizeof name, "%s%c", pa->base, pa->suffix ? pa->suffix : 0);
    make_key(I, &f->sc, name, pa->array, key);
    return new_var(I, &f->sc, key);
}

/* Аргумент — просто переменная или элемент массива (до , или ) / конца)?
 * Тогда он передаётся по ссылке */
static int is_ref_arg(Interp *I, int parens)
{
    Tok *t = cur(I);
    int k = 1, depth = 0;
    Tok *e;
    if (t->type != T_NAME || t->idx > 0)
        return 0;
    if (strcmp(t->str, "LBOUND") == 0 || strcmp(t->str, "UBOUND") == 0)
        return 0;
    if (is_op(peek(I, 1), '(')) {       /* a(...): до парной «)» */
        for (k = 1;; k++) {
            e = peek(I, k);
            if (e->type == T_END)
                return 0;
            if (is_op(e, '('))
                depth++;
            else if (is_op(e, ')') && --depth == 0)
                break;
        }
        k++;
    }
    e = peek(I, k);
    return is_op(e, ',') || (parens ? is_op(e, ')')
                                    : e->type == T_END || e->type == T_COLON || is_kw(e, KW_ELSE));
}

/* Аргументы вызова — в параметры кадра f (ещё не в стеке: имена
 * аргументов ищутся в области вызывающего). parens: список в скобках,
 * pc за «(» */
static int bind_args(Interp *I, Frame *f, int parens)
{
    Proc *p = &I->procs[f->proc];
    int i = 0;
    if (parens ? bas_accept(I, ')') : bas_at_end(I))
        return p->np == 0 ? 1 : bas_fail(I, E_ARGS);
    for (;;) {
        Param *pa;
        Var *lv;
        int t;
        if (i >= p->np)
            return bas_fail(I, E_ARGS);
        pa = &p->p[i];
        t = param_type(I, &f->sc, pa);
        if (pa->array) {                /* массив: a() */
            Var *a;
            if (cur(I)->type != T_NAME || !is_op(peek(I, 1), '(') || !is_op(peek(I, 2), ')'))
                return bas_fail(I, E_PARAM);
            if (!(a = lookup(I, cur(I)->str, 1, 1)))
                return 0;
            adv(I);
            adv(I);
            adv(I);
            if (a->t != t)
                return bas_fail(I, E_PARAM);
            if (!(lv = param_var(I, f, pa)))
                return 0;
            lv->alias = a;
        } else if (is_ref_arg(I, parens)) {     /* по ссылке */
            LVal r;
            Pos save = I->pc;
            if (!lvalue(I, &r))
                return 0;
            if (r.var && (r.var->flags & V_CONST)) {
                I->pc = save;           /* константа — копией */
                goto by_value;
            }
            if (r.t != t)
                return bas_fail(I, E_PARAM);
            if (!(lv = param_var(I, f, pa)))
                return 0;
            lv->flags |= V_REF;
            lv->c = r.c;
            if (r.var && (r.var->flags & V_ARRAY)) {    /* элемент: массив не трогать */
                r.var->locks++;
                f->locked[f->nlocked++] = r.var;
            }
        } else {
            Value val;
        by_value:
            if (!expr(I, &val))
                return 0;
            if (!(lv = param_var(I, f, pa)) || !assign(I, lv->c, lv->t, &val))
                return 0;
        }
        i++;
        if (bas_accept(I, ','))
            continue;
        if (parens && !expect(I, ')'))
            return 0;
        break;
    }
    return i == p->np ? 1 : bas_fail(I, E_ARGS);
}

static int push_frame(Interp *I, Frame *f)
{
    if (I->nframe == FRAME_MAX) {
        free_frame(f);
        return bas_fail(I, E_STACK);
    }
    if (I->nframe == I->capframe) {
        int cap = I->capframe ? I->capframe * 2 : 16;
        Frame **p = realloc(I->frames, cap * sizeof *p);
        if (!p) {
            free_frame(f);
            return bas_fail(I, E_MEMORY);
        }
        I->frames = p;
        I->capframe = cap;
    }
    f->nfor0 = I->nfor;
    f->ngosub0 = I->ngosub;
    I->frames[I->nframe++] = f;
    jump_line(I, I->procs[f->proc].line + 1);   /* тело — со следующей строки */
    return 1;
}

/* END SUB / END FUNCTION / EXIT ...: назад к вызову */
static int proc_return(Interp *I, int func)
{
    Frame *f = top_frame(I);
    Proc *p;
    if (!f || I->procs[f->proc].func != func)
        return bas_fail(I, E_BLOCK);
    p = &I->procs[f->proc];
    if (func) {
        val_free(&I->fret);
        if (!cell_value(I, &f->result, p->t, &I->fret))
            return 0;
    }
    I->pc = f->ret;
    I->nfor = f->nfor0;
    I->ngosub = f->ngosub0;
    I->nframe--;
    free_frame(f);
    return 1;
}

/* CALL имя[(аргументы)] или имя [аргументы] (explicit = 0) */
static int st_call(Interp *I, int explicit)
{
    Tok *t = cur(I);
    Frame *f;
    int ok;
    if (t->type != T_NAME)
        return bas_fail(I, E_SYNTAX);
    if (t->idx == 0 || I->procs[t->idx - 1].func)
        return bas_fail(I, E_SUBDEF);
    if (!(f = new_frame(I, t->idx - 1)))
        return 0;
    adv(I);
    if (explicit) {
        ok = bas_accept(I, '(') ? bind_args(I, f, 1) : bind_args(I, f, 0);
    } else {
        /* Box(1, 2) — тоже список в скобках; Box (x) — одно выражение */
        int parens = 0;
        if (is_op(cur(I), '(') && I->procs[f->proc].np > 1) {
            int k, depth = 0;
            for (k = 0;; k++) {
                Tok *e = peek(I, k);
                if (e->type == T_END)
                    break;
                if (is_op(e, '('))
                    depth++;
                else if (is_op(e, ')') && --depth == 0) {
                    e = peek(I, k + 1);
                    parens = e->type == T_END || e->type == T_COLON || is_kw(e, KW_ELSE);
                    break;
                }
            }
        }
        if (parens)
            adv(I);
        ok = bind_args(I, f, parens);
    }
    if (ok && !bas_at_end(I))
        ok = bas_fail(I, E_SYNTAX);
    if (!ok) {
        free_frame(f);
        return 0;
    }
    f->ret = I->pc;
    return push_frame(I, f);
}

static void step(Interp *I);

/* Выполнять, пока кадр base не снят (FUNCTION из выражения) */
static int run_nested(Interp *I, int base)
{
    int steps = 0;
    while (I->nframe > base) {
        switch (I->state) {
        case BAS_RUNNING:
            step(I);
            if (++steps == IDLE_STEPS) {
                steps = 0;
                if (I->scr->idle)
                    I->scr->idle(I->scr, 0);
            }
            break;
        case BAS_INPUT:
        case BAS_SLEEP:
            if (!I->scr->idle)
                return bas_fail(I, E_UNSUPPORTED);
            I->scr->idle(I->scr, 1);
            break;
        default:
            return 0;                   /* ошибка или остановлена */
        }
    }
    return I->state == BAS_RUNNING;
}

/* FUNCTION из выражения: pc на имени */
static int call_func(Interp *I, int pi, Value *v)
{
    Frame *f;
    int ok, then = I->inline_then;
    if (I->nest >= NEST_MAX)
        return bas_fail(I, E_STACK);
    if (!(f = new_frame(I, pi)))
        return 0;
    adv(I);
    ok = bas_accept(I, '(') ? bind_args(I, f, 1)
                            : (I->procs[pi].np == 0 ? 1 : bas_fail(I, E_ARGS));
    if (!ok) {
        free_frame(f);
        return 0;
    }
    f->ret = I->pc;
    f->nested = 1;
    if (!push_frame(I, f))
        return 0;
    I->nest++;
    ok = run_nested(I, I->nframe - 1);
    I->nest--;
    I->inline_then = then;
    if (!ok)
        return 0;
    *v = I->fret;
    I->fret.s = 0;
    return fix(I, v);
}

/* SHARED a, b() [AS тип] (в процедуре): имена — переменные модуля.
 * STATIC a ...: переменные процедуры, которые живут между вызовами */
static int st_shared(Interp *I, int stat)
{
    Frame *f = top_frame(I);
    if (!f)
        return bas_fail(I, E_SYNTAX);
    do {
        Tok *t = cur(I);
        char key[KEY_MAX];
        int array = 0, type;
        Scope *home = stat ? &I->procs[f->proc].statics : &I->global;
        Var *target, *local;
        if (t->type != T_NAME || t->idx > 0)
            return bas_fail(I, E_SYNTAX);
        adv(I);
        if (is_op(cur(I), '(') && is_op(peek(I, 1), ')')) {
            adv(I);
            adv(I);
            array = 1;
        }
        if (accept_kw(I, KW_AS)) {
            if (suffix_type(t->str) >= 0 || !as_type(I, &type)
                || !add_decl(I, &f->sc, t->str, type) || !add_decl(I, home, t->str, type))
                return 0;
        }
        make_key(I, stat ? &f->sc : &I->global, t->str, array, key);
        if (find_var(&f->sc, key))
            continue;                   /* уже есть (STATIC при повторном входе) */
        if (!(target = find_var(home, key)) && !(target = new_var(I, home, key)))
            return 0;
        make_key(I, &f->sc, t->str, array, key);
        if (!(local = new_var(I, &f->sc, key)))
            return 0;
        local->alias = target;
    } while (bas_accept(I, ','));
    return 1;
}

static int st_exit(Interp *I)
{
    if (accept_kw(I, KW_FOR)) {
        if (I->nfor == for_base(I))
            return bas_fail(I, E_NEXT_FOR);
        I->nfor--;
        return skip_to_next(I);
    }
    if (accept_kw(I, KW_DO)) {
        if (!skip_to(I, KW_DO, KW_LOOP, E_LOOP))
            return 0;
        skip_statement(I);
        return 1;
    }
    if (accept_kw(I, KW_SUB))
        return proc_return(I, 0);
    if (accept_kw(I, KW_FUNCTION))
        return proc_return(I, 1);
    return bas_fail(I, E_SYNTAX);
}

/* Один оператор с pc */
static int statement(Interp *I)
{
    Tok *t = cur(I);
    if (t->type == T_STMT) {
        adv(I);
        return bas_stmts[t->idx].fn(I);
    }
    if (t->type == T_NAME) {
        if (t->idx > 0 && !I->procs[t->idx - 1].func)
            return st_call(I, 0);       /* Box 1, 2 — вызов SUB без CALL */
        return st_assign(I);
    }
    if (t->type == T_DATA) {
        adv(I);                         /* DATA при выполнении — ничего */
        return 1;
    }
    if (t->type != T_KW)
        return bas_fail(I, E_SYNTAX);
    adv(I);
    switch (t->idx) {
    case KW_LET: return st_assign(I);
    case KW_PRINT:
        if (accept_kw(I, KW_USING))
            return st_print_using(I);
        return st_print(I);
    case KW_INPUT: return st_input(I, 0);
    case KW_LINE:
        if (accept_kw(I, KW_INPUT))
            return st_input(I, 1);
        return g_line(I);               /* LINE (x1, y1)-(x2, y2) (шаг 37) */
    case KW_IF: return st_if(I);
    case KW_ELSE:
    case KW_ELSEIF:
        if (I->pc.tok == 1)             /* в начале строки — блочный */
            return skip_block_rest(I);
        jump_line(I, I->pc.line + 1);   /* ELSE строчного IF: истина кончилась */
        return 1;
    case KW_END:
        if (accept_kw(I, KW_IF) || accept_kw(I, KW_SELECT))
            return 1;
        if (accept_kw(I, KW_SUB))
            return proc_return(I, 0);
        if (accept_kw(I, KW_FUNCTION))
            return proc_return(I, 1);
        if (!bas_at_end(I))
            return bas_fail(I, E_SYNTAX);
        I->state = BAS_DONE;
        return 1;
    case KW_SYSTEM:
    case KW_STOP:
        I->state = BAS_DONE;
        return 1;
    case KW_FOR: return st_for(I);
    case KW_NEXT: return st_next(I);
    case KW_WHILE: return st_while(I);
    case KW_WEND:
        I->pc.tok--;                    /* к своему WHILE: проверит условие */
        return back_to(I, KW_WHILE, KW_WEND, E_WEND);
    case KW_DO: return st_do(I);
    case KW_LOOP: return st_loop(I);
    case KW_GOTO: return st_goto(I, 0);
    case KW_GOSUB: return st_goto(I, 1);
    case KW_RETURN:
        if (I->ngosub == gosub_base(I))
            return bas_fail(I, E_RETURN_GOSUB);
        I->pc = I->gosubs[--I->ngosub];
        return 1;
    case KW_EXIT: return st_exit(I);
    case KW_CONST: return st_const(I);
    case KW_DIM: return st_dim(I, 0);
    case KW_REDIM: return st_dim(I, 1);
    case KW_ERASE: return st_erase(I);
    case KW_SWAP: return st_swap(I);
    case KW_CALL: return st_call(I, 1);
    case KW_SELECT: return st_select(I);
    case KW_CASE:                       /* ветвь кончилась: за END SELECT */
        return skip_select(I, I->pc.line + 1);
    case KW_SUB:
    case KW_FUNCTION:                   /* модуль дошёл до процедуры: обойти */
        jump_line(I, I->procs[I->lproc[I->pc.line]].end + 1);
        return 1;
    case KW_DECLARE:
        skip_statement(I);              /* процедуры и так известны */
        return 1;
    case KW_SHARED: return st_shared(I, 0);
    case KW_STATIC: return st_shared(I, 1);
    case KW_READ: return st_read(I);
    case KW_RESTORE: return st_restore(I);
    case KW_OPTION: {
        double d;
        if (!expect_kw(I, KW_BASE) || !bas_num(I, &d))
            return 0;
        if (d != 0 && d != 1)
            return bas_fail(I, E_ILLEGAL);
        I->base = (int)d;
        return 1;
    }
    case KW_DEFINT: return st_deftype(I, VT_INT);
    case KW_DEFLNG: return st_deftype(I, VT_LNG);
    case KW_DEFSNG: return st_deftype(I, VT_SNG);
    case KW_DEFDBL: return st_deftype(I, VT_DBL);
    case KW_DEFSTR: return st_deftype(I, VT_STR);
    }
    return bas_fail(I, E_SYNTAX);
}

/* ------------------------------------------------------------------------ */

Interp *bas_new(BasScreen *scr)
{
    Interp *I = calloc(1, sizeof *I);
    if (I) {
        I->scr = scr;
        I->state = BAS_DONE;
        I->seed = 327680;
    }
    return I;
}

static void unload(Interp *I)
{
    int i;
    while (I->nframe > 0)
        free_frame(I->frames[--I->nframe]);
    free(I->frames);
    I->frames = 0;
    I->capframe = 0;
    for (i = 0; i < I->nproc; i++) {
        int k;
        free(I->procs[i].name);
        for (k = 0; k < I->procs[i].np; k++)
            free(I->procs[i].p[k].base);
        free_scope(&I->procs[i].statics);
    }
    free(I->procs);
    I->procs = 0;
    I->nproc = 0;
    for (i = 0; i < I->ndata; i++)
        free(I->data[i].text);
    free(I->data);
    I->data = 0;
    I->ndata = I->data_pos = 0;
    for (i = 0; i < I->n; i++)
        lex_free(&I->lines[i]);
    free(I->lines);
    free(I->lproc);
    I->lines = 0;
    I->lproc = 0;
    I->n = 0;
    free_scope(&I->global);
    val_free(&I->fret);
    I->nfor = I->ngosub = I->nest = 0;
    I->base = 0;
    for (i = 0; i < 26; i++)
        I->deftype[i] = VT_SNG;
}

void bas_free(Interp *I)
{
    if (!I)
        return;
    unload(I);
    free(I);
}

static int load_fail(Interp *I, int code, int li)
{
    I->state = BAS_ERROR;
    I->err = code;
    I->err_line = li;
    return I->state;
}

/* Заголовок SUB/FUNCTION в строке li -> procs[np] */
static int parse_header(Interp *I, int li, Proc *p)
{
    Line *l = &I->lines[li];
    int k = 2, n;
    memset(p, 0, sizeof *p);
    p->func = is_kw(&l->t[0], KW_FUNCTION);
    p->line = li;
    if (l->t[1].type != T_NAME)
        return 0;
    n = (int)strlen(l->t[1].str);
    p->name = bas_strdup(l->t[1].str);
    if (!p->name)
        return 0;
    p->t = VT_SNG;
    if (suffix_type(p->name) >= 0) {
        p->t = suffix_type(p->name);
        p->name[n - 1] = 0;
    } else {
        int c = p->name[0] - 'A';
        p->t = c >= 0 && c < 26 ? I->deftype[c] : VT_SNG;
    }
    if (is_op(&l->t[k], '(')) {
        k++;
        if (!is_op(&l->t[k], ')')) {
            for (;;) {
                Param *pa;
                if (p->np == PARAM_MAX || l->t[k].type != T_NAME)
                    return 0;
                pa = &p->p[p->np++];
                pa->base = bas_strdup(l->t[k].str);
                if (!pa->base)
                    return 0;
                pa->t = -1;
                n = (int)strlen(pa->base);
                if (suffix_type(pa->base) >= 0) {
                    pa->suffix = pa->base[n - 1];
                    pa->base[n - 1] = 0;
                }
                k++;
                if (is_op(&l->t[k], '(') && is_op(&l->t[k + 1], ')')) {
                    pa->array = 1;
                    k += 2;
                }
                if (is_kw(&l->t[k], KW_AS)) {
                    static const char *const types[] = { "INTEGER", "LONG", "SINGLE", "DOUBLE", "STRING" };
                    int ty;
                    k++;
                    if (l->t[k].type != T_NAME || pa->suffix)
                        return 0;
                    for (ty = 0; ty < 5 && strcmp(l->t[k].str, types[ty]) != 0; ty++)
                        ;
                    if (ty == 5)
                        return 0;
                    pa->t = ty;
                    k++;
                }
                if (is_op(&l->t[k], ','))
                    k++;
                else
                    break;
            }
        }
        if (!is_op(&l->t[k], ')'))
            return 0;
        k++;
    }
    if (is_kw(&l->t[k], KW_STATIC)) {
        p->stat = 1;
        k++;
    }
    return l->t[k].type == T_END || l->t[k].type == T_COLON;
}

static int find_proc(Interp *I, const char *name)
{
    char base[KEY_MAX];
    int i, n = (int)strlen(name);
    snprintf(base, sizeof base, "%s", name);
    if (n > 0 && suffix_type(base) >= 0)
        base[n - 1] = 0;
    for (i = 0; i < I->nproc; i++)
        if (strcmp(I->procs[i].name, base) == 0)
            return i;
    return -1;
}

int bas_load(Interp *I, char **text, int n)
{
    int i, j, col, cur_proc = -1;
    unload(I);
    I->err = E_OK;
    I->state = BAS_RUNNING;
    I->pc.line = I->pc.tok = 0;
    I->lines = calloc(n ? n : 1, sizeof *I->lines);
    I->lproc = calloc(n ? n : 1, sizeof *I->lproc);
    if (!I->lines || !I->lproc)
        return load_fail(I, E_MEMORY, 0);
    for (i = 0; i < n; i++, I->n++)
        if (lex_line(text[i], i, &I->lines[i], &col))
            return load_fail(I, E_SYNTAX, i);
    for (i = 0; i < I->n; i++) {        /* метки — без повторов */
        for (j = 0; j < i; j++) {
            if ((I->lines[i].number >= 0 && I->lines[i].number == I->lines[j].number)
                || (I->lines[i].label && I->lines[j].label
                    && strcmp(I->lines[i].label, I->lines[j].label) == 0))
                return load_fail(I, E_DUPLABEL, i);
        }
    }
    /* Процедуры: SUB/FUNCTION ... END SUB/FUNCTION; DATA */
    for (i = 0; i < I->n; i++) {
        Line *l = &I->lines[i];
        for (j = 0; j < l->nt; j++)
            if (l->t[j].type == T_DATA && (j == 0 || l->t[j - 1].type == T_COLON)
                && !add_data(I, l->t[j].str, i))
                return load_fail(I, E_MEMORY, i);
        if (l->t[0].type == T_KW && l->t[0].idx >= KW_DEFDBL && l->t[0].idx <= KW_DEFSTR) {
            /* DEFtype действует по тексту: типы имён процедур — уже с ним */
            static const int types[] = { VT_DBL, VT_INT, VT_LNG, VT_SNG, VT_STR };
            I->pc.line = i;
            I->pc.tok = 1;
            if (!st_deftype(I, types[l->t[0].idx - KW_DEFDBL]))
                return I->state;
        }
        if (is_kw(&l->t[0], KW_SUB) || is_kw(&l->t[0], KW_FUNCTION)) {
            Proc *p;
            if (cur_proc >= 0)
                return load_fail(I, E_BLOCK, i);        /* процедура в процедуре */
            p = realloc(I->procs, (I->nproc + 1) * sizeof *p);
            if (!p)
                return load_fail(I, E_MEMORY, i);
            I->procs = p;
            if (!parse_header(I, i, &p[I->nproc])) {
                I->nproc++;
                return load_fail(I, E_SYNTAX, i);
            }
            I->nproc++;
            for (j = 0; j < I->nproc - 1; j++)
                if (strcmp(p[j].name, p[I->nproc - 1].name) == 0)
                    return load_fail(I, E_DUPDEF, i);
            cur_proc = I->nproc - 1;
        }
        I->lproc[i] = cur_proc;
        if (l->nt >= 2 && is_kw(&l->t[0], KW_END)
            && (is_kw(&l->t[1], KW_SUB) || is_kw(&l->t[1], KW_FUNCTION))) {
            if (cur_proc < 0 || is_kw(&l->t[1], KW_FUNCTION) != I->procs[cur_proc].func)
                return load_fail(I, E_BLOCK, i);
            I->procs[cur_proc].end = i;
            cur_proc = -1;
        }
    }
    if (cur_proc >= 0)
        return load_fail(I, E_NOEND, I->procs[cur_proc].line);
    for (i = 0, j = 0; i < I->n; i++) {  /* SELECT ... END SELECT — парами */
        Line *l = &I->lines[i];
        if (is_kw(&l->t[0], KW_SELECT))
            j++;
        else if (l->nt >= 2 && is_kw(&l->t[0], KW_END) && is_kw(&l->t[1], KW_SELECT)
                 && --j < 0)
            return load_fail(I, E_BLOCK, i);
    }
    if (j > 0) {                        /* незакрытый — последний открытый */
        for (i = I->n - 1, col = 0; i >= 0; i--) {
            Line *l = &I->lines[i];
            if (l->nt >= 2 && is_kw(&l->t[0], KW_END) && is_kw(&l->t[1], KW_SELECT))
                col++;
            else if (is_kw(&l->t[0], KW_SELECT) && col-- == 0)
                return load_fail(I, E_SELECT, i);
        }
    }
    for (i = 0; i < 26; i++)            /* при выполнении DEFtype — заново */
        I->deftype[i] = VT_SNG;
    I->pc.line = I->pc.tok = 0;
    /* Имена процедур в лексемах: idx = номер + 1 */
    for (i = 0; i < I->n; i++)
        for (j = 0; j < I->lines[i].nt; j++)
            if (I->lines[i].t[j].type == T_NAME)
                I->lines[i].t[j].idx = (short)(find_proc(I, I->lines[i].t[j].str) + 1);
    if (I->n == 0)
        I->state = BAS_DONE;
    return I->state;
}

/* Один шаг: оператор (или переход через «:» / конец строки) */
static void step(Interp *I)
{
    Tok *t;
    Pos before;
    int frames;
    if (I->pc.line >= I->n) {
        I->state = BAS_DONE;
        return;
    }
    t = cur(I);
    if (t->type == T_END) {
        if (I->pc.line + 1 >= I->n)
            I->state = BAS_DONE;
        else
            jump_line(I, I->pc.line + 1);
        return;
    }
    if (t->type == T_COLON) {
        adv(I);
        return;
    }
    I->inline_then = 0;
    before = I->pc;
    frames = I->nframe;
    if (!statement(I) || I->state != BAS_RUNNING)
        return;
    if (I->inline_then)
        return;                         /* IF ... THEN оператор */
    if (I->pc.line != before.line || I->pc.tok <= before.tok || I->nframe != frames)
        return;                         /* переход или вызов: там начало оператора */
    t = cur(I);
    if (t->type == T_COLON)
        adv(I);
    else if (is_kw(t, KW_ELSE))         /* истинная ветвь строчного IF кончилась */
        jump_line(I, I->pc.line + 1);
    else if (t->type != T_END)
        bas_fail(I, E_SYNTAX);
}

int bas_run(Interp *I, int max_steps)
{
    while (max_steps-- > 0 && I->state == BAS_RUNNING)
        step(I);
    return I->state;
}

void bas_stop(Interp *I)
{
    if (I->state == BAS_RUNNING || I->state == BAS_INPUT || I->state == BAS_SLEEP)
        I->state = BAS_DONE;
}

int bas_state(const Interp *I) { return I->state; }
int bas_error_code(const Interp *I) { return I->err; }
int bas_error_line(const Interp *I) { return I->err_line; }
long bas_wake_time(const Interp *I) { return I->wake; }

void bas_wake(Interp *I)
{
    if (I->state == BAS_SLEEP)
        I->state = BAS_RUNNING;
}

void bas_sleep(Interp *I, double seconds)
{
    I->wake = seconds > 0 ? (long)clock() + (long)(seconds * CLOCKS_PER_SEC) : -1;
    I->state = BAS_SLEEP;
}

/* RND — как в QBasic: 24-битный линейный конгруэнтный генератор */
double bas_rnd(Interp *I, double arg)
{
    if (arg == 0)
        return I->last_rnd;
    if (arg < 0) {
        float f = (float)arg;
        unsigned long bits;
        memcpy(&bits, &f, 4);
        I->seed = (bits + (bits >> 24)) & 0xFFFFFF;
    }
    I->seed = (I->seed * 16598013UL + 12820163UL) & 0xFFFFFF;
    I->last_rnd = (double)I->seed / 16777216.0;
    return I->last_rnd;
}

void bas_randomize(Interp *I, double seed)
{
    unsigned long s = (unsigned long)(long)seed;
    I->seed = ((s & 0xFFFF) << 8 | (I->seed & 0xFF)) & 0xFFFFFF;
}
