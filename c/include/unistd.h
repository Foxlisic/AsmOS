/* AsmOS libc — unistd.h (шаг 30): тонкие обёртки системных вызовов */
#ifndef _UNISTD_H
#define _UNISTD_H
#include <stddef.h>
#define STDIN_FILENO  0
#define STDOUT_FILENO 1
#define STDERR_FILENO 2
#define SEEK_SET 0
#define SEEK_CUR 1
#define SEEK_END 2
#define F_OK 0
#define R_OK 4
#define W_OK 2
#define X_OK 1
typedef long off_t;
typedef int pid_t;
ssize_t read(int fd, void *buf, size_t n);
ssize_t write(int fd, const void *buf, size_t n);
int close(int fd);
off_t lseek(int fd, off_t off, int whence);
int unlink(const char *path);
int rmdir(const char *path);
int access(const char *path, int mode);
char *getcwd(char *buf, size_t size);
int chdir(const char *path);
int isatty(int fd);
pid_t getpid(void);
unsigned sleep(unsigned sec);
int usleep(unsigned usec);
int execvp(const char *file, char *const argv[]);
char ***__environ_loc(void);                /* LIBC.DLL (шаг 32) */
#define environ (*__environ_loc())
#endif
