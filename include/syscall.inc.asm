; ============================================================================
;  AsmOS
;  include/syscall.inc.asm — системные вызовы: номера, коды, адреса
;
;  Общий заголовок ядра и программ кольца 3. Кода не содержит.
;
;  Вызов: номер в EAX, аргументы в EBX, ECX, EDX, ESI, EDI, затем
;  INT 80h. Результат — в EAX: >= 0 — успех, < 0 — ошибка (минус код).
;  Остальные регистры ядро сохраняет.
; ============================================================================

%ifndef SYSCALL_INC
%define SYSCALL_INC

SYSCALL_VECTOR  equ 0x80

; --- Номера вызовов ---------------------------------------------------------
SYS_EXIT        equ 0       ; EBX = код возврата                  -> не возвращается
SYS_WRITE       equ 1       ; EBX = fd, ECX -> данные, EDX = байт -> записано
SYS_READ        equ 2       ; EBX = fd, ECX -> буфер, EDX = байт  -> прочитано
SYS_OPEN        equ 3       ; EBX -> путь, ECX = O_*              -> fd
SYS_CLOSE       equ 4       ; EBX = fd
SYS_GETPID      equ 5       ;                                     -> pid
SYS_SLEEP       equ 6       ; EBX = мс
SYS_YIELD       equ 7       ; отдать процессор другим
SYS_TIME        equ 8       ;                                     -> мс с запуска
SYS_SBRK        equ 9       ; EBX = прирост кучи (может быть < 0) -> старый конец
SYS_SPAWN       equ 10      ; EBX -> имя программы или путь к .EXE,
                            ; ECX = 0 / fd канала (вывод потомка — в канал) /
                            ; SPAWN_DETACHED (ждать не будем),
                            ; EDX -> строка аргументов или 0 (шаг 28) -> pid
SYS_WAIT        equ 11      ; EBX = pid потомка, ECX = 0 / WAIT_NOHANG
                            ;                                     -> его код возврата
SYS_KILL        equ 12      ; EBX = pid
SYS_MKDIR       equ 13      ; EBX -> путь
SYS_REMOVE      equ 14      ; EBX -> путь
SYS_SEEK        equ 15      ; EBX = fd, ECX = позиция             -> позиция
SYS_WIN_CREATE  equ 16      ; EBX = x | y << 16, ECX = ширина | высота << 16
                            ; (рабочей области), EDX -> заголовок  -> id окна
SYS_WIN_DESTROY equ 17      ; EBX = id
SYS_WIN_DRAW    equ 18      ; EBX = id, ECX -> wdraw (команда рисования)
SYS_WIN_EVENT   equ 19      ; EBX = id (0 — любое своё окно), ECX -> wevent,
                            ; EDX = ожидание, мс (0 — не ждать, -1 — всегда)
                            ;                                     -> 1 событие, 0 нет
SYS_PIPE        equ 20      ;                                     -> fd канала (чтение)
SYS_DIR_READ    equ 21      ; EBX = fd каталога, ECX = номер, EDX -> dirent
                            ;                                     -> 1 есть, 0 конец
SYS_DATETIME    equ 22      ; EBX -> datetime (часы CMOS)
SYS_WIN_POPUP   equ 23      ; EBX = id хозяина, ECX = x | y << 16 (в его рабочей
                            ; области), EDX = ширина | высота << 16, ESI =
                            ; высота якоря -> id всплывающего окна (шаг 25)
SYS_WIN_TIMER   equ 24      ; EBX = id окна, ECX = таймер 0..7, EDX = мс
                            ; (0 — остановить) -> 0 (шаг 26); окну — WE_TIMER
SYS_FSTAT       equ 25      ; EBX = fd, ECX -> fstat (шаг 28)      -> 0
SYS_CHDIR       equ 26      ; EBX -> путь (шаг 31)                 -> 0
SYS_GETCWD      equ 27      ; EBX -> буфер, ECX = размер (шаг 31)  -> длина
SYS_DLL_OPEN    equ 28      ; EBX -> имя или путь DLL (шаг 32)      -> база
SYS_DLL_SYM     equ 29      ; EBX = база, ECX -> имя или номер     -> адрес
SYS_DLL_CLOSE   equ 30      ; EBX = база                           -> 0
SYS_COUNT       equ 31
CWD_MAX         equ 256     ; текущий каталог процесса — до 255 байт и нуль
WIN_TIMERS      equ 8       ; таймеров у окна; 7 — у библиотеки USER

SPAWN_DETACHED  equ -1      ; SYS_SPAWN: потомка уберёт ядро, вывод — на консоль
SPAWN_ARGS_MAX  equ 1024    ; SYS_SPAWN: строка аргументов — до 1023 байт и нуль
; Программа получает при запуске (шаг 28): EBX -> имя, как её запустили
; (ASCIIZ), ECX -> строка аргументов (ASCIIZ, может быть пустой). Обе
; строки — на вершине её стека, ESP — под ними (кратен 16). Разбирает
; строку на слова сама программа: lib.inc.asm — arg_next, Си — crt0.
WAIT_NOHANG     equ 1       ; SYS_WAIT: ещё работает — -E_AGAIN, не ждать

