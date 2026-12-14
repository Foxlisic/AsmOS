/* AsmOS libc — начало и конец программы (шаг 29).
 * crt0 вызывает __libc_start(имя, строка аргументов). Строка делится на
 * слова по тем же правилам, что arg_next в user/lib.inc.asm:
 *   - слова разделяются пробелами и табуляциями;
 *   - "..." — часть слова с пробелами, сами кавычки в слово не входят;
 *   - \" — кавычка в слове; остальные \ — обычные символы.
 * argv[0] — имя, argv[argc] = NULL. Память под argv — из кучи (malloc). */
#include <asmos.h>
#include <stdlib.h>
#include <string.h>

const char *__asmos_name;
const char *__asmos_args;
int errno;
char *__environ_empty[1] = { 0 };
char **environ = __environ_empty;

extern int main(int argc, char **argv, char **envp);
void __stdio_flush_all(void);

/* Следующее слово: *pp — где продолжить; out — куда (может быть NULL —
 * только посчитать длину). Возвращает длину или -1, если слов больше нет. */
static int next_word(const char **pp, char *out)
{
    const char *p = *pp;
    int len = 0, quoted = 0;
    while (*p == ' ' || *p == '\t')
        p++;
    if (*p == 0) {
        *pp = p;
        return -1;
    }
    while (*p) {
        char c = *p;
        if (!quoted && (c == ' ' || c == '\t'))
            break;
        p++;
        if (c == '"') {
            quoted ^= 1;
            continue;
        }
        if (c == '\\' && *p == '"') {
            c = '"';
            p++;
        }
        if (out)
            out[len] = c;
        len++;
    }
    if (out)
        out[len] = 0;
    *pp = p;
    return len;
}

int __split_args(const char *args, char ***argvp)
{
    const char *p = args;
    int argc = 1, total = 0, n;
    char **argv, *buf;
    while ((n = next_word(&p, 0)) >= 0) {
        argc++;
        total += n + 1;
    }
    argv = malloc((argc + 1) * sizeof(char *) + total);
    if (!argv)
        return -1;
    buf = (char *)(argv + argc + 1);
    argv[0] = (char *)__asmos_name;
    p = args;
    for (n = 1; n < argc; n++) {
        int len = next_word(&p, buf);
        argv[n] = buf;
        buf += len + 1;
    }
    argv[argc] = 0;
    *argvp = argv;
    return argc;
}

void __libc_start(const char *name, const char *args)
{
    char **argv;
    int argc;
    __asmos_name = name;
    __asmos_args = args;
    argc = __split_args(args, &argv);
    if (argc < 0) {
        sys_write(STDERR, "out of memory for argv\n", 23);
        sys_exit(EXIT_FAILURE);
    }
    exit(main(argc, argv, environ));
}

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
