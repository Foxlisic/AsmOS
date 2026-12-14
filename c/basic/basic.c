/* AsmOS Basic — basic.c: IDE (шаги 33–34: редактор, 35–37: запуск).
 *
 * Окно с полосой меню, полем текста программы (моноширинный шрифт 8 × 16,
 * подсветка синтаксиса, синий фон — как в QBasic), полосой прокрутки и
 * строкой состояния. Файлы .BAS — открыть, сохранить, сохранить как
 * (диалог библиотеки USER). Выделение (мышью, Shift+клавишами), буфер
 * обмена, отмена и возврат, поиск и замена, переход к строке. Окно можно
 * растягивать, разворачивать и сворачивать. F5 — выполнить программу
 * (шаг 35): интерпретатор (interp.c) выводит в своё окно (outwin.c).
 * Шаг 36: процедуры SUB и FUNCTION — в том же тексте; перед каждой —
 * черта, F2 — список процедур, Shift+F2 / Ctrl+F2 — следующая и
 * предыдущая, в строке состояния — в какой процедуре курсор.
 *
 *   > run basic                (или «Basic» в меню «Пуск»)
 *   > run basic /BAS/DEMO.BAS
 *
 * Собирается и gcc на хосте (/BIN/BASIC.EXE), и TCC внутри AsmOS:
 *   > cd /SRC/BASIC
 *   > run tcc -o basic.exe basic.c dialog.c edit.c hilite.c interp.c lexer.c
 *         builtins.c outwin.c graph.c
 *
 * Клавиши — doc/34_editor.md. Уходя со строки, ключевые слова становятся
 * заглавными (как в QBasic). */
#include <ctype.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <asmosui.h>
#include "edit.h"
#include "hilite.h"
#include "dialog.h"
#include "interp.h"
#include "outwin.h"

#define TITLE       "AsmOS Basic"
#define MARGIN      2                   /* слева от текста, точек */
#define STATUS_H    18
#define SB_W        16
#define BG          C_BLUE
#define SEL_BG      C_LGRAY             /* выделенное: серый фон, синие буквы */
#define SEL_FG      C_BLUE
#define SEP_COLOR   C_CYAN              /* черта перед процедурой */
#define PROCS_MAX   100                 /* строк в списке процедур (F2) */
#define PATH_MAX_   256
#define T_CARET     0                   /* таймеры окна */
#define T_DRAG      1                   /* прокрутка, пока тянут мышью за край */

/* Коды клавиш (набор 1) для Ctrl+буква и F3 */
#define K_A 0x1E
#define K_C 0x2E
#define K_F 0x21
#define K_G 0x22
#define K_H 0x23
#define K_N 0x31
#define K_O 0x18
#define K_S 0x1F
#define K_V 0x2F
#define K_X 0x2D
#define K_Y 0x15
#define K_Z 0x2C
#define K_F2 0x3C
#define K_F3 0x3D
#define K_F5 0x3F
#define K_BREAK 0x46                    /* Ctrl+Break (E0 46) и Scroll Lock */
#define RUN_STEPS 500                   /* операторов между проверками событий */

/* Команды меню */
enum {
    CMD_NEW = 1, CMD_OPEN, CMD_SAVE, CMD_SAVE_AS, CMD_EXIT = 9,
    CMD_UNDO = 10, CMD_REDO, CMD_CUT, CMD_COPY, CMD_PASTE, CMD_DELETE, CMD_SELALL,
    CMD_FIND = 20, CMD_FIND_NEXT, CMD_REPLACE, CMD_GOTO, CMD_PROCS, CMD_NEXT_PROC,
    CMD_PREV_PROC,
    CMD_ABOUT = 30,
    CMD_RUN = 40, CMD_STOP
};

static const char menu_text[] =
    "Файл|Новая  Ctrl+N=1|Открыть...  Ctrl+O=2|Сохранить  Ctrl+S=3|"
        "Сохранить как...=4|-|Выход=9\0"
    "Правка|Отменить  Ctrl+Z=10|Вернуть  Ctrl+Y=11|-|Вырезать  Ctrl+X=12|"
        "Копировать  Ctrl+C=13|Вставить  Ctrl+V=14|Удалить  Del=15|-|"
        "Выделить всё  Ctrl+A=16\0"
    "Поиск|Найти...  Ctrl+F=20|Найти далее  F3=21|Заменить...  Ctrl+H=22|-|"
        "Перейти к строке...  Ctrl+G=23|-|Процедуры...  F2=24|"
        "Следующая процедура  Shift+F2=25|Предыдущая процедура  Ctrl+F2=26\0"
    "Запуск|Старт  F5=40|Стоп  Ctrl+Break=41\0"
    "Справка|О программе=30\0";

static const char context_menu[] =
    "Вырезать=12|Копировать=13|Вставить=14|-|Выделить всё=16";

/* Цвет класса подсветки (hilite.h) на синем фоне */
static const unsigned char hl_color[HL_COUNT] = {
    C_LGRAY,                            /* HL_TEXT */
    C_WHITE,                            /* HL_KEYWORD */
    C_LCYAN,                            /* HL_NUMBER */
    C_YELLOW,                           /* HL_STRING */
    C_LGREEN,                           /* HL_COMMENT */
    C_LGRAY,                            /* HL_OPERATOR */
    C_LMAGENTA                          /* HL_LABEL */
};

