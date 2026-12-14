/* AsmOS — /SRC/useboth.c: программа с двумя DLL (шаг 31):
 *   > run tcc -shared -o mylib.dll mylib.c
 *   > run tcc -shared -o second.dll second.c
 *   > run tcc -o useboth.exe useboth.c mylib.def second.def
 * Код возврата — 0, если обе DLL работают (одна из них сдвинута). */
#include <stdio.h>

__attribute__((dllimport)) int mylib_add(int a, int b);
__attribute__((dllimport)) int second_mul(int x);
__attribute__((dllimport)) int *second_factor(void);

int main(void)
{
    int r = second_mul(mylib_add(4, 3));        /* (4 + 3) * 3 = 21 */
    int *f = second_factor();
    printf("useboth: %d, factor at %p = %d, second_mul at %p, mylib_add at %p\n",
           r, (void *)f, *f, (void *)second_mul, (void *)mylib_add);
    *f = 5;
    return r == 21 && second_mul(2) == 10 ? 0 : 1;
}
