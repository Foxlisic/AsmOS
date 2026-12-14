/* AsmOS libc — stdio: файлы с буфером (шаг 29).
 * FILE — дескриптор AsmOS и буфер. Буфер служит или чтению (rpos/rlen),
 * или записи (wlen): при смене направления записанное выталкивается, а
 * прочитанное наперёд — отдаётся назад сдвигом позиции файла (SYS_SEEK).
 * stdout — построчный буфер, stderr — без буфера, файлы — BUFSIZ. */
#include <asmos.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <errno.h>

#define F_READ   1
#define F_WRITE  2
#define F_EOF    4
#define F_ERR    8
#define F_OWNBUF 16                     /* буфер — из malloc, освободить */
#define F_LINE   32                     /* построчный: '\n' — вытолкнуть */
#define F_NBF    64                     /* без буфера */

struct __file {
    int fd;
    int flags;
    unsigned char *buf;
    int size;
    int rpos, rlen;                     /* буфер чтения: [rpos, rlen) */
    int wlen;                           /* буфер записи: [0, wlen) */
    int ungot;                          /* ungetc: символ или -1 */
};

static unsigned char stdin_buf[BUFSIZ], stdout_buf[BUFSIZ];
static FILE files[FOPEN_MAX] = {
    { STDIN,  F_READ,          stdin_buf,  BUFSIZ, 0, 0, 0, -1 },
    { STDOUT, F_WRITE | F_LINE, stdout_buf, BUFSIZ, 0, 0, 0, -1 },
    { STDERR, F_WRITE | F_NBF,  0,          0,      0, 0, 0, -1 },
};
FILE *__stdfile(int n)                  /* stdin, stdout, stderr (шаг 32) */
{
    return &files[n];
}

static int set_errno(int r)
{
    if (r < 0) {
        errno = -r;
        return -1;
    }
    return r;
}

/* Записать всё [p, p+n) в дескриптор (канал может взять не всё сразу) */
static int write_all(FILE *f, const unsigned char *p, int n)
{
    while (n > 0) {
        int r = sys_write(f->fd, p, n);
        if (r <= 0) {
            if (r < 0)
                errno = -r;
            f->flags |= F_ERR;
            return -1;
        }
        p += r;
        n -= r;
    }
    return 0;
}

/* Буфер записи — в файл; буфер чтения — отдать (позиция назад) */
static int sync_buf(FILE *f)
{
    if (f->wlen) {
        int n = f->wlen;
        f->wlen = 0;
        if (write_all(f, f->buf, n) < 0)
            return EOF;
    }
    if (f->rlen > f->rpos) {
        struct asmos_fstat st;
        if (sys_fstat(f->fd, &st) == 0 && st.type == DT_FILE)
            sys_seek(f->fd, st.position - (f->rlen - f->rpos));
    }
    f->rpos = f->rlen = 0;
    return 0;
}

int fflush(FILE *f)
{
    int i, r = 0;
    if (!f) {
        for (i = 0; i < FOPEN_MAX; i++)
            if (files[i].flags && files[i].wlen && fflush(&files[i]))
                r = EOF;
        return r;
    }
    return sync_buf(f);
}

void __stdio_flush_all(void)
{
    fflush(0);
}

static FILE *new_file(int fd, int flags)
{
    int i;
    for (i = 3; i < FOPEN_MAX; i++)
        if (!files[i].flags) {
            FILE *f = &files[i];
            memset(f, 0, sizeof *f);
            f->fd = fd;
            f->ungot = -1;
            f->buf = malloc(BUFSIZ);
            if (!f->buf) {
                errno = ENOMEM;
                return 0;
            }
            f->size = BUFSIZ;
            f->flags = flags | F_OWNBUF;
            return f;
        }
    errno = EMFILE;
    return 0;
}

/* "r", "w", "a" с необязательными "+" и "b". В AsmOS у дескриптора нет
 * направления: "+" лишь не мешает и читать, и писать */
static int parse_mode(const char *mode, int *omode)
{
    int flags;
    switch (mode[0]) {
    case 'r': *omode = O_READ; flags = F_READ; break;
    case 'w': *omode = O_WRITE; flags = F_WRITE; break;
    case 'a': *omode = O_APPEND_ASMOS; flags = F_WRITE; break;
    default: return 0;
    }
    if (strchr(mode, '+'))
        flags = F_READ | F_WRITE;
    return flags;
}

