/* AsmOS libc — немного POSIX поверх системных вызовов (шаг 30):
 * open, read, write, close, lseek, unlink, stat, fstat, getcwd,
 * gettimeofday... Нужны программам, написанным для Unix, — например TCC. */
#include <asmos.h>
#include <fcntl.h>
#include <unistd.h>
#include <errno.h>
#include <string.h>
#include <time.h>
#include <sys/stat.h>
#include <sys/time.h>
#include <stdlib.h>
#include <sys/mman.h>

static int ret(int r)
{
    if (r < 0) {
        errno = -r;
        return -1;
    }
    return r;
}

/* AsmOS: O_READ — открыть существующий; O_WRITE — создать или обнулить;
 * O_APPEND — создать или дописывать. O_RDWR без O_TRUNC открывает
 * существующий (O_READ: у дескриптора нет направления) */
int open(const char *path, int flags, ...)
{
    int mode;
    if (flags & O_APPEND)
        mode = O_APPEND_ASMOS;
    else if ((flags & O_TRUNC) || ((flags & O_CREAT) && (flags & O_ACCMODE) == O_WRONLY))
        mode = O_WRITE;
    else if (flags & O_CREAT) {
        int fd = sys_open(path, O_READ);      /* есть — открыть как есть */
        if (fd >= 0)
            return fd;
        mode = O_WRITE;
    } else
        mode = O_READ;
    return ret(sys_open(path, mode));
}

int creat(const char *path, int mode) { (void)mode; return open(path, O_WRONLY | O_CREAT | O_TRUNC); }
ssize_t read(int fd, void *buf, size_t n) { return ret(sys_read(fd, buf, (int)n)); }
ssize_t write(int fd, const void *buf, size_t n) { return ret(sys_write(fd, buf, (int)n)); }
int close(int fd) { return ret(sys_close(fd)) < 0 ? -1 : 0; }
int unlink(const char *path) { return ret(sys_remove(path)) < 0 ? -1 : 0; }
int rmdir(const char *path) { return unlink(path); }
int mkdir(const char *path, mode_t mode) { (void)mode; return ret(sys_mkdir(path)) < 0 ? -1 : 0; }
int chmod(const char *path, mode_t mode) { (void)path; (void)mode; return 0; }
int mprotect(void *addr, size_t len, int prot) { (void)addr; (void)len; (void)prot; return 0; }
pid_t getpid(void) { return sys_getpid(); }
unsigned sleep(unsigned sec) { sys_sleep((int)(sec * 1000)); return 0; }
int usleep(unsigned usec) { sys_sleep((int)(usec / 1000)); return 0; }

off_t lseek(int fd, off_t off, int whence)
{
    struct asmos_fstat st;
    int r = sys_fstat(fd, &st);
    long pos;
    if (r < 0)
        return ret(r);
    if (whence == SEEK_SET) pos = off;
    else if (whence == SEEK_CUR) pos = (long)st.position + off;
    else if (whence == SEEK_END) pos = (long)st.size + off;
    else {
        errno = EINVAL;
        return -1;
    }
    if (pos < 0) {
        errno = EINVAL;
        return -1;
    }
    return ret(sys_seek(fd, (unsigned)pos));
}

int isatty(int fd)
{
    struct asmos_fstat st;
    return sys_fstat(fd, &st) == 0 && st.type == DT_CHAR;
}

