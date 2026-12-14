/* AsmOS Basic — dialog.c: окна-диалоги IDE (шаги 34, 36) */
#include <stdio.h>
#include <string.h>
#include <asmosui.h>
#include "dialog.h"

#define DLG_TITLE "AsmOS Basic"
#define DESK_W    640                   /* рабочий стол (без панели задач) */
#define DESK_H    456

/* Окно-диалог w × h посередине рабочего стола, серое */
static int open_dialog(const char *title, int w, int h)
{
    int d = win_create((DESK_W - 8 - w) / 2, (DESK_H - 26 - h) / 2, w, h, title);
    if (d >= 0)
        wd_fill(d, 0, 0, w, h, UI_FACE);
    return d;
}

static void close_dialog(int d)
{
    ui_destroy_win(d);
    win_destroy(d);
}

/* Следующее событие диалога d, уже пропущенное через USER. Возвращает
 * WE_COMMAND (e->x — кнопка), WE_CLOSE (× или Esc) или 0 — прочее */
static int next_event(int d, struct wevent *e)
{
    if (win_event(d, e, -1) <= 0 || !ui_event(e))
        return 0;
    if (e->type == WE_COMMAND)
        return WE_COMMAND;
    if (e->type == WE_CLOSE)
        return WE_CLOSE;
    if (e->type == WE_KEY && !(e->data & KEV_RELEASED) && KEV_KEY(e->data) == KEY_ESC)
        return WE_CLOSE;
    return 0;
}

int dlg_ask(const char *line1, const char *line2, int yes_no_cancel)
{
    int dw = 300, dh = line2 ? 112 : 96, d, b_yes, b_no = -100, b_cancel = -100, r;
    struct wevent e;
    d = open_dialog(DLG_TITLE, dw, dh);
    if (d < 0)
        return -1;
    ui_new(UI_LABEL, d, 16, 14, dw - 32, 16, line1, 0);
    if (line2)
        ui_new(UI_LABEL, d, 16, 32, dw - 32, 16, line2, 0);
    if (yes_no_cancel) {
        b_yes = ui_new(UI_BUTTON, d, 24, dh - 38, 75, 23, "Да", 0);
        b_no = ui_new(UI_BUTTON, d, 112, dh - 38, 75, 23, "Нет", 0);
        b_cancel = ui_new(UI_BUTTON, d, 200, dh - 38, 75, 23, "Отмена", 0);
    } else {
        b_yes = ui_new(UI_BUTTON, d, (dw - 75) / 2, dh - 38, 75, 23, "OK", 0);
    }
    ui_set_default(b_yes);
    ui_focus(b_yes);
    ui_paint(d);
    for (;;) {
        int k = next_event(d, &e);
        if (k == WE_CLOSE) {
            r = yes_no_cancel ? -1 : 1;
            break;
        }
        if (k == WE_COMMAND) {
            if (e.x == b_yes) { r = 1; break; }
            if (e.x == b_no) { r = 0; break; }
            if (e.x == b_cancel) { r = -1; break; }
        }
    }
    close_dialog(d);
    return r;
}

int dlg_input(const char *title, const char *label, char *buf, int size)
{
    int dw = 300, dh = 96, d, edit, ok, cancel, r = 0;
    struct wevent e;
    d = open_dialog(title, dw, dh);
    if (d < 0)
        return 0;
    ui_new(UI_LABEL, d, 12, 16, 120, 16, label, 0);
    edit = ui_new(UI_EDIT, d, 136, 12, dw - 148, 21, buf, 0);
    ok = ui_new(UI_BUTTON, d, dw - 172, dh - 36, 75, 23, "OK", 0);
    cancel = ui_new(UI_BUTTON, d, dw - 87, dh - 36, 75, 23, "Отмена", 0);
    ui_set_default(ok);
    ui_focus(edit);
    ui_paint(d);
    for (;;) {
        int k = next_event(d, &e);
        if (k == WE_CLOSE || (k == WE_COMMAND && e.x == cancel))
            break;
        if (k == WE_COMMAND && e.x == ok) {
            ui_get_text(edit, buf, size);
            r = 1;
            break;
        }
    }
    close_dialog(d);
    return r;
}

