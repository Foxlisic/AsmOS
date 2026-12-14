/* AsmOS — c/progs/ctest.c: самопроверка libc изнутри AsmOS (шаг 29).
 * Запуск: run ctest one "two three" \"q  — ровно с этими аргументами
 * (их проверяет первая группа). Код возврата: 0 — всё прошло, иначе
 * номер первой неудавшейся проверки. */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <ctype.h>
#include <errno.h>
#include <limits.h>
#include <setjmp.h>
#include <time.h>
#include <stdint.h>
#include <asmos.h>

static int checks;

#define CHECK(n, cond) do { checks++; if (!(cond)) fail(n, #cond, __LINE__); } while (0)

static void fail(int n, const char *what, int line)
{
    printf("ctest: check %d failed (line %d): %s\n", n, line, what);
    exit(n);
}

static char sbuf[256];

static int fmt_is(const char *expect, const char *fmt, ...)
{
    va_list ap;
    va_start(ap, fmt);
    vsnprintf(sbuf, sizeof sbuf, fmt, ap);
    va_end(ap);
    if (strcmp(sbuf, expect) != 0) {
        printf("ctest: format \"%s\" gave \"%s\", expected \"%s\"\n", fmt, sbuf, expect);
        return 0;
    }
    return 1;
}

static int cmp_int(const void *a, const void *b)
{
    int x = *(const int *)a, y = *(const int *)b;
    return x < y ? -1 : x > y;
}

static jmp_buf jb;
static int depth;

static void dive(int n)
{
    char pad[100];
    pad[0] = (char)n;
    depth = n + pad[0] - n;
    if (n == 10)
        longjmp(jb, 42);
    if (n < 100)
        dive(n + 1);
}

/* longjmp из глубины в функцию со своими переменными на стеке: если ESP
 * восстановлен неверно, её эпилог (RET) уйдёт не туда */
static jmp_buf jb2;
static void __attribute__((noinline)) jump_back(int v) { longjmp(jb2, v); }
static int __attribute__((noinline)) jtest(void)
{
    volatile int a = 11, b = 22;
    if (setjmp(jb2) == 0)
        jump_back(5);
    return a + b;
}

