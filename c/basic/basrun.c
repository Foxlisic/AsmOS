/* AsmOS Basic — basrun.c: интерпретатор в консоли, без окон (шаги 35–37).
 *
 *   > run basrun /BAS/HELLO.BAS          — выполнить (вывод — на консоль)
 *   > run basrun -t a.bas b.bas ...      — проверка: вывод программы
 *                                          сравнивается с a.out, ввод для
 *                                          INPUT — из a.in (если есть)
 *   > run basrun -g a.bas ...            — записать a.out (новая проверка;
 *                                          его нужно просмотреть глазами)
 *
 * Строка «'@@» делит файл на независимые программы (шаг 36): так один
 * тест проверяет много ошибок, хотя каждая останавливает свою программу.
 *
 * В режиме проверки код возврата — число неудавшихся программ. Экран —
 * 40 столбцов, как SCREEN 0 в IDE (зоны PRINT «,» и TAB считаются так же).
 * Собирается и на хосте (gcc), и TCC внутри AsmOS:
 *   > run tcc -o basrun.exe basrun.c interp.c lexer.c builtins.c graph.c */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include "interp.h"

typedef struct {
    int col, row;
    char *out;                          /* -t: весь вывод */
    int len, cap;
    FILE *in;                           /* откуда ответы на INPUT */
    int test;
    Interp *I;
} Console;

static void add(Console *c, const char *s, int n)
{
    if (c->len + n + 1 > c->cap) {
        int cap = (c->len + n + 1) * 2;
        char *p = realloc(c->out, cap);
        if (!p)
            return;
        c->out = p;
        c->cap = cap;
    }
    memcpy(c->out + c->len, s, n);
    c->len += n;
    c->out[c->len] = 0;
}

static void con_print(BasScreen *s, const char *str)
{
    Console *c = s->data;
    const char *p;
    for (p = str; *p; p++) {
        if (*p == '\n') {
            c->col = 1;
            c->row++;
        } else {
            c->col++;
        }
    }
    if (c->test)
        add(c, str, (int)strlen(str));
    else
        fputs(str, stdout);
}

static unsigned char con_fb[320 * 200];  /* SCREEN 13 (шаг 37): видно через POINT */

static void con_cls(BasScreen *s)
{
    Console *c = s->data;
    c->col = c->row = 1;
    if (s->mode == 13)
        memset(con_fb, 0, sizeof con_fb);
}

static void con_set_mode(BasScreen *s, int mode)
{
    s->mode = mode;
    s->fb = mode == 13 ? con_fb : 0;
    memset(con_fb, 0, sizeof con_fb);
    con_cls(s);
}

static void con_color(BasScreen *s, int fg, int bg) { (void)s; (void)fg; (void)bg; }

static void con_locate(BasScreen *s, int row, int col)
{
    Console *c = s->data;
    if (row > 0)
        c->row = row;
    if (col > 0)
        c->col = col;
}

static int con_col(BasScreen *s) { return ((Console *)s->data)->col; }
static int con_row(BasScreen *s) { return ((Console *)s->data)->row; }
static int con_inkey(BasScreen *s) { (void)s; return 0; }

/* Программа ждёт: ответ на INPUT — строка из файла (консоли), SLEEP —
 * подождать. Зовёт и интерпретатор, если ждёт FUNCTION (шаг 36) */
static void con_idle(BasScreen *s, int block)
{
    Console *con = s->data;
    Interp *I = con->I;
    int st = bas_state(I);
    if (!block)
        return;
    if (st == BAS_INPUT) {
        char line[256];
        int len;
        if (!con->in || !fgets(line, sizeof line, con->in)) {
            bas_stop(I);                /* ввода больше нет */
            return;
        }
        len = (int)strlen(line);
        while (len > 0 && (line[len - 1] == '\n' || line[len - 1] == '\r'))
            line[--len] = 0;
        if (con->test) {                /* в протоколе — как на экране */
            add(con, line, len);
            add(con, "\n", 1);
        }
        con->col = 1;
        con->row++;
        bas_input(I, line);
    } else if (st == BAS_SLEEP) {
        long wake = bas_wake_time(I);
        if (!con->test && wake > 0)
            while ((long)clock() < wake)
                ;
        bas_wake(I);
    }
}

/* Текст файла -> строки (без \r) */
static char **read_lines(const char *path, int *count)
{
    FILE *f = fopen(path, "r");
    char *buf, *p, **lines;
    long size;
    int n = 0, cap = 64;
    if (!f)
        return 0;
    fseek(f, 0, SEEK_END);
    size = ftell(f);
    fseek(f, 0, SEEK_SET);
    buf = malloc(size + 1);
    lines = malloc(cap * sizeof *lines);
    if (!buf || !lines) {
        fclose(f);
        return 0;
    }
    size = (long)fread(buf, 1, size, f);
    buf[size] = 0;
    fclose(f);
    p = buf;
    while (*p) {
        char *nl = strchr(p, '\n'), *q;
        int len = nl ? (int)(nl - p) : (int)strlen(p);
        if (len > 0 && p[len - 1] == '\r')
            len--;
        if (n == cap) {
            cap *= 2;
            lines = realloc(lines, cap * sizeof *lines);
        }
        q = malloc(len + 1);
        memcpy(q, p, len);
        q[len] = 0;
        lines[n++] = q;
        p = nl ? nl + 1 : p + strlen(p);
    }
    free(buf);
    *count = n;
    return lines;
}

