/* AsmOS Basic — dialog.h: окна-диалоги IDE (шаг 34). Каждый — отдельное
 * маленькое окно с элементами USER и своим циклом событий (модально):
 * события главного окна ждут в его очереди. */
#ifndef DIALOG_H
#define DIALOG_H

#define DLG_TEXT 64                     /* поле ввода USER — до 63 байт */

/* Вопрос: 1 — да (OK), 0 — нет, -1 — отмена (Esc, ×) */
int dlg_ask(const char *line1, const char *line2, int yes_no_cancel);

/* Строка: buf — начальный текст и ответ. 1 — OK, 0 — отмена */
int dlg_input(const char *title, const char *label, char *buf, int size);

typedef struct {
    char what[DLG_TEXT];                /* что искать */
    char with[DLG_TEXT];                /* на что заменить */
    int match_case;                     /* с учётом регистра */
} FindOpts;

/* «Найти»: 1 — искать (o заполнено), 0 — отмена */
int dlg_find(FindOpts *o);

/* «Заменить»: окно открыто, пока не «Закрыть»; кнопки зовут act(действие,
 * o), а та возвращает текст для строки состояния диалога (или NULL) */
enum { DLG_FIND_NEXT, DLG_REPLACE, DLG_REPLACE_ALL };
typedef const char *(*DlgAction)(int action, FindOpts *o);
void dlg_replace(FindOpts *o, DlgAction act);

/* Выбор строки из списка (шаг 36): номер или -1 (отмена); sel — какая
 * выбрана сначала. Строки — до 39 байт, всего не больше ~100 */
int dlg_list(const char *title, const char *const *items, int n, int sel);

#endif
