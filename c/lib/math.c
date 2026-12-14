/* AsmOS libc — math.h на командах сопроцессора 387 (шаг 30).
 * Функции считают в регистрах FPU (80 бит) и возвращают double. Команды —
 * только 387: FSQRT, FSIN, FCOS, FPTAN, FPATAN, FYL2X, F2XM1, FSCALE,
 * FRNDINT, FPREM, FXTRACT. Операнды — в памяти (fldl/fstpl): TCC не знает
 * ограничений "t" и "u" (регистры FPU), а так код одинаков для gcc и TCC. */
#include <math.h>

#define FPU1(name, insn) \
    double name(double x) \
    { double r; __asm__ ("fldl %1\n\t" insn "\n\tfstpl %0" : "=m"(r) : "m"(x)); return r; }

FPU1(fabs, "fabs")
FPU1(sqrt, "fsqrt")
FPU1(sin, "fsin")
FPU1(cos, "fcos")
FPU1(rint, "frndint")

float fabsf(float x) { return (float)fabs(x); }
float sqrtf(float x) { return (float)sqrt(x); }
long double fabsl(long double x) { return x < 0 ? -x : x; }

int __signbit(double x)
{
    union { double d; unsigned u[2]; } v;
    v.d = x;
    return (int)(v.u[1] >> 31);
}

double tan(double x)
{
    double r;
    __asm__ ("fldl %1\n\tfptan\n\tfstp %%st(0)\n\tfstpl %0" : "=m"(r) : "m"(x));
    return r;
}

double atan2(double y, double x)
{
    double r;
    __asm__ ("fldl %1\n\tfldl %2\n\tfpatan\n\tfstpl %0" : "=m"(r) : "m"(y), "m"(x));
    return r;
}

double atan(double x) { return atan2(x, 1.0); }
double asin(double x) { return atan2(x, sqrt((1.0 - x) * (1.0 + x))); }
double acos(double x) { return atan2(sqrt((1.0 - x) * (1.0 + x)), x); }

/* Округление с заданным режимом: временно меняем поле RC управляющего
 * слова (00 — к ближайшему, 01 — вниз, 10 — вверх, 11 — к нулю) */
static double round_mode(double x, unsigned short rc)
{
    unsigned short cw, ncw;
    double r;
    __asm__ volatile ("fnstcw %0" : "=m"(cw));
    ncw = (unsigned short)((cw & ~0x0C00) | rc);
    __asm__ volatile ("fldcw %0" : : "m"(ncw));
    __asm__ volatile ("fldl %1\n\tfrndint\n\tfstpl %0" : "=m"(r) : "m"(x));
    __asm__ volatile ("fldcw %0" : : "m"(cw));
    return r;
}

double floor(double x) { return round_mode(x, 0x0400); }
double ceil(double x) { return round_mode(x, 0x0800); }
double trunc(double x) { return round_mode(x, 0x0C00); }
double round(double x) { return x < 0 ? -floor(-x + 0.5) : floor(x + 0.5); }
long lround(double x) { return (long)round(x); }

/* 2^x для любого x: целая часть — FSCALE, дробная — F2XM1 (|f| <= 1) */
static double exp2_fpu(double x)
{
    double i, f, r;
    if (x != x) return x;
    if (x > 16384) return HUGE_VAL;
    if (x < -16384) return 0.0;
    i = rint(x);
    f = x - i;
    __asm__ ("fldl %1\n\tf2xm1\n\tfstpl %0" : "=m"(r) : "m"(f));
    r += 1.0;
    return ldexp(r, (int)i);
}

/* y * log2(x): FYL2X */
static double ylog2x(double y, double x)
{
    double r;
    __asm__ ("fldl %1\n\tfldl %2\n\tfyl2x\n\tfstpl %0" : "=m"(r) : "m"(y), "m"(x));
    return r;
}

double log2(double x) { return ylog2x(1.0, x); }
double log(double x) { return ylog2x(M_LN2, x); }
double log10(double x) { return ylog2x(0.30102999566398119521, x); }
double exp(double x) { return exp2_fpu(x * 1.44269504088896340736); }

double pow(double x, double y)
{
    double yi;
    if (y == 0) return 1.0;
    if (x == 0) return y > 0 ? 0.0 : HUGE_VAL;
    if (x > 0) return exp2_fpu(ylog2x(y, x));
    yi = rint(y);                       /* x < 0: только целая степень */
    if (yi != y) return NAN;
    {
        double r = exp2_fpu(ylog2x(y, -x));
        long long n = (long long)yi;
        return (n & 1) ? -r : r;
    }
}

double fmod(double x, double y)
{
    double r;
    __asm__ ("fldl %2\n\tfldl %1\n"
             "1:\tfprem\n\tfnstsw %%ax\n\tsahf\n\tjp 1b\n\t"
             "fstpl %0\n\tfstp %%st(0)"
             : "=m"(r) : "m"(x), "m"(y) : "ax", "cc");
    return r;
}

double modf(double x, double *ip)
{
    double i = trunc(x);
    *ip = i;
    return x - i;
}

double ldexp(double x, int e)
{
    double r;
    __asm__ ("fildl %2\n\tfldl %1\n\tfscale\n\tfstpl %0\n\tfstp %%st(0)"
             : "=m"(r) : "m"(x), "m"(e));
    return r;
}

long double ldexpl(long double x, int e) { return ldexp((double)x, e); }

double frexp(double x, int *e)
{
    double m, ex;
    if (x == 0 || x != x || x - x != x - x) {
        *e = 0;
        return x;
    }
    __asm__ ("fldl %2\n\tfxtract\n\tfstpl %0\n\tfstpl %1" : "=m"(m), "=m"(ex) : "m"(x));
    *e = (int)ex + 1;                   /* FXTRACT: 1 <= |m| < 2, нам — 0.5 */
    return m / 2;
}

long double frexpl(long double x, int *e) { return frexp((double)x, e); }

double sinh(double x) { double t = exp(x); return (t - 1 / t) / 2; }
double cosh(double x) { double t = exp(x); return (t + 1 / t) / 2; }
double tanh(double x)
{
    double t;
    if (x > 20) return 1.0;
    if (x < -20) return -1.0;
    t = exp(2 * x);
    return (t - 1) / (t + 1);
}
double hypot(double x, double y) { return sqrt(x * x + y * y); }
