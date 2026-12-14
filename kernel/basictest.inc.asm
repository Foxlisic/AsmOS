; ============================================================================
;  AsmOS
;  kernel/basictest.inc.asm — самопроверка шагов 33–37: IDE Бейсика (make test)
;
;  selftest_basic — исходники IDE (/SRC/BASIC) собирает TCC внутри AsmOS,
;  с -Wall -Werror: код без предупреждений и у TCC; edtest (шаг 34) —
;  проверка модели редактора без окна — собирается и запускается там же.
;  Полученный
;  /SRC/BASIC/BASIC.EXE проверяет st_basic_wm — на рабочем столе (из
;  selftest_wm): подсветка, правка, ключевые слова заглавными, выделение
;  (двойной щелчок, Shift+End), буфер обмена, отмена и возврат, поиск через
;  диалог, сохранение, развернуть, свернуть и вернуть, закрыть.
;  Шаг 35: basrun -t (интерпретатор без окна) по программам /SRC/BASIC/TESTS —
;  собранный gcc и собранный TCC; st_basic_run — F5 в IDE, INPUT в окне
;  вывода.
;  Шаг 36: в тестовых программах — массивы, DATA, SUB, FUNCTION, ошибки;
;  st_basic_procs — черта перед процедурами, F2 (список), правка и отмена
;  заголовка, F5 программы с массивом, DATA и SUB.
;  Шаг 37: в тестовых программах — графика (через POINT), PRINT USING,
;  SELECT CASE; st_basic_graph — F5 программы GRAPH.BAS: SCREEN 13 в окне
;  вывода (полосы цветов, линия, заливка, текст поверх рисунка).
; ============================================================================

; Окно IDE: (16, 8), рабочая область 600 × 400 — на экране с (20, 30).
; Строка текста — 16 точек с y = 30 + 19 (полоса меню), знак — 8 точек с
; x = 20 + 2.
ST_BAS_X        equ 22
ST_BAS_Y        equ 49
%define BASRUN_TESTS "-t /SRC/BASIC/TESTS/print.bas /SRC/BASIC/TESTS/expr.bas /SRC/BASIC/TESTS/flow.bas /SRC/BASIC/TESTS/types.bas /SRC/BASIC/TESTS/input.bas /SRC/BASIC/TESTS/errors.bas /SRC/BASIC/TESTS/arrays.bas /SRC/BASIC/TESTS/data.bas /SRC/BASIC/TESTS/subs.bas /SRC/BASIC/TESTS/funcs.bas /SRC/BASIC/TESTS/scope.bas /SRC/BASIC/TESTS/procerr.bas /SRC/BASIC/TESTS/graph.bas /SRC/BASIC/TESTS/using.bas /SRC/BASIC/TESTS/select.bas"

selftest_basic:
        KPRINTF `Self-test: Basic IDE (sources built by TCC inside AsmOS)\n`
        ST_RUN_ARGS "tcc", 0, "-Wall -Werror -o /SRC/BASIC/BASIC.EXE /SRC/BASIC/basic.c /SRC/BASIC/dialog.c /SRC/BASIC/edit.c /SRC/BASIC/hilite.c /SRC/BASIC/interp.c /SRC/BASIC/lexer.c /SRC/BASIC/builtins.c /SRC/BASIC/outwin.c /SRC/BASIC/graph.c"
        ST_FS_OPEN "/SRC/BASIC/BASIC.EXE", 0
        jc      .no_exe
        call    fs_close
        cmp     eax, eax
.no_exe:
        ST_CHECK "Basic IDE: /SRC/BASIC/BASIC.EXE built by TCC"
        ; Модель редактора (шаг 34): правка, выделение, отмена, поиск
        ST_RUN_ARGS "tcc", 0, "-Wall -Werror -o /SRC/BASIC/EDTEST.EXE /SRC/BASIC/edtest.c /SRC/BASIC/edit.c"
        ST_RUN_ARGS "/SRC/BASIC/EDTEST.EXE", 0, "/EDTEST.TMP"
        ST_FSW_RM "/SRC/BASIC/EDTEST.EXE"
        ; Интерпретатор (шаг 35): basrun -t сверяет вывод программ из
        ; /SRC/BASIC/TESTS с .out (ввод — из .in); код возврата — число
        ; несовпавших. Собранный gcc /BIN/BASRUN.EXE и собранный TCC.
        ST_RUN_ARGS "/BIN/BASRUN.EXE", 0, BASRUN_TESTS
        ST_RUN_ARGS "tcc", 0, "-Wall -Werror -o /SRC/BASIC/BASRUN.EXE /SRC/BASIC/basrun.c /SRC/BASIC/interp.c /SRC/BASIC/lexer.c /SRC/BASIC/builtins.c /SRC/BASIC/graph.c"
        ST_RUN_ARGS "/SRC/BASIC/BASRUN.EXE", 0, BASRUN_TESTS
        ST_FSW_RM "/SRC/BASIC/BASRUN.EXE"
        ret