int dlg_find(FindOpts *o)
{
    int dw = 320, dh = 104, d, edit, chk, ok, cancel, r = 0;
    struct wevent e;
    d = open_dialog("Найти", dw, dh);
    if (d < 0)
        return 0;
    ui_new(UI_LABEL, d, 12, 16, 60, 16, "Найти:", 0);
    edit = ui_new(UI_EDIT, d, 72, 12, dw - 84, 21, o->what, 0);
    chk = ui_new(UI_CHECKBOX, d, 72, 42, 200, 17, "С учётом регистра", o->match_case);
    ok = ui_new(UI_BUTTON, d, dw - 172, dh - 34, 75, 23, "Найти", 0);
    cancel = ui_new(UI_BUTTON, d, dw - 87, dh - 34, 75, 23, "Отмена", 0);
    ui_set_default(ok);
    ui_focus(edit);
    ui_paint(d);
    for (;;) {
        int k = next_event(d, &e);
        if (k == WE_CLOSE || (k == WE_COMMAND && e.x == cancel))
            break;
        if (k == WE_COMMAND && e.x == ok) {
            ui_get_text(edit, o->what, DLG_TEXT);
            o->match_case = ui_get(chk);
            r = o->what[0] != 0;
            break;
        }
    }
    close_dialog(d);
    return r;
}

void dlg_replace(FindOpts *o, DlgAction act)
{
    int dw = 364, dh = 152, d, e_what, e_with, chk, status, b_next, b_one, b_all, b_close;
    struct wevent e;
    d = open_dialog("Заменить", dw, dh);
    if (d < 0)
        return;
    ui_new(UI_LABEL, d, 12, 16, 90, 16, "Найти:", 0);
    e_what = ui_new(UI_EDIT, d, 104, 12, dw - 116, 21, o->what, 0);
    ui_new(UI_LABEL, d, 12, 44, 90, 16, "Заменить на:", 0);
    e_with = ui_new(UI_EDIT, d, 104, 40, dw - 116, 21, o->with, 0);
    chk = ui_new(UI_CHECKBOX, d, 104, 68, 200, 17, "С учётом регистра", o->match_case);
    status = ui_new(UI_LABEL, d, 12, 92, dw - 24, 16, "", 0);
    b_next = ui_new(UI_BUTTON, d, 8, dh - 34, 84, 23, "Найти далее", 0);
    b_one = ui_new(UI_BUTTON, d, 96, dh - 34, 84, 23, "Заменить", 0);
    b_all = ui_new(UI_BUTTON, d, 184, dh - 34, 84, 23, "Заменить все", 0);
    b_close = ui_new(UI_BUTTON, d, 272, dh - 34, 84, 23, "Закрыть", 0);
    ui_set_default(b_next);
    ui_focus(e_what);
    ui_paint(d);
    for (;;) {
        int k = next_event(d, &e), action = -1;
        const char *msg;
        if (k == WE_CLOSE || (k == WE_COMMAND && e.x == b_close))
            break;
        if (k != WE_COMMAND)
            continue;
        if (e.x == b_next)
            action = DLG_FIND_NEXT;
        else if (e.x == b_one)
            action = DLG_REPLACE;
        else if (e.x == b_all)
            action = DLG_REPLACE_ALL;
        else
            continue;
        ui_get_text(e_what, o->what, DLG_TEXT);
        ui_get_text(e_with, o->with, DLG_TEXT);
        o->match_case = ui_get(chk);
        msg = o->what[0] ? act(action, o) : "Что искать?";
        ui_set_text(status, msg ? msg : "");
    }
    close_dialog(d);
}

/* Выбор из списка (шаг 36): Enter или двойной щелчок — выбрать */
int dlg_list(const char *title, const char *const *items, int n, int sel)
{
    int dw = 320, dh = 260, d, list, ok, cancel, r = -1, i;
    struct wevent e;
    d = open_dialog(title, dw, dh);
    if (d < 0)
        return -1;
    list = ui_new(UI_LIST, d, 12, 12, dw - 24, dh - 60, 0, 0);
    for (i = 0; i < n; i++)
        ui_list_add(list, items[i]);
    if (sel >= 0 && sel < n)
        ui_set(list, sel);
    ok = ui_new(UI_BUTTON, d, dw - 172, dh - 36, 75, 23, "Перейти", 0);
    cancel = ui_new(UI_BUTTON, d, dw - 87, dh - 36, 75, 23, "Отмена", 0);
    ui_set_default(ok);
    ui_focus(list);
    ui_paint(d);
    for (;;) {
        int k = next_event(d, &e);
        if (k == WE_CLOSE || (k == WE_COMMAND && e.x == cancel))
            break;
        if (k == WE_COMMAND && (e.x == ok || e.x == list)) {
            r = ui_get(list);
            break;
        }
    }
    close_dialog(d);
    return r;
}
