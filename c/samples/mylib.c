/* AsmOS — /SRC/mylib.c: своя DLL на Си (шаг 31):
 *   > cd /SRC
 *   > run tcc -shared -o mylib.dll mylib.c     (заодно — mylib.def)
 *   > run tcc -o usedll.exe usedll.c mylib.def
 *   > run usedll.exe
 * Экспортируются функции с __attribute__((dllexport)). У DLL своя копия
 * libc и свои данные; DllMain ядро не вызывает. */
#include <stdio.h>

static int calls;                       /* данные DLL — свои у процесса */

__attribute__((dllexport)) int mylib_add(int a, int b)
{
    calls++;
    return a + b;
}

__attribute__((dllexport)) int mylib_calls(void)
{
    return calls;
}

__attribute__((dllexport)) const char *mylib_hello(void)
{
    static char buf[64];
    snprintf(buf, sizeof buf, "hello from mylib.dll (%d calls)", calls);
    return buf;
}