; ----------------------------------------------------------------------------
;  st_basic_wm — IDE, собранная TCC, на рабочем столе. Окон нет.
; ----------------------------------------------------------------------------
st_basic_wm:
        pushad
        mov     esi, st_bas_prog
        mov     ebx, st_bas_args
        xor     eax, eax
        xor     edx, edx
        xor     ecx, ecx
        call    proc_spawn_args
        mov     [st_bas_pid], eax
        mov     eax, 600                ; загрузка DLL, окно, первая картинка
        call    st_pump
        call    wm_flush
        ; Новый файл: синее поле, в строке состояния — «Новый файл: T33.BAS»
        ST_PX   300, 200, 1, .start_bad
        ST_PX   300, 30 + 9, UI_FACE, .start_bad ; полоса меню (USER)
        ST_PX   607, 53, UI_FACE, .start_bad   ; кнопка полосы прокрутки (USER)
        mov     eax, 26
        mov     edx, 30 + 400 - 18 + 4
        mov     esi, st_bas_newfile
        mov     bx, 0x0007              ; чёрный на сером
        mov     ecx, -1
        call    st_cmp_text
.start_bad:
        ST_CHECK "Basic IDE: window, blue text field, status «new file»"
        ; Набрать две строки: «print "hi"; 1» Enter «x = &h10 ' hex» Enter
        mov     esi, st_bas_line1
        call    st_type
        mov     eax, (KEY_ENTER << 8) | 13
        call    wm_key
        mov     esi, st_bas_line2
        call    st_type
        mov     eax, (KEY_ENTER << 8) | 13
        call    wm_key
        mov     eax, 300
        call    st_pump
        call    wm_flush
        ; PRINT — заглавными и белым; "hi" — жёлтым; 1 — голубым; x — серым; &h10 — голубым;
        ; комментарий — светло-зелёным
        mov     eax, ST_BAS_X
        mov     edx, ST_BAS_Y
        mov     esi, st_bas_print
        mov     bx, (15 << 8) | 1
        call    st_cmp_mono
        jne     .hl_bad
        mov     eax, ST_BAS_X + 6 * 8
        mov     esi, st_bas_str
        mov     bx, (14 << 8) | 1
        call    st_cmp_mono
        jne     .hl_bad
        mov     eax, ST_BAS_X + 12 * 8
        mov     esi, st_bas_one
        mov     bx, (11 << 8) | 1
        call    st_cmp_mono
        jne     .hl_bad
        mov     eax, ST_BAS_X
        mov     edx, ST_BAS_Y + 16
        mov     esi, st_bas_x
        mov     bx, (7 << 8) | 1
        call    st_cmp_mono
        jne     .hl_bad
        mov     eax, ST_BAS_X + 4 * 8
        mov     esi, st_bas_hex
        mov     bx, (11 << 8) | 1
        call    st_cmp_mono
        jne     .hl_bad
        mov     eax, ST_BAS_X + 9 * 8
        mov     esi, st_bas_cmt
        mov     bx, (10 << 8) | 1
        call    st_cmp_mono
.hl_bad:
        ST_CHECK "Basic IDE: typing, highlighting, keywords upper case after Enter"
        ; --- Шаг 34. Двойной щелчок по «&h10» — слово; Delete ---
        ST_WMOUSE 66, 73, MP_LEFT, MP_LEFT
        ST_WMOUSE 66, 73, 0, MP_LEFT
        ST_WMOUSE 66, 73, MP_LEFT, MP_LEFT
        ST_WMOUSE 66, 73, 0, MP_LEFT
        mov     eax, 200
        call    st_pump
        mov     eax, KEY_DELETE << 8
        call    wm_key
        ; Home, Shift+End — строка выделена: серый фон, синие буквы
        mov     eax, KEY_HOME << 8
        call    wm_key
        mov     eax, (KMOD_SHIFT << 16) | (KEY_END << 8)
        call    wm_key
        mov     eax, 300
        call    st_pump
        call    wm_flush
        mov     eax, ST_BAS_X
        mov     edx, ST_BAS_Y + 16
        mov     esi, st_bas_x_eq
        mov     bx, (1 << 8) | 7
        call    st_cmp_mono
        ST_CHECK "Basic IDE: double click selects a word, Shift+End selects (drawn grey)"
        ; Ctrl+C, вниз, Ctrl+V; Ctrl+Z отменяет вставку, Ctrl+Y возвращает
        mov     eax, (KMOD_CTRL << 16) | (0x2E << 8) | 3
        call    wm_key
        mov     eax, KEY_DOWN << 8
        call    wm_key
        mov     eax, (KMOD_CTRL << 16) | (0x2F << 8) | 22
        call    wm_key
        mov     eax, (KMOD_CTRL << 16) | (0x2C << 8) | 26
        call    wm_key
        mov     eax, (KMOD_CTRL << 16) | (0x15 << 8) | 25
        call    wm_key
        ; Ctrl+F — диалог «Найти»: «HI», Enter; найденное заменить набором «yo»
        mov     eax, (KMOD_CTRL << 16) | (0x21 << 8) | 6
        call    wm_key
        mov     eax, 500
        call    st_pump
        mov     esi, st_bas_find
        call    st_type
        mov     eax, (KEY_ENTER << 8) | 13
        call    wm_key
        mov     eax, 500
        call    st_pump
        mov     esi, st_bas_yo
        call    st_type
        ; Ctrl+S — в /BAS/T33.BAS (путь — из командной строки)
        mov     eax, (KMOD_CTRL << 16) | (0x1F << 8) | 19
        call    wm_key
        mov     eax, 400
        call    st_pump
        mov     esi, st_bas_file
        mov     edi, st_bas_saved
        call    st_file_equals
        ST_CHECK "Basic IDE: delete, copy, paste, undo, redo, find; Ctrl+S saved (/BAS/T33.BAS)"
        ; Развернуть: там, где была полоса прокрутки (x = 614), теперь поле
        call    wm_flush
        ST_PX   614, 200, 1, .max_click ; до разворота там не синее
        or      esp, esp
        jmp     .max_bad