static Editor ed;
static int win, menu = -1, sbar = -1;
static int W = 600, H = 400;            /* рабочая область окна */
static int rows, cols, text_w;          /* поле текста */
static int minimized, focused = 1, caret_on = 1;
static int sb_max = -1, sb_val = -1;    /* что сейчас у полосы прокрутки */
static char path[PATH_MAX_];            /* файл программы ("" — без имени) */
static char message[80];                /* сообщение в строке состояния */
static unsigned char *cls;              /* классы знаков строки */
static int cls_cap;
static char *clip;                      /* буфер обмена (внутри IDE) */
static FindOpts find;                   /* последний поиск */
static int dragging, drag_x, drag_y;    /* выделение мышью */
static Interp *bi;                      /* интерпретатор (шаг 35) */
static OutWin ow;                       /* окно вывода программы */

/* ------------------------------------------------------------------------ */
/* Рисование                                                                 */
/* ------------------------------------------------------------------------ */

static void layout(void)
{
    text_w = W - SB_W;
    rows = (H - UI_MENU_H - STATUS_H) / FONT_H;
    cols = (text_w - MARGIN) / FONT_W;
    if (rows < 1)
        rows = 1;
    if (cols < 1)
        cols = 1;
}

static void draw_caret(int py)
{
    int x = MARGIN + (ed.cx - ed.left) * FONT_W;
    if (ed.cx < ed.left || ed.cx >= ed.left + cols)
        return;
    if (ed.insert) {
        wd_fill(win, x, py + FONT_H - 2, FONT_W, 2, C_WHITE);
    } else {                            /* замена — блок с буквой внутри */
        char ch[2];
        ch[0] = ed.cx < ed_len(&ed, ed.cy) ? ed.line[ed.cy][ed.cx] : ' ';
        ch[1] = 0;
        wd_fill(win, x, py, FONT_W, FONT_H, C_LGRAY);
        wd_text(win, x, py, ch, BG, WD_TRANSPARENT);
    }
}

/* ------------------------------------------------------------------------ */
/* Процедуры в тексте (шаг 36)                                               */
/* ------------------------------------------------------------------------ */

/* Слово w в s (без учёта регистра), за ним — не буква и не цифра? */
static int word_at(const char *s, const char *w)
{
    while (*w)
        if (toupper((unsigned char)*s++) != *w++)
            return 0;
    return !isalnum((unsigned char)*s) && *s != '_' && *s != '$' && *s != '%';
}

static const char *skip_sp(const char *s)
{
    while (*s == ' ' || *s == '\t')
        s++;
    return s;
}

/* Строка y — заголовок процедуры? 1 — SUB, 2 — FUNCTION; имя — в name */
static int proc_kind(int y, char *name, int size)
{
    const char *s = skip_sp(ed.line[y]);
    int kind = 0, n = 0;
    if (word_at(s, "SUB"))
        kind = 1, s += 3;
    else if (word_at(s, "FUNCTION"))
        kind = 2, s += 8;
    else
        return 0;
    s = skip_sp(s);
    if (!isalpha((unsigned char)*s))
        return 0;
    if (name) {
        while ((isalnum((unsigned char)*s) || strchr("_.$%&!#", *s)) && n < size - 1)
            name[n++] = *s++;
        name[n] = 0;
    }
    return kind;
}

/* END SUB / END FUNCTION? */
static int proc_end(int y)
{
    const char *s = skip_sp(ed.line[y]);
    if (!word_at(s, "END"))
        return 0;
    s = skip_sp(s + 3);
    return word_at(s, "SUB") || word_at(s, "FUNCTION");
}

static int comment_line(int y)
{
    const char *s = skip_sp(ed.line[y]);
    return *s == '\'' || word_at(s, "REM");
}

/* Черта над строкой y: перед заголовком процедуры, а если над ним
 * комментарии — перед ними (это описание процедуры) */
static int sep_above(int y)
{
    int k = y;
    if (y <= 0 || y >= ed.n || comment_line(y - 1))
        return 0;
    while (k < ed.n && comment_line(k))
        k++;
    return k < ed.n && proc_kind(k, 0, 0);
}

/* Процедура, в которой строка y: номер строки заголовка или -1 (модуль) */
static int proc_of_line(int y)
{
    int k;
    for (k = y; k >= 0; k--) {
        if (proc_kind(k, 0, 0))
            return k;
        if (proc_end(k) && k < y)
            return -1;
    }
    return -1;
}

/* Строка y — 1 бит: черта сверху. Что нарисовано (для check_separators) */
static unsigned char sep_drawn[256];

