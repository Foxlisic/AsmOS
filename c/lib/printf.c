/* AsmOS libc — printf и его родня (шаг 29).
 * Одна функция разбора формата (format) пишет символы через out(): в
 * FILE или в строку. Флаги - + пробел # 0, ширина и точность (и *),
 * размеры hh h l ll z t j L, преобразования d i u o x X c s p n %
 * и f F e E g G (long double в FPU; точно до ~18 значащих цифр). */
#include <stdio.h>
#include <stdarg.h>
#include <string.h>
#include <stdint.h>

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

typedef struct {
    void (*put)(void *ctx, char c);
    void *ctx;
    int count;
} out_t;

static void out(out_t *o, char c)
{
    o->put(o->ctx, c);
    o->count++;
}

static void out_n(out_t *o, char c, int n)
{
    while (n-- > 0)
        out(o, c);
}

#define FL_MINUS 1
#define FL_PLUS  2
#define FL_SPACE 4
#define FL_HASH  8
#define FL_ZERO  16

/* Готовое поле: знак/префикс, нули точности, цифры; ширина — пробелами
 * или нулями */
static void emit(out_t *o, const char *prefix, const char *digits, int ndig,
                 int zeros, int width, int flags)
{
    int plen = (int)strlen(prefix), len = plen + zeros + ndig, i;
    if (!(flags & FL_MINUS) && !(flags & FL_ZERO))
        out_n(o, ' ', width - len);
    for (i = 0; i < plen; i++)
        out(o, prefix[i]);
    if (!(flags & FL_MINUS) && (flags & FL_ZERO))
        out_n(o, '0', width - len);
    out_n(o, '0', zeros);
    for (i = 0; i < ndig; i++)
        out(o, digits[i]);
    if (flags & FL_MINUS)
        out_n(o, ' ', width - len);
}

static void fmt_int(out_t *o, unsigned long long v, int neg, int base, int upper,
                    int width, int prec, int flags)
{
    char buf[24], prefix[4] = "";
    const char *dig = upper ? "0123456789ABCDEF" : "0123456789abcdef";
    int n = 0, zeros = 0;
    while (v) {
        buf[sizeof buf - 1 - n++] = dig[v % base];
        v /= base;
    }
    if (prec < 0)
        prec = 1;
    else
        flags &= ~FL_ZERO;              /* с точностью 0 не дополняются */
    if (n < prec)
        zeros = prec - n;
    if (neg) strcpy(prefix, "-");
    else if (flags & FL_PLUS) strcpy(prefix, "+");
    else if (flags & FL_SPACE) strcpy(prefix, " ");
    if (flags & FL_HASH) {
        if (base == 16 && n) strcat(prefix, upper ? "0X" : "0x");
        if (base == 8 && zeros == 0) zeros = 1;
    }
    emit(o, prefix, buf + sizeof buf - n, n, zeros, width, flags);
}

/* --- Числа с плавающей точкой ------------------------------------------- */

/* v > 0 -> m (1 <= m < 10) и e: v = m * 10^e */
static xdouble normalize(xdouble v, int *e)
{
    int x = 0;
    while (v >= XD(1e32)) { v /= XD(1e32); x += 32; }
    while (v >= XD(10.0)) { v /= XD(10.0); x++; }
    while (v < XD(1e-31)) { v *= XD(1e32); x -= 32; }
    while (v < XD(1.0)) { v *= XD(10.0); x--; }
    *e = x;
    return v;
}

/* n значащих цифр m (1 <= m < 10) с округлением; перенос в новый разряд
 * (9.99 -> 10.0) увеличивает *e. Дальше 19-й цифры — нули (точность FPU) */
