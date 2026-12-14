/* AsmOS Basic — edit.h: текст программы и курсор (шаг 33).
 * Текст — массив строк (каждая — своя строка Си в куче). Здесь нет ничего
 * про окно и рисование: только правка, курсор и файлы. */
#ifndef EDIT_H
#define EDIT_H

#define ED_TAB 4                        /* Tab и табуляции в файле — до кратного 4 */

typedef struct {
    char **line;                        /* строки (без \n), всегда хотя бы одна */
    int n, cap;
    int cy, cx;                         /* курсор: строка, знак в строке */
    int want;                           /* желаемый столбец при движении вверх-вниз */
    int top, left;                      /* первая видимая строка, первый видимый знак */
    int insert;                         /* 1 — вставка, 0 — замена */
    int modified;                       /* есть несохранённые правки */
} Editor;

void ed_init(Editor *e);                /* пустой текст: одна пустая строка */
void ed_free(Editor *e);
void ed_clear(Editor *e);               /* новая программа */

/* Файлы: 0 — получилось, иначе -1 (errno) */
int ed_load(Editor *e, const char *path);
int ed_save(Editor *e, const char *path);
int ed_set_text(Editor *e, const char *text);   /* из памяти (\n или \r\n) */

/* Правка в позиции курсора */
void ed_char(Editor *e, int c);         /* знак: вставка или замена */
void ed_tab(Editor *e);
void ed_enter(Editor *e);               /* разбить строку; отступ — как у этой */
void ed_backspace(Editor *e);           /* в начале строки — склеить с предыдущей */
void ed_delete(Editor *e);              /* в конце строки — склеить со следующей */

/* Курсор */
void ed_left(Editor *e);
void ed_right(Editor *e);
void ed_up(Editor *e, int count);
void ed_down(Editor *e, int count);
void ed_home(Editor *e);                /* к первому непробельному, затем к 0 */
void ed_end(Editor *e);
void ed_goto(Editor *e, int y, int x);  /* с поправкой в пределы текста */

/* Прокрутка так, чтобы курсор был виден в окне rows × cols */
void ed_scroll_to_cursor(Editor *e, int rows, int cols);

int ed_len(const Editor *e, int y);

#endif