.max_click:
        mov     eax, 588
        mov     edx, 19
        call    wm_hit
        cmp     ecx, HT_MAX
        jne     .max_bad
        ST_WMOUSE 588, 19, MP_LEFT, MP_LEFT
        ST_WMOUSE 588, 19, 0, MP_LEFT
        mov     eax, 400
        call    st_pump
        call    wm_flush
        ST_PX   614, 200, 1, .max_bad
        ST_PX   300, 22 + 430 - 9, 7, .max_bad   ; строка состояния — внизу
.max_bad:
        ST_CHECK "Basic IDE: maximized — text field and status bar redrawn"
        ; Свернуть: окна не видно; кнопка на панели задач — вернуть
        mov     eax, 400
        mov     edx, 12
        call    st_find_part            ; EAX = x кнопки «свернуть»
        jc      .min_bad
        mov     [st_bas_mx], eax
        mov     word [st_wm_ev + mouse_event.x], ax
        mov     word [st_wm_ev + mouse_event.y], 12
        mov     byte [st_wm_ev + mouse_event.buttons], MP_LEFT
        mov     byte [st_wm_ev + mouse_event.changed], MP_LEFT
        mov     esi, st_wm_ev
        call    wm_mouse
        mov     byte [st_wm_ev + mouse_event.buttons], 0
        mov     esi, st_wm_ev
        call    wm_mouse
        mov     eax, 300
        call    st_pump
        call    wm_flush
        ST_PX   300, 200, WM_DESKTOP, .min_bad
        ST_WMOUSE 100, WM_DESK_H + 12, MP_LEFT, MP_LEFT ; кнопка на панели
        ST_WMOUSE 100, WM_DESK_H + 12, 0, MP_LEFT
        mov     eax, 400
        call    st_pump
        call    wm_flush
        ST_PX   300, 200, 1, .min_bad
        mov     eax, ST_BAS_X - 16      ; развёрнутое: поле с x = 4 + 2
        mov     edx, 22 + 19
        mov     esi, st_bas_print
        mov     bx, (15 << 8) | 1
        call    st_cmp_mono
        jne     .min_bad
        mov     eax, 'z'                ; и после возврата рисует: «z» —
        call    wm_key                  ; в строке, за «yo»
        mov     eax, 300
        call    st_pump
        call    wm_flush
        mov     eax, ST_BAS_X - 16 + 9 * 8
        mov     edx, 22 + 19
        mov     esi, st_bas_z
        mov     bx, (14 << 8) | 1
        call    st_cmp_mono
.min_bad:
        ST_CHECK "Basic IDE: minimized and restored from the taskbar, text intact"
        mov     eax, (KMOD_CTRL << 16) | (0x1F << 8) | 19 ; сохранить — правок нет
        call    wm_key
        mov     eax, 300
        call    st_pump
        ; Закрыть (×): правок нет — без вопроса, код возврата 0
        mov     eax, 400
        mov     edx, 12
        call    st_find_close
        jc      .close_bad
        mov     word [st_wm_ev + mouse_event.x], ax
        mov     word [st_wm_ev + mouse_event.y], 12
        mov     byte [st_wm_ev + mouse_event.buttons], MP_LEFT
        mov     byte [st_wm_ev + mouse_event.changed], MP_LEFT
        mov     esi, st_wm_ev
        call    wm_mouse
        mov     byte [st_wm_ev + mouse_event.buttons], 0
        mov     esi, st_wm_ev
        call    wm_mouse
        mov     eax, 500                ; вышла сама? (иначе — вопрос о
        call    st_pump                 ; правках: убить, чтобы не ждать вечно)
        mov     eax, [st_bas_pid]
        call    proc_find               ; EBX -> proc
        jc      .close_bad
        cmp     dword [ebx + proc.state], P_ZOMBIE
        je      .exited
        mov     eax, [st_bas_pid]
        call    proc_kill
        mov     eax, [st_bas_pid]
        call    proc_wait
        or      esp, esp
        jmp     .close_bad