static void digits_of(xdouble m, int n, char *buf, int *e)
{
    int i;
    for (i = 0; i < n; i++) {
        int d = 0;
        if (i < 19) {
            d = (int)m;
            if (d > 9) d = 9;
            m = (m - d) * XD(10.0);
        }
        buf[i] = (char)('0' + d);
    }
    if (n <= 19 && m >= XD(5.0)) {         /* округлить */
        for (i = n - 1; i >= 0; i--) {
            if (buf[i] < '9') {
                buf[i]++;
                break;
            }
            buf[i] = '0';
        }
        if (i < 0) {
            buf[0] = '1';
            (*e)++;
        }
    }
}

#define FBUF 400

static void fmt_float(out_t *o, xdouble v, char conv, int width, int prec, int flags)
{
    char buf[FBUF], digs[FBUF], prefix[2] = "";
    int upper = conv == 'F' || conv == 'E' || conv == 'G';
    int n = 0, e = 0, i;
    char c = conv | 32;                 /* f, e, g */
    if (v < 0 || (v == 0 && XD(1.0) / v < 0)) {
        prefix[0] = '-';
        v = -v;
    } else if (flags & FL_PLUS) prefix[0] = '+';
    else if (flags & FL_SPACE) prefix[0] = ' ';
    if (v != v || v - v != v - v) {     /* NaN; бесконечность: inf - inf = NaN
                                           (не сравнение с максимумом: у TCC
                                           long double — это double) */
        const char *s = v != v ? (upper ? "NAN" : "nan") : (upper ? "INF" : "inf");
        emit(o, prefix, s, 3, 0, width, flags & ~FL_ZERO);
        return;
    }
    if (prec < 0)
        prec = 6;
    if (prec > 100)
        prec = 100;
    if (c == 'g') {
        int p = prec ? prec : 1;
        if (v == 0)
            e = 0;
        else {
            xdouble m = normalize(v, &e);
            digits_of(m, p, digs, &e);  /* показатель после округления */
        }
        if (e < -4 || e >= p) {
            c = 'e';
            prec = p - 1;
        } else {
            c = 'f';
            prec = p - 1 - e;
        }
        if (!(flags & FL_HASH))
            flags |= 0x100;             /* убрать нули в конце */
    }
    if (c == 'f') {
        if (v == 0) {
            buf[n++] = '0';
            e = -1;
        } else if (v < XD(1e18)) {
            /* точно: целое v * 10^prec, затем точка */
            xdouble s = v;
            int k;
            unsigned long long iv;
            char tmp[48];
            int t = 0;
            if (prec <= 18) {
                for (k = 0; k < prec; k++) s *= XD(10.0);
            }
            if (prec <= 18 && s < XD(9e18)) {
                iv = (unsigned long long)(long long)(s + XD(0.5));
                do { tmp[t++] = (char)('0' + iv % 10); iv /= 10; } while (iv);
                while (t <= prec) tmp[t++] = '0';
                while (t > prec) buf[n++] = tmp[--t];
                if (prec || (flags & FL_HASH)) buf[n++] = '.';
                while (t > 0) buf[n++] = tmp[--t];
                goto done_f;
            }
            /* иначе — цифрами, как ниже */
            {
                xdouble m = normalize(v, &e);
                int total = e + 1 + prec;
                if (total < 1) {
                    buf[n++] = '0';
                    if (prec || (flags & FL_HASH)) buf[n++] = '.';
                    for (k = 0; k < prec; k++) buf[n++] = '0';
                    goto done_f;
                }
                digits_of(m, total, digs, &e);
                total = e + 1 + prec;
                if (e < 0) {
                    buf[n++] = '0';
                    buf[n++] = '.';
                    for (k = 0; k < -e - 1; k++) buf[n++] = '0';
                    for (k = 0; k < total; k++) buf[n++] = digs[k];
                } else {
                    for (k = 0; k <= e; k++) buf[n++] = digs[k];
                    if (prec || (flags & FL_HASH)) buf[n++] = '.';
                    for (; k < total; k++) buf[n++] = digs[k];
                }
                goto done_f;
            }
        } else {
            xdouble m = normalize(v, &e);
            int total = e + 1 + prec, k;
            if (total > FBUF - 10) total = FBUF - 10;
            digits_of(m, total, digs, &e);
            for (k = 0; k <= e && k < total; k++) buf[n++] = digs[k];
            for (; k <= e; k++) buf[n++] = '0';
            if (prec || (flags & FL_HASH)) buf[n++] = '.';
            for (; k < total; k++) buf[n++] = digs[k];
        }
        if (v == 0) {
            if (prec || (flags & FL_HASH)) buf[n++] = '.';
            for (i = 0; i < prec; i++) buf[n++] = '0';
        }
    done_f:;
    } else {                            /* e */
        int ex;
        if (v == 0) {
            for (i = 0; i <= prec; i++) digs[i] = '0';
            e = 0;
        } else {
            xdouble m = normalize(v, &e);
            digits_of(m, prec + 1, digs, &e);
        }
        buf[n++] = digs[0];
        if (prec || (flags & FL_HASH)) buf[n++] = '.';
        for (i = 1; i <= prec; i++) buf[n++] = digs[i];
        if (flags & 0x100) {            /* %g: нули в конце — прочь */
            while (n > 1 && buf[n - 1] == '0') n--;
            if (buf[n - 1] == '.') n--;
            flags &= ~0x100;
        }
        buf[n++] = upper ? 'E' : 'e';
        buf[n++] = e < 0 ? '-' : '+';
        ex = e < 0 ? -e : e;
        if (ex >= 1000) buf[n++] = (char)('0' + ex / 1000 % 10);
        if (ex >= 100) buf[n++] = (char)('0' + ex / 100 % 10);
        buf[n++] = (char)('0' + ex / 10 % 10);
        buf[n++] = (char)('0' + ex % 10);
    }
    if (flags & 0x100 && memchr(buf, '.', n)) {     /* %g в виде f */
        while (buf[n - 1] == '0') n--;
        if (buf[n - 1] == '.') n--;
    }
    emit(o, prefix, buf, n, 0, width, flags);
}

