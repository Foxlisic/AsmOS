/* AsmOS libc — dlfcn.h: загрузка DLL во время работы (шаг 32).
 * dlopen("LIBC.DLL") / dlopen("/SRC/mylib.dll") — SYS_DLL_OPEN: имя ищется
 * в корне диска, затем в текущем каталоге; путь — только он. Уже
 * загруженная DLL (по имени, без учёта регистра) не грузится второй раз:
 * та же база, ссылок + 1. dlsym — по имени функции (данные DLL — тоже по
 * имени: dlsym даёт адрес переменной). dlclose — ссылок - 1; при нуле DLL
 * выгружается. DLL, с которыми программа собрана, остаются всегда. */
#ifndef _DLFCN_H
#define _DLFCN_H

#define RTLD_LAZY    0x001              /* флаги для совместимости: */
#define RTLD_NOW     0x002              /* AsmOS всегда связывает сразу */
#define RTLD_GLOBAL  0x100
#define RTLD_LOCAL   0
#define RTLD_DEFAULT ((void *)0)

void *dlopen(const char *name, int flags);
void *dlsym(void *handle, const char *name);
int dlclose(void *handle);
const char *dlerror(void);

#endif