.exited:
        mov     eax, [st_bas_pid]
        call    proc_wait               ; EAX = код возврата
        test    eax, eax
        jnz     .close_bad
        call    st_wm_count             ; окон не осталось
        test    eax, eax
.close_bad:
        ST_CHECK "Basic IDE: closed by ×, exit code 0, no windows left"
        ST_FSW_RM "/BAS/T33.BAS"
        call    st_basic_run
        call    st_basic_procs
        call    st_basic_graph
        ST_FSW_RM "/SRC/BASIC/BASIC.EXE"
        popad
        ret

; ----------------------------------------------------------------------------
;  st_basic_run — шаг 35: F5 в IDE. Набрать «input a» / «print a * 2», F5:
;  окно «Экран программы» (320 × 200, рабочая область с (304, 232)); набрать
;  в нём «21» Enter -> «? 21» и « 42»; закрыть окно вывода, сохранить,
;  закрыть IDE (код 0).
; ----------------------------------------------------------------------------
ST_OUT_X        equ 304
ST_OUT_Y        equ 232

st_basic_run:
        pushad
        mov     esi, st_bas_prog
        mov     ebx, st_bas_args35
        xor     eax, eax
        xor     edx, edx
        xor     ecx, ecx
        call    proc_spawn_args
        mov     [st_bas_pid], eax
        mov     eax, 600
        call    st_pump
        mov     esi, st_bas_run1
        call    st_type
        mov     eax, (KEY_ENTER << 8) | 13
        call    wm_key
        mov     esi, st_bas_run2
        call    st_type
        mov     eax, 0x3F << 8          ; F5
        call    wm_key
        ; Окно вывода открыто, программа ждёт ввода: «? » серым на чёрном
        mov     eax, ST_OUT_X
        mov     edx, ST_OUT_Y
        mov     esi, st_bas_q
        mov     bx, (7 << 8) | 0
        call    st_wait_mono
        ST_CHECK "Basic run: F5 opens the output window, INPUT prints «? »"
        mov     esi, st_bas_21
        call    st_type
        mov     eax, (KEY_ENTER << 8) | 13
        call    wm_key
        mov     eax, ST_OUT_X
        mov     edx, ST_OUT_Y + 16
        mov     esi, st_bas_42
        mov     bx, (7 << 8) | 0
        call    st_wait_mono
        jne     .out_bad
        mov     eax, ST_OUT_X
        mov     edx, ST_OUT_Y
        mov     esi, st_bas_q21
        mov     bx, (7 << 8) | 0
        call    st_cmp_mono
        jne     .out_bad
        mov     eax, 26                 ; строка состояния IDE
        mov     edx, 30 + 400 - 18 + 4
        mov     esi, st_bas_done
        mov     bx, 0x0007
        mov     ecx, -1
        call    st_cmp_text
.out_bad:
        ST_CHECK "Basic run: input 21 -> « 42», status «program finished»"
        ; Закрыть окно вывода (×): фокус — снова у IDE
        mov     eax, 400
        mov     edx, 220
        call    st_find_close
        jc      .ow_bad
        mov     word [st_wm_ev + mouse_event.x], ax
        mov     word [st_wm_ev + mouse_event.y], 220
        mov     byte [st_wm_ev + mouse_event.buttons], MP_LEFT
        mov     byte [st_wm_ev + mouse_event.changed], MP_LEFT
        mov     esi, st_wm_ev
        call    wm_mouse
        mov     byte [st_wm_ev + mouse_event.buttons], 0
        mov     esi, st_wm_ev
        call    wm_mouse
        mov     ecx, 50                 ; до 5 с: осталось одно окно — IDE
.ow_wait:
        push    ecx
        mov     eax, 100
        call    st_pump
        call    st_wm_count
        pop     ecx
        cmp     eax, 1
        loopne  .ow_wait
.ow_bad:
        ST_CHECK "Basic run: output window closed by ×"
        mov     eax, (KMOD_CTRL << 16) | (0x1F << 8) | 19 ; Ctrl+S
        call    wm_key
        mov     ecx, 50
.save_wait:
        push    ecx
        mov     eax, 100
        call    st_pump
        mov     esi, st_bas_file35
        mov     edi, st_bas_saved35
        call    st_file_equals
        pop     ecx
        loopne  .save_wait