static int format(out_t *o, const char *fmt, va_list ap)
{
    for (; *fmt; fmt++) {
        int flags = 0, width = 0, prec = -1, size = 0;  /* size: -2 hh, -1 h, 1 l, 2 ll, 3 L */
        char conv;
        if (*fmt != '%') {
            out(o, *fmt);
            continue;
        }
        fmt++;
        for (;; fmt++) {
            if (*fmt == '-') flags |= FL_MINUS;
            else if (*fmt == '+') flags |= FL_PLUS;
            else if (*fmt == ' ') flags |= FL_SPACE;
            else if (*fmt == '#') flags |= FL_HASH;
            else if (*fmt == '0') flags |= FL_ZERO;
            else break;
        }
        if (*fmt == '*') {
            width = va_arg(ap, int);
            if (width < 0) {
                flags |= FL_MINUS;
                width = -width;
            }
            fmt++;
        } else
            while (*fmt >= '0' && *fmt <= '9')
                width = width * 10 + *fmt++ - '0';
        if (*fmt == '.') {
            fmt++;
            prec = 0;
            if (*fmt == '*') {
                prec = va_arg(ap, int);
                fmt++;
            } else
                while (*fmt >= '0' && *fmt <= '9')
                    prec = prec * 10 + *fmt++ - '0';
        }
        if (flags & FL_MINUS)
            flags &= ~FL_ZERO;
        for (;; fmt++) {
            if (*fmt == 'h') size--;
            else if (*fmt == 'l') size++;
            else if (*fmt == 'L') size = 3;
            else if (*fmt == 'z' || *fmt == 't') size = 0;
            else if (*fmt == 'j') size = 2;
            else break;
        }
        conv = *fmt;
        switch (conv) {
        case 'd': case 'i': {
            long long v;
            if (size >= 2) v = va_arg(ap, long long);
            else v = va_arg(ap, int);
            if (size == -1) v = (short)v;
            if (size == -2) v = (signed char)v;
            fmt_int(o, v < 0 ? -(unsigned long long)v : (unsigned long long)v, v < 0,
                    10, 0, width, prec, flags);
            break;
        }
        case 'u': case 'o': case 'x': case 'X': {
            unsigned long long v;
            if (size >= 2) v = va_arg(ap, unsigned long long);
            else v = va_arg(ap, unsigned int);
            if (size == -1) v = (unsigned short)v;
            if (size == -2) v = (unsigned char)v;
            fmt_int(o, v, 0, conv == 'u' ? 10 : conv == 'o' ? 8 : 16, conv == 'X',
                    width, prec, flags & ~(FL_PLUS | FL_SPACE));
            break;
        }
        case 'p': {
            void *p = va_arg(ap, void *);
            fmt_int(o, (uintptr_t)p, 0, 16, 0, width, 8, (flags & FL_MINUS) | FL_HASH);
            break;
        }
        case 'c': {
            char c = (char)va_arg(ap, int);
            emit(o, "", &c, 1, 0, width, flags & FL_MINUS);
            break;
        }
        case 's': {
            const char *s = va_arg(ap, const char *);
            int n;
            if (!s) s = "(null)";
            n = prec >= 0 ? (int)strnlen(s, prec) : (int)strlen(s);
            emit(o, "", s, n, 0, width, flags & FL_MINUS);
            break;
        }
        case 'f': case 'F': case 'e': case 'E': case 'g': case 'G': {
            xdouble v;
            if (size == 3) v = va_arg(ap, long double);
            else v = va_arg(ap, double);
            fmt_float(o, v, conv, width, prec, flags);
            break;
        }
        case 'n':
            *va_arg(ap, int *) = o->count;
            break;
        case '%':
            out(o, '%');
            break;
        case 0:
            return o->count;
        default:
            out(o, '%');
            out(o, conv);
        }
    }
    return o->count;
}