/* Строка текста y (за концом текста — пустая) на своём месте поля */
static void draw_line(int y)
{
    int row = y - ed.top, py, len, i, end, sa = 0, sb = 0, eol_sel = 0, sep;
    int y1, x1, y2, x2;
    char seg[256];
    if (row < 0 || row >= rows || minimized)
        return;
    py = UI_MENU_H + row * FONT_H;
    wd_fill(win, 0, py, text_w, FONT_H, BG);
    if (y >= ed.n) {
        if (row < (int)sizeof sep_drawn)
            sep_drawn[row] = 0;
        return;
    }
    {
        const char *s = ed.line[y];
        len = (int)strlen(s);
        if (len + 1 > cls_cap) {
            cls_cap = len + 64;
            cls = realloc(cls, cls_cap);
        }
        hl_line(s, len, cls);
        if (ed_sel_range(&ed, &y1, &x1, &y2, &x2) && y >= y1 && y <= y2) {
            sa = y == y1 ? x1 : 0;      /* выделенные знаки — [sa, sb) */
            sb = y == y2 ? x2 : len;
            eol_sel = y < y2;           /* и конец строки */
        }
        i = ed.left;
        end = len < ed.left + cols ? len : ed.left + cols;
        while (i < end) {               /* участки одного вида — одной командой */
            int c = cls[i], in = i >= sa && i < sb, j = i, n, x;
            while (j < end && cls[j] == c && (j >= sa && j < sb) == in
                   && j - i < (int)sizeof seg - 1)
                j++;
            n = j - i;
            memcpy(seg, s + i, n);
            seg[n] = 0;
            x = MARGIN + (i - ed.left) * FONT_W;
            if (in) {
                wd_fill(win, x, py, n * FONT_W, FONT_H, SEL_BG);
                wd_text(win, x, py, seg, SEL_FG, WD_TRANSPARENT);
            } else {
                wd_text(win, x, py, seg, hl_color[c], WD_TRANSPARENT);
            }
            i = j;
        }
        if (eol_sel && len >= ed.left && len < ed.left + cols)
            wd_fill(win, MARGIN + (len - ed.left) * FONT_W, py, FONT_W, FONT_H, SEL_BG);
    }
    sep = sep_above(y);
    if (sep)                            /* верхний ряд точек знака всегда пуст */
        wd_fill(win, 0, py, text_w, 1, SEP_COLOR);
    if (row < (int)sizeof sep_drawn)
        sep_drawn[row] = (unsigned char)sep;
    if (y == ed.cy && caret_on && focused)
        draw_caret(py);
}

/* Правка могла добавить или убрать заголовок процедуры — черта у другой
 * строки: перерисовать строки, у которых она поменялась */
static void check_separators(void)
{
    int row;
    if (minimized)
        return;
    for (row = 0; row < rows && row < (int)sizeof sep_drawn; row++)
        if (sep_above(ed.top + row) != sep_drawn[row])
            draw_line(ed.top + row);
}

static void draw_text(void)
{
    int y, gap;
    if (minimized)
        return;
    for (y = ed.top; y < ed.top + rows; y++)
        draw_line(y);
    gap = H - STATUS_H - (UI_MENU_H + rows * FONT_H);
    if (gap > 0)
        wd_fill(win, 0, UI_MENU_H + rows * FONT_H, text_w, gap, BG);
}

static const char *base_name(const char *p)
{
    const char *b = p, *s;
    for (s = p; *s; s++)
        if (*s == '/' || *s == '\\')
            b = s + 1;
    return b;
}

static void draw_status(void)
{
    int sy = H - STATUS_H, w;
    char left[PATH_MAX_ + 16], right[112];
    if (minimized)
        return;
    wd_fill(win, 0, sy, W, STATUS_H, UI_FACE);
    wd_bevel(win, 2, sy + 2, W - 4, STATUS_H - 3, WB_THIN);
    if (message[0])
        snprintf(left, sizeof left, "%s", message);
    else
        snprintf(left, sizeof left, "%s%s", path[0] ? base_name(path) : "Без имени",
                 ed_modified(&ed) ? " *" : "");
    {
        char name[40], where[48] = "";
        int hdr = proc_of_line(ed.cy);
        if (hdr >= 0) {
            int kind = proc_kind(hdr, name, sizeof name);
            snprintf(where, sizeof where, "%s %s   ", kind == 1 ? "SUB" : "FUNCTION", name);
        }
        snprintf(right, sizeof right, "%sСтр %d  Поз %d  %s", where, ed.cy + 1, ed.cx + 1,
                 ed.insert ? "ВСТ" : "ЗАМ");
    }
    w = wd_ptext_w(win, right);
    wd_ptext(win, 6, sy + 4, left, C_BLACK, WD_TRANSPARENT);
    wd_ptext(win, W - 8 - w, sy + 4, right, C_BLACK, WD_TRANSPARENT);
}

static void update_scrollbar(void)
{
    int max = ed.n - rows;
    if (max < 0)
        max = 0;
    if (max != sb_max) {
        ui_set_range(sbar, max, rows);
        sb_max = max;
        sb_val = -1;
    }
    if (ed.top != sb_val) {
        ui_set(sbar, ed.top < max ? ed.top : max);
        sb_val = ed.top;
    }
}

/* Меню и полоса прокрутки: у элементов USER нет «сдвинуть», поэтому при
 * новом размере окна они создаются заново */
static void create_controls(void)
{
    if (menu >= 0)
        ui_destroy(menu);
    if (sbar >= 0)
        ui_destroy(sbar);
    menu = ui_new(UI_MENU, win, 0, 0, W, UI_MENU_H, menu_text, 0);
    sbar = ui_new(UI_SCROLL, win, text_w, UI_MENU_H, SB_W, H - UI_MENU_H - STATUS_H, 0, 0);
    sb_max = sb_val = -1;
}

static void redraw_all(void)
{
    if (minimized)
        return;
    draw_text();
    draw_status();
    update_scrollbar();
    ui_paint(win);
}