.save_bad:
        ST_CHECK "Basic run: Ctrl+S in the IDE saved /BAS/T35.BAS"
        ; Где окно IDE — WM ставит новые окна лесенкой: строка y, на
        ; которой есть «×»
        mov     edx, 2
.find_y:
        push    edx
        call    st_find_close
        pop     edx
        jnc     .found_y
        inc     edx
        cmp     edx, 80
        jb      .find_y
        jmp     .no_close
.found_y:
        sub     eax, 4                  ; середина кнопки, не край
        mov     word [st_wm_ev + mouse_event.x], ax
        mov     word [st_wm_ev + mouse_event.y], dx
        mov     byte [st_wm_ev + mouse_event.buttons], MP_LEFT
        mov     byte [st_wm_ev + mouse_event.changed], MP_LEFT
        mov     esi, st_wm_ev
        call    wm_mouse
        mov     byte [st_wm_ev + mouse_event.buttons], 0
        mov     esi, st_wm_ev
        call    wm_mouse
        mov     ecx, 50                 ; до 5 с — вышла сама?
.exit_wait:
        push    ecx
        mov     eax, 100
        call    st_pump
        mov     eax, [st_bas_pid]
        call    proc_find
        pop     ecx
        jc      .no_close
        cmp     dword [ebx + proc.state], P_ZOMBIE
        loopne  .exit_wait
        jmp     .gone
.no_close:
        or      esp, esp                ; ZF = 0
.gone:
        pushfd
        jz      .zombie
        mov     eax, [st_bas_pid]       ; не вышла: убить, чтобы не ждать вечно
        call    proc_kill
.zombie:
        popfd
        ST_CHECK "Basic run: IDE closed by × (process exited)"
        mov     eax, [st_bas_pid]
        call    proc_wait
        test    eax, eax
        ST_CHECK "Basic run: IDE exit code 0"
        ST_FSW_RM "/BAS/T35.BAS"
        popad
        ret

; ----------------------------------------------------------------------------
;  st_basic_procs — шаг 36: IDE с /BAS/SORT.BAS (строки с 0: 14 — комментарий
;  «' Bubble sort», 15 — SUB SortNames, 23 — SUB ShowAll; всего 29, в окне
;  22). Черта (бирюзовая, верхний ряд точек строки) — над комментарием перед
;  процедурой. F2, ↓, Enter — к SUB SortNames (первая видимая — 7: черты
;  над строками окна 7 и 16). «X» в начале — не заголовок: черта над
;  комментарием (строка окна 7) пропала — её перерисовал check_separators;
;  Ctrl+Z — снова есть. F5: «Before:»
;  жёлтым, после сортировки «Ada Algol». Закрыть окно вывода и IDE
;  (правок нет — без вопроса), код 0.
; ----------------------------------------------------------------------------
ST_SEP_X        equ 200                 ; где смотреть черту (от рабочей области)
K36_F2          equ 0x3C

st_basic_procs:
        pushad
        mov     esi, st_bas_prog
        mov     ebx, st_bas_sort
        xor     eax, eax
        xor     edx, edx
        xor     ecx, ecx
        call    proc_spawn_args
        mov     [st_bas_pid], eax
        mov     eax, 800
        call    st_pump
        call    st_bas_origin
        jc      .sep_bad
        mov     eax, 14                 ; черта над «' Bubble sort»
        call    st_bas_sep
        cmp     al, COLOR_CYAN
        jne     .sep_bad
        mov     eax, 15                 ; над самим SUB (за комментарием) — нет
        call    st_bas_sep
        cmp     al, COLOR_BLUE
        jne     .sep_bad
        mov     eax, 13                 ; над пустой строкой — нет
        call    st_bas_sep
        cmp     al, COLOR_BLUE
.sep_bad:
        ST_CHECK "Basic procs: separator above the comment of SUB SortNames only"
        mov     eax, K36_F2 << 8        ; F2: (модуль), SUB SortNames, SUB ShowAll
        call    wm_key
        mov     eax, 600
        call    st_pump
        call    st_wm_count             ; диалог «Процедуры» открыт
        cmp     eax, 2
        jne     .nav_bad
        mov     eax, KEY_DOWN << 8
        call    wm_key
        mov     eax, (KEY_ENTER << 8) | 13
        call    wm_key
        mov     ecx, 50                 ; до 5 с: диалог закрыт, IDE перерисована
.nav_wait:
        push    ecx
        mov     eax, 100
        call    st_pump
        mov     eax, 23 - 7             ; SUB ShowAll — строка 16 окна
        call    st_bas_sep
        pop     ecx
        cmp     al, COLOR_CYAN
        loopne  .nav_wait
        jne     .nav_bad
        mov     eax, 14 - 7             ; комментарий — строка 7 окна
        call    st_bas_sep
        cmp     al, COLOR_CYAN
