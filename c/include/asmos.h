/* AsmOS libc — asmos.h: системные вызовы AsmOS для программ на Си.
 * Номера, структуры и константы — копия include/syscall.inc.asm (там они
 * главные). Вызов — INT 80h: EAX = номер, аргументы — EBX, ECX, EDX, ESI;
 * результат — EAX, отрицательный — -код ошибки. Остальные регистры ядро
 * сохраняет. Обёртки sys_*() возвращают результат как есть (без errno). */
#ifndef _ASMOS_H
#define _ASMOS_H

#define SYS_EXIT        0
#define SYS_WRITE       1
#define SYS_READ        2
#define SYS_OPEN        3
#define SYS_CLOSE       4
#define SYS_GETPID      5
#define SYS_SLEEP       6
#define SYS_YIELD       7
#define SYS_TIME        8
#define SYS_SBRK        9
#define SYS_SPAWN       10
#define SYS_WAIT        11
#define SYS_KILL        12
#define SYS_MKDIR       13
#define SYS_REMOVE      14
#define SYS_SEEK        15
#define SYS_WIN_CREATE  16
#define SYS_WIN_DESTROY 17
#define SYS_WIN_DRAW    18
#define SYS_WIN_EVENT   19
#define SYS_PIPE        20
#define SYS_DIR_READ    21
#define SYS_DATETIME    22
#define SYS_WIN_POPUP   23
#define SYS_WIN_TIMER   24
#define SYS_FSTAT       25
#define SYS_CHDIR       26
#define SYS_GETCWD      27
#define CWD_MAX         256
#define SYS_DLL_OPEN    28      /* шаг 32 */
#define SYS_DLL_SYM     29
#define SYS_DLL_CLOSE   30

#define O_READ          0
#define O_WRITE         1       /* нет файла — создать, есть — обнулить */
#define O_APPEND_ASMOS  2       /* нет файла — создать, позиция — в конце
                                   (O_APPEND из fcntl.h — флаг POSIX, другой) */

#define STDIN           0
#define STDOUT          1
#define STDERR          2

#define SPAWN_DETACHED  (-1)
#define SPAWN_ARGS_MAX  1024
#define WAIT_NOHANG     1
#define EXIT_KILLED     (-1)
#define EXIT_FAULT      0x80

#define DT_FILE         1
#define DT_DIR          2
#define DT_CHAR         3
#define DT_PIPE         4

#define E_BADCALL       100
#define FS_E_NOTFOUND   3       /* файловая система: нет такого */
#define E_FAULT         101
#define E_BADFD         102
#define E_NOPROC        103
#define E_DENIED        104
#define E_NOMEM         105
#define E_INVAL         106
#define E_MFILE         107
#define E_NOTCHILD      108
#define E_INTR          109
#define E_NOEXEC        110
#define E_AGAIN         113
#define E_NOSYM         114     /* в DLL нет такой функции (шаг 32) */

struct asmos_fstat {
    unsigned int   size;
    unsigned char  type, attr;
    unsigned short mdate, mtime, pad;
    unsigned int   position;
};

struct asmos_dirent {
    unsigned int   size;
    unsigned char  type, attr;
    unsigned short mdate, mtime, pad;
    char           name[256];
};

struct asmos_datetime {
    unsigned short year;
    unsigned char  month, day, hour, minute, second, pad;
};

static inline int __asmos_call(int n, int a, int b, int c)
{
    int r;
    __asm__ volatile ("int $0x80" : "=a"(r) : "a"(n), "b"(a), "c"(b), "d"(c) : "memory");
    return r;
}

static inline int sys_write(int fd, const void *p, int n) { return __asmos_call(SYS_WRITE, fd, (int)p, n); }
static inline int sys_read(int fd, void *p, int n) { return __asmos_call(SYS_READ, fd, (int)p, n); }
static inline int sys_open(const char *path, int mode) { return __asmos_call(SYS_OPEN, (int)path, mode, 0); }
static inline int sys_close(int fd) { return __asmos_call(SYS_CLOSE, fd, 0, 0); }
static inline int sys_getpid(void) { return __asmos_call(SYS_GETPID, 0, 0, 0); }
static inline int sys_sleep(int ms) { return __asmos_call(SYS_SLEEP, ms, 0, 0); }
static inline int sys_yield(void) { return __asmos_call(SYS_YIELD, 0, 0, 0); }
static inline unsigned sys_time(void) { return (unsigned)__asmos_call(SYS_TIME, 0, 0, 0); }
static inline int sys_sbrk(int delta) { return __asmos_call(SYS_SBRK, delta, 0, 0); }
static inline int sys_spawn(const char *name, int mode, const char *args) { return __asmos_call(SYS_SPAWN, (int)name, mode, (int)args); }
static inline int sys_wait(int pid, int flags) { return __asmos_call(SYS_WAIT, pid, flags, 0); }
static inline int sys_kill(int pid) { return __asmos_call(SYS_KILL, pid, 0, 0); }
static inline int sys_mkdir(const char *path) { return __asmos_call(SYS_MKDIR, (int)path, 0, 0); }
static inline int sys_remove(const char *path) { return __asmos_call(SYS_REMOVE, (int)path, 0, 0); }
static inline int sys_seek(int fd, unsigned pos) { return __asmos_call(SYS_SEEK, fd, (int)pos, 0); }
static inline int sys_pipe(void) { return __asmos_call(SYS_PIPE, 0, 0, 0); }
static inline int sys_dir_read(int fd, int i, struct asmos_dirent *d) { return __asmos_call(SYS_DIR_READ, fd, i, (int)d); }
static inline int sys_datetime(struct asmos_datetime *d) { return __asmos_call(SYS_DATETIME, (int)d, 0, 0); }
static inline int sys_fstat(int fd, struct asmos_fstat *st) { return __asmos_call(SYS_FSTAT, fd, (int)st, 0); }
static inline int sys_chdir(const char *path) { return __asmos_call(SYS_CHDIR, (int)path, 0, 0); }
static inline int sys_getcwd(char *buf, int size) { return __asmos_call(SYS_GETCWD, (int)buf, size, 0); }
/* DLL во время работы (шаг 32): база (она же описатель) или -код */
static inline int sys_dll_open(const char *name) { return __asmos_call(SYS_DLL_OPEN, (int)name, 0, 0); }
static inline int sys_dll_sym(int base, const char *name) { return __asmos_call(SYS_DLL_SYM, base, (int)name, 0); }
static inline int sys_dll_close(int base) { return __asmos_call(SYS_DLL_CLOSE, base, 0, 0); }
static inline __attribute__((noreturn)) void sys_exit(int code) { __asmos_call(SYS_EXIT, code, 0, 0); for (;;) ; }

/* Имя программы и строка аргументов, как их передало ядро (crt0) */
const char **__asmos_name_loc(void);       /* в LIBC.DLL (шаг 32) */
const char **__asmos_args_loc(void);
#define __asmos_name (*__asmos_name_loc())
#define __asmos_args (*__asmos_args_loc())

#endif
