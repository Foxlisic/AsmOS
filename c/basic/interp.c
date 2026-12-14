/* AsmOS Basic — interp.c: интерпретатор (шаг 35).
 *
 * Программа перед запуском разобрана на лексемы (lexer.c). Счётчик
 * команд — (строка, лексема). Один шаг — один оператор. Стеки FOR и GOSUB
 * — свои, в данных интерпретатора, а не стек процессора: между шагами
 * интерпретатор отдаёт управление IDE. Парные конструкции (WHILE/WEND,
 * DO/LOOP, блочный IF, FOR/NEXT при пропуске) ищутся просмотром лексем.
 *
 * Типы — как в QBasic: % INTEGER, & LONG, ! SINGLE (по умолчанию), #
 * DOUBLE, $ STRING. Числа хранятся в double; у SINGLE точность float;
 * INTEGER, вышедший за 16 бит в выражении, становится LONG; за 32 бита —
 * ошибка Overflow. */
#include <ctype.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include "interp.h"
#include "builtins.h"

#define FOR_MAX    64
#define GOSUB_MAX  256
#define HASH       128
#define STR_MAX    32767                /* длина строки Бейсика */

typedef struct { int line, tok; } Pos;

typedef struct Var {
    struct Var *next;
    char *name;                         /* заглавными, с суффиксом */
    int t;                              /* VT_* */
    double n;
    char *s;
} Var;

typedef struct Decl {                   /* DIM x AS тип: x без суффикса — этот тип */
    struct Decl *next;
    char *name;
    int t;
} Decl;

typedef struct {
    Var *var;
    double limit, step;
    Pos body;                           /* после оператора FOR */
} ForFrame;

struct Interp {
    BasScreen *scr;
    Line *lines;
    int n;
    Pos pc;
    int state;
    int err, err_line;
    Var *vars[HASH];
    Decl *decls;
    ForFrame fors[FOR_MAX];
    int nfor;
    Pos gosubs[GOSUB_MAX];
    int ngosub;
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
    "Duplicate label", "Stopped"
};

