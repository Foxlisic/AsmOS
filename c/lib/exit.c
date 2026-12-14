/* AsmOS libc — exit, atexit, abort, errno, имя программы (шаг 29;
 * отдельным модулем — с шага 31). Отдельно от start.c: там __libc_start,
 * который зовёт main, а errno и exit нужны и DLL, и tcc -run, у которых
 * своего main нет (или он не тот). */
#include <asmos.h>
#include <stdlib.h>

/* Данные libc — за функциями: программа не импортирует данные из DLL
 * (шаг 32), заголовки делают из errno, environ и __asmos_name макросы */
static const char *asmos_name = "";
static const char *asmos_args = "";
static int errno_value;
static char *environ_empty[1] = { 0 };
static char **environ_value = environ_empty;

int *__errno(void) { return &errno_value; }
char ***__environ_loc(void) { return &environ_value; }
const char **__asmos_name_loc(void) { return &asmos_name; }
const char **__asmos_args_loc(void) { return &asmos_args; }

void __stdio_flush_all(void);

#define ATEXIT_MAX 32
static void (*atexit_fn[ATEXIT_MAX])(void);
static int atexit_n;

int atexit(void (*f)(void))
{
    if (atexit_n >= ATEXIT_MAX)
        return -1;
    atexit_fn[atexit_n++] = f;
    return 0;
}

void exit(int code)
{
    while (atexit_n > 0)
        atexit_fn[--atexit_n]();
    __stdio_flush_all();
    sys_exit(code);
}

void _exit(int code)
{
    sys_exit(code);
}

void abort(void)
{
    sys_write(STDERR, "abort\n", 6);
    sys_exit(134);                      /* как SIGABRT в Unix: 128 + 6 */
}