static void say(const char *fmt, const char *arg)
{
    snprintf(message, sizeof message, fmt, arg);
    draw_status();
}

/* После команды, которая могла поменять что угодно: курсор виден, всё
 * перерисовано */
static void show_all(void)
{
    caret_on = 1;
    ed_scroll_to_cursor(&ed, rows, cols);
    redraw_all();
}

/* ------------------------------------------------------------------------ */
/* Файлы                                                                     */
/* ------------------------------------------------------------------------ */

static int save_as(void);

static int save(void)
{
    if (!path[0])
        return save_as();
    if (ed_save(&ed, path) != 0) {
        say("Не удалось записать %s", base_name(path));
        return 0;
    }
    say("Сохранено: %s", base_name(path));
    return 1;
}

static int save_as(void)
{
    char buf[PATH_MAX_];
    const char *b;
    snprintf(buf, sizeof buf, "%s", path[0] ? path : "/BAS/");
    if (!ui_file_dialog("Сохранить программу", buf, sizeof buf, UI_FILE_SAVE)) {
        redraw_all();
        return 0;
    }
    b = base_name(buf);
    if (*b && !strchr(b, '.') && strlen(buf) + 4 < sizeof buf)
        strcat(buf, ".BAS");
    snprintf(path, sizeof path, "%s", buf);
    redraw_all();
    return save();
}

/* Есть правки — спросить. 1 — можно продолжать, 0 — отмена */
static int may_discard(void)
{
    int r;
    if (!ed_modified(&ed))
        return 1;
    r = dlg_ask("Программа изменена.", "Сохранить изменения?", 1);
    redraw_all();
    if (r < 0)
        return 0;
    if (r == 0)
        return 1;
    return save();
}

static void cmd_new(void)
{
    if (!may_discard())
        return;
    ed_clear(&ed);
    path[0] = 0;
    message[0] = 0;
    show_all();
}

static void cmd_open(void)
{
    char buf[PATH_MAX_];
    if (!may_discard())
        return;
    snprintf(buf, sizeof buf, "%s", path[0] ? path : "/BAS/");
    if (ui_file_dialog("Открыть программу", buf, sizeof buf, UI_FILE_OPEN)) {
        if (ed_load(&ed, buf) == 0) {
            snprintf(path, sizeof path, "%s", buf);
            message[0] = 0;
        } else {
            snprintf(message, sizeof message, "Не удалось открыть %s", base_name(buf));
        }
    }
    show_all();
}

static void cmd_exit(void)
{
    if (!may_discard())
        return;
    ui_destroy_win(win);
    win_destroy(win);
    exit(0);
}

/* ------------------------------------------------------------------------ */
/* Правка и поиск                                                            */
/* ------------------------------------------------------------------------ */

static void cmd_copy(void)
{
    char *t = ed_sel_text(&ed);
    if (!t)
        return;
    free(clip);
    clip = t;
}

/* Выделенная строка (без \n) — в поле поиска */
static void find_from_selection(void)
{
    char *t = ed_sel_text(&ed);
    if (t && !strchr(t, '\n') && strlen(t) < DLG_TEXT)
        strcpy(find.what, t);
    free(t);
}

static void do_find(int backward)
{
    if (!find.what[0])
        return;
    if (ed_find(&ed, find.what, find.match_case, backward))
        message[0] = 0;
    else
        snprintf(message, sizeof message, "Не найдено: %s", find.what);
    show_all();
}

static const char *replace_action(int action, FindOpts *o)
{
    static char msg[48];
    int n;
    find = *o;
    switch (action) {
    case DLG_FIND_NEXT:
        n = ed_find(&ed, o->what, o->match_case, 0);
        show_all();
        return n ? "" : "Не найдено";
    case DLG_REPLACE:
        if (ed_sel_is(&ed, o->what, o->match_case))
            ed_replace_sel(&ed, o->with);
        n = ed_find(&ed, o->what, o->match_case, 0);
        show_all();
        return n ? "" : "Больше не найдено";
    case DLG_REPLACE_ALL:
        n = ed_replace_all(&ed, o->what, o->with, o->match_case);
        show_all();
        snprintf(msg, sizeof msg, "Заменено: %d", n);
        return msg;
    }
    return 0;
}

static void cmd_goto(void)
{
    char buf[DLG_TEXT];
    snprintf(buf, sizeof buf, "%d", ed.cy + 1);
    if (dlg_input("Перейти к строке", "Номер строки:", buf, sizeof buf)) {
        int n = atoi(buf);
        if (n >= 1)
            ed_goto(&ed, n - 1, 0, 0);
    }
    show_all();
}

static void fix_case(int y);

/* Курсор — на строку y, она — первой в окне (шаг 36) */
static void jump_to_line(int y)
{
    fix_case(ed.cy);
    ed_goto(&ed, y, 0, 0);
    ed.top = y < ed.n - rows ? y : ed.n - rows;
    if (ed.top < 0)
        ed.top = 0;
    show_all();
}