FILE *fopen(const char *path, const char *mode)
{
    int omode, flags = parse_mode(mode, &omode), fd;
    FILE *f;
    if (!flags) {
        errno = EINVAL;
        return 0;
    }
    fd = sys_open(path, omode);
    if (fd < 0) {
        errno = -fd;
        return 0;
    }
    f = new_file(fd, flags);
    if (!f)
        sys_close(fd);
    return f;
}

FILE *fdopen(int fd, const char *mode)
{
    int omode, flags = parse_mode(mode, &omode);
    if (!flags) {
        errno = EINVAL;
        return 0;
    }
    return new_file(fd, flags);
}

/* freopen: тот же FILE — другой файл (шаг 31: нужен tcc -run) */
FILE *freopen(const char *path, const char *mode, FILE *f)
{
    int omode, flags = parse_mode(mode, &omode), fd;
    fflush(f);
    if (!flags) {
        errno = EINVAL;
        return 0;
    }
    fd = sys_open(path, omode);
    if (fd < 0) {
        errno = -fd;
        return 0;
    }
    sys_close(f->fd);
    f->fd = fd;
    f->flags = (f->flags & (F_OWNBUF | F_LINE | F_NBF)) | flags;
    f->rpos = f->rlen = f->wlen = 0;
    f->ungot = -1;
    return f;
}

int fclose(FILE *f)
{
    int r = fflush(f);
    if (sys_close(f->fd) < 0)
        r = EOF;
    if (f->flags & F_OWNBUF)
        free(f->buf);
    f->flags = 0;
    return r;
}

int fgetc(FILE *f)
{
    if (f->ungot >= 0) {
        int c = f->ungot;
        f->ungot = -1;
        return c;
    }
    if (f->rpos < f->rlen)
        return f->buf[f->rpos++];
    if (f->wlen && sync_buf(f))
        return EOF;
    if (f == stdin)
        fflush(stdout);                 /* приглашение — до ожидания ввода */
    if (f->flags & F_NBF || !f->buf) {
        unsigned char c;
        int r = sys_read(f->fd, &c, 1);
        if (r <= 0) {
            f->flags |= r < 0 ? F_ERR : F_EOF;
            return EOF;
        }
        return c;
    }
    {
        int r = sys_read(f->fd, f->buf, f->size);
        if (r <= 0) {
            if (r < 0)
                errno = -r;
            f->flags |= r < 0 ? F_ERR : F_EOF;
            return EOF;
        }
        f->rpos = 1;
        f->rlen = r;
        return f->buf[0];
    }
}

int getc(FILE *f) { return fgetc(f); }
int getchar(void) { return fgetc(stdin); }

int ungetc(int c, FILE *f)
{
    if (c == EOF || f->ungot >= 0)
        return EOF;
    f->ungot = (unsigned char)c;
    f->flags &= ~F_EOF;
    return c;
}

char *fgets(char *s, int n, FILE *f)
{
    int i = 0, c;
    if (n <= 0)
        return 0;
    while (i < n - 1) {
        c = fgetc(f);
        if (c == EOF)
            break;
        s[i++] = (char)c;
        if (c == '\n')
            break;
    }
    if (i == 0)
        return 0;
    s[i] = 0;
    return s;
}

int fputc(int c, FILE *f)
{
    unsigned char ch = (unsigned char)c;
    if (f->rlen || f->ungot >= 0) {
        f->ungot = -1;
        sync_buf(f);
    }
    if (f->flags & F_NBF || !f->buf) {
        if (write_all(f, &ch, 1) < 0)
            return EOF;
        return ch;
    }
    f->buf[f->wlen++] = ch;
    if (f->wlen == f->size || (ch == '\n' && f->flags & F_LINE))
        if (sync_buf(f))
            return EOF;
    return ch;
}

int putc(int c, FILE *f) { return fputc(c, f); }
int putchar(int c) { return fputc(c, stdout); }

size_t fwrite(const void *p, size_t size, size_t n, FILE *f)
{
    const unsigned char *s = p;
    size_t total = size * n, i;
    if (!total)
        return 0;
    if (f->flags & F_NBF || !f->buf || total >= (size_t)f->size) {
        if (sync_buf(f) || write_all(f, s, (int)total) < 0)
            return 0;
        return n;
    }
    for (i = 0; i < total; i++)
        if (fputc(s[i], f) == EOF)
            return i / size;
    return n;
}

int fputs(const char *s, FILE *f)
{
    size_t n = strlen(s);
    return fwrite(s, 1, n, f) == n || n == 0 ? 0 : EOF;
}

