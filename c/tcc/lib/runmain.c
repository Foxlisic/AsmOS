/* AsmOS — runmain.c для tcc -run (шаг 31). Свой, не из TCC: TCC кладёт
 * программу в память своего процесса и вызывает _runmain(argc, argv, envp).
 * Программа — со своей копией libc (из /TCC/LIB/libc.a): её exit()
 * выталкивает её буферы stdio и завершает процесс — код возврата
 * программы становится кодом возврата tcc. */
#include <stdlib.h>
#include <asmos.h>

extern int main(int argc, char **argv, char **envp);

int _runmain(int argc, char **argv, char **envp)
{
    __asmos_name = argv[0];
    __asmos_args = "";
    exit(main(argc, argv, envp));
}