; --- Режимы открытия (SYS_OPEN) ---------------------------------------------
O_READ          equ 0       ; только чтение
O_WRITE         equ 1       ; запись: нет файла — создать, есть — обнулить
O_APPEND        equ 2       ; дописывание: нет файла — создать, позиция — в конце

; --- Стандартные дескрипторы --------------------------------------------------
STDIN           equ 0       ; клавиатура (только у процесса на переднем плане)
STDOUT          equ 1       ; консоль
STDERR          equ 2       ; консоль

; --- Коды ошибок (возвращаются со знаком минус) ------------------------------
; 1..19 — коды файловой системы FS_E_* (kernel/fat.inc.asm): не найден,
; уже есть, диск полон и т. д. Свои коды системных вызовов — от 100.
E_BADCALL       equ 100     ; нет такого вызова
E_FAULT         equ 101     ; указатель не в памяти процесса
E_BADFD         equ 102     ; нет такого дескриптора
E_NOPROC        equ 103     ; нет такого процесса / программы
E_DENIED        equ 104     ; нельзя (клавиатура не у этого процесса, pid 0, ...)
E_NOMEM         equ 105     ; нет памяти
E_INVAL         equ 106     ; неверный аргумент
E_MFILE         equ 107     ; слишком много открытых файлов
E_NOTCHILD      equ 108     ; ждать можно только своего потомка
E_INTR          equ 109     ; ожидание прервано: процесс убивают
E_NOEXEC        equ 110     ; файл — не программа AsmOS (не PE32 для i386 и т. д.)
E_NOWM          equ 111     ; оконная система не запущена (команда монитора wm)
E_BADWIN        equ 112     ; нет такого окна (или оно чужое)
E_AGAIN         equ 113     ; ещё не готово (SYS_WAIT с WAIT_NOHANG)
E_NOSYM         equ 114     ; в DLL нет такой функции (шаг 32)

; --- Адресное пространство процесса -----------------------------------------
USER_BASE       equ 0x40000000  ; сюда загружается программа, с неё начинается
USER_STACK_TOP  equ 0xC0000000  ; стек растёт вниз от этого адреса
USER_STACK_MAX  equ 0x00100000  ; до 1 МиБ, страницы — по требованию
USER_HEAP_MAX   equ 0x40000000  ; куча (SYS_SBRK) — не дальше USER_BASE + 1 ГиБ
; Библиотека USER (шаг 23, include/ui.inc.asm):
ULIB_BASE       equ 0xA0000000  ; ImageBase USER.DLL (шаг 31: файл в корне диска)

; Коды возврата процессов, которые завершило ядро
EXIT_KILLED     equ -1          ; SYS_KILL, Ctrl+C, kill в мониторе
EXIT_FAULT      equ 0x80        ; + номер исключения: 0x8E — страничная ошибка

; --- Каталоги и время (шаг 19) -------------------------------------------------
struc dirent
.size       resd 1      ; байт (у каталога 0)
.type       resb 1      ; DT_FILE / DT_DIR
.attr       resb 1      ; атрибуты FAT
.mdate      resw 1      ; дата и время изменения в формате FAT
.mtime      resw 1
.pad        resw 1
.name       resb 256    ; длинное имя (или короткое), с нулём
endstruc
DT_FILE         equ 1
DT_DIR          equ 2
DT_CHAR         equ 3       ; SYS_FSTAT: консоль или клавиатура (шаг 28)
DT_PIPE         equ 4       ; SYS_FSTAT: канал

; SYS_FSTAT (шаг 28): сведения об открытом дескрипторе. Первые поля — как
; у dirent. Файл: размер и позиция; каталог: размер 0, позиция — курсор;
; консоль, клавиатура, канал — только тип
struc fstat
.size       resd 1      ; байт (у каталога и устройств 0)
.type       resb 1      ; DT_FILE / DT_DIR / DT_CHAR / DT_PIPE
.attr       resb 1      ; атрибуты FAT
.mdate      resw 1      ; дата и время изменения в формате FAT
.mtime      resw 1
.pad        resw 1
.position   resd 1      ; файл: текущая позиция
endstruc

struc datetime
.year       resw 1
.month      resb 1      ; 1..12
.day        resb 1
.hour       resb 1
.minute     resb 1
.second     resb 1
.pad        resb 1
endstruc

; --- Окна (шаг 18) -------------------------------------------------------------
; Команда рисования для SYS_WIN_DRAW. Координаты — в рабочей области окна,
; от её левого верхнего угла; всё за её краями отсекается.
struc wdraw
.op         resd 1      ; WD_*
.x          resd 1
.y          resd 1
.w          resd 1      ; ширина (WD_LINE: x второго конца)
.h          resd 1      ; высота (WD_LINE: y второго конца)
.color      resd 1      ; цвет 0..15
.color2     resd 1      ; WD_TEXT, WD_PTEXT: фон (WD_TRANSPARENT — без фона)
.ptr        resd 1      ; WD_TEXT, WD_PTEXT: -> строка; WD_BLIT: -> точки (w × h)
endstruc