.nav_bad:
        ST_CHECK "Basic procs: F2, Down, Enter jumps to SUB SortNames"
        mov     esi, st_bas_bigx        ; «XSUB SortNames» — не заголовок
        call    st_type
        mov     eax, 400
        call    st_pump
        mov     eax, 14 - 7             ; черта над комментарием пропала
        call    st_bas_sep
        cmp     al, COLOR_BLUE
        jne     .edit_bad
        mov     eax, (KMOD_CTRL << 16) | (0x2C << 8) | 26   ; Ctrl+Z
        call    wm_key
        mov     eax, 400
        call    st_pump
        mov     eax, 14 - 7
        call    st_bas_sep
        cmp     al, COLOR_CYAN
.edit_bad:
        ST_CHECK "Basic procs: separator follows the edit and its undo"
        mov     eax, 0x3F << 8          ; F5
        call    wm_key
        mov     eax, ST_OUT_X
        mov     edx, ST_OUT_Y
        mov     esi, st_bas_before
        mov     bx, (14 << 8) | 0
        call    st_wait_mono
        jne     .run_bad
        mov     eax, ST_OUT_X
        mov     edx, ST_OUT_Y + 4 * 16
        mov     esi, st_bas_sorted
        mov     bx, (7 << 8) | 0
        call    st_wait_mono
.run_bad:
        ST_CHECK "Basic procs: F5 runs SORT.BAS (DATA, array, SUB)"
        ; закрыть окно вывода, потом IDE
        mov     eax, 400
        mov     edx, 220
        call    st_bas_click_close
        jc      .close_bad
        mov     edx, 2
.find_y:
        push    edx
        mov     eax, 400
        call    st_find_close
        pop     edx
        jnc     .found_y
        inc     edx
        cmp     edx, 80
        jb      .find_y
        jmp     .close_bad
.found_y:
        mov     eax, 400
        call    st_bas_click_close
        jc      .close_bad
        mov     ecx, 50
.exit_wait:
        push    ecx
        mov     eax, 100
        call    st_pump
        mov     eax, [st_bas_pid]
        call    proc_find
        pop     ecx
        jc      .close_bad
        cmp     dword [ebx + proc.state], P_ZOMBIE
        loopne  .exit_wait
        jne     .close_bad
        mov     eax, [st_bas_pid]
        call    proc_wait
        test    eax, eax
        jmp     .closed
.close_bad:
        mov     eax, [st_bas_pid]       ; не вышла — убить и забрать
        call    proc_kill
        mov     eax, [st_bas_pid]
        call    proc_wait
        or      esp, esp
.closed:
        ST_CHECK "Basic procs: IDE closed without a question, exit code 0"
        popad
        ret

;  st_basic_graph — шаг 37: IDE с /BAS/GRAPH.BAS, F5. В окне вывода
;  (рабочая область с (304, 232)) SCREEN 13: полосы цветов 0..15 по 20
;  точек сверху, белая рамка дома, залитое жёлтым солнце, внизу жёлтый
;  текст поверх рисунка. Закрыть окно вывода и IDE, код 0.
; ----------------------------------------------------------------------------
st_basic_graph:
        pushad
        mov     esi, st_bas_prog
        mov     ebx, st_bas_graphf
        xor     eax, eax
        xor     edx, edx
        xor     ecx, ecx
        call    proc_spawn_args
        mov     [st_bas_pid], eax
        mov     eax, 800
        call    st_pump
        mov     eax, 0x3F << 8          ; F5
        call    wm_key
        mov     eax, ST_OUT_X           ; конец программы: текст в строке 12
        mov     edx, ST_OUT_Y + 11 * 16
        mov     esi, st_bas_scr13
        mov     bx, (14 << 8) | 0
        call    st_wait_mono
        ST_CHECK "Basic graph: SCREEN 13 text over the picture (yellow on black)"
        ST_PX   ST_OUT_X + 0 * 20 + 5, ST_OUT_Y + 5, 0, .px_bad
        ST_PX   ST_OUT_X + 1 * 20 + 5, ST_OUT_Y + 5, 1, .px_bad
        ST_PX   ST_OUT_X + 14 * 20 + 5, ST_OUT_Y + 5, 14, .px_bad
        ST_PX   ST_OUT_X + 15 * 20 + 19, ST_OUT_Y + 15, 15, .px_bad
        ST_PX   ST_OUT_X + 15 * 20 + 19, ST_OUT_Y + 16, 0, .px_bad
        ST_PX   ST_OUT_X + 10, ST_OUT_Y + 75, 15, .px_bad    ; стена дома
        ST_PX   ST_OUT_X + 11, ST_OUT_Y + 75, 0, .px_bad
        ST_PX   ST_OUT_X + 120, ST_OUT_Y + 60, 14, .px_bad   ; солнце — залито
        ST_PX   ST_OUT_X + 126, ST_OUT_Y + 64, 14, .px_bad
        ST_PX   ST_OUT_X + 75, ST_OUT_Y + 100, 6, .px_bad    ; дверь (BF)
        cmp     eax, eax