/* F2: список процедур, «(модуль)» — начало программы */
static void cmd_procs(void)
{
    static char names[PROCS_MAX][40];
    static const char *items[PROCS_MAX];
    int lines[PROCS_MAX], n = 1, y, sel = 0, here = proc_of_line(ed.cy), r;
    snprintf(names[0], sizeof names[0], "%s", "(модуль)");
    lines[0] = 0;
    for (y = 0; y < ed.n && n < PROCS_MAX; y++) {
        char name[32];
        int kind = proc_kind(y, name, sizeof name);
        if (!kind)
            continue;
        snprintf(names[n], sizeof names[n], "%s %s", kind == 1 ? "SUB" : "FUNCTION", name);
        if (y == here)
            sel = n;
        lines[n++] = y;
    }
    for (y = 0; y < n; y++)
        items[y] = names[y];
    r = dlg_list("Процедуры", items, n, sel);
    redraw_all();
    if (r >= 0)
        jump_to_line(lines[r]);
}

/* Shift+F2 / Ctrl+F2: заголовок следующей / предыдущей процедуры */
static void cmd_proc_step(int dir)
{
    int y = ed.cy + dir;
    for (; y >= 0 && y < ed.n; y += dir)
        if (proc_kind(y, 0, 0)) {
            jump_to_line(y);
            return;
        }
    if (dir < 0 && ed.cy > 0) {         /* выше процедур нет — к началу модуля */
        jump_to_line(0);
        return;
    }
    say("%s", dir > 0 ? "Дальше процедур нет" : "Выше процедур нет");
}

static void cmd_about(void)
{
    dlg_ask("AsmOS Basic", "(шаг 37: графика, PRINT USING, SELECT)", 0);
    redraw_all();
}

/* ------------------------------------------------------------------------ */
/* Выполнение программы (шаг 35)                                             */
/* ------------------------------------------------------------------------ */

static int running(void)
{
    int st = bi ? bas_state(bi) : BAS_DONE;
    return st == BAS_RUNNING || st == BAS_INPUT || st == BAS_SLEEP;
}


/* Ошибка: сообщение, строка программы — выделена */
static void show_error(void)
{
    int line = bas_error_line(bi), code = bas_error_code(bi);
    char where[48];
    snprintf(message, sizeof message, "Ошибка в строке %d: %s", line + 1,
             bas_error_text_ru(code));
    if (line >= 0 && line < ed.n) {
        ed_goto(&ed, line, 0, 0);
        ed_select_line(&ed);
        ed_goto(&ed, line, 0, 1);       /* курсор — в начале строки */
    }
    show_all();
    snprintf(where, sizeof where, "Строка %d", line + 1);
    dlg_ask(bas_error_text_ru(code), where, 0);
    redraw_all();
}

static int reported;                    /* конец программы уже показан */

/* После шага интерпретатора: что он теперь делает. Конец программы
 * сообщается один раз: при FUNCTION (шаг 36) его можно увидеть и внутри
 * ide_idle, и потом в главном цикле */
static void after_run(int st)
{
    ow_flush(&ow);
    switch (st) {
    case BAS_INPUT:
        ow_begin_input(&ow);
        break;
    case BAS_DONE:
        if (!reported)
            say("%s", "Программа завершена");
        reported = 1;
        break;
    case BAS_ERROR:
        if (!reported)
            show_error();
        reported = 1;
        break;
    }
}

static void cmd_run(void)
{
    int st;
    if (running())
        return;                         /* уже идёт (F5 изнутри FUNCTION) */
    reported = 0;
    fix_case(ed.cy);
    if (!bi && !(bi = bas_new(&ow.scr))) {
        say("%s", "Не хватает памяти");
        return;
    }
    if (ow_open(&ow) < 0) {
        say("%s", "Не удалось открыть окно вывода");
        return;
    }
    st = bas_load(bi, ed.line, ed.n);
    say("%s", "Выполняется... (Ctrl+Break: стоп)");
    after_run(st);
}

static void cmd_stop(void)
{
    if (!running())
        return;
    bas_stop(bi);
    ow.inputting = 0;
    ow_flush(&ow);
    say("%s", "Программа остановлена");
    reported = 1;
}

/* Ctrl+Break; в окне вывода (ctrl_c = 1) — и Ctrl+C, в редакторе Ctrl+C —
   «копировать» */
static int is_break(unsigned kev, int ctrl_c)
{
    int key = KEV_KEY(kev) & 0x7F, mods = KEV_MODS(kev);
    return (mods & KMOD_CTRL) &&
           (key == K_BREAK || (ctrl_c && KEV_CHAR(kev) == 3));
}

/* События окна вывода */
static void on_out_event(const struct wevent *e)
{
    int st = bi ? bas_state(bi) : BAS_DONE;
    switch (e->type) {
    case WE_KEY:
        if (e->data & KEV_RELEASED)
            break;
        if (is_break(e->data, 1)) {
            cmd_stop();
            break;
        }
        if (st == BAS_INPUT && ow.inputting) {
            if (ow_input_key(&ow, e->data))
                after_run(bas_input(bi, ow.line));
        } else if (running()) {
            ow_push_key(&ow, e->data);  /* для INKEY$ */
            if (st == BAS_SLEEP)
                bas_wake(bi);           /* SLEEP кончается по клавише */
        }
        break;
    case WE_TIMER:
        ow_blink(&ow);
        break;
    case WE_RESIZE:
    case WE_STATE:
        ow_redraw(&ow);
        break;
    case WE_CLOSE:
        cmd_stop();
        ow_close(&ow);
        break;
    }
}