int puts(const char *s)
{
    if (fputs(s, stdout) == EOF || fputc('\n', stdout) == EOF)
        return EOF;
    return 0;
}

size_t fread(void *p, size_t size, size_t n, FILE *f)
{
    unsigned char *d = p;
    size_t total = size * n, got = 0;
    if (!total)
        return 0;
    if (f->ungot >= 0) {
        d[got++] = (unsigned char)f->ungot;
        f->ungot = -1;
    }
    while (got < total) {
        int avail = f->rlen - f->rpos;
        if (avail > 0) {
            size_t k = (size_t)avail < total - got ? (size_t)avail : total - got;
            memcpy(d + got, f->buf + f->rpos, k);
            f->rpos += k;
            got += k;
            continue;
        }
        if (f->wlen && sync_buf(f))
            break;
        if (total - got >= (size_t)f->size || !f->buf) {
            int r = sys_read(f->fd, d + got, (int)(total - got));  /* мимо буфера */
            if (r <= 0) {
                f->flags |= r < 0 ? F_ERR : F_EOF;
                break;
            }
            got += r;
        } else {
            int r = sys_read(f->fd, f->buf, f->size);
            if (r <= 0) {
                f->flags |= r < 0 ? F_ERR : F_EOF;
                break;
            }
            f->rpos = 0;
            f->rlen = r;
        }
    }
    return got / size;
}

long ftell(FILE *f)
{
    struct asmos_fstat st;
    int r = sys_fstat(f->fd, &st);
    if (r < 0)
        return set_errno(r);
    return (long)st.position - (f->rlen - f->rpos) + f->wlen - (f->ungot >= 0);
}

int fseek(FILE *f, long off, int whence)
{
    struct asmos_fstat st;
    long pos;
    int r;
    if (whence == SEEK_CUR) {
        pos = ftell(f);
        if (pos < 0)
            return -1;
        pos += off;
    }
    if (sync_buf(f))
        return -1;
    f->ungot = -1;
    if (whence == SEEK_SET)
        pos = off;
    else if (whence == SEEK_END) {
        r = sys_fstat(f->fd, &st);
        if (r < 0)
            return set_errno(r);
        pos = (long)st.size + off;
    } else if (whence != SEEK_CUR) {
        errno = EINVAL;
        return -1;
    }
    if (pos < 0) {
        errno = EINVAL;
        return -1;
    }
    r = sys_seek(f->fd, (unsigned)pos);
    if (r < 0)
        return set_errno(r);
    f->flags &= ~F_EOF;
    return 0;
}

void rewind(FILE *f)
{
    fseek(f, 0, SEEK_SET);
    f->flags &= ~F_ERR;
}

int fgetpos(FILE *f, fpos_t *pos)
{
    long p = ftell(f);
    if (p < 0)
        return -1;
    *pos = p;
    return 0;
}

int fsetpos(FILE *f, const fpos_t *pos) { return fseek(f, *pos, SEEK_SET); }
int feof(FILE *f) { return (f->flags & F_EOF) != 0; }
int ferror(FILE *f) { return (f->flags & F_ERR) != 0; }
void clearerr(FILE *f) { f->flags &= ~(F_EOF | F_ERR); }
int fileno(FILE *f) { return f->fd; }

int setvbuf(FILE *f, char *buf, int mode, size_t size)
{
    sync_buf(f);
    f->flags &= ~(F_LINE | F_NBF);
    if (mode == _IONBF) {
        f->flags |= F_NBF;
        return 0;
    }
    if (mode == _IOLBF)
        f->flags |= F_LINE;
    if (buf && size) {
        if (f->flags & F_OWNBUF)
            free(f->buf);
        f->flags &= ~F_OWNBUF;
        f->buf = (unsigned char *)buf;
        f->size = (int)size;
    }
    return 0;
}

void setbuf(FILE *f, char *buf) { setvbuf(f, buf, buf ? _IOFBF : _IONBF, BUFSIZ); }

int remove(const char *path) { return set_errno(sys_remove(path)) < 0 ? -1 : 0; }

int rename(const char *from, const char *to)
{
    (void)from;
    (void)to;
    errno = ENOSYS;                     /* в ядре переименования пока нет */
    return -1;
}

void perror(const char *s)
{
    if (s && *s) {
        fputs(s, stderr);
        fputs(": ", stderr);
    }
    fputs(strerror(errno), stderr);
    fputc('\n', stderr);
}
