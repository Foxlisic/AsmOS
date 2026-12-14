/* AsmOS libc — asmosui.h: элементы интерфейса библиотеки USER для программ
 * на Си (шаг 33). Сама библиотека — /USER.DLL на NASM, её функции получают
 * аргументы в регистрах; эти обёртки (c/lib/ui.c, в LIBC.DLL) загружают её
 * при первом вызове (dlopen) и зовут как надо. Справка о функциях и
 * элементах — doc/aicode.md, раздел 5.2. */
#ifndef _ASMOSUI_H
#define _ASMOSUI_H
#include <asmoswin.h>

struct uidesc {
    int type, win, x, y, w, h;
    const char *text;           /* UTF-8; у UI_MENU — описание меню (не копируется) */
    int value;
};

#define UI_BUTTON       1
#define UI_LABEL        2
#define UI_CHECKBOX     3
#define UI_EDIT         4
#define UI_LIST         5
#define UI_RADIO        6
#define UI_SCROLL       7       /* вертикальная, если h > w */
#define UI_COMBO        8
#define UI_MENU         9       /* полоса меню: (0, 0), высота UI_MENU_H */
#define UI_MENU_H       19
#define UI_GROUP(n)     ((n) << 8)
#define UI_NONE         (-1)
#define UI_FACE         7       /* серый фон под элементами */
#define UI_TIMER        7       /* таймер окна, занятый библиотекой */
#define UI_FILE_OPEN    0
#define UI_FILE_SAVE    1

/* События от библиотеки: e->x — номер элемента, e->y — UI_BY_* */
#define WE_COMMAND      32
#define WE_CHANGED      33
#define UI_BY_MOUSE     0
#define UI_BY_KEY       1

int ui_create(const struct uidesc *d);  /* -> номер элемента или -код */
int ui_destroy(int id);
int ui_event(struct wevent *e);         /* 1 — событие программе, 0 — забрала */
int ui_paint(int win);
int ui_get(int id);
int ui_set(int id, int value);
int ui_set_text(int id, const char *text);
int ui_focus(int id);
int ui_destroy_win(int win);            /* до win_destroy */
int ui_enable(int id, int on);
int ui_set_default(int id);
int ui_get_text(int id, char *buf, int size);
int ui_list_add(int id, const char *text);
int ui_list_clear(int id);
int ui_list_text(int id, int row, char *buf, int size);
int ui_set_range(int id, int max, int page);
int ui_menu_popup(int win, int x, int y, const char *items);
int ui_file_dialog(const char *title, char *path, int size, int mode); /* 1 / 0 */

/* Создать элемент одной строкой */
static inline int ui_new(int type, int win, int x, int y, int w, int h,
                         const char *text, int value)
{
    struct uidesc d;
    d.type = type; d.win = win; d.x = x; d.y = y; d.w = w; d.h = h;
    d.text = text; d.value = value;
    return ui_create(&d);
}

#endif
