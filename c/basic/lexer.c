/* AsmOS Basic — lexer.c: разбор строк программы на лексемы (шаг 35).
 * Правила те же, что у подсветки (hilite.c): числа, строки, имена с
 * суффиксами, комментарии ' и REM, номер строки и «метка:» в начале. */
#include <ctype.h>
#include <stdlib.h>
#include <string.h>
#include "lexer.h"
#include "builtins.h"

static const char *const kw_names[KW_COUNT] = {
    "AND", "AS", "BASE", "CALL", "CASE", "CONST", "DATA", "DECLARE",
    "DEFDBL", "DEFINT", "DEFLNG", "DEFSNG", "DEFSTR", "DIM", "DO",
    "ELSE", "ELSEIF", "END", "ERASE", "EXIT", "FOR", "FUNCTION",
    "GOSUB", "GOTO", "IF", "INPUT", "IS", "LET", "LINE", "LOOP", "MOD",
    "NEXT", "NOT", "OPTION", "OR", "PRINT", "READ", "REDIM",
    "RESTORE", "RETURN", "SELECT", "SHARED", "STATIC", "STEP", "STOP",
    "SUB", "SWAP", "SYSTEM", "THEN", "TO", "UNTIL", "USING", "WEND", "WHILE",
    "XOR"
};

const char *kw_name(int kw)
{
    return kw >= 0 && kw < KW_COUNT ? kw_names[kw] : "?";
}

static int find_kw(const char *w)
{
    int i;
    for (i = 0; i < KW_COUNT; i++)
        if (strcmp(w, kw_names[i]) == 0)
            return i;
    return -1;
}

static int is_suffix(int c)
{
    return c == '$' || c == '%' || c == '&' || c == '!' || c == '#';
}

static int push(Line *l, int *cap, Tok t)
{
    if (l->nt == *cap) {
        int n = *cap ? *cap * 2 : 16;
        Tok *p = realloc(l->t, n * sizeof *p);
        if (!p)
            return 0;
        l->t = p;
        *cap = n;
    }
    l->t[l->nt++] = t;
    return 1;
}

static char *dupn(const char *s, int n)
{
    char *p = malloc(n + 1);
    if (p) {
        memcpy(p, s, n);
        p[n] = 0;
    }
    return p;
}

/* Число с позиции *pp: десятичное (с порядком E/D), &H, &O, &B; суффикс */
static Tok number(const char **pp)
{
    const char *p = *pp;
    Tok t;
    memset(&t, 0, sizeof t);
    t.type = T_NUM;
    t.ntype = VT_SNG;
    if (*p == '&') {
        int base = 8;
        double v = 0;
        p++;
        if (*p == 'H' || *p == 'h') { base = 16; p++; }
        else if (*p == 'O' || *p == 'o') { base = 8; p++; }
        else if (*p == 'B' || *p == 'b') { base = 2; p++; }
        while (isxdigit((unsigned char)*p)) {
            int d = isdigit((unsigned char)*p) ? *p - '0' : toupper((unsigned char)*p) - 'A' + 10;
            if (d >= base)
                break;
            v = v * base + d;
            p++;
        }
        if (v > 65535 || *p == '&')
            t.ntype = VT_LNG;
        else {
            t.ntype = VT_INT;
            if (v > 32767)
                v -= 65536;             /* &HFFFF = -1, как в QBasic */
        }
        t.num = v;
        if (*p == '&')
            p++;
        else if (*p == '%')
            p++;
    } else {
        char buf[64];
        int n = 0, isint = 1, dbl = 0;
        while ((isdigit((unsigned char)*p) || *p == '.') && n < 60) {
            if (*p == '.')
                isint = 0;
            buf[n++] = *p++;
        }
        if ((*p == 'E' || *p == 'e' || *p == 'D' || *p == 'd')
            && (isdigit((unsigned char)p[1]) || ((p[1] == '+' || p[1] == '-')
                && isdigit((unsigned char)p[2])))) {
            isint = 0;
            if (*p == 'D' || *p == 'd')
                dbl = 1;
            buf[n++] = 'E';
            p++;
            if (*p == '+' || *p == '-')
                buf[n++] = *p++;
            while (isdigit((unsigned char)*p) && n < 62)
                buf[n++] = *p++;
        }
        buf[n] = 0;
        t.num = strtod(buf, 0);
        if (*p == '%') { t.ntype = VT_INT; p++; }
        else if (*p == '&') { t.ntype = VT_LNG; p++; }
        else if (*p == '!') { t.ntype = VT_SNG; p++; }
        else if (*p == '#') { t.ntype = VT_DBL; p++; }
        else if (dbl || n > 7)
            t.ntype = VT_DBL;
        else if (isint && t.num <= 32767)
            t.ntype = VT_INT;
        else if (isint && t.num <= 2147483647.0)
            t.ntype = VT_LNG;
    }
    *pp = p;
    return t;
}