.px_bad:
        ST_CHECK "Basic graph: color bars, LINE B / BF, CIRCLE + PAINT"
        mov     eax, 400                ; закрыть окно вывода, потом IDE
        mov     edx, 220
        call    st_bas_click_close
        jc      .close_bad
        mov     edx, 2
.find_y:
        push    edx
        mov     eax, 400
        call    st_find_close
        pop     edx
        jnc     .found_y
        inc     edx
        cmp     edx, 80
        jb      .find_y
        jmp     .close_bad
.found_y:
        mov     eax, 400
        call    st_bas_click_close
        jc      .close_bad
        mov     ecx, 50
.exit_wait:
        push    ecx
        mov     eax, 100
        call    st_pump
        mov     eax, [st_bas_pid]
        call    proc_find
        pop     ecx
        jc      .close_bad
        cmp     dword [ebx + proc.state], P_ZOMBIE
        loopne  .exit_wait
        jne     .close_bad
        mov     eax, [st_bas_pid]
        call    proc_wait
        test    eax, eax
        jmp     .closed
.close_bad:
        mov     eax, [st_bas_pid]
        call    proc_kill
        mov     eax, [st_bas_pid]
        call    proc_wait
        or      esp, esp
.closed:
        ST_CHECK "Basic graph: IDE closed, exit code 0"
        popad
        ret

; ----------------------------------------------------------------------------
; st_bas_origin: [st_bas_pid] -> [st_bas_ox], [st_bas_oy] — начало рабочей
; области первого окна процесса (WM ставит окна лесенкой). CF = 1 — нет
st_bas_origin:
        pushad
        mov     eax, [st_bas_pid]
        call    proc_find
        jc      .fail
        xor     ecx, ecx
.next:
        mov     esi, [wm_windows + ecx * 4]
        test    esi, esi
        jz      .skip
        cmp     [esi + win.owner], ebx
        jne     .skip
        mov     eax, [esi + win.x]
        add     eax, WM_BORDER
        mov     [st_bas_ox], eax
        mov     eax, [esi + win.y]
        add     eax, WM_BORDER + WM_TITLE
        mov     [st_bas_oy], eax
        popad
        clc
        ret
.skip:
        inc     ecx
        cmp     ecx, WM_MAX_WINDOWS
        jb      .next
.fail:
        popad
        stc
        ret

; st_bas_sep: EAX = строка окна IDE -> AL = цвет верхнего ряда её точек
; (x = ST_SEP_X)
st_bas_sep:
        push    edx
        push    ecx
        push    eax
        call    wm_flush
        pop     eax
        shl     eax, 4                  ; × FONT_H
        lea     edx, [eax + 19]         ; + полоса меню
        add     edx, [st_bas_oy]
        mov     eax, [st_bas_ox]
        add     eax, ST_SEP_X
        call    gfx_get_pixel
        pop     ecx
        pop     edx
        ret

; st_bas_click_close: EAX, EDX — где искать «×» (строка EDX) -> щелчок по
; ней. CF = 1 — не нашлась
st_bas_click_close:
        pushad
        push    edx
        call    st_find_close
        pop     edx
        jc      .no
        sub     eax, 4                  ; середина кнопки, не край
        mov     word [st_wm_ev + mouse_event.x], ax
        mov     word [st_wm_ev + mouse_event.y], dx
        mov     byte [st_wm_ev + mouse_event.buttons], MP_LEFT
        mov     byte [st_wm_ev + mouse_event.changed], MP_LEFT
        mov     esi, st_wm_ev
        call    wm_mouse
        mov     byte [st_wm_ev + mouse_event.buttons], 0
        mov     esi, st_wm_ev
        call    wm_mouse
        mov     eax, 400
        call    st_pump
        popad
        clc
        ret
.no:
        popad
        stc
        ret

; st_wait_mono: как st_cmp_mono, но ждёт совпадения до 5 с (программа
; в QEMU может отвечать не сразу) -> ZF = 1 — совпало
st_wait_mono:
        push    ecx
        mov     ecx, 50
.again:
        push    eax
        push    edx
        mov     eax, 100
        call    st_pump
        call    wm_flush
        pop     edx
        pop     eax
        call    st_cmp_mono
        loopne  .again
        pop     ecx
        ret

; st_find_part / st_find_close: EDX = y — справа налево по строке y до
; первой точки, где wm_hit даёт HT_MIN (HT_CLOSE) -> EAX = x; CF = 1 — нет
st_find_part:
        push    ebx
        mov     ebx, HT_MIN
        jmp     st_find_hit
st_find_close:
        push    ebx
        mov     ebx, HT_CLOSE
st_find_hit:
        push    ecx
        push    esi
        push    edi
        mov     edi, edx
        mov     eax, 639
