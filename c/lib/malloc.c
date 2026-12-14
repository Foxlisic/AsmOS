/* AsmOS libc — malloc / free / calloc / realloc (шаг 29).
 * Классический распределитель из K&R: свободные блоки — кольцевой список
 * по возрастанию адресов, первый подходящий; при освобождении соседи
 * сливаются. Память берётся у ядра SYS_SBRK кусками не меньше 64 КиБ.
 * Блок: заголовок 8 байт (следующий свободный, размер в единицах по 8
 * байт, вместе с заголовком), за ним данные — адрес кратен 8. */
#include <asmos.h>
#include <stdlib.h>
#include <string.h>
#include <errno.h>

typedef union header {
    struct {
        union header *next;
        unsigned size;                  /* в единицах sizeof(header) */
    } s;
    long long align;
} header;

#define GROW_MIN (65536 / sizeof(header))

static header base;
static header *freep;

static header *grow(unsigned units)
{
    int p;
    header *h;
    if (units < GROW_MIN)
        units = GROW_MIN;
    p = sys_sbrk(units * sizeof(header));
    if (p < 0)                          /* -код ошибки (куча — ниже 2 ГиБ) */
        return 0;
    h = (header *)p;
    h->s.size = units;
    free(h + 1);
    return freep;
}

void *malloc(size_t n)
{
    header *p, *prev;
    unsigned units;
    if (n == 0)
        n = 1;
    if (n > 0x7FFFFFF0u) {
        errno = ENOMEM;
        return 0;
    }
    units = (n + sizeof(header) - 1) / sizeof(header) + 1;
    if ((prev = freep) == 0) {
        base.s.next = freep = prev = &base;
        base.s.size = 0;
    }
    for (p = prev->s.next;; prev = p, p = p->s.next) {
        if (p->s.size >= units) {
            if (p->s.size == units)
                prev->s.next = p->s.next;
            else {                      /* хвост блока — нам */
                p->s.size -= units;
                p += p->s.size;
                p->s.size = units;
            }
            freep = prev;
            return p + 1;
        }
        if (p == freep && (p = grow(units)) == 0) {
            errno = ENOMEM;
            return 0;
        }
    }
}

void free(void *ap)
{
    header *bp, *p;
    if (!ap)
        return;
    bp = (header *)ap - 1;
    for (p = freep; !(bp > p && bp < p->s.next); p = p->s.next)
        if (p >= p->s.next && (bp > p || bp < p->s.next))
            break;                      /* в начало или в конец кольца */
    if (bp + bp->s.size == p->s.next) { /* слить с верхним соседом */
        bp->s.size += p->s.next->s.size;
        bp->s.next = p->s.next->s.next;
    } else
        bp->s.next = p->s.next;
    if (p + p->s.size == bp) {          /* слить с нижним */
        p->s.size += bp->s.size;
        p->s.next = bp->s.next;
    } else
        p->s.next = bp;
    freep = p;
}

void *calloc(size_t n, size_t size)
{
    void *p;
    if (size && n > 0x7FFFFFF0u / size) {
        errno = ENOMEM;
        return 0;
    }
    p = malloc(n * size);
    if (p)
        memset(p, 0, n * size);
    return p;
}

void *realloc(void *ap, size_t n)
{
    header *bp;
    size_t have;
    void *np;
    if (!ap)
        return malloc(n);
    if (n == 0) {
        free(ap);
        return 0;
    }
    bp = (header *)ap - 1;
    have = (bp->s.size - 1) * sizeof(header);
    if (n <= have)
        return ap;
    np = malloc(n);
    if (!np)
        return 0;
    memcpy(np, ap, have);
    free(ap);
    return np;
}
