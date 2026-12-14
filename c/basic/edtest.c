/* AsmOS Basic — edtest.c: проверка модели редактора (edit.c) без окна
 * (шаг 34). Собирается и на хосте, и TCC внутри AsmOS:
 *   > run tcc -o edtest.exe edtest.c edit.c
 *   > run edtest.exe [временный файл]
 * Код возврата — 0 или номер первой неудавшейся проверки. */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "edit.h"

static int checks;
static const char *tmp = "edtest.tmp";

static void fail(int n, const char *what, int line)
{
    printf("edtest: check %d failed (line %d): %s\n", n, line, what);
    exit(n);
}

#define CHECK(n, cond) do { checks++; if (!(cond)) fail(n, #cond, __LINE__); } while (0)

/* Весь текст через \n — для сравнения */
static const char *text(Editor *e)
{
    static char buf[4096];
    int y;
    buf[0] = 0;
    for (y = 0; y < e->n; y++) {
        if (y)
            strcat(buf, "\n");
        strcat(buf, e->line[y]);
    }
    return buf;
}

static void type(Editor *e, const char *s)
{
    while (*s)
        ed_char(e, *s++);
}

int main(int argc, char **argv)
{
    Editor ed, *e = &ed;
    char *t;
    int i, y1, x1, y2, x2;
    if (argc > 1)
        tmp = argv[1];
    ed_init(e);

    /* 1. Набор подряд — одна группа; отмена и возврат */
    type(e, "print 1");
    CHECK(1, strcmp(text(e), "print 1") == 0 && ed_modified(e));
    CHECK(2, ed_undo(e) && strcmp(text(e), "") == 0 && !ed_modified(e) && e->cx == 0);
    CHECK(3, ed_redo(e) && strcmp(text(e), "print 1") == 0 && e->cx == 7);
    CHECK(4, !ed_redo(e));

    /* 2. Enter с отступом; Backspace склеивает; Backspace подряд — одна группа */
    ed_set_text(e, "    x = 1");
    ed_end(e, 0);
    ed_enter(e);
    CHECK(10, e->n == 2 && strcmp(e->line[1], "    ") == 0 && e->cy == 1 && e->cx == 4);
    type(e, "y");
    ed_home(e, 0);
    ed_home(e, 0);                      /* второй Home — к 0 */
    CHECK(11, e->cx == 0);
    ed_end(e, 0);
    for (i = 0; i < 6; i++)
        ed_backspace(e);                /* «y», 4 пробела, конец строки */
    CHECK(12, strcmp(text(e), "    x = 1") == 0 && e->cy == 0 && e->cx == 9);
    CHECK(13, ed_undo(e) && strcmp(text(e), "    x = 1\n    y") == 0);
    CHECK(14, ed_undo(e) && strcmp(text(e), "    x = 1\n    ") == 0);

    /* 3. Выделение Shift+стрелками через строки; удаление; отмена; возврат */
    ed_set_text(e, "abc\ndef\nghi");
    ed_goto(e, 0, 1, 0);
    ed_down(e, 1, 1);
    ed_right(e, 1);                     /* (0,1)–(1,2) */
    CHECK(20, ed_sel_range(e, &y1, &x1, &y2, &x2) && y1 == 0 && x1 == 1 && y2 == 1 && x2 == 2);
    t = ed_sel_text(e);
    CHECK(21, t && strcmp(t, "bc\nde") == 0);
    free(t);
    CHECK(22, ed_delete_sel(e) && strcmp(text(e), "af\nghi") == 0 && e->cy == 0 && e->cx == 1);
    CHECK(23, ed_undo(e) && strcmp(text(e), "abc\ndef\nghi") == 0);
    CHECK(24, ed_redo(e) && strcmp(text(e), "af\nghi") == 0);
    /* без Shift стрелка снимает выделение и встаёт на его край */
    ed_set_text(e, "hello");
    ed_goto(e, 0, 1, 0);
    ed_goto(e, 0, 4, 1);
    ed_left(e, 0);
    CHECK(25, !e->sel && e->cx == 1);

    /* 4. Буфер обмена: многострочная вставка в середину, набор поверх выделения */
    ed_set_text(e, "AB");
    ed_goto(e, 0, 1, 0);
    ed_insert_text(e, "1\n2\t3");
    CHECK(30, strcmp(text(e), "A1\n2    3B") == 0 && e->cy == 1 && e->cx == 6);
    CHECK(31, ed_undo(e) && strcmp(text(e), "AB") == 0 && e->cx == 1);
    ed_select_all(e);
    type(e, "z");
    CHECK(32, strcmp(text(e), "z") == 0);
    CHECK(33, ed_undo(e) && strcmp(text(e), "AB") == 0);

    /* 5. Поиск: вперёд, по кругу, назад, регистр */
    ed_set_text(e, "Print a\nprint b\nPRINT c");
    ed_goto(e, 0, 0, 0);
    CHECK(40, ed_find(e, "print", 0, 0) && e->sy == 0 && e->sx == 0 && e->cx == 5);
    CHECK(41, ed_find(e, "print", 0, 0) && e->sy == 1);
    CHECK(42, ed_find(e, "print", 0, 0) && e->sy == 2);
    CHECK(43, ed_find(e, "print", 0, 0) && e->sy == 0);       /* по кругу */
    CHECK(44, ed_find(e, "print", 0, 1) && e->sy == 2);       /* назад — по кругу */
    CHECK(45, ed_find(e, "print", 1, 0) && e->sy == 1);       /* с регистром */
    CHECK(46, ed_find(e, "print", 1, 0) && e->sy == 1);       /* единственное */
    CHECK(47, !ed_find(e, "goto", 0, 0));
    CHECK(48, ed_sel_is(e, "PRINT", 0) && !ed_sel_is(e, "PRINT", 1));

    /* 6. Замена: выделенного и всех (одна группа) */
    CHECK(50, ed_replace_sel(e, "?") && strcmp(text(e), "Print a\n? b\nPRINT c") == 0);
    CHECK(51, ed_replace_all(e, "print", "PRINT", 0) == 2);
    CHECK(52, strcmp(text(e), "PRINT a\n? b\nPRINT c") == 0);
    CHECK(53, ed_undo(e) && strcmp(text(e), "Print a\n? b\nPRINT c") == 0);
    CHECK(54, ed_replace_all(e, "a", "aa", 1) == 1 && strcmp(e->line[0], "Print aa") == 0);

    /* 7. Сохранение и «изменено»: отмена до сохранённого — не изменено */
    ed_set_text(e, "10 PRINT");
    ed_end(e, 0);
    type(e, " 1");
    CHECK(60, ed_save(e, tmp) == 0 && !ed_modified(e));
    ed_enter(e);
    CHECK(61, ed_modified(e));
    CHECK(62, ed_undo(e) && !ed_modified(e));
    CHECK(63, ed_undo(e) && ed_modified(e));
    CHECK(64, ed_load(e, tmp) == 0 && strcmp(text(e), "10 PRINT 1") == 0 && !ed_modified(e));
    {
        FILE *f = fopen(tmp, "w");      /* \r\n и табуляции при загрузке */
        fputs("a\r\n\tb\r\n", f);
        fclose(f);
    }
    CHECK(65, ed_load(e, tmp) == 0 && strcmp(text(e), "a\n    b") == 0);
    remove(tmp);

    /* 8. Отступ нескольких строк и обратно */
    ed_set_text(e, "a\nb\n\nc");
    ed_goto(e, 0, 0, 0);
    ed_goto(e, 3, 1, 1);
    ed_tab(e);
    CHECK(70, strcmp(text(e), "    a\n    b\n\n    c") == 0 && e->sel);
    ed_untab(e);
    CHECK(71, strcmp(text(e), "a\nb\n\nc") == 0);
    CHECK(72, ed_undo(e) && ed_undo(e) && strcmp(text(e), "a\nb\n\nc") == 0);
    ed_goto(e, 0, 1, 0);
    ed_tab(e);                          /* без выделения — пробелы до кратного 4 */
    CHECK(73, strcmp(e->line[0], "a   ") == 0 && e->cx == 4);

    /* 9. Слова: Ctrl+стрелки, двойной щелчок */
    ed_set_text(e, "PRINT name$, x");
    ed_goto(e, 0, 0, 0);
    ed_word_right(e, 0);
    CHECK(80, e->cx == 6);
    ed_word_right(e, 0);
    CHECK(81, e->cx == 11);             /* «name$» — слово; запятая — отдельно */
    ed_word_left(e, 0);
    CHECK(82, e->cx == 6);
    ed_goto(e, 0, 8, 0);
    ed_select_word(e);
    t = ed_sel_text(e);
    CHECK(83, t && strcmp(t, "name$") == 0);
    free(t);
    ed_select_line(e);
    t = ed_sel_text(e);
    CHECK(84, t && strcmp(t, "PRINT name$, x") == 0);
    free(t);

    /* 10. Замена (Insert): знак поверх; отмена — одной группой */
    ed_set_text(e, "abcd");
    e->insert = 0;
    ed_goto(e, 0, 1, 0);
    type(e, "XY");
    CHECK(90, strcmp(text(e), "aXYd") == 0);
    CHECK(91, ed_undo(e) && strcmp(text(e), "abcd") == 0);
    e->insert = 1;

    /* 11. Вся строка — другая (заглавные слова): в группу правки этой строки */
    ed_set_text(e, "");
    type(e, "print x");
    ed_replace_line(e, 0, "PRINT x");
    CHECK(100, strcmp(text(e), "PRINT x") == 0);
    CHECK(101, ed_undo(e) && strcmp(text(e), "") == 0);   /* одной отменой */

    /* 12. Delete подряд и склейка со следующей строкой */
    ed_set_text(e, "ab\ncd");
    ed_goto(e, 0, 1, 0);
    ed_delete(e);
    ed_delete(e);
    CHECK(110, strcmp(text(e), "acd") == 0 && e->cx == 1);
    CHECK(111, ed_undo(e) && strcmp(text(e), "ab\ncd") == 0);

    /* 13. Журнал переполнен: старое уходит, новое отменяется */
    ed_set_text(e, "");
    for (i = 0; i < ED_UNDO_MAX + 50; i++) {
        ed_char(e, 'a');
        ed_left(e, 0);                  /* разрывает набор: каждая — своя группа */
        ed_right(e, 0);
    }
    CHECK(120, e->nrec <= ED_UNDO_MAX && ed_len(e, 0) == ED_UNDO_MAX + 50);
    CHECK(121, ed_undo(e) && ed_len(e, 0) == ED_UNDO_MAX + 49);
    for (i = 0; ed_undo(e); i++)
        ;
    CHECK(122, i < ED_UNDO_MAX && ed_len(e, 0) > 0 && ed_modified(e));

    ed_free(e);
    printf("edtest: all %d checks passed\n", checks);
    return 0;
}
