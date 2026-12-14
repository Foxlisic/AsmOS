/* AsmOS — /SRC/usedll.c: программа, которая зовёт mylib.dll (шаг 31).
 * Код возврата — 0, если всё сошлось. */
#include <stdio.h>
#include <string.h>

__attribute__((dllimport)) int mylib_add(int a, int b);
__attribute__((dllimport)) int mylib_calls(void);
__attribute__((dllimport)) const char *mylib_hello(void);

int main(void)
{
    int s = mylib_add(2, 3) + mylib_add(10, 20);
    printf("mylib_add: %d, calls: %d\n", s, mylib_calls());
    printf("%s\n", mylib_hello());
    return s == 35 && mylib_calls() == 2 && strstr(mylib_hello(), "2 calls") ? 0 : 1;
}
