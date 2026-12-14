/* AsmOS — /SRC/hello.c: собрать внутри AsmOS (шаг 30):
 *   > run tcc -o /hello.exe /SRC/hello.c
 *   > run /hello.exe мир                                          */
#include <stdio.h>

int main(int argc, char **argv)
{
    printf("Hello, %s! (built by TCC inside AsmOS)\n", argc > 1 ? argv[1] : "world");
    return 7;
}
