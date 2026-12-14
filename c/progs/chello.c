/* AsmOS — c/progs/chello.c: первая программа на Си (шаг 29).
 *   > run chello one "two three"            (файл /BIN/CHELLO.EXE) */
#include <stdio.h>
#include <stdlib.h>
#include <asmos.h>

int main(int argc, char **argv)
{
    int i;
    double x = 2.0;
    printf("Hello from C! I am process %d.\n", sys_getpid());
    for (i = 0; i < argc; i++)
        printf("argv[%d] = \"%s\"\n", i, argv[i]);
    printf("355/113 = %.6f, 2/3 = %g, 1e100 = %e\n", 355.0 / 113.0, x / 3, 1e100);
    return argc - 1;
}