.next:
        push    eax
        mov     edx, edi
        call    wm_hit                  ; ESI = окно, ECX = часть
        pop     eax
        cmp     ecx, ebx
        je      .found
        dec     eax
        jns     .next
        stc
        jmp     .done
.found:
        clc
.done:
        pop     edi
        pop     esi
        pop     ecx
        pop     ebx
        ret

; st_cmp_mono: EAX, EDX — место на экране, ESI -> строка ASCII, BH = цвет
; текста, BL = фон -> ZF = 1 — точки экрана совпали с этой строкой шрифтом
; 8 × 16 (как её рисует WD_TEXT)
st_cmp_mono:
        pushad
        mov     ebp, eax                ; EBP = x текущего знака
.char:
        movzx   edi, byte [esi]
        test    edi, edi
        jz      .same
        shl     edi, 5
        add     edi, vga_font           ; EDI -> строки знака
        xor     ecx, ecx                ; ECX = строка
.row:
        push    ecx
        mov     ch, [edi + ecx]
        mov     cl, 0                   ; CL = столбец
.col:
        push    edx
        movzx   eax, cl
        add     eax, ebp
        add     edx, [esp + 4]          ; + строка
        push    ecx
        call    gfx_get_pixel           ; AL = цвет
        pop     ecx
        pop     edx
        mov     ah, bl                  ; ожидаемое: фон
        test    ch, 0x80
        jz      .cmp
        mov     ah, bh                  ;          или цвет текста
.cmp:
        cmp     al, ah
        jne     .diff_pop
        shl     ch, 1
        inc     cl
        cmp     cl, 8
        jb      .col
        pop     ecx
        inc     ecx
        cmp     ecx, VGA_FONT_HEIGHT
        jb      .row
        add     ebp, 8
        inc     esi
        jmp     .char
.diff_pop:
        pop     ecx
        or      esp, esp                ; ZF = 0
        popad
        ret
.same:
        cmp     eax, eax                ; ZF = 1
        popad
        ret

; st_file_equals: ESI -> путь, EDI -> ожидаемое содержимое (ASCIIZ) ->
; ZF = 1 — файл есть и совпадает
st_file_equals:
        pushad
        call    fs_lock_acquire
        xor     eax, eax
        call    fs_open
        jc      .no
        call    exec_read_file          ; EAX -> буфер, ECX = размер
        jc      .no
        push    eax
        mov     esi, eax
        push    ecx
        call    kstrlen_edi             ; ECX = длина ожидаемого
        mov     edx, ecx
        pop     ecx
        cmp     ecx, edx
        jne     .diff
        repe    cmpsb
.diff:
        pop     eax
        pushfd
        call    kfree
        call    fs_lock_release
        popfd
        popad
        ret
.no:
        call    fs_lock_release
        or      esp, esp
        popad
        ret

        section .rodata
st_bas_prog     db '/SRC/BASIC/BASIC.EXE', 0
st_bas_args     db '/BAS/T33.BAS', 0
st_bas_file     db '/BAS/T33.BAS', 0
st_bas_newfile  db 'Новый файл: T33.BAS', 0
st_bas_line1    db 'print "hi"; 1', 0
st_bas_line2    db "x = &h10 ' hex", 0
st_bas_print    db 'PRINT', 0
st_bas_one      db '1', 0
st_bas_str      db '"hi"', 0
st_bas_x        db 'x', 0
st_bas_hex      db '&h10', 0
st_bas_cmt      db "' hex", 0
st_bas_z        db 'z', 0
st_bas_saved    db 'PRINT "yo"; 1', 10, "x =  ' hex", 10, "x =  ' hex", 10, 0
st_bas_x_eq     db 'x =', 0
st_bas_find     db 'HI', 0
st_bas_yo       db 'yo', 0
st_bas_args35   db '/BAS/T35.BAS', 0
st_bas_sort     db '/BAS/SORT.BAS', 0
st_bas_graphf   db '/BAS/GRAPH.BAS', 0
st_bas_scr13    db 'SCREEN', 0          ; пробелы прозрачны: под ними — рисунок
st_bas_bigx     db 'X', 0
st_bas_before   db 'Before:', 0
st_bas_sorted   db 'Ada Algol Basic', 0
st_bas_file35   db '/BAS/T35.BAS', 0
st_bas_run1     db 'input a', 0
st_bas_run2     db 'print a * 2', 0
st_bas_saved35  db 'INPUT a', 10, 'PRINT a * 2', 10, 0
st_bas_q        db '? ', 0
st_bas_21       db '21', 0
st_bas_q21      db '? 21', 0
st_bas_42       db ' 42', 0
st_bas_done     db 'Программа завершена', 0

        section .bss
        alignb  4
st_bas_pid      resd 1
st_bas_ox       resd 1                  ; st_bas_origin
st_bas_oy       resd 1
st_bas_mx       resd 1

        section .text
