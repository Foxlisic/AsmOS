/* AsmOS — /SRC/dyn.c: загрузка DLL во время работы (шаг 32):
 *   > cd /SRC
 *   > run tcc -shared -o mylib.dll mylib.c
 *   > run tcc -shared -o second.dll second.c
 *   > run tcc -shared -o chain.dll chain.c second.def
 *   > run tcc -o dyn.exe dyn.c
 *   > run dyn.exe              (или из любого каталога: run /SRC/dyn.exe /SRC/)
 * Аргумент — каталог с DLL (с «/» в конце); без него DLL ищутся в корне и в
 * текущем каталоге. Код возврата — 0 или номер неудавшейся проверки. */
#include <stdio.h>
#include <string.h>
#include <dlfcn.h>

static char path[128];

static const char *in_dir(const char *dir, const char *name)
{
    snprintf(path, sizeof path, "%s%s", dir, name);
    return path;
}

int main(int argc, char **argv)
{
    const char *dir = argc > 1 ? argv[1] : "";
    void *h, *h2, *c, *s, *lc;
    int (*add)(int, int), (*mul)(int), i;

    /* 1-3: загрузить, найти функцию, не найти несуществующую */
    h = dlopen(in_dir(dir, "mylib.dll"), RTLD_NOW);
    if (!h) { printf("dyn: %s: %s\n", path, dlerror()); return 1; }
    add = (int (*)(int, int))dlsym(h, "mylib_add");
    if (!add || add(2, 3) != 5) return 2;
    if (dlsym(h, "no_such") || !dlerror()) return 3;
    printf("dyn: mylib.dll at %p, mylib_add(2, 3) = %d\n", h, add(2, 3));

    /* 4-6: повторный dlopen — та же DLL; выгружается по последнему dlclose */
    h2 = dlopen("MYLIB.DLL", RTLD_NOW);
    if (h2 != h) return 4;
    dlclose(h2);
    if (add(1, 1) != 2) return 5;       /* ещё загружена */
    dlclose(h);
    if (dlsym(h, "mylib_add")) return 6;

    /* 7: страницы освобождены — та же база раз за разом */
    for (i = 0; i < 200; i++) {
        void *t = dlopen(in_dir(dir, "mylib.dll"), RTLD_NOW);
        if (t != h) return 7;
        dlclose(t);
    }

    /* 8-10: DLL, которой нужна другая; dlclose выгружает обе */
    c = dlopen(in_dir(dir, "chain.dll"), RTLD_NOW);
    if (!c) { printf("dyn: chain.dll: %s\n", dlerror()); return 8; }
    mul = (int (*)(int))dlsym(c, "chain_mul");
    if (!mul || mul(5) != 16) return 9;
    s = dlopen("second.dll", RTLD_NOW); /* уже загружена — как зависимость */
    if (!s) return 10;
    dlclose(s);
    if (mul(2) != 7) return 10;         /* second.dll держит chain.dll */
    dlclose(c);
    if (dlsym(s, "second_mul") || dlsym(c, "chain_mul")) return 10;
    printf("dyn: chain.dll at %p loaded second.dll at %p\n", c, s);

    /* 11: LIBC.DLL — загружена при запуске и остаётся */
    lc = dlopen("LIBC.DLL", RTLD_NOW);
    if (!lc || !dlsym(lc, "printf")) return 11;
    dlclose(lc);
    dlclose(lc);                        /* лишний — не выгружает */
    if (!dlsym(lc, "printf")) return 11;

    /* 12: нет файла */
    if (dlopen("nosuch.dll", RTLD_NOW) || !strstr(dlerror(), "not found")) return 12;

    printf("dyn: all checks passed\n");
    return 0;
}
