/* AsmOS — runmain.c для tcc -run (шаг 31). Свой, не из TCC: TCC кладёт
 * программу в память своего процесса и вызывает _runmain(argc, argv, envp).
 * С шага 32 libc программы — та же LIBC.DLL, что у самого TCC (TCC находит
 * её через dlopen: она уже в процессе): exit() выталкивает буферы stdio и
 * завершает процесс — код возврата программы становится кодом возврата tcc. */
#include <stdlib.h>
#include <asmos.h>

extern int main(int argc, char **argv, char **envp);

int _runmain(int argc, char **argv, char **envp)
{
    __asmos_name = argv[0];
    __asmos_args = "";
    exit(main(argc, argv, envp));
}