static void command(int cmd)
{
    message[0] = 0;
    switch (cmd) {
    case CMD_NEW: cmd_new(); return;
    case CMD_OPEN: cmd_open(); return;
    case CMD_SAVE: save(); return;
    case CMD_SAVE_AS: save_as(); return;
    case CMD_EXIT: cmd_exit(); return;
    case CMD_UNDO:
        if (!ed_undo(&ed))
            snprintf(message, sizeof message, "Отменять нечего");
        break;
    case CMD_REDO:
        if (!ed_redo(&ed))
            snprintf(message, sizeof message, "Возвращать нечего");
        break;
    case CMD_CUT: cmd_copy(); ed_delete_sel(&ed); break;
    case CMD_COPY: cmd_copy(); break;
    case CMD_PASTE:
        if (clip)
            ed_insert_text(&ed, clip);
        break;
    case CMD_DELETE: ed_delete(&ed); break;
    case CMD_SELALL: ed_select_all(&ed); break;
    case CMD_FIND:
        find_from_selection();
        if (dlg_find(&find))
            do_find(0);
        else
            redraw_all();
        return;
    case CMD_FIND_NEXT:
        if (!find.what[0]) {
            command(CMD_FIND);
            return;
        }
        do_find(0);
        return;
    case CMD_REPLACE:
        find_from_selection();
        dlg_replace(&find, replace_action);
        redraw_all();
        return;
    case CMD_GOTO: cmd_goto(); return;
    case CMD_PROCS: cmd_procs(); return;
    case CMD_NEXT_PROC: cmd_proc_step(1); return;
    case CMD_PREV_PROC: cmd_proc_step(-1); return;
    case CMD_ABOUT: cmd_about(); return;
    case CMD_RUN: cmd_run(); return;
    case CMD_STOP: cmd_stop(); return;
    }
    show_all();
}

/* ------------------------------------------------------------------------ */
/* Клавиатура и мышь                                                         */
/* ------------------------------------------------------------------------ */

/* Строка y без строчных ключевых слов (когда курсор с неё ушёл) */
static void fix_case(int y)
{
    char buf[256];
    if (y < 0 || y >= ed.n || ed_len(&ed, y) >= (int)sizeof buf)
        return;
    strcpy(buf, ed.line[y]);
    if (hl_fix_case(buf))
        ed_replace_line(&ed, y, buf);
}

/* После правки или движения: ключевые слова покинутой строки, прокрутка,
 * перерисовать только то, что изменилось */
static void after_change(int old_cy, int old_n, int old_top, int old_left, int had_sel)
{
    if (ed.cy != old_cy && ed.n == old_n)
        fix_case(old_cy);
    caret_on = 1;
    ed_scroll_to_cursor(&ed, rows, cols);
    if (ed.n != old_n || ed.top != old_top || ed.left != old_left || had_sel || ed.sel) {
        draw_text();                    /* выделение меняет много строк */
    } else {
        if (old_cy != ed.cy)
            draw_line(old_cy);
        draw_line(ed.cy);
    }
    update_scrollbar();
    draw_status();
}

static int ctrl_key(int key, int shift)
{
    switch (key) {
    case K_N: command(CMD_NEW); return 1;
    case K_O: command(CMD_OPEN); return 1;
    case K_S: command(CMD_SAVE); return 1;
    case K_Z: command(shift ? CMD_REDO : CMD_UNDO); return 1;
    case K_Y: command(CMD_REDO); return 1;
    case K_X: command(CMD_CUT); return 1;
    case K_C: command(CMD_COPY); return 1;
    case K_V: command(CMD_PASTE); return 1;
    case K_A: command(CMD_SELALL); return 1;
    case K_F: command(CMD_FIND); return 1;
    case K_H: command(CMD_REPLACE); return 1;
    case K_G: command(CMD_GOTO); return 1;
    case KEY_INSERT: command(CMD_COPY); return 1;
    }
    return 0;
}

