/* AsmOS Basic — lexer.h: разбор строк программы на лексемы (шаг 35).
 * Перед запуском каждая строка превращается в массив лексем; дальше
 * интерпретатор работает только с ними. */
#ifndef LEXER_H
#define LEXER_H

enum {                                  /* виды лексем */
    T_END,                              /* конец строки */
    T_NUM,                              /* число: num, ntype */
    T_STR,                              /* "строка": str */
    T_NAME,                             /* имя переменной: str (заглавными, с суффиксом) */
    T_FUNC,                             /* встроенная функция: idx (builtins.c) */
    T_STMT,                             /* встроенный оператор: idx (builtins.c) */
    T_KW,                               /* ключевое слово: idx = KW_* */
    T_OP,                               /* знак: idx = код (ниже) */
    T_COLON                             /* «:» — конец оператора */
};

/* Ключевые слова, которые разбирает сам интерпретатор */
enum {
    KW_AND, KW_AS, KW_CONST, KW_DIM, KW_DO, KW_ELSE, KW_ELSEIF, KW_END,
    KW_EXIT, KW_FOR, KW_GOSUB, KW_GOTO, KW_IF, KW_INPUT, KW_LET, KW_LINE,
    KW_LOOP, KW_MOD, KW_NEXT, KW_NOT, KW_OR, KW_PRINT, KW_RETURN, KW_STEP,
    KW_STOP, KW_SWAP, KW_SYSTEM, KW_THEN, KW_TO, KW_UNTIL, KW_WEND, KW_WHILE,
    KW_XOR, KW_COUNT
};

/* Знаки: однобуквенные — своим кодом ('+', '(' ...), двухбуквенные — так */
enum { OP_NE = 256, OP_LE, OP_GE };

/* Тип числа или переменной (по суффиксу) */
enum { VT_INT, VT_LNG, VT_SNG, VT_DBL, VT_STR };

typedef struct {
    unsigned char type;                 /* T_* */
    unsigned char ntype;                /* T_NUM: VT_* */
    short idx;                          /* KW_*, OP_*, номер функции/оператора */
    double num;
    char *str;                          /* T_STR, T_NAME (malloc) */
} Tok;

typedef struct {
    int src;                            /* номер строки в тексте программы (с 0) */
    long number;                        /* номер строки Бейсика (-1 — нет) */
    char *label;                        /* «метка:» (заглавными) или NULL */
    Tok *t;                             /* лексемы, последняя — T_END */
    int nt;
} Line;

/* Разобрать строку s. Ошибка — 1 и *err_col (позиция) */
int lex_line(const char *s, int src, Line *out, int *err_col);
void lex_free(Line *l);

const char *kw_name(int kw);

#endif
