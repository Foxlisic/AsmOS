/* AsmOS libc — math.h (шаг 30): сопроцессор 387 (шаг 27).
 * Точность — какую даёт FPU (FSIN, FPATAN, FYL2X, F2XM1...). */
#ifndef _MATH_H
#define _MATH_H
#define HUGE_VAL (__builtin_huge_val())
#define INFINITY (__builtin_huge_valf())
#define NAN (__builtin_nanf(""))
#define M_PI 3.14159265358979323846
#define M_E  2.7182818284590452354
#define M_LN2 0.69314718055994530942
#define M_SQRT2 1.41421356237309504880
#define isnan(x) ((x) != (x))
#define isinf(x) (!isnan(x) && isnan((x) - (x)))
#define isfinite(x) (!isnan((x) - (x)))
#define signbit(x) __signbit((double)(x))
int __signbit(double x);
double fabs(double x);
double floor(double x);
double ceil(double x);
double trunc(double x);
double round(double x);
double rint(double x);
double sqrt(double x);
double sin(double x);
double cos(double x);
double tan(double x);
double asin(double x);
double acos(double x);
double atan(double x);
double atan2(double y, double x);
double exp(double x);
double log(double x);
double log10(double x);
double log2(double x);
double pow(double x, double y);
double fmod(double x, double y);
double modf(double x, double *ip);
double ldexp(double x, int e);
double frexp(double x, int *e);
double sinh(double x);
double cosh(double x);
double tanh(double x);
double hypot(double x, double y);
float fabsf(float x);
float sqrtf(float x);
long double ldexpl(long double x, int e);
long double frexpl(long double x, int *e);
long double fabsl(long double x);
long lround(double x);
#endif