static void on_key(unsigned d)
{
    int ch = KEV_CHAR(d), key = KEV_KEY(d), mods = KEV_MODS(d);
    int shift = (mods & KMOD_SHIFT) != 0, ctrl = (mods & KMOD_CTRL) != 0;
    int old_cy = ed.cy, old_n = ed.n, old_top = ed.top, old_left = ed.left, had_sel = ed.sel;
    if (d & KEV_RELEASED)
        return;
    message[0] = 0;
    if (ch == 0 && !(key & KEY_EXT) && key >= 0x47 && key <= 0x53) {
        /* цифровой блок без Num Lock — как стрелки */
        static const unsigned char kp[] = {
            KEY_HOME, KEY_UP, KEY_PAGEUP, 0, KEY_LEFT, 0, KEY_RIGHT, 0,
            KEY_END, KEY_DOWN, KEY_PAGEDOWN, KEY_INSERT, KEY_DELETE
        };
        if (kp[key - 0x47])
            key = kp[key - 0x47];
    }
    if (key == K_F5 && !ctrl) {
        command(CMD_RUN);
        return;
    }
    if (is_break(d, 0)) {
        command(CMD_STOP);
        return;
    }
    if (key == K_F2) {
        command(shift ? CMD_NEXT_PROC : ctrl ? CMD_PREV_PROC : CMD_PROCS);
        return;
    }
    if (key == K_F3) {
        if (!find.what[0])
            command(CMD_FIND);
        else
            do_find(shift);
        return;
    }
    if (ctrl) {
        if (ctrl_key(key, shift))
            return;
        switch (key) {
        case KEY_HOME: ed_goto(&ed, 0, 0, shift); break;
        case KEY_END: ed_goto(&ed, ed.n - 1, 1 << 30, shift); break;
        case KEY_LEFT: ed_word_left(&ed, shift); break;
        case KEY_RIGHT: ed_word_right(&ed, shift); break;
        default: return;
        }
        after_change(old_cy, old_n, old_top, old_left, had_sel);
        return;
    }
    if (shift && key == KEY_DELETE) {
        command(CMD_CUT);
        return;
    }
    if (shift && key == KEY_INSERT) {
        command(CMD_PASTE);
        return;
    }
    switch (key) {
    case KEY_LEFT: ed_left(&ed, shift); break;
    case KEY_RIGHT: ed_right(&ed, shift); break;
    case KEY_UP: ed_up(&ed, 1, shift); break;
    case KEY_DOWN: ed_down(&ed, 1, shift); break;
    case KEY_HOME: ed_home(&ed, shift); break;
    case KEY_END: ed_end(&ed, shift); break;
    case KEY_PAGEUP:
        ed.top -= rows - 1;
        if (ed.top < 0)
            ed.top = 0;
        ed_up(&ed, rows - 1, shift);
        break;
    case KEY_PAGEDOWN:
        ed.top += rows - 1;
        if (ed.top > ed.n - 1)
            ed.top = ed.n - 1;
        ed_down(&ed, rows - 1, shift);
        break;
    case KEY_INSERT: ed.insert = !ed.insert; break;
    case KEY_DELETE: ed_delete(&ed); break;
    case KEY_BACKSPACE: ed_backspace(&ed); break;
    case KEY_ENTER:
    case KEY_KP_ENTER:
        fix_case(ed.cy);
        ed_enter(&ed);
        break;
    case KEY_TAB:
        if (shift)
            ed_untab(&ed);
        else
            ed_tab(&ed);
        break;
    case KEY_ESC: ed_sel_none(&ed); break;
    default:
        if (ch >= ' ' && ch < 127)
            ed_char(&ed, ch);
        else
            return;
    }
    after_change(old_cy, old_n, old_top, old_left, had_sel);
}

/* Точка (x, y) рабочей области -> строка и знак текста (за краями поля —
 * строки выше и ниже видимых) */
static void mouse_pos(int x, int y, int *ty, int *tx)
{
    int row = y - UI_MENU_H;
    row = row < 0 ? -1 - (-row - 1) / FONT_H : row / FONT_H;
    *ty = ed.top + row;
    *tx = ed.left + (x - MARGIN + FONT_W / 2) / FONT_W;
    if (*tx < 0)
        *tx = 0;
}

static void on_mouse_down(const struct wevent *e)
{
    int old_cy = ed.cy, old_n = ed.n, old_top = ed.top, old_left = ed.left, had_sel = ed.sel;
    int ty, tx, clicks = WEV_CLICKS(e), shift = (WEV_MODS(e) & KMOD_SHIFT) != 0;
    if (e->y < UI_MENU_H || e->x >= text_w || e->y >= UI_MENU_H + rows * FONT_H)
        return;
    message[0] = 0;
    mouse_pos(e->x, e->y, &ty, &tx);
    if (WEV_BUTTONS(e) & MB_RIGHT) {    /* контекстное меню */
        int y1, x1, y2, x2;
        if (!ed_sel_range(&ed, &y1, &x1, &y2, &x2))
            ed_goto(&ed, ty, tx, 0);
        after_change(old_cy, old_n, old_top, old_left, had_sel);
        ui_menu_popup(win, e->x, e->y, context_menu);
        return;
    }
    if (!(WEV_BUTTONS(e) & MB_LEFT))
        return;
    ed_goto(&ed, ty, tx, shift);
    if (clicks == 2) {
        ed_select_word(&ed);
    } else if (clicks >= 3) {
        ed_select_line(&ed);
    } else {
        if (!shift) {                   /* якорь выделения — здесь */
            ed.sel = 1;
            ed.sy = ed.cy;
            ed.sx = ed.cx;
        }
        dragging = 1;
    }
    after_change(old_cy, old_n, old_top, old_left, had_sel);
}

/* Тянут мышью: курсор за ней, выделение от якоря */
static void drag_to(int x, int y)
{
    int old_cy = ed.cy, old_n = ed.n, old_top = ed.top, old_left = ed.left;
    int ty, tx;
    mouse_pos(x, y, &ty, &tx);
    if (ty < 0)
        ty = 0;
    ed_goto(&ed, ty, tx, 1);
    after_change(old_cy, old_n, old_top, old_left, 1);
}

static void on_mouse_move(const struct wevent *e)
{
    int outside;
    if (!dragging)
        return;
    drag_x = e->x;
    drag_y = e->y;
    drag_to(e->x, e->y);
    outside = e->y < UI_MENU_H || e->y >= UI_MENU_H + rows * FONT_H;
    win_timer(win, T_DRAG, outside ? 60 : 0);   /* за краем — прокручивать */
}

