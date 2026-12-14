/* AsmOS libc — stdlib.h: числа из строк, сортировка, случайные числа,
 * system (шаг 29) */
#include <asmos.h>
#include <stdlib.h>
#include <string.h>
#include <ctype.h>
#include <errno.h>
#include <limits.h>
#include <stdio.h>

int abs(int x) { return x < 0 ? -x : x; }
long labs(long x) { return x < 0 ? -x : x; }
long long llabs(long long x) { return x < 0 ? -x : x; }

div_t div(int a, int b)
{
    div_t r;
    r.quot = a / b;
    r.rem = a % b;
    return r;
}

ldiv_t ldiv(long a, long b)
{
    ldiv_t r;
    r.quot = a / b;
    r.rem = a % b;
    return r;
}

/* Общая часть strto*: знак, основание (0 — по префиксу 0x / 0), цифры.
 * *neg — был минус; *over — переполнение 64 бит; возвращает модуль. */
static unsigned long long parse_ull(const char *s, char **end, int base, int *neg, int *over)
{
    const char *p = s, *digits;
    unsigned long long v = 0, lim;
    int any = 0, d;
    *neg = 0;
    *over = 0;
    while (isspace((unsigned char)*p))
        p++;
    if (*p == '+' || *p == '-')
        *neg = *p++ == '-';
    if ((base == 0 || base == 16) && p[0] == '0' && (p[1] == 'x' || p[1] == 'X')
        && isxdigit((unsigned char)p[2])) {
        p += 2;
        base = 16;
    } else if (base == 0)
        base = *p == '0' ? 8 : 10;
    if (base < 2 || base > 36) {
        errno = EINVAL;
        if (end) *end = (char *)s;
        return 0;
    }
    lim = ULLONG_MAX / base;
    digits = p;
    for (;; p++) {
        if (isdigit((unsigned char)*p)) d = *p - '0';
        else if (isalpha((unsigned char)*p)) d = tolower((unsigned char)*p) - 'a' + 10;
        else break;
        if (d >= base)
            break;
        any = 1;
        if (v > lim || (v == lim && (unsigned)d > ULLONG_MAX % base))
            *over = 1;
        v = v * base + d;
    }
    if (end)
        *end = (char *)(any ? p : s);
    (void)digits;
    return v;
}

long long strtoll(const char *s, char **end, int base)
{
    int neg, over;
    unsigned long long v = parse_ull(s, end, base, &neg, &over);
    if (over || v > (unsigned long long)LLONG_MAX + neg) {
        errno = ERANGE;
        return neg ? LLONG_MIN : LLONG_MAX;
    }
    return neg ? -(long long)v : (long long)v;
}

unsigned long long strtoull(const char *s, char **end, int base)
{
    int neg, over;
    unsigned long long v = parse_ull(s, end, base, &neg, &over);
    if (over) {
        errno = ERANGE;
        return ULLONG_MAX;
    }
    return neg ? -v : v;
}

long strtol(const char *s, char **end, int base)
{
    int neg, over;
    unsigned long long v = parse_ull(s, end, base, &neg, &over);
    if (over || v > (unsigned long long)LONG_MAX + neg) {
        errno = ERANGE;
        return neg ? LONG_MIN : LONG_MAX;
    }
    return neg ? -(long)v : (long)v;
}

unsigned long strtoul(const char *s, char **end, int base)
{
    int neg, over;
    unsigned long long v = parse_ull(s, end, base, &neg, &over);
    if (over || v > ULONG_MAX) {
        errno = ERANGE;
        return ULONG_MAX;
    }
    return neg ? -(unsigned long)v : (unsigned long)v;
}

int atoi(const char *s) { return (int)strtol(s, 0, 10); }
long atol(const char *s) { return strtol(s, 0, 10); }

/* qsort: быстрая сортировка с вставками на коротких отрезках */
static void swap_bytes(char *a, char *b, size_t n)
{
    while (n--) {
        char t = *a;
        *a++ = *b;
        *b++ = t;
    }
}

static void qsort_r(char *lo, size_t n, size_t sz, int (*cmp)(const void *, const void *))
{
    while (n > 8) {
        char *mid = lo + (n / 2) * sz, *hi = lo + (n - 1) * sz;
        char *i, *j;
        /* опорный — медиана трёх, кладём в начало */
        if (cmp(mid, lo) < 0) swap_bytes(mid, lo, sz);
        if (cmp(hi, lo) < 0) swap_bytes(hi, lo, sz);
        if (cmp(hi, mid) < 0) swap_bytes(hi, mid, sz);
        swap_bytes(lo, mid, sz);
        i = lo;
        j = hi + sz;
        for (;;) {
            do i += sz; while (i <= hi && cmp(i, lo) < 0);
            do j -= sz; while (cmp(j, lo) > 0);
            if (i >= j)
                break;
            swap_bytes(i, j, sz);
        }
        swap_bytes(lo, j, sz);
        /* меньшую часть — рекурсией, большую — циклом */
        {
            size_t left = (j - lo) / sz, right = n - left - 1;
            if (left < right) {
                qsort_r(lo, left, sz, cmp);
                lo = j + sz;
                n = right;
            } else {
                qsort_r(j + sz, right, sz, cmp);
                n = left;
            }
        }
    }
    {
        size_t a, b;                    /* вставки */
        for (a = 1; a < n; a++)
            for (b = a; b > 0 && cmp(lo + (b - 1) * sz, lo + b * sz) > 0; b--)
                swap_bytes(lo + (b - 1) * sz, lo + b * sz, sz);
    }
}

void qsort(void *base, size_t n, size_t size, int (*cmp)(const void *, const void *))
{
    if (n > 1 && size)
        qsort_r(base, n, size, cmp);
}

void *bsearch(const void *key, const void *base, size_t n, size_t size,
              int (*cmp)(const void *, const void *))
{
    const char *b = base;
    while (n) {
        const char *mid = b + (n / 2) * size;
        int c = cmp(key, mid);
        if (c == 0)
            return (void *)mid;
        if (c > 0) {
            b = mid + size;
            n -= n / 2 + 1;
        } else
            n /= 2;
    }
    return 0;
}

static unsigned long rand_state = 1;
int rand(void)
{
    rand_state = rand_state * 1103515245 + 12345;
    return (int)((rand_state >> 16) & RAND_MAX);
}
void srand(unsigned seed) { rand_state = seed; }

char *getenv(const char *name)
{
    (void)name;                         /* переменных окружения в AsmOS нет */
    return 0;
}

/* system: «программа аргументы» — запустить и дождаться; вывод — на
 * консоль (как у родителя-консоли). Код возврата — код программы */
int system(const char *cmd)
{
    char name[256];
    int i = 0, pid;
    if (!cmd)
        return 1;                       /* «оболочка есть» */
    while (*cmd == ' ')
        cmd++;
    while (*cmd && *cmd != ' ' && i < 255)
        name[i++] = *cmd++;
    name[i] = 0;
    while (*cmd == ' ')
        cmd++;
    fflush(stdout);
    pid = sys_spawn(name, 0, cmd);
    if (pid < 0) {
        errno = -pid;
        return -1;
    }
    return sys_wait(pid, 0);
}
