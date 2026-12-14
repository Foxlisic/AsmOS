/* AsmOS Basic — hilite.c: подсветка синтаксиса (шаг 33).
 * Правила (как в QBasic 4.5):
 *   - "..." — строка до закрывающей кавычки или конца строки;
 *   - ' и слово REM — комментарий до конца строки;
 *   - число: цифры, точка, порядок E/D со знаком, &H / &O / &B, суффиксы
 *     % & ! #;
 *   - имя: буква, затем буквы, цифры, точки, на конце может быть $ % & ! #;
 *     если это ключевое слово (таблица ниже) — подсвечивается;
 *   - в начале строки: номер строки или «метка:» — метка. */
#include <ctype.h>
#include <string.h>
#include "hilite.h"

/* Ключевые слова — по алфавиту (двоичный поиск), заглавными */
static const char *const keywords[] = {
    "ABS", "ACCESS", "AND", "ANY", "APPEND", "AS", "ASC", "ATN", "BASE", "BEEP",
    "BINARY", "BLOAD", "BSAVE", "CALL", "CASE", "CDBL", "CHAIN", "CHDIR",
    "CHR$", "CINT", "CIRCLE", "CLEAR", "CLNG", "CLOSE", "CLS", "COLOR",
    "COMMAND$", "COMMON", "CONST", "COS", "CSNG", "CSRLIN", "CVD", "CVI",
    "CVL", "CVS", "DATA", "DATE$", "DECLARE", "DEF", "DEFDBL", "DEFINT",
    "DEFLNG", "DEFSNG", "DEFSTR", "DIM", "DO", "DOUBLE", "DRAW", "ELSE",
    "ELSEIF", "END", "ENVIRON", "ENVIRON$", "EOF", "EQV", "ERASE", "ERL",
    "ERR", "ERROR", "EXIT", "EXP", "FIELD", "FILES", "FIX", "FOR", "FRE",
    "FREEFILE", "FUNCTION", "GET", "GOSUB", "GOTO", "HEX$", "IF", "IMP",
    "INKEY$", "INP", "INPUT", "INPUT$", "INSTR", "INT", "INTEGER", "IS",
    "KEY", "KILL", "LBOUND", "LCASE$", "LEFT$", "LEN", "LET", "LINE", "LOC",
    "LOCATE", "LOCK", "LOF", "LOG", "LONG", "LOOP", "LPRINT", "LSET",
    "LTRIM$", "MID$", "MKD$", "MKDIR", "MKI$", "MKL$", "MKS$", "MOD", "NAME",
    "NEXT", "NOT", "OCT$", "OFF", "ON", "OPEN", "OPTION", "OR", "OUT",
    "OUTPUT", "PAINT", "PALETTE", "PCOPY", "PEEK", "PLAY", "PMAP", "POINT",
    "POKE", "POS", "PRESET", "PRINT", "PSET", "PUT", "RANDOM", "RANDOMIZE",
    "READ", "REDIM", "REM", "RESET", "RESTORE", "RESUME", "RETURN", "RIGHT$",
    "RMDIR", "RND", "RSET", "RTRIM$", "RUN", "SCREEN", "SEEK", "SELECT",
    "SGN", "SHARED", "SHELL", "SIN", "SINGLE", "SLEEP", "SOUND", "SPACE$",
    "SPC", "SQR", "STATIC", "STEP", "STOP", "STR$", "STRING", "STRING$",
    "SUB", "SWAP", "SYSTEM", "TAB", "TAN", "THEN", "TIME$", "TIMER", "TO",
    "TROFF", "TRON", "TYPE", "UBOUND", "UCASE$", "UNLOCK", "UNTIL", "USING",
    "VAL", "VARPTR", "VARSEG", "VIEW", "WAIT", "WEND", "WHILE", "WIDTH",
    "WINDOW", "WRITE", "XOR"
};

#define NKEYWORDS ((int)(sizeof keywords / sizeof keywords[0]))

/* Сравнить слово w[0..len) с ключевым k без учёта регистра (как strcmp) */
static int kwcmp(const char *w, int len, const char *k)
{
    int i;
    for (i = 0; i < len; i++) {
        int a = toupper((unsigned char)w[i]), b = (unsigned char)k[i];
        if (b == 0)
            return 1;
        if (a != b)
            return a - b;
    }
    return k[len] ? -1 : 0;
}

int hl_is_keyword(const char *w, int len)
{
    int lo = 0, hi = NKEYWORDS - 1;
    while (lo <= hi) {
        int mid = (lo + hi) / 2;
        int c = kwcmp(w, len, keywords[mid]);
        if (c == 0)
            return 1;
        if (c < 0)
            hi = mid - 1;
        else
            lo = mid + 1;
    }
    return 0;
}

