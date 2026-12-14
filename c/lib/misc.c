/* AsmOS libc — strerror, assert (шаг 29) */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <errno.h>

static const char *const fs_errors[] = {
    0, "bad file id", "no volume", "no such file or directory", "not a directory",
    "is a directory", "too many open files", "out of memory", "disk I/O error",
    "corrupted cluster chain", "position out of range", "directory is empty",
    "file exists", "bad file name", "root directory is full", "disk full",
    "directory not empty", "file is busy", "access denied", "no such disk",
};

static const char *const sys_errors[] = {
    "bad system call", "bad address", "bad file descriptor", "no such process",
    "permission denied", "out of memory", "invalid argument", "too many open files",
    "not a child", "interrupted", "not an AsmOS program", "no window system",
    "bad window", "try again",
};

char *strerror(int e)
{
    static char buf[32];
    if (e == 0)
        return "no error";
    if (e > 0 && e < (int)(sizeof fs_errors / sizeof *fs_errors))
        return (char *)fs_errors[e];
    if (e >= 100 && e < 100 + (int)(sizeof sys_errors / sizeof *sys_errors))
        return (char *)sys_errors[e - 100];
    if (e == ERANGE)
        return "result out of range";
    if (e == EDOM)
        return "argument out of domain";
    snprintf(buf, sizeof buf, "error %d", e);
    return buf;
}

void __assert_fail(const char *expr, const char *file, int line)
{
    fprintf(stderr, "%s:%d: assertion failed: %s\n", file, line, expr);
    abort();
}