static void on_mouse_up(void)
{
    int y1, x1, y2, x2;
    if (!dragging)
        return;
    dragging = 0;
    win_timer(win, T_DRAG, 0);
    if (!ed_sel_range(&ed, &y1, &x1, &y2, &x2))
        ed.sel = 0;
}

static void scroll_to(int top)
{
    int max = ed.n - rows;
    if (top > max)
        top = max;
    if (top < 0)
        top = 0;
    if (top != ed.top) {
        ed.top = top;
        draw_text();
        update_scrollbar();
    }
}

/* ------------------------------------------------------------------------ */

/* Событие любого окна IDE (и окна вывода) */
static void dispatch(struct wevent *ev)
{
    struct wevent e = *ev;
    if (!ui_event(&e))
        return;                         /* забрала библиотека */
    if (ow.win >= 0 && e.win == ow.win) {
        on_out_event(&e);
        return;
    }
    if (e.type == WE_COMMAND && (e.x == menu || e.x == 0)) {
        command((int)e.data);           /* полоса меню или контекстное меню */
        return;
    }
    if (e.win != win)
        return;
    switch (e.type) {
    case WE_KEY:
        on_key(e.data);
        break;
    case WE_MOUSE_DOWN:
        on_mouse_down(&e);
        break;
    case WE_MOUSE_MOVE:
        on_mouse_move(&e);
        break;
    case WE_MOUSE_UP:
        on_mouse_up();
        break;
    case WE_LOST:
        on_mouse_up();
        break;
    case WE_WHEEL:
        scroll_to(ed.top + 3 * WEV_WHEEL(&e));
        break;
    case WE_CHANGED:
        if (e.x == sbar)
            scroll_to((int)e.data);
        break;
    case WE_TIMER:
        if (e.data == T_CARET && focused) {
            caret_on = !caret_on;
            draw_line(ed.cy);
        } else if (e.data == T_DRAG && dragging) {
            int y = drag_y < UI_MENU_H ? UI_MENU_H - 1 : UI_MENU_H + rows * FONT_H;
            drag_to(drag_x, y);     /* на строку за краем: прокрутка */
        }
        break;
    case WE_FOCUS:
    case WE_BLUR:
        focused = e.type == WE_FOCUS;
        caret_on = 1;
        if (!focused)
            on_mouse_up();
        draw_line(ed.cy);
        break;
    case WE_RESIZE:
        W = e.x;
        H = e.y;
        layout();
        create_controls();
        ed_scroll_to_cursor(&ed, rows, cols);
        redraw_all();
        break;
    case WE_STATE:
        minimized = (e.data & WS_MIN) != 0;
        redraw_all();
        break;
    case WE_CLOSE:
        cmd_exit();
        break;
    }
    check_separators();
}

/* Интерпретатор ждёт внутри FUNCTION (шаг 36): block = 0 — разобрать
 * накопившиеся события, block = 1 — дождаться одного (INPUT, SLEEP) */
static void ide_idle(BasScreen *s, int block)
{
    struct wevent e;
    int st = bas_state(bi);
    (void)s;
    ow_flush(&ow);
    if (st == BAS_INPUT && !ow.inputting)
        ow_begin_input(&ow);
    if (block) {
        int ms = -1;
        if (st == BAS_SLEEP && bas_wake_time(bi) >= 0) {
            long left = bas_wake_time(bi) - (long)clock();
            ms = left > 0 ? (int)left : 0;
        }
        if (win_event(0, &e, ms) > 0)
            dispatch(&e);
        else if (st == BAS_SLEEP && bas_wake_time(bi) >= 0
                 && (long)clock() >= bas_wake_time(bi))
            bas_wake(bi);
        return;
    }
    while (bas_state(bi) == BAS_RUNNING && win_event(0, &e, 0) > 0)
        dispatch(&e);
}

int main(int argc, char **argv)
{
    struct wevent e;
    ed_init(&ed);
    if (argc > 1) {
        snprintf(path, sizeof path, "%s", argv[1]);
        if (ed_load(&ed, path) != 0)
            snprintf(message, sizeof message, "Новый файл: %s", base_name(path));
    }
    win = win_create(16, 8, W, H, TITLE);
    if (win < 0) {
        fprintf(stderr, "basic: no desktop (start it with wm)\n");
        return 1;
    }
    layout();
    create_controls();
    win_timer(win, T_CARET, 500);       /* мигание курсора */
    redraw_all();
    ow_init(&ow);
    ow.scr.idle = ide_idle;
    for (;;) {
        int st = bi ? bas_state(bi) : BAS_DONE, ms = -1;
        if (st == BAS_RUNNING)
            ms = 0;                     /* программа работает: только заглянуть */
        else if (st == BAS_SLEEP && bas_wake_time(bi) >= 0) {
            long left = bas_wake_time(bi) - (long)clock();
            ms = left > 0 ? (int)left : 0;
        }
        if (win_event(0, &e, ms) <= 0) {
            if (st == BAS_RUNNING) {
                st = bas_run(bi, RUN_STEPS);
                if (st == BAS_RUNNING)
                    ow_flush(&ow);
                else
                    after_run(st);
            } else if (st == BAS_SLEEP && bas_wake_time(bi) >= 0
                       && (long)clock() >= bas_wake_time(bi)) {
                bas_wake(bi);
            }
            continue;
        }
        dispatch(&e);
    }
}