static void free_lines(char **lines, int n)
{
    while (n > 0)
        free(lines[--n]);
    free(lines);
}

/* Выполнить программу из n строк; -> 0 — без ошибки */
static int run_lines(char **lines, int n, Console *con, BasScreen *scr)
{
    Interp *I = bas_new(scr);
    int st;
    if (!I)
        return 2;
    con->I = I;
    con_set_mode(scr, 0);               /* каждая программа — с SCREEN 0 */
    st = bas_load(I, lines, n);
    while (st == BAS_RUNNING || st == BAS_INPUT || st == BAS_SLEEP) {
        if (st == BAS_RUNNING)
            st = bas_run(I, 10000);
        else {
            scr->idle(scr, 1);
            st = bas_state(I);
        }
    }
    if (st == BAS_ERROR) {
        char msg[96];
        snprintf(msg, sizeof msg, "%s in line %d\n", bas_error_text(bas_error_code(I)),
                 bas_error_line(I) + 1);
        con_print(scr, msg);
    }
    bas_free(I);
    return st == BAS_ERROR;
}

/* Выполнить файл path. Строка «'@@» делит файл на независимые программы
 * (так в одном тесте — много ошибок, каждая останавливает свою) */
static int run(const char *path, Console *con, BasScreen *scr)
{
    int n, from = 0, i, r = 0;
    char **lines = read_lines(path, &n);
    if (!lines) {
        printf("basrun: cannot open %s\n", path);
        return 2;
    }
    for (i = 0; i <= n; i++) {
        if (i == n || strncmp(lines[i], "'@@", 3) == 0) {
            r |= run_lines(lines + from, i - from, con, scr);
            from = i + 1;
        }
    }
    free_lines(lines, n);
    return r;
}

static char *read_file(const char *path)
{
    FILE *f = fopen(path, "r");
    char *buf;
    long size;
    if (!f)
        return 0;
    fseek(f, 0, SEEK_END);
    size = ftell(f);
    fseek(f, 0, SEEK_SET);
    buf = malloc(size + 1);
    if (buf) {
        size = (long)fread(buf, 1, size, f);
        buf[size] = 0;
    }
    fclose(f);
    return buf;
}

/* Путь с другим расширением: a.bas -> a.out */
static void with_ext(const char *path, const char *ext, char *buf, int size)
{
    const char *dot = strrchr(path, '.');
    int n = dot ? (int)(dot - path) : (int)strlen(path);
    snprintf(buf, size, "%.*s%s", n, path, ext);
}

/* Первая отличающаяся строка — для сообщения */
static void show_diff(const char *got, const char *want)
{
    int line = 1;
    while (*got && *got == *want) {
        if (*got == '\n')
            line++;
        got++;
        want++;
    }
    printf("  line %d: got \"%.30s\", expected \"%.30s\"\n", line, got, want);
}

int main(int argc, char **argv)
{
    Console con;
    BasScreen scr;
    int i, failed = 0;
    memset(&con, 0, sizeof con);
    memset(&scr, 0, sizeof scr);
    con.col = con.row = 1;
    scr.print = con_print;
    scr.cls = con_cls;
    scr.color = con_color;
    scr.locate = con_locate;
    scr.col = con_col;
    scr.row = con_row;
    scr.inkey = con_inkey;
    scr.idle = con_idle;
    scr.set_mode = con_set_mode;
    scr.width = 40;
    scr.height = 12;
    scr.data = &con;
    if (argc < 2) {
        printf("usage: basrun file.bas | basrun -t file.bas ...\n");
        return 2;
    }
    if (strcmp(argv[1], "-t") != 0 && strcmp(argv[1], "-g") != 0) {
        con.in = stdin;
        return run(argv[1], &con, &scr);
    }
    con.test = 1;
    for (i = 2; i < argc; i++) {
        char path[256];
        char *want;
        con.len = 0;
        con.col = con.row = 1;
        if (con.out)
            con.out[0] = 0;
        with_ext(argv[i], ".in", path, sizeof path);
        con.in = fopen(path, "r");
        run(argv[i], &con, &scr);
        if (con.in)
            fclose(con.in);
        with_ext(argv[i], ".out", path, sizeof path);
        if (argv[1][1] == 'g') {        /* записать образец */
            FILE *f = fopen(path, "w");
            if (f) {
                fputs(con.out ? con.out : "", f);
                fclose(f);
            }
            printf("basrun: wrote %s\n", path);
            continue;
        }
        want = read_file(path);
        if (want && strcmp(con.out ? con.out : "", want) == 0) {
            printf("basrun: ok   %s\n", argv[i]);
        } else {
            printf("basrun: FAIL %s\n", argv[i]);
            if (want)
                show_diff(con.out ? con.out : "", want);
            else
                printf("  no %s\n", path);
            failed++;
        }
        free(want);
    }
    free(con.out);
    if (argv[1][1] == 't')
        printf("basrun: %d of %d failed\n", failed, argc - 2);
    return failed;
}