int lex_line(const char *s, int src, Line *l, int *err_col)
{
    const char *p = s;
    int cap = 0, first = 1;
    Tok t;
    memset(l, 0, sizeof *l);
    l->src = src;
    l->number = -1;
    while (*p) {
        memset(&t, 0, sizeof t);
        if (*p == ' ' || *p == '\t') {
            p++;
            continue;
        }
        if (first && isdigit((unsigned char)*p)) {     /* номер строки */
            l->number = strtol(p, (char **)&p, 10);
            first = 0;
            continue;
        }
        first = 0;
        if (*p == '\'')
            break;                      /* комментарий */
        if (*p == '"') {
            const char *q = ++p;
            while (*p && *p != '"')
                p++;
            t.type = T_STR;
            t.str = dupn(q, (int)(p - q));
            if (*p == '"')
                p++;
        } else if (isdigit((unsigned char)*p) || (*p == '.' && isdigit((unsigned char)p[1]))
                   || (*p == '&' && p[1] && strchr("HhOoBb01234567", p[1]))) {
            t = number(&p);
        } else if (isalpha((unsigned char)*p)) {
            char w[48];
            int n = 0, kw, idx;
            while ((isalnum((unsigned char)*p) || *p == '.' || *p == '_') && n < 40)
                w[n++] = (char)toupper((unsigned char)*p++);
            if (is_suffix(*p) && n < 40)
                w[n++] = *p++;
            w[n] = 0;
            if (strcmp(w, "REM") == 0)
                break;
            /* «метка:» в начале строки */
            if (l->nt == 0 && !l->label && *p == ':' && !is_suffix(w[n - 1]) && find_kw(w) < 0
                && bi_find_stmt(w) < 0) {
                l->label = dupn(w, n);
                p++;
                continue;
            }
            if ((kw = find_kw(w)) == KW_DATA) {
                /* DATA: всё до «:» вне кавычек — одной лексемой, как есть */
                const char *q;
                int quote = 0;
                while (*p == ' ' || *p == '\t')
                    p++;
                q = p;
                while (*p && (quote || *p != ':')) {
                    if (*p == '"')
                        quote = !quote;
                    p++;
                }
                t.type = T_DATA;
                t.str = dupn(q, (int)(p - q));
            } else if (kw >= 0) {
                t.type = T_KW;
                t.idx = (short)kw;
            } else if ((idx = bi_find_func(w)) >= 0) {
                t.type = T_FUNC;
                t.idx = (short)idx;
            } else if ((idx = bi_find_stmt(w)) >= 0) {
                t.type = T_STMT;
                t.idx = (short)idx;
            } else {
                t.type = T_NAME;
                t.str = dupn(w, n);
            }
        } else if (*p == ':') {
            t.type = T_COLON;
            p++;
        } else if (*p == '?') {         /* ? — короткое PRINT */
            t.type = T_KW;
            t.idx = KW_PRINT;
            p++;
        } else if (*p == '<' && p[1] == '>') {
            t.type = T_OP; t.idx = OP_NE; p += 2;
        } else if (*p == '<' && p[1] == '=') {
            t.type = T_OP; t.idx = OP_LE; p += 2;
        } else if (*p == '>' && p[1] == '=') {
            t.type = T_OP; t.idx = OP_GE; p += 2;
        } else if (strchr("+-*/\\^=<>(),;#", *p)) {
            t.type = T_OP;
            t.idx = *p++;
        } else {
            *err_col = (int)(p - s);
            lex_free(l);
            return 1;
        }
        if (!push(l, &cap, t))
            return 1;
    }
    memset(&t, 0, sizeof t);
    t.type = T_END;
    return push(l, &cap, t) ? 0 : 1;
}

void lex_free(Line *l)
{
    int i;
    for (i = 0; i < l->nt; i++)
        free(l->t[i].str);
    free(l->t);
    free(l->label);
    l->t = 0;
    l->nt = 0;
    l->label = 0;
}