static const char *const err_ru[E_COUNT] = {
    "Нет ошибки", "Синтаксическая ошибка", "Деление на ноль", "Переполнение",
    "Несоответствие типов", "NEXT без FOR", "RETURN без GOSUB",
    "Метка не найдена", "Недопустимый вызов функции", "Не хватает памяти",
    "Неверное число аргументов", "Ошибка в структуре блоков", "WHILE без WEND",
    "DO без LOOP", "IF без END IF", "Пока не поддерживается", "Слишком длинная строка",
    "Метка определена дважды", "Остановлено"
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

int bas_fail(Interp *I, int code)
{
    if (I->state != BAS_ERROR) {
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
/* Переменные                                                                */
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

static unsigned hash(const char *s)
{
    unsigned h = 0;
    while (*s)
        h = h * 31 + (unsigned char)*s++;
    return h % HASH;
}

/* Имя без суффикса -> с суффиксом (DIM AS или SINGLE) в buf */
static const char *full_name(Interp *I, const char *name, char *buf)
{
    Decl *d;
    int n = (int)strlen(name);
    if (suffix_type(name) >= 0)
        return name;
    for (d = I->decls; d; d = d->next)
        if (strcmp(d->name, name) == 0)
            break;
    memcpy(buf, name, n);
    buf[n] = "%&!#$"[d ? d->t : VT_SNG];
    buf[n + 1] = 0;
    return buf;
}

static Var *get_var(Interp *I, const char *name)
{
    char buf[48];
    const char *full = full_name(I, name, buf);
    unsigned h = hash(full);
    Var *v;
    for (v = I->vars[h]; v; v = v->next)
        if (strcmp(v->name, full) == 0)
            return v;
    v = calloc(1, sizeof *v);
    if (!v || !(v->name = bas_strdup(full))) {
        free(v);
        bas_fail(I, E_MEMORY);
        return 0;
    }
    v->t = suffix_type(full);
    if (v->t == VT_STR && !(v->s = bas_strdup(""))) {
        bas_fail(I, E_MEMORY);
        return 0;
    }
    v->next = I->vars[h];
    I->vars[h] = v;
    return v;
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

/* Присвоить: v забирает строку значения val */
static int assign(Interp *I, Var *v, Value *val)
{
    if ((v->t == VT_STR) != (val->t == VT_STR)) {
        val_free(val);
        return bas_fail(I, E_TYPE);
    }
    if (v->t == VT_STR) {
        free(v->s);
        v->s = val->s;
        val->s = 0;
        return 1;
    }
    return to_type(I, val->n, v->t, &v->n);
}

static void free_vars(Interp *I)
{
    int i;
    for (i = 0; i < HASH; i++) {
        while (I->vars[i]) {
            Var *v = I->vars[i];
            I->vars[i] = v->next;
            free(v->name);
            free(v->s);
            free(v);
        }
    }
    while (I->decls) {
        Decl *d = I->decls;
        I->decls = d->next;
        free(d->name);
        free(d);
    }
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
    case T_NAME: {
        Var *var = get_var(I, t->str);
        adv(I);
        if (!var)
            return 0;
        if (is_op(cur(I), '('))
            return bas_fail(I, E_UNSUPPORTED);  /* массивы — на следующих шагах */
        v->t = var->t;
        v->n = var->n;
        v->s = 0;
        if (var->t == VT_STR && !(v->s = bas_strdup(var->s)))
            return bas_fail(I, E_MEMORY);
        return 1;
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
    int i;
    for (i = 0; i < I->n; i++) {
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
        bas_fmt_num(v->n, v->t == VT_DBL, buf + (v->n >= 0));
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
        Var *v;
        Value val;
        if (cur(I)->type != T_NAME)
            return bas_fail(I, E_SYNTAX);
        if (!(v = get_var(I, cur(I)->str)))
            return I->state;
        adv(I);
        p = input_item(p, buf, sizeof buf, I->input_whole);
        if (v->t == VT_STR) {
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
            if ((v->t == VT_INT && (val.n < -32768 || val.n > 32767))
                || (v->t == VT_LNG && fabs(val.n) > 2147483647.0)) {
                redo = 1;
                break;
            }
        }
        if (!assign(I, v, &val))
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
    Var *v;
    Value val;
    if (cur(I)->type != T_NAME)
        return bas_fail(I, E_SYNTAX);
    if (!(v = get_var(I, cur(I)->str)))
        return 0;
    adv(I);
    if (is_op(cur(I), '('))
        return bas_fail(I, E_UNSUPPORTED);
    if (!expect(I, '=') || !expr(I, &val))
        return 0;
    return assign(I, v, &val);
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

static int st_for(Interp *I)
{
    Var *v;
    Value a;
    double limit, step = 1;
    int i;
    if (cur(I)->type != T_NAME || !(v = get_var(I, cur(I)->str)))
        return bas_fail(I, E_SYNTAX);
    if (v->t == VT_STR)
        return bas_fail(I, E_TYPE);
    adv(I);
    if (!expect(I, '=') || !expr(I, &a) || !assign(I, v, &a) || !expect_kw(I, KW_TO)
        || !bas_num(I, &limit))
        return 0;
    if (accept_kw(I, KW_STEP) && !bas_num(I, &step))
        return 0;
    if (!bas_at_end(I))
        return bas_fail(I, E_SYNTAX);
    for (i = I->nfor - 1; i >= 0; i--)  /* та же переменная — старый цикл прочь */
        if (I->fors[i].var == v) {
            I->nfor = i;
            break;
        }
    if ((step >= 0 && v->n > limit) || (step < 0 && v->n < limit))
        return skip_to_next(I);
    if (I->nfor == FOR_MAX)
        return bas_fail(I, E_MEMORY);
    I->fors[I->nfor].var = v;
    I->fors[I->nfor].limit = limit;
    I->fors[I->nfor].step = step;
    I->fors[I->nfor].body = I->pc;
    I->nfor++;
    return 1;
}

static int st_next(Interp *I)
{
    do {
        ForFrame *f;
        int i;
        if (cur(I)->type == T_NAME) {
            Var *v = get_var(I, cur(I)->str);
            if (!v)
                return 0;
            adv(I);
            for (i = I->nfor - 1; i >= 0 && I->fors[i].var != v; i--)
                ;
            if (i < 0)
                return bas_fail(I, E_NEXT_FOR);
            I->nfor = i + 1;
        } else if (I->nfor == 0) {
            return bas_fail(I, E_NEXT_FOR);
        }
        f = &I->fors[I->nfor - 1];
        if (!to_type(I, f->var->n + f->step, f->var->t, &f->var->n))
            return 0;
        if ((f->step >= 0 && f->var->n <= f->limit) || (f->step < 0 && f->var->n >= f->limit)) {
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

static int st_dim(Interp *I)
{
    do {
        Tok *t = cur(I);
        if (t->type != T_NAME)
            return bas_fail(I, E_SYNTAX);
        adv(I);
        if (is_op(cur(I), '('))
            return bas_fail(I, E_UNSUPPORTED);      /* массивы — потом */
        if (accept_kw(I, KW_AS)) {
            static const char *const types[] = { "INTEGER", "LONG", "SINGLE", "DOUBLE", "STRING" };
            Decl *d;
            int k;
            if (cur(I)->type != T_NAME || suffix_type(t->str) >= 0)
                return bas_fail(I, E_SYNTAX);
            for (k = 0; k < 5 && strcmp(cur(I)->str, types[k]) != 0; k++)
                ;
            if (k == 5)
                return bas_fail(I, E_SYNTAX);
            adv(I);
            d = malloc(sizeof *d);
            if (!d || !(d->name = bas_strdup(t->str))) {
                free(d);
                return bas_fail(I, E_MEMORY);
            }
            d->t = k;
            d->next = I->decls;
            I->decls = d;
        }
        if (!get_var(I, t->str))
            return 0;
    } while (bas_accept(I, ','));
    return 1;
}

static int st_swap(Interp *I)
{
    Var *a, *b;
    Var tmp;
    if (cur(I)->type != T_NAME || !(a = get_var(I, cur(I)->str)))
        return bas_fail(I, E_SYNTAX);
    adv(I);
    if (!expect(I, ',') || cur(I)->type != T_NAME || !(b = get_var(I, cur(I)->str)))
        return bas_fail(I, E_SYNTAX);
    adv(I);
    if (a->t != b->t)
        return bas_fail(I, E_TYPE);
    tmp = *a;
    a->n = b->n;
    a->s = b->s;
    b->n = tmp.n;
    b->s = tmp.s;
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
            return bas_fail(I, E_MEMORY);
        I->gosubs[I->ngosub++] = I->pc;
    }
    jump_line(I, li);
    return 1;
}

static int st_exit(Interp *I)
{
    if (accept_kw(I, KW_FOR)) {
        if (I->nfor == 0)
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
    return bas_fail(I, E_UNSUPPORTED);  /* EXIT SUB / FUNCTION — потом */
}

/* Один оператор с pc */
static int statement(Interp *I)
{
    Tok *t = cur(I);
    if (t->type == T_STMT) {
        adv(I);
        return bas_stmts[t->idx].fn(I);
    }
    if (t->type == T_NAME)
        return st_assign(I);
    if (t->type != T_KW)
        return bas_fail(I, E_SYNTAX);
    adv(I);
    switch (t->idx) {
    case KW_LET: return st_assign(I);
    case KW_PRINT: return st_print(I);
    case KW_INPUT: return st_input(I, 0);
    case KW_LINE:
        if (!expect_kw(I, KW_INPUT))
            return 0;
        return st_input(I, 1);
    case KW_IF: return st_if(I);
    case KW_ELSE:
    case KW_ELSEIF:
        if (I->pc.tok == 1)             /* в начале строки — блочный */
            return skip_block_rest(I);
        jump_line(I, I->pc.line + 1);   /* ELSE строчного IF: истина кончилась */
        return 1;
    case KW_END:
        if (accept_kw(I, KW_IF))
            return 1;
        if (!bas_at_end(I))
            return bas_fail(I, E_UNSUPPORTED);  /* END SUB и т. п. — потом */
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
        if (I->ngosub == 0)
            return bas_fail(I, E_RETURN_GOSUB);
        I->pc = I->gosubs[--I->ngosub];
        return 1;
    case KW_EXIT: return st_exit(I);
    case KW_CONST: return st_assign(I);
    case KW_DIM: return st_dim(I);
    case KW_SWAP: return st_swap(I);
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
    for (i = 0; i < I->n; i++)
        lex_free(&I->lines[i]);
    free(I->lines);
    I->lines = 0;
    I->n = 0;
    free_vars(I);
    I->nfor = I->ngosub = 0;
}

void bas_free(Interp *I)
{
    if (!I)
        return;
    unload(I);
    free(I);
}

int bas_load(Interp *I, char **text, int n)
{
    int i, j, col;
    unload(I);
    I->err = E_OK;
    I->state = BAS_RUNNING;
    I->pc.line = I->pc.tok = 0;
    I->lines = calloc(n ? n : 1, sizeof *I->lines);
    if (!I->lines) {
        I->state = BAS_ERROR;
        I->err = E_MEMORY;
        return I->state;
    }
    for (i = 0; i < n; i++, I->n++) {
        if (lex_line(text[i], i, &I->lines[i], &col)) {
            I->state = BAS_ERROR;
            I->err = E_SYNTAX;
            I->err_line = i;
            return I->state;
        }
    }
    for (i = 0; i < I->n; i++) {        /* метки — без повторов */
        for (j = 0; j < i; j++) {
            if ((I->lines[i].number >= 0 && I->lines[i].number == I->lines[j].number)
                || (I->lines[i].label && I->lines[j].label
                    && strcmp(I->lines[i].label, I->lines[j].label) == 0)) {
                I->state = BAS_ERROR;
                I->err = E_DUPLABEL;
                I->err_line = i;
                return I->state;
            }
        }
    }
    if (I->n == 0)
        I->state = BAS_DONE;
    return I->state;
}

int bas_run(Interp *I, int max_steps)
{
    while (max_steps-- > 0 && I->state == BAS_RUNNING) {
        Tok *t;
        Pos before;
        if (I->pc.line >= I->n) {
            I->state = BAS_DONE;
            break;
        }
        t = cur(I);
        if (t->type == T_END) {
            if (I->pc.line + 1 >= I->n) {
                I->state = BAS_DONE;
                break;
            }
            jump_line(I, I->pc.line + 1);
            continue;
        }
        if (t->type == T_COLON) {
            adv(I);
            continue;
        }
        I->inline_then = 0;
        before = I->pc;
        if (!statement(I))
            break;
        if (I->state != BAS_RUNNING)
            break;
        if (I->inline_then)
            continue;                   /* IF ... THEN оператор */
        if (I->pc.line != before.line || I->pc.tok <= before.tok)
            continue;                   /* переход: там начало оператора */
        t = cur(I);
        if (t->type == T_COLON)
            adv(I);
        else if (is_kw(t, KW_ELSE))     /* истинная ветвь строчного IF кончилась */
            jump_line(I, I->pc.line + 1);
        else if (t->type != T_END)
            bas_fail(I, E_SYNTAX);
    }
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
