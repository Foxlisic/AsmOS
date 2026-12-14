/* AsmOS libc — sys/mman.h (шаг 31): только то, что нужно tcc -run.
 * Защиты страниц у программ AsmOS нет (у 386 нет и запрета исполнения):
 * mprotect ничего не делает */
#ifndef _SYS_MMAN_H
#define _SYS_MMAN_H
#include <stddef.h>
#define PROT_NONE  0
#define PROT_READ  1
#define PROT_WRITE 2
#define PROT_EXEC  4
int mprotect(void *addr, size_t len, int prot);
#endif