int main(int argc, char **argv)
{
    /* --- 1. Аргументы: crt0 делит строку по правилам arg_next --- */
    CHECK(1, argc == 4);
    CHECK(2, strcmp(argv[1], "one") == 0);
    CHECK(3, strcmp(argv[2], "two three") == 0);
    CHECK(4, strcmp(argv[3], "\"q") == 0);
    CHECK(5, argv[4] == NULL);
    CHECK(6, strcmp(argv[0], __asmos_name) == 0);

    /* --- 2. Строки --- */
    {
        char b[32];
        CHECK(10, strlen("hello") == 5);
        strcpy(b, "abc");
        strcat(b, "def");
        CHECK(11, strcmp(b, "abcdef") == 0);
        CHECK(12, strcmp("abc", "abd") < 0 && strcmp("b", "a") > 0);
        CHECK(13, strncmp("abcX", "abcY", 3) == 0);
        CHECK(14, strchr(b, 'd') == b + 3 && strrchr("a/b/c", '/')[1] == 'c');
        CHECK(15, strstr("hello world", "o w") != NULL && strstr("abc", "x") == NULL);
        memset(b, 'z', 10);
        CHECK(16, b[0] == 'z' && b[9] == 'z');
        memmove(b + 1, b, 5);           /* перекрытие */
        strcpy(b, "123456789");
        memmove(b + 2, b, 5);
        CHECK(17, memcmp(b, "121234589", 9) == 0);
        CHECK(18, strcasecmp("HeLLo", "hello") == 0 && toupper('q') == 'Q' && isdigit('7'));
        {
            char t[] = "a,b,,c";
            char *p = strtok(t, ",");
            CHECK(19, p && !strcmp(p, "a") && !strcmp(strtok(0, ","), "b") &&
                      !strcmp(strtok(0, ","), "c") && strtok(0, ",") == NULL);
        }
    }

    /* --- 3. printf: целые и строки --- */
    CHECK(20, fmt_is("42", "%d", 42));
    CHECK(21, fmt_is("-2147483648", "%d", INT_MIN));
    CHECK(22, fmt_is("4294967295", "%u", 4294967295u));
    CHECK(23, fmt_is("  -42|-42  |-0042", "%5d|%-5d|%05d", -42, -42, -42));
    CHECK(24, fmt_is("deadbeef DEADBEEF 0x1f 017", "%x %X %#x %#o", 0xDEADBEEF, 0xDEADBEEF, 31, 15));
    CHECK(25, fmt_is("-9223372036854775808", "%lld", LLONG_MIN));
    CHECK(26, fmt_is("18446744073709551615", "%llu", ULLONG_MAX));
    CHECK(27, fmt_is("[  abc][ab   ][x]", "[%5s][%-5.2s][%c]", "abc", "abc", 'x'));
    CHECK(28, fmt_is("+5  5 007", "%+d % d %.3d", 5, 5, 7));
    CHECK(29, fmt_is("0x00001234", "%p", (void *)0x1234));
    {
        int n = snprintf(sbuf, 5, "%s", "truncated");
        CHECK(30, n == 9 && strcmp(sbuf, "trun") == 0);
    }

    /* --- 4. printf: числа с плавающей точкой (FPU, шаг 27) --- */
    CHECK(40, fmt_is("3.141593", "%f", 3.14159265358979));
    CHECK(41, fmt_is("3.142", "%.3f", 3.14159265358979));
    CHECK(42, fmt_is("-0.500", "%.3f", -0.5));
    CHECK(43, fmt_is("1.234568e+04", "%e", 12345.6789));
    CHECK(44, fmt_is("1e-05 0.0001 123457 1.23457e+08", "%g %g %g %g", 1e-5, 1e-4, 123456.7, 123456789.0));
    CHECK(45, fmt_is("   2.7", "%6.1f", 2.71828));
    CHECK(46, fmt_is("100 0.5 inf -inf nan", "%g %g %g %g %g", 100.0, 0.5, 1.0 / 0.0, -1.0 / 0.0, 0.0 / 0.0));
    CHECK(47, fmt_is("1000000000000000000000.00", "%.2f", 1e21));
    CHECK(48, fmt_is("0", "%.0f", 0.4));

    /* --- 5. Числа из строк --- */
    {
        char *end;
        CHECK(50, strtol("0x1F", 0, 0) == 31 && strtol("-077", 0, 0) == -63);
        CHECK(51, strtol("  123abc", &end, 10) == 123 && *end == 'a');
        errno = 0;
        CHECK(52, strtol("99999999999", 0, 10) == LONG_MAX && errno == ERANGE);
        CHECK(53, strtoul("4294967295", 0, 10) == 4294967295u && atoi("-17") == -17);
        CHECK(54, strtoll("-9223372036854775807", 0, 10) == -9223372036854775807LL);
        CHECK(55, strtod("3.25", &end) == 3.25 && *end == 0);
        CHECK(56, strtod("-0.5e-3", 0) == -0.0005 && strtod("1e10", 0) == 1e10);
        CHECK(57, atof("6.02214076e23") == 6.02214076e23);
        CHECK(58, strtod("0.1", 0) == 0.1 && strtod("123456789012345678", 0) == 123456789012345678.0);
        CHECK(59, strtod("x", &end) == 0 && *end == 'x');
    }

    /* --- 6. 64-битное деление (своё, для 386) --- */
    {
        volatile long long a = 1000000000000000000LL, b = 7, c = -7;
        volatile unsigned long long ua = 0xFFFFFFFFFFFFFFFFULL, ub = 0x100000001ULL;
        CHECK(60, a / b == 142857142857142857LL && a % b == 1);
        CHECK(61, a / c == -142857142857142857LL && (-a) % b == -1);
        CHECK(62, ua / ub == 0xFFFFFFFFULL && ua % ub == 0);
        CHECK(63, ua / 10 == 1844674407370955161ULL && ua % 10 == 5);
    }

    /* --- 7. malloc: много блоков разного размера, освобождение, повторное использование --- */
    {
        enum { N = 300 };
        static unsigned char *p[N];
        static unsigned sz[N];
        int i, k, ok = 1;
        unsigned brk0, brk1;
        srand(1);
        for (k = 0; k < 3; k++) {
            for (i = 0; i < N; i++) {
                sz[i] = 1 + rand() % 3000;
                p[i] = malloc(sz[i]);
                if (!p[i]) ok = 0;
                else memset(p[i], i & 0xFF, sz[i]);
            }
            for (i = 0; i < N; i += 2) {  /* половину — назад */
                free(p[i]);
                p[i] = 0;
            }
            for (i = 0; i < N; i += 2) {
                sz[i] = 1 + rand() % 5000;
                p[i] = malloc(sz[i]);
                if (!p[i]) ok = 0;
                else memset(p[i], i & 0xFF, sz[i]);
            }
            for (i = 0; i < N; i++) {
                unsigned j;
                for (j = 0; j < sz[i]; j++)
                    if (p[i][j] != (i & 0xFF)) ok = 0;
                free(p[i]);
            }
            if (k == 0)
                brk0 = (unsigned)sys_sbrk(0);
        }
        brk1 = (unsigned)sys_sbrk(0);
        CHECK(70, ok);
        CHECK(71, brk1 == brk0);        /* второй и третий круг — в той же памяти */
        {
            char *r = malloc(10);
            strcpy(r, "realloc");
            r = realloc(r, 100000);
            CHECK(72, r && strcmp(r, "realloc") == 0);
            free(r);
            r = calloc(1000, 4);
            for (i = 0; i < 4000 && r[i] == 0; i++)
                ;
            CHECK(73, i == 4000);
            free(r);
        }
        {
            void *big = malloc(20 << 20);       /* 20 МиБ — нужна память шага 28 */
            CHECK(74, big != NULL);
            free(big);
            CHECK(75, malloc(0x7FFFFFFF) == NULL && errno == ENOMEM);
        }
    }

    /* --- 8. qsort, bsearch --- */
    {
        static int a[1000];
        int i, ok = 1, key;
        for (i = 0; i < 1000; i++)
            a[i] = rand() % 10000 - 5000;
        qsort(a, 1000, sizeof(int), cmp_int);
        for (i = 1; i < 1000; i++)
            if (a[i - 1] > a[i]) ok = 0;
        CHECK(80, ok);
        key = a[637];
        CHECK(81, *(int *)bsearch(&key, a, 1000, sizeof(int), cmp_int) == key);
    }

    /* --- 9. setjmp / longjmp --- */
    {
        volatile int stage = 0;
        int r = setjmp(jb);
        if (r == 0) {
            stage = 1;
            dive(0);
            stage = 2;                  /* сюда не дойти */
        }
        CHECK(90, r == 42 && stage == 1 && depth == 10);
        CHECK(91, jtest() == 33);
    }

    /* --- 10. Файлы --- */
    {
        const char *path = "/CTEST.TMP";
        FILE *f = fopen(path, "w");
        char line[64];
        int i, ok = 1;
        long size;
        CHECK(100, f != NULL);
        for (i = 0; i < 200; i++)
            fprintf(f, "line %03d\n", i);       /* 9 байт — 1800 */
        CHECK(101, fclose(f) == 0);
        f = fopen(path, "r");
        CHECK(102, f != NULL);
        for (i = 0; i < 200; i++) {
            char expect[16];
            snprintf(expect, sizeof expect, "line %03d\n", i);
            if (!fgets(line, sizeof line, f) || strcmp(line, expect)) ok = 0;
        }
        CHECK(103, ok && fgets(line, sizeof line, f) == NULL && feof(f));
        CHECK(104, fseek(f, 0, SEEK_END) == 0 && (size = ftell(f)) == 1800);
        CHECK(105, fseek(f, 9 * 150 + 5, SEEK_SET) == 0 && fgetc(f) == '1' && ftell(f) == 9 * 150 + 6);
        CHECK(106, fseek(f, -2, SEEK_CUR) == 0 && fread(line, 1, 4, f) == 4 && memcmp(line, " 150", 4) == 0);
        ungetc('X', f);
        CHECK(107, fgetc(f) == 'X' && fgetc(f) == '\n');
        fclose(f);
        f = fopen(path, "a");
        fputs("tail\n", f);
        fclose(f);
        f = fopen(path, "r");
        fseek(f, -5, SEEK_END);
        CHECK(108, fgets(line, sizeof line, f) && strcmp(line, "tail\n") == 0);
        fclose(f);
        /* "r+": прочитали 5 байт (буфер взял весь файл), пишем — запись
         * должна лечь с позиции 5, а не за прочитанным наперёд */
        f = fopen(path, "r+");
        for (i = 0; i < 5; i++)
            fgetc(f);
        fputs("XYZ", f);
        fclose(f);
        f = fopen(path, "r");
        CHECK(112, fgets(line, sizeof line, f) && strcmp(line, "line XYZ\n") == 0);
        fclose(f);
        CHECK(109, remove(path) == 0);
        errno = 0;
        CHECK(110, fopen(path, "r") == NULL && errno == ENOENT);
        CHECK(111, strcmp(strerror(ENOENT), "no such file or directory") == 0);
    }

    /* --- 11. Время, system --- */
    {
        time_t t = time(0);
        struct tm *tm = gmtime(&t);
        CHECK(120, tm->tm_year + 1900 >= 2024 && tm->tm_mon < 12 && tm->tm_mday >= 1);
        CHECK(121, mktime(tm) == t);
        CHECK(122, system("args a \"b c\" d") == 3);
    }

    /* --- 12. Соглашения LIBC.DLL (шаг 32): одна DLL для gcc и TCC --- */
    {
        char buf[64];
        div_t d = div(-17, 5);              /* структура — в EDX:EAX */
        ldiv_t ld = ldiv(1000000007L, 10L);
        long double x = 2.5L;               /* long double — 8 байт */
        CHECK(130, d.quot == -3 && d.rem == -2);
        CHECK(131, ld.quot == 100000000L && ld.rem == 7);
        CHECK(132, sizeof(long double) == 8);
        snprintf(buf, sizeof buf, "%.3Lf|%Lg", x, x * 4);
        CHECK(133, strcmp(buf, "2.500|10") == 0);
        CHECK(134, strtold("0.125", 0) == 0.125L);
        errno = 0;
        x = strtod("1e400", 0);             /* за double: бесконечность */
        CHECK(135, x > 0 && x - x != x - x && errno == ERANGE);
    }

    printf("ctest: all %d checks passed\n", checks);
    return 0;
}