static void fill_stat(const struct asmos_fstat *a, struct stat *st)
{
    memset(st, 0, sizeof *st);
    st->st_size = (off_t)a->size;
    st->st_nlink = 1;
    switch (a->type) {
    case DT_DIR:  st->st_mode = S_IFDIR | 0755; break;
    case DT_CHAR: st->st_mode = S_IFCHR | 0666; break;
    case DT_PIPE: st->st_mode = S_IFIFO | 0666; break;
    default:      st->st_mode = S_IFREG | 0644; break;
    }
    if (a->type == DT_FILE || a->type == DT_DIR) {
        /* дата FAT: год с 1980 (7 бит), месяц, день; время: ч, мин, с/2 */
        struct tm tm;
        memset(&tm, 0, sizeof tm);
        tm.tm_year = (a->mdate >> 9) + 80;
        tm.tm_mon = ((a->mdate >> 5) & 15) - 1;
        tm.tm_mday = a->mdate & 31;
        tm.tm_hour = a->mtime >> 11;
        tm.tm_min = (a->mtime >> 5) & 63;
        tm.tm_sec = (a->mtime & 31) * 2;
        if (tm.tm_mday)
            st->st_mtime = st->st_atime = st->st_ctime = mktime(&tm);
    }
}

int fstat(int fd, struct stat *st)
{
    struct asmos_fstat a;
    int r = sys_fstat(fd, &a);
    if (r < 0)
        return ret(r);
    fill_stat(&a, st);
    return 0;
}

int stat(const char *path, struct stat *st)
{
    int fd = sys_open(path, O_READ), r;
    if (fd < 0)
        return ret(fd);
    r = fstat(fd, st);
    sys_close(fd);
    return r;
}

int access(const char *path, int mode)
{
    struct stat st;
    (void)mode;
    return stat(path, &st);
}

/* Текущий каталог процесса — в ядре (шаг 31): SYS_GETCWD, SYS_CHDIR.
 * getcwd(NULL, 0) — строка в куче, как в glibc */
char *getcwd(char *buf, size_t size)
{
    int r;
    if (!buf) {
        if (!size)
            size = CWD_MAX;
        if (!(buf = malloc(size))) {
            errno = ENOMEM;
            return 0;
        }
    }
    r = sys_getcwd(buf, (int)size);
    if (r < 0) {
        errno = r == -E_INVAL ? ERANGE : -r;
        return 0;
    }
    return buf;
}

int chdir(const char *path) { return ret(sys_chdir(path)) < 0 ? -1 : 0; }

int gettimeofday(struct timeval *tv, void *tz)
{
    unsigned ms = sys_time();
    (void)tz;
    tv->tv_sec = time(0);
    tv->tv_usec = (long)(ms % 1000) * 1000;
    return 0;
}

/* Заменить процесс другой программой в AsmOS нельзя (есть только
 * SYS_SPAWN — запуск потомка) */
int execvp(const char *file, char *const argv[])
{
    (void)file;
    (void)argv;
    errno = ENOSYS;
    return -1;
}

/* Путь от корня без «.», «..» и двойных «/». Ссылок в FAT нет, поэтому
 * это и есть «настоящий» путь; есть ли файл — не проверяется */
char *realpath(const char *path, char *resolved)
{
    char buf[256];
    int n = 0;
    const char *p = path;
    if (!resolved && !(resolved = malloc(256))) {
        errno = ENOMEM;
        return 0;
    }
    buf[n++] = '/';                     /* текущий каталог процесса — корень */
    while (*p) {
        const char *q;
        int len;
        while (*p == '/')
            p++;
        for (q = p; *q && *q != '/'; q++)
            ;
        len = (int)(q - p);
        if (len == 0)
            break;
        if (len == 1 && p[0] == '.')
            ;
        else if (len == 2 && p[0] == '.' && p[1] == '.') {
            if (n > 1) {
                n--;                    /* убрать «/» в конце и имя */
                while (n > 1 && buf[n - 1] != '/')
                    n--;
            }
        } else {
            if (n + len + 1 >= (int)sizeof buf) {
                errno = ERANGE;
                return 0;
            }
            memcpy(buf + n, p, len);
            n += len;
            buf[n++] = '/';
        }
        p = q;
    }
    if (n > 1)
        n--;                            /* «/» в конце — только у корня */
    buf[n] = 0;
    strcpy(resolved, buf);
    return resolved;
}
