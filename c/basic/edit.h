/* AsmOS Basic — edit.h: текст программы, курсор, выделение, отмена, поиск
 * (шаги 33–34). Здесь нет ничего про окно и рисование.
 *
 * Любая правка текста сводится к двум действиям — вставить текст (в нём
 * могут быть \n) и удалить диапазон. Каждое записывается в журнал отмены;
 * действия одной команды пользователя — одна группа: Ctrl+Z отменяет группу
 * целиком. Набор букв подряд — тоже одна группа. */
#ifndef EDIT_H
#define EDIT_H

#define ED_TAB 4                        /* Tab и табуляции в файле — до кратного 4 */
#define ED_UNDO_MAX 4000                /* записей в журнале отмены (старые уходят) */

typedef struct EdRec EdRec;             /* запись журнала (edit.c) */

typedef struct {
    char **line;                        /* строки (без \n), всегда хотя бы одна */
    int n, cap;
    int cy, cx;                         /* курсор: строка, знак в строке */
    int want;                           /* желаемый столбец при движении вверх-вниз */
    int top, left;                      /* первая видимая строка, первый видимый знак */
    int insert;                         /* 1 — вставка, 0 — замена */
    int sel, sy, sx;                    /* выделение: есть ли; второй конец (якорь) */
    /* Журнал отмены: [0, upos) — сделано, [upos, nrec) — можно вернуть */
    EdRec *rec;
    int nrec, caprec, upos;
    int group;                          /* номер последней группы */
    int typing;                         /* 1 — идёт набор: буквы — в ту же группу */
    int clean;                          /* группа на вершине при сохранении */
    int base;                           /* группа «до журнала» (старые выброшены) */
} Editor;

void ed_init(Editor *e);                /* пустой текст: одна пустая строка */
void ed_free(Editor *e);
void ed_clear(Editor *e);               /* новая программа */

/* Файлы: 0 — получилось, иначе -1 (errno). Загрузка очищает журнал */
int ed_load(Editor *e, const char *path);
int ed_save(Editor *e, const char *path);
int ed_set_text(Editor *e, const char *text);   /* из памяти (\n или \r\n) */
int ed_modified(const Editor *e);       /* есть несохранённые правки */

/* Правка в позиции курсора (выделение — сначала удаляется) */
void ed_char(Editor *e, int c);         /* знак: вставка или замена */
void ed_tab(Editor *e);                 /* выделено несколько строк — отступ им */
void ed_untab(Editor *e);               /* Shift+Tab: убрать отступ */
void ed_enter(Editor *e);               /* разбить строку; отступ — как у этой */
void ed_backspace(Editor *e);           /* в начале строки — склеить с предыдущей */
void ed_delete(Editor *e);              /* в конце строки — склеить со следующей */
void ed_insert_text(Editor *e, const char *text);  /* вставить (буфер обмена) */
void ed_replace_line(Editor *e, int y, const char *text); /* вся строка — другая */

/* Отмена: 1 — сделано, 0 — нечего */
int ed_undo(Editor *e);
int ed_redo(Editor *e);

/* Курсор; extend = 1 — двигать с выделением (Shift) */
void ed_left(Editor *e, int extend);
void ed_right(Editor *e, int extend);
void ed_word_left(Editor *e, int extend);
void ed_word_right(Editor *e, int extend);
void ed_up(Editor *e, int count, int extend);
void ed_down(Editor *e, int count, int extend);
void ed_home(Editor *e, int extend);    /* к первому непробельному, затем к 0 */
void ed_end(Editor *e, int extend);
void ed_goto(Editor *e, int y, int x, int extend); /* с поправкой в пределы текста */

/* Выделение */
int ed_sel_range(const Editor *e, int *y1, int *x1, int *y2, int *x2); /* 0 — пусто */
char *ed_sel_text(const Editor *e);     /* копия (malloc) или NULL */
void ed_sel_none(Editor *e);
void ed_select_all(Editor *e);
void ed_select_word(Editor *e);         /* слово под курсором */
void ed_select_line(Editor *e);
int ed_delete_sel(Editor *e);           /* 1 — было что удалять */

/* Поиск: следующее (или предыдущее) вхождение от курсора, по кругу; найдено —
 * выделено, курсор в его конце. 1 — найдено */
int ed_find(Editor *e, const char *what, int match_case, int backward);
int ed_sel_is(const Editor *e, const char *what, int match_case);
int ed_replace_sel(Editor *e, const char *with);
int ed_replace_all(Editor *e, const char *what, const char *with, int match_case);

/* Прокрутка так, чтобы курсор был виден в окне rows × cols */
void ed_scroll_to_cursor(Editor *e, int rows, int cols);

int ed_len(const Editor *e, int y);

#endif
