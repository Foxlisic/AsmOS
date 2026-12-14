/* AsmOS libc — strtod, strtof, strtold, atof (шаг 29).
 * Цифры копятся в long double (64 бита мантиссы — 19 цифр точно), затем
 * умножение на 10^показатель (возведение в степень по битам). Не
 * «правильное округление» в каждом случае, но расхождение — в последнем
 * бите double, и то редко. Понимает inf, infinity, nan. */
#include <stdlib.h>
#include <ctype.h>
#include <errno.h>

static long double pow10l_int(int e)
{
    long double r = 1.0L, p = 10.0L;
    int neg = e < 0;
    if (neg) e = -e;
    while (e) {
        if (e & 1) r *= p;
        p *= p;
        e >>= 1;
    }
    return neg ? 1.0L / r : r;
}

static int match_ci(const char *s, const char *w)
{
    while (*w)
        if (tolower((unsigned char)*s++) != *w++)
            return 0;
    return 1;
}

long double strtold(const char *s, char **end)
{
    const char *p = s;
    long double v = 0;
    int neg = 0, digits = 0, exp10 = 0, sig = 0;
    while (isspace((unsigned char)*p))
        p++;
    if (*p == '+' || *p == '-')
        neg = *p++ == '-';
    if (match_ci(p, "inf")) {
        p += match_ci(p, "infinity") ? 8 : 3;
        if (end) *end = (char *)p;
        v = 1.0L / 0.0L;
        return neg ? -v : v;
    }
    if (match_ci(p, "nan")) {
        if (end) *end = (char *)(p + 3);
        return 0.0L / 0.0L;
    }
    for (; isdigit((unsigned char)*p); p++, digits++) {
        if (sig < 19) {
            v = v * 10 + (*p - '0');
            if (v != 0) sig++;
        } else
            exp10++;                    /* лишние цифры — только порядок */
    }
    if (*p == '.') {
        p++;
        for (; isdigit((unsigned char)*p); p++, digits++) {
            if (sig < 19) {
                v = v * 10 + (*p - '0');
                if (v != 0) sig++;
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
    if (v != 0 && exp10) {
        if (exp10 < -4950) v = 0;
        else if (exp10 > 4950) v = 1.0L / 0.0L;
        else if (exp10 < -4900) {       /* не уйти в ноль на промежуточном шаге */
            v *= pow10l_int(-4900);
            v *= pow10l_int(exp10 + 4900);
        } else
            v *= pow10l_int(exp10);
    }
    return neg ? -v : v;
}

double strtod(const char *s, char **end)
{
    long double v = strtold(s, end);
    double d = (double)v;
    if ((v != 0 && d == 0) || (d - d != 0 && v - v == 0))
        errno = ERANGE;                 /* ушло в ноль или в бесконечность */
    return d;
}

float strtof(const char *s, char **end) { return (float)strtold(s, end); }
double atof(const char *s) { return strtod(s, 0); }
