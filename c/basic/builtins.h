/* AsmOS Basic — builtins.h: встроенные функции и простые операторы (шаг 35).
 *
 * Чтобы добавить функцию или оператор, достаточно строки в таблице
 * builtins.c и процедуры. Функция получает уже вычисленные аргументы,
 * оператор разбирает свои аргументы сам (bas_num, bas_accept, ...). */
#ifndef BUILTINS_H
#define BUILTINS_H
#include "interp.h"

typedef struct {
    const char *name;                   /* заглавными, с суффиксом: "LEFT$" */
    int min_args, max_args;
    int (*fn)(Interp *I, Value *arg, int n, Value *ret);  /* 1 — ок, 0 — bas_fail */
} BasFunc;

typedef struct {
    const char *name;                   /* "CLS" */
    int (*fn)(Interp *I);               /* разбирает аргументы до конца оператора */
} BasStmt;

extern const BasFunc bas_funcs[];
extern const BasStmt bas_stmts[];

int bi_find_func(const char *name);     /* номер или -1 */
int bi_find_stmt(const char *name);

/* Число типа type (VT_*) в текст, как PRINT/STR$: «1», «-2.5», «.3333333»,
 * «1E+20»; INTEGER и LONG — всегда все цифры, DOUBLE — 16 значащих, SINGLE
 * — 7 */
void bas_fmt_num(double v, int type, char *buf);

#endif