WD_FILL         equ 0       ; прямоугольник
WD_FRAME        equ 1       ; рамка
WD_LINE         equ 2       ; отрезок (x, y) — (w, h)
WD_PIXEL        equ 3       ; точка
WD_TEXT         equ 4       ; строка шрифтом 8 × 16
WD_BLIT         equ 5       ; картинка: байт на точку, строка за строкой
WD_PTEXT        equ 6       ; строка UTF-8 пропорциональным шрифтом (шаг 21);
                            ; SYS_WIN_DRAW -> EAX = ширина строки в точках
WD_PTEXT_W      equ 7       ; только измерить: EAX = ширина, не рисует
WD_BEVEL        equ 8       ; объёмная рамка (шаг 22): color = вид WB_*;
                            ; рисует только края, середину не трогает
WD_FOCUS        equ 9       ; рамка фокуса (шаг 23): пунктир, точки через одну
WD_CLIP         equ 10      ; отсечение окна (шаг 24): дальше всё рисуется
                            ; только внутри x, y, w, h; w или h ≤ 0 — снять
WD_DITHER       equ 11      ; клетка (шаг 25): чётная x + y — color, нечётная —
                            ; color2 (дорожка полосы прокрутки)
WD_COUNT        equ 12
WD_PTEXT_H      equ 11      ; высота строки пропорционального шрифта
WD_TRANSPARENT  equ 0xFF

; Виды объёмной рамки WD_BEVEL (как в Windows 98): две линии по краю,
; свет сверху-слева, тень снизу-справа (или наоборот)
WB_RAISED       equ 0       ; кнопка: белый/чёрный, внутри серый/тёмно-серый
WB_PRESSED      equ 1       ; нажатая кнопка
WB_SUNKEN       equ 2       ; поле ввода, список: тёмно-серый/белый, чёрный/серый
WB_WINDOW       equ 3       ; рамка окна: серый/чёрный, внутри белый/тёмно-серый
WB_THIN         equ 4       ; тонкая вдавленная, в одну точку: тёмно-серый/белый
WB_COUNT        equ 5

; Событие окна (SYS_WIN_EVENT). Полная справка — doc/events.md.
struc wevent
.type       resd 1      ; WE_*
.win        resd 1      ; id окна
.x          resw 1      ; мышь: координаты в рабочей области; WE_RESIZE: размер
.y          resw 1
.data       resd 1      ; зависит от типа (ниже)
endstruc

WE_MOUSE_MOVE   equ 1       ; указатель сдвинулся над рабочей областью
WE_MOUSE_DOWN   equ 2       ; кнопка нажата (data: + число щелчков)
WE_MOUSE_UP     equ 3       ; кнопка отпущена (data: + число щелчков)
WE_KEY          equ 4       ; клавиша: data = символ | клавиша << 8 |
                            ; модификаторы << 16 | 80000000h при отпускании
WE_CLOSE        equ 5       ; нажата кнопка ×: программа решает, закрывать ли
WE_RESIZE       equ 6       ; размер рабочей области изменён (x, y — новый)
; шаг 20
WE_FOCUS        equ 7       ; окно получило фокус (клавиатура — ему)
WE_BLUR         equ 8       ; окно потеряло фокус
WE_WHEEL        equ 9       ; колесо мыши над окном (data: + шаги)
WE_MOUSE_ENTER  equ 10      ; указатель вошёл в рабочую область
WE_MOUSE_LEAVE  equ 11      ; указатель ушёл из рабочей области
WE_STATE        equ 12      ; свёрнуто / развёрнуто: data = WS_*
WE_LOST         equ 13      ; очередь переполнялась: data = потеряно событий
WE_POPUP_END    equ 14      ; щелчок мимо всплывающего окна (шаг 25): хозяину,
                            ; data = id всплывающего — закройте его
WE_TIMER        equ 15      ; таймер окна сработал (шаг 26): data = номер
                            ; таймера; не прочитано — новое не встаёт

; Поля data у событий мыши (WE_MOUSE_*, WE_WHEEL) — по байту:
;   [wev + WEV_BUTTONS]  кнопки: 1 левая, 2 правая, 4 средняя
;   [wev + WEV_CLICKS]   WE_MOUSE_DOWN/UP: 1 — щелчок, 2 — двойной, 3 — тройной…
;   [wev + WEV_WHEEL]    WE_WHEEL: шаги со знаком (> 0 — к себе, вниз)
;   [wev + WEV_MODS]     модификаторы KMOD_* (как у WE_KEY; include/keys.inc.asm)
WEV_BUTTONS     equ wevent.data
WEV_CLICKS      equ wevent.data + 1
WEV_WHEEL       equ wevent.data + 1
WEV_MODS        equ wevent.data + 2

; Состояние окна (WE_STATE)
WS_MIN          equ 1       ; свёрнуто
WS_MAX          equ 2       ; развёрнуто на весь рабочий стол

%endif