/* --- Вывод в FILE и в строку --------------------------------------------- */

static void put_file(void *ctx, char c) { fputc(c, (FILE *)ctx); }

int vfprintf(FILE *f, const char *fmt, va_list ap)
{
    out_t o = { put_file, f, 0 };
    return format(&o, fmt, ap);
}

typedef struct { char *p; size_t left; } sbuf_t;

static void put_str(void *ctx, char c)
{
    sbuf_t *s = ctx;
    if (s->left > 1) {
        *s->p++ = c;
        s->left--;
    }
}

int vsnprintf(char *str, size_t n, const char *fmt, va_list ap)
{
    sbuf_t s = { str, n };
    out_t o = { put_str, &s, 0 };
    int r = format(&o, fmt, ap);
    if (n)
        *s.p = 0;
    return r;
}

int vsprintf(char *str, const char *fmt, va_list ap) { return vsnprintf(str, 0x7FFFFFFF, fmt, ap); }
int vprintf(const char *fmt, va_list ap) { return vfprintf(stdout, fmt, ap); }

int printf(const char *fmt, ...)
{
    va_list ap;
    int r;
    va_start(ap, fmt);
    r = vfprintf(stdout, fmt, ap);
    va_end(ap);
    return r;
}

int fprintf(FILE *f, const char *fmt, ...)
{
    va_list ap;
    int r;
    va_start(ap, fmt);
    r = vfprintf(f, fmt, ap);
    va_end(ap);
    return r;
}

int sprintf(char *s, const char *fmt, ...)
{
    va_list ap;
    int r;
    va_start(ap, fmt);
    r = vsprintf(s, fmt, ap);
    va_end(ap);
    return r;
}

int snprintf(char *s, size_t n, const char *fmt, ...)
{
    va_list ap;
    int r;
    va_start(ap, fmt);
    r = vsnprintf(s, n, fmt, ap);
    va_end(ap);
    return r;
}
