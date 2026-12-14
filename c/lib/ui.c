/* AsmOS libc — обёртки библиотеки USER для Си (шаг 33).
 * /USER.DLL написана на NASM: аргументы — в регистрах EAX, EBX, ECX, EDX,
 * ESI, EDI, результат — в EAX, остальные регистры функция сохраняет.
 * Адреса функций — dlsym(dlopen("USER.DLL"), "ui_<имя>") при первом вызове;
 * если библиотеки нет — -E_NOEXEC. Только для gcc (встроенный ассемблер с
 * ограничениями регистров): этот файл — часть LIBC.DLL. */
#include <asmosui.h>
#include <dlfcn.h>

enum {
    F_CREATE, F_DESTROY, F_EVENT, F_PAINT, F_GET, F_SET, F_SET_TEXT, F_FOCUS,
    F_DESTROY_WIN, F_ENABLE, F_SET_DEFAULT, F_GET_TEXT, F_LIST_ADD,
    F_LIST_CLEAR, F_LIST_TEXT, F_SET_RANGE, F_MENU_POPUP, F_FILE_DIALOG, F_COUNT
};

static const char *const names[F_COUNT] = {
    "ui_create", "ui_destroy", "ui_event", "ui_paint", "ui_get", "ui_set",
    "ui_set_text", "ui_focus", "ui_destroy_win", "ui_enable", "ui_set_default",
    "ui_get_text", "ui_list_add", "ui_list_clear", "ui_list_text",
    "ui_set_range", "ui_menu_popup", "ui_file_dialog"
};

static void *fn[F_COUNT];
static int loaded;                      /* 1 — есть, -1 — не загрузилась */
static void *target;                    /* куда звать (для CALL [mem]) */

static int load(void)
{
    void *h;
    int i;
    if (loaded)
        return loaded;
    h = dlopen("USER.DLL", RTLD_NOW);
    loaded = -1;
    if (!h)
        return loaded;
    for (i = 0; i < F_COUNT; i++)
        if (!(fn[i] = dlsym(h, names[i])))
            return loaded;
    loaded = 1;
    return loaded;
}

/* Вызов функции USER с регистрами; EBP не трогаем (gcc может держать в нём
 * кадр), функции библиотеки его не используют как аргумент */
static int ucall(int f, int eax, int ebx, int ecx, int edx, int esi, int edi)
{
    int r;
    if (load() < 0)
        return -110;                    /* -E_NOEXEC */
    target = fn[f];
    __asm__ volatile ("call *%7"
                      : "=a"(r)
                      : "a"(eax), "b"(ebx), "c"(ecx), "d"(edx), "S"(esi), "D"(edi),
                        "m"(target)
                      : "memory", "cc");
    return r;
}

int ui_create(const struct uidesc *d) { return ucall(F_CREATE, 0, 0, 0, 0, (int)d, 0); }
int ui_destroy(int id) { return ucall(F_DESTROY, id, 0, 0, 0, 0, 0); }
int ui_event(struct wevent *e) { return ucall(F_EVENT, 0, 0, 0, 0, (int)e, 0); }
int ui_paint(int win) { return ucall(F_PAINT, 0, win, 0, 0, 0, 0); }
int ui_get(int id) { return ucall(F_GET, id, 0, 0, 0, 0, 0); }
int ui_set(int id, int value) { return ucall(F_SET, id, 0, 0, value, 0, 0); }
int ui_set_text(int id, const char *text) { return ucall(F_SET_TEXT, id, 0, 0, 0, (int)text, 0); }
int ui_focus(int id) { return ucall(F_FOCUS, id, 0, 0, 0, 0, 0); }
int ui_destroy_win(int win) { return ucall(F_DESTROY_WIN, 0, win, 0, 0, 0, 0); }
int ui_enable(int id, int on) { return ucall(F_ENABLE, id, 0, 0, on, 0, 0); }
int ui_set_default(int id) { return ucall(F_SET_DEFAULT, id, 0, 0, 0, 0, 0); }
int ui_get_text(int id, char *buf, int size) { return ucall(F_GET_TEXT, id, 0, size, 0, 0, (int)buf); }
int ui_list_add(int id, const char *text) { return ucall(F_LIST_ADD, id, 0, 0, 0, (int)text, 0); }
int ui_list_clear(int id) { return ucall(F_LIST_CLEAR, id, 0, 0, 0, 0, 0); }
int ui_list_text(int id, int row, char *buf, int size) { return ucall(F_LIST_TEXT, id, 0, size, row, 0, (int)buf); }
int ui_set_range(int id, int max, int page) { return ucall(F_SET_RANGE, id, 0, page, max, 0, 0); }
int ui_menu_popup(int win, int x, int y, const char *items) { return ucall(F_MENU_POPUP, x, win, 0, y, (int)items, 0); }
int ui_file_dialog(const char *title, char *path, int size, int mode)
{
    return ucall(F_FILE_DIALOG, 0, 0, size, mode, (int)title, (int)path);
}
