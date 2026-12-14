/* AsmOS libc — strtod, strtof, strtold, atof (шаг 29).
 * До 19 значащих цифр копятся целым (unsigned long long — точно), затем
 * перевод в long double и умножение (или деление) на 10^показатель
 * (степень — по битам). У gcc long double — 80 бит, у TCC — double:
 * так результат хорош в обоих случаях. Не «правильное округление» в
 * каждом случае, но расхождение — в последнем бите double, и то редко.
 * Понимает inf, infinity, nan. */
#include <stdlib.h>
#include <ctype.h>
#include <errno.h>

/* Внутренние вычисления — в 80 битах FPU (шаг 32): у gcc long double
 * теперь 64-битный (-mlong-double-64, как у TCC — одно соглашение для
 * LIBC.DLL), а __float80 остаётся полным. У TCC такого типа нет. */
#if defined(__GNUC__) && !defined(__TINYC__)
typedef __float80 xdouble;
#define XD(x) x##W
#else
typedef long double xdouble;
#define XD(x) x##L
#endif

static xdouble pow10l_int(int e)
{
    xdouble r = XD(1.0), p = XD(10.0);
    int neg = e < 0;
    if (neg) e = -e;
    while (e) {
        if (e & 1) r *= p;
        p *= p;
        e >>= 1;
    }
    return neg ? XD(1.0) / r : r;
}

static int match_ci(const char *s, const char *w)
{
    while (*w)
        if (tolower((unsigned char)*s++) != *w++)
            return 0;
    return 1;
}

static xdouble strtox(const char *s, char **end)
{
    const char *p = s;
    xdouble v;
    unsigned long long m = 0;           /* до 19 значащих цифр — точно */
    int neg = 0, digits = 0, exp10 = 0, sig = 0;
    while (isspace((unsigned char)*p))
        p++;
    if (*p == '+' || *p == '-')
        neg = *p++ == '-';
    if (match_ci(p, "inf")) {
        p += match_ci(p, "infinity") ? 8 : 3;
        if (end) *end = (char *)p;
        v = XD(1.0) / XD(0.0);
        return neg ? -v : v;
    }
    if (match_ci(p, "nan")) {
        if (end) *end = (char *)(p + 3);
        return XD(0.0) / XD(0.0);
    }
    for (; isdigit((unsigned char)*p); p++, digits++) {
        if (sig < 19) {
            m = m * 10 + (*p - '0');
            if (m) sig++;
        } else
            exp10++;                    /* лишние цифры — только порядок */
    }
    if (*p == '.') {
        p++;
        for (; isdigit((unsigned char)*p); p++, digits++) {
            if (sig < 19) {
                m = m * 10 + (*p - '0');
                if (m) sig++;
                exp10--;
            }
        }
    }
    if (!digits) {
        if (end) *end = (char *)s;
        return 0;
    }
    if (*p == 'e' || *p == 'E') {
        const char *q = p + 1;
        int eneg = 0, ev = 0;
        if (*q == '+' || *q == '-')
            eneg = *q++ == '-';
        if (isdigit((unsigned char)*q)) {
            while (isdigit((unsigned char)*q)) {
                if (ev < 100000) ev = ev * 10 + (*q - '0');
                q++;
            }
            exp10 += eneg ? -ev : ev;
            p = q;
        }
    }
    if (end)
        *end = (char *)p;
    /* Цифры — целым числом (одно округление при переводе), потом порядок:
     * отрицательный — делением на точную степень 10, а не умножением на
     * неточную 10^-k (так 0.1 получается ровно как у компилятора) */
    v = (xdouble)m;
    if (m != 0 && exp10) {
        if (exp10 > 4950) v = XD(1.0) / XD(0.0);
        else if (exp10 < -4950) v = 0;
        else if (exp10 > 0) v *= pow10l_int(exp10);
        else if (exp10 >= -4900) v /= pow10l_int(-exp10);
        else {                          /* не уйти в ноль на промежуточном шаге */
            v /= pow10l_int(4900);
            v /= pow10l_int(-exp10 - 4900);
        }
    }
    return neg ? -v : v;
}

long double strtold(const char *s, char **end)
{
    return strtox(s, end);
}

double strtod(const char *s, char **end)
{
    xdouble v = strtox(s, end);           /* 80 бит: видно выход за double */
    double d = (double)v;
    if ((v != 0 && d == 0) || (d - d != 0 && v - v == 0))
        errno = ERANGE;                 /* ушло в ноль или в бесконечность */
    return d;
}

float strtof(const char *s, char **end) { return (float)strtold(s, end); }
double atof(const char *s) { return strtod(s, 0); }
