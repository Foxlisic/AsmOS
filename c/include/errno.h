/* AsmOS libc — errno.h
 * Коды — как у ядра: ошибки системных вызовов (E_* из syscall.inc.asm, 100..)
 * и файловой системы (FS_E_*, 1..). Вызов вернул -код — errno = код. */
#ifndef _ERRNO_H
#define _ERRNO_H
/* errno — своё у каждого процесса; libc — общая DLL (шаг 32), а данные
 * из DLL не импортируются: errno — через функцию */
int *__errno(void);
#define errno (*__errno())
/* файловая система (kernel/fat.inc.asm) */
#define ENOENT   3      /* FS_E_NOTFOUND */
#define EEXIST   12     /* FS_E_EXISTS */
#define EBUSY    17     /* FS_E_BUSY */
/* системные вызовы (include/syscall.inc.asm) */
#define ENOSYS   100    /* E_BADCALL */
#define EFAULT   101
#define EBADF    102
#define ESRCH    103    /* E_NOPROC */
#define EACCES   104    /* E_DENIED */
#define ENOMEM   105
#define EINVAL   106
#define EMFILE   107
#define ECHILD   108    /* E_NOTCHILD */
#define EINTR    109
#define ENOEXEC  110
#define EAGAIN   113
#define ENOSYM_DLL 114  /* E_NOSYM: в DLL нет функции (шаг 32) */
/* только libc */
#define ERANGE   120
#define EDOM     121
#endif