static int is_name_start(int c) { return isalpha(c); }
static int is_name_char(int c) { return isalnum(c) || c == '.' || c == '_'; }
static int is_suffix(int c) { return c == '$' || c == '%' || c == '&' || c == '!' || c == '#'; }

/* Длина имени с суффиксом с позиции i */
static int name_len(const char *s, int len, int i)
{
    int j = i + 1;
    while (j < len && is_name_char((unsigned char)s[j]))
        j++;
    if (j < len && is_suffix(s[j]))
        j++;
    return j - i;
}

/* Длина числа с позиции i (s[i] — цифра, точка или &) */
static int number_len(const char *s, int len, int i)
{
    int j = i;
    if (s[j] == '&') {                  /* &HFF, &O17, &B101; & — без буквы: восьмеричное */
        j++;
        if (j < len && strchr("HhOoBb", s[j]))
            j++;
        while (j < len && isxdigit((unsigned char)s[j]))
            j++;
    } else {
        while (j < len && isdigit((unsigned char)s[j]))
            j++;
        if (j < len && s[j] == '.') {
            j++;
            while (j < len && isdigit((unsigned char)s[j]))
                j++;
        }
        if (j < len && strchr("EeDd", s[j])) {  /* порядок — только с цифрами */
            int k = j + 1;
            if (k < len && (s[k] == '+' || s[k] == '-'))
                k++;
            if (k < len && isdigit((unsigned char)s[k])) {
                while (k < len && isdigit((unsigned char)s[k]))
                    k++;
                j = k;
            }
        }
    }
    if (j < len && is_suffix(s[j]))
        j++;
    return j - i;
}

void hl_line(const char *s, int len, unsigned char *cls)
{
    int i = 0, start = 1;               /* start — ещё не было ничего, кроме пробелов */
    memset(cls, HL_TEXT, len);
    while (i < len) {
        unsigned char c = (unsigned char)s[i];
        int n;
        if (c == ' ' || c == '\t') {
            i++;
            continue;
        }
        if (c == '"') {
            n = 1;
            while (i + n < len && s[i + n] != '"')
                n++;
            if (i + n < len)
                n++;                    /* закрывающая кавычка */
            memset(cls + i, HL_STRING, n);
        } else if (c == '\'') {
            memset(cls + i, HL_COMMENT, len - i);
            return;
        } else if (isdigit(c) || (c == '.' && i + 1 < len && isdigit((unsigned char)s[i + 1]))
                   || (c == '&' && i + 1 < len && strchr("HhOoBb0123456789", s[i + 1]))) {
            n = number_len(s, len, i);
            memset(cls + i, start && isdigit(c) ? HL_LABEL : HL_NUMBER, n);
        } else if (is_name_start(c)) {
            n = name_len(s, len, i);
            if (hl_is_keyword(s + i, n)) {
                if (n == 3 && kwcmp(s + i, 3, "REM") == 0) {
                    memset(cls + i, HL_COMMENT, len - i);
                    return;
                }
                memset(cls + i, HL_KEYWORD, n);
            } else if (start && i + n < len && s[i + n] == ':') {
                memset(cls + i, HL_LABEL, n + 1);   /* метка: */
                n++;
            }
        } else {
            n = 1;
            if (strchr("+-*/\\^=<>(),;:", c))
                cls[i] = HL_OPERATOR;
        }
        start = 0;
        i += n;
    }
}

int hl_fix_case(char *s)
{
    int len = (int)strlen(s), i, changed = 0;
    unsigned char *cls;
    unsigned char small[256];
    if (len == 0)
        return 0;
    cls = small;                        /* строки длиннее 256 — по частям нельзя: */
    if (len > (int)sizeof small)        /* классы зависят от всей строки */
        return 0;
    hl_line(s, len, cls);
    for (i = 0; i < len; i++) {
        if (cls[i] == HL_KEYWORD || (cls[i] == HL_COMMENT && i + 2 < len
                && kwcmp(s + i, 3, "REM") == 0 && (i == 0 || cls[i - 1] != HL_COMMENT))) {
            int n = cls[i] == HL_KEYWORD ? 1 : 3;
            while (n-- > 0) {
                char u = (char)toupper((unsigned char)s[i]);
                if (u != s[i]) {
                    s[i] = u;
                    changed = 1;
                }
                if (n > 0)
                    i++;
            }
        }
    }
    return changed;
}
