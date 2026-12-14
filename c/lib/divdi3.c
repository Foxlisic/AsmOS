/* AsmOS libc — 64-битное деление для 386 (шаг 29).
 * У 386 нет 64-битного DIV: gcc вызывает для long long / и % эти функции
 * (обычно их даёт libgcc, но она собрана не для 386 — своя версия надёжнее).
 * Делитель помещается в 32 бита — два DIV; иначе — сдвиг и вычитание. */
#include <stdint.h>

static uint64_t udivmod64(uint64_t n, uint64_t d, uint64_t *rem)
{
    uint32_t dl = (uint32_t)d, nh = (uint32_t)(n >> 32), nl = (uint32_t)n;
    if ((d >> 32) == 0) {
        uint32_t qh, ql, r;
        if (dl == 0) {
            volatile uint32_t zero = 0;
            return nl / zero;                   /* #DE, как у обычного деления */
        }
        qh = nh / dl;
        r = nh % dl;
        __asm__ ("divl %4" : "=a"(ql), "=d"(r) : "a"(nl), "d"(r), "rm"(dl));
        if (rem) *rem = r;
        return ((uint64_t)qh << 32) | ql;
    }
    {
        uint64_t q = 0, r = 0;
        int i;
        for (i = 63; i >= 0; i--) {
            r = (r << 1) | ((n >> i) & 1);
            if (r >= d) {
                r -= d;
                q |= (uint64_t)1 << i;
            }
        }
        if (rem) *rem = r;
        return q;
    }
}

uint64_t __udivdi3(uint64_t n, uint64_t d) { return udivmod64(n, d, 0); }

uint64_t __umoddi3(uint64_t n, uint64_t d)
{
    uint64_t r;
    udivmod64(n, d, &r);
    return r;
}

int64_t __divdi3(int64_t n, int64_t d)
{
    int neg = 0;
    uint64_t q;
    if (n < 0) { n = -n; neg ^= 1; }
    if (d < 0) { d = -d; neg ^= 1; }
    q = udivmod64((uint64_t)n, (uint64_t)d, 0);
    return neg ? -(int64_t)q : (int64_t)q;
}

int64_t __moddi3(int64_t n, int64_t d)
{
    int neg = n < 0;
    uint64_t r;
    if (n < 0) n = -n;
    if (d < 0) d = -d;
    udivmod64((uint64_t)n, (uint64_t)d, &r);
    return neg ? -(int64_t)r : (int64_t)r;
}

/* gcc 13 при одновременных / и % вызывает и эту (частное и остаток сразу) */
uint64_t __udivmoddi4(uint64_t n, uint64_t d, uint64_t *rem) { return udivmod64(n, d, rem); }

int64_t __divmoddi4(int64_t n, int64_t d, int64_t *rem)
{
    int64_t q = __divdi3(n, d);
    if (rem)
        *rem = n - q * d;
    return q;
}
