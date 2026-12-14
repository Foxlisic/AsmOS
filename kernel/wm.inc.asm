; ============================================================================
;  AsmOS
;  kernel/wm.inc.asm — оконная система
;
;  Окна принадлежат программам кольца 3: программа создаёт окно, рисует в
;  нём и получает события (SYS_WIN_* в kernel/syscall.inc.asm). Всё
;  остальное — заголовок, рамка, порядок окон, перетаскивание, изменение
;  размера, указатель мыши — делает ядро.
;
;  У каждого окна свой буфер точек (холст, байт на точку): программа
;  рисует только туда. Экран собирается из окон в отдельном буфере экрана
;  640×480 («композиция»): фон, затем окна снизу вверх — рамка, заголовок
;  и содержимое буфера, — затем указатель мыши. Готовые части переносятся
;  в четыре плоскости VGA (wm_blit). Окно, открытое из-под другого,
;  перерисовывать программе не нужно: его точки у ядра есть. Мерцания
;  нет: на экран попадает только готовая картинка.
;
;  Собирается не весь экран, а «грязные» прямоугольники — то, что
;  изменилось: окно сдвинули — старое и новое место; программа нарисовала —
;  прямоугольник рисунка; указатель сдвинулся — 16×19 там и тут.
;
;  Цикл оконной системы (wm_run) — в процессе 0, команда монитора wm:
;  события мыши и клавиатуры → окнам, грязные прямоугольники → на экран.
;  Программы рисуют из своих системных вызовов. Ядро не вытесняемое, и ни
;  рисование, ни композиция не засыпают, поэтому общие структуры (список
;  окон, буферы) блокировок не требуют.
;
;  Окно (снаружи внутрь):
;
;      x,y ┌──────────────────────────────┐  рамка WM_BORDER, серая, объёмная
;          │▓▓ Заголовок ▓▓▓▓▓▓▓▓▓▓▓▓▓[×]▓│  заголовок WM_TITLE: синий у окна
;          ├──────────────────────────────┤  в фокусе, тёмно-серый у остальных
;          │                              │
;          │   рабочая область cw × ch    │  буфер окна
;          │                           ⋰ │  уголок изменения размера
;          └──────────────────────────────┘
; ============================================================================

WM_MAX_WINDOWS  equ 16
WM_BORDER       equ 4
WM_TITLE        equ 18
WM_BUTTON       equ 16                  ; кнопки заголовка: 16 × 14 на вид
WM_BUTTON_H     equ 14                  ; (нажимаются — 16 × 16)
WM_GRIP         equ 14                  ; уголок изменения размера
WM_MIN_W        equ 64                  ; рабочая область: от 64 × 16
WM_MIN_H        equ 16
WM_MAX_W        equ GFX_WIDTH - 2 * WM_BORDER
WM_TASKBAR      equ 24                  ; панель задач внизу (шаг 19)
WM_DESK_H       equ GFX_HEIGHT - WM_TASKBAR ; высота рабочего стола
WM_MAX_H        equ WM_DESK_H - 2 * WM_BORDER - WM_TITLE
WM_QUEUE        equ 32                  ; событий в очереди окна
WM_DCLICK_TICKS equ 50                  ; двойной щелчок: не дольше 0,5 с
WM_DCLICK_DIST  equ 4                   ; и не дальше 4 точек от прошлого
WM_TITLE_LEN    equ 64                  ; байт с нулём (UTF-8: русских — до 31)
WM_DIRTY_MAX    equ 16
WM_TEXT_Y       equ 4                   ; текст в полосе 18 точек: на 4 ниже
                                        ; (строки 0..10 шрифта, буквы — 1..8)

WM_DESKTOP      equ 3                   ; цвета
WM_FRAME        equ 7
WM_ACTIVE       equ 1
WM_INACTIVE     equ 8
WM_INACTIVE_TEXT equ 7                  ; текст неактивного заголовка
WM_CLIENT_BG    equ 15

; Части окна (wm_hit)
HT_NONE         equ 0
HT_BORDER       equ 1
HT_TITLE        equ 2
HT_CLOSE        equ 3
HT_GRIP         equ 4
HT_CLIENT       equ 5
HT_MIN          equ 6                   ; кнопка «свернуть»
HT_MAX          equ 7                   ; кнопка «развернуть»

; Флаги окна (значения — те же, что WS_* у события WE_STATE)
WF_MIN          equ WS_MIN              ; свёрнуто: только кнопка на панели
WF_MAX          equ WS_MAX              ; развёрнуто на весь рабочий стол
WF_POPUP        equ 4                   ; всплывающее (шаг 25): без рамки и
                                        ; заголовка, не берёт фокус, не на панели

; Панель задач и меню «Пуск»
TB_Y            equ WM_DESK_H
TB_START_W      equ 56
TB_BTN_X        equ TB_START_W + 6
TB_BTN_MAX      equ 140
TB_CLOCK_W      equ 52
TB_BTN_END      equ GFX_WIDTH - TB_CLOCK_W - 4
WM_MENU_MAX     equ 12
WM_MENU_ITEM    equ 18                  ; высота пункта
WM_MENU_W       equ 196
WM_MENU_BAN     equ 21                  ; синяя полоса слева в меню (шаг 22)
WM_MENU_LABEL   equ 48                  ; байт на подпись (UTF-8)
WM_MENU_PROG    equ 40                  ; байт на программу
WM_MENU_ENTRY   equ WM_MENU_LABEL + WM_MENU_PROG
WM_MENU_FILE_MAX equ 4096

; Что делает мышь (wm_drag)
DRAG_NONE       equ 0
DRAG_MOVE       equ 1                   ; тащим за заголовок
DRAG_RESIZE     equ 2                   ; тянем уголок (рамка-контур)
DRAG_BUTTON     equ 3                   ; нажали кнопку заголовка (×, свернуть,
                                        ; развернуть), ждём отпускания
DRAG_CLIENT     equ 4                   ; кнопка нажата в рабочей области:
                                        ; все события мыши — этому окну

struc win
.id         resd 1                      ; поколение << 8 | слот
.slot       resd 1
.owner      resd 1                      ; -> proc
.x          resd 1                      ; внешний угол (со знаком)
.y          resd 1
.cw         resd 1                      ; рабочая область
.ch         resd 1
.buf        resd 1                      ; cw × ch точек
.q_head     resd 1
.q_tail     resd 1
.flags      resd 1                      ; WF_*
.save_x     resd 1                      ; место и размер до «развернуть»
.save_y     resd 1
.save_w     resd 1
.save_h     resd 1
.lost       resd 1                      ; потеряно событий подряд (шаг 20)
.clip_x0    resd 1                      ; отсечение WD_CLIP (шаг 24): в рабочей
.clip_y0    resd 1                      ; области, x1/y1 не включая; clip_on = 0 —
.clip_x1    resd 1                      ; вся рабочая область
.clip_y1    resd 1
.clip_on    resd 1
.popup_of   resd 1                      ; всплывающее: id окна-хозяина (шаг 25)
.t_period   resd WIN_TIMERS             ; таймеры (шаг 26): период в тиках
.t_due      resd WIN_TIMERS             ; (0 — выключен) и тик срабатывания
.qseq       resd WM_QUEUE               ; порядковый номер каждого события в
                                        ; очереди (шаг 26: порядок между окнами)
.title      resb WM_TITLE_LEN
.queue      resb WM_QUEUE * wevent_size
endstruc

        section .text

; ============================================================================
;  Запуск и останов
; ============================================================================

; ----------------------------------------------------------------------------
;  wm_start — включить графику и оконную систему
;  Выход: CF = 1 — нет VGA или памяти
; ----------------------------------------------------------------------------
wm_start:
        pushad
        cmp     byte [wm_active], 0
        jne     .ok
        mov     ecx, GFX_WIDTH * GFX_HEIGHT
        call    kmalloc
        jc      .fail
        mov     [wm_screen_buf], eax
        mov     al, VGA_MODE_GFX
        call    vga_set_mode
        jc      .no_vga
..@wm_start.canvas:
        mov     ebp, wm_screen
        mov     eax, [wm_screen_buf]
        mov     ecx, GFX_WIDTH
        mov     edx, GFX_HEIGHT
        call    cv_init
        mov     dword [wm_zcount], 0
        mov     dword [wm_focus], -1
        mov     dword [wm_hover], -1
        mov     dword [wm_click_win], 0
        mov     dword [wm_drag], DRAG_NONE
        mov     dword [wm_dirty_count], 0
        mov     eax, [mouse_x]
        mov     [wm_cur_x], eax
        mov     eax, [mouse_y]
        mov     [wm_cur_y], eax
        mov     byte [wm_menu_open], 0
        mov     byte [wm_exit], 0
        mov     byte [wm_clock_minute], 0xFF ; часы — при первом тике
        mov     eax, [timer_ticks]
        sub     eax, 100
        mov     [wm_clock_last], eax
        call    wm_menu_load
        mov     byte [wm_active], 1
..@wm_start.clock:
        call    wm_clock_tick
..@wm_start.redraw:
        call    wm_dirty_all
        call    wm_flush
.ok:
        popad
        clc
        ret
.no_vga:
        mov     eax, [wm_screen_buf]
        call    kfree
.fail:
        popad
        stc
        ret

; ----------------------------------------------------------------------------
;  wm_stop — закрыть все окна (их программы завершаются) и вернуть текст
; ----------------------------------------------------------------------------
wm_stop:
        pushad
        cmp     byte [wm_active], 0
        je      .done
        xor     ecx, ecx
.next:
        mov     esi, [wm_windows + ecx * 4]
        test    esi, esi
        jz      .skip
        mov     ebx, [esi + win.owner]
        cmp     ebx, proc0
        je      .destroy
        mov     eax, [ebx + proc.pid]   ; программа без окон не нужна
        call    proc_kill
.destroy:
        call    wm_destroy
.skip:
        inc     ecx
        cmp     ecx, WM_MAX_WINDOWS
        jb      .next
        mov     byte [wm_active], 0
        mov     byte [wm_menu_open], 0
        mov     eax, [wm_screen_buf]
        call    kfree
        mov     al, VGA_MODE_TEXT
        call    vga_set_mode
.done:
        popad
        ret

; ============================================================================
;  Окна
; ============================================================================

; ----------------------------------------------------------------------------
;  wm_create — создать окно
;  Вход: EAX = x, EDX = y (внешний угол), ECX = ширина, ESI = высота
;        (рабочей области), EDI -> заголовок (в памяти ядра), EBX -> proc
;        владельца
;  Выход: CF = 0 — EAX = id; CF = 1 — EAX = E_NOWM / E_INVAL / E_NOMEM
;  Новое окно — наверху и в фокусе; рабочая область белая.
; ----------------------------------------------------------------------------
wm_create:
        pushad
        cmp     byte [wm_active], 0
        je      .nowm
        cmp     ecx, WM_MIN_W
        jl      .inval
        cmp     ecx, WM_MAX_W
        jg      .inval
        cmp     esi, WM_MIN_H
        jl      .inval
        cmp     esi, WM_MAX_H
        jg      .inval
        ; Свободный слот
        xor     ebp, ebp
.slot:
        cmp     dword [wm_windows + ebp * 4], 0
        je      .have_slot
        inc     ebp
        cmp     ebp, WM_MAX_WINDOWS
        jb      .slot
        jmp     .nomem
.have_slot:
        push    ecx
        mov     ecx, win_size
        call    kzalloc
        pop     ecx
        jc      .nomem
        mov     ebx, eax                ; EBX -> win
        mov     eax, [esp + 28]         ; x, y — из кадра PUSHAD
        mov     [ebx + win.x], eax
        mov     eax, [esp + 20]
        mov     [ebx + win.y], eax
        mov     [ebx + win.cw], ecx
        mov     [ebx + win.ch], esi
        mov     eax, [esp + 16]         ; владелец
        mov     [ebx + win.owner], eax
        mov     [ebx + win.slot], ebp
        ; Буфер: cw × ch, белый
        imul    ecx, esi
        call    kmalloc
        jc      .free_win
        mov     [ebx + win.buf], eax
        push    edi
        mov     edi, eax
        mov     al, WM_CLIENT_BG
        rep     stosb
        pop     esi                     ; заголовок
        lea     edi, [ebx + win.title]
        mov     ecx, WM_TITLE_LEN - 1
.title:
        lodsb
        stosb
        test    al, al
        loopnz  .title
        mov     byte [edi], 0
        ; id = поколение << 8 | слот
..@wm_create.id:
        inc     dword [wm_gen + ebp * 4]
        mov     eax, [wm_gen + ebp * 4]
        shl     eax, 8
        or      eax, ebp
        mov     [ebx + win.id], eax
        mov     [esp + 28], eax         ; результат
..@wm_create.popup:
        mov     eax, [wm_new_popup_of]  ; всплывающее (wm_create_popup)
        mov     [ebx + win.popup_of], eax
        test    eax, eax
        jz      .raise
        mov     dword [ebx + win.flags], WF_POPUP
.raise:
..@wm_create.raise:
        mov     [wm_windows + ebp * 4], ebx
        mov     ecx, [wm_zcount]        ; наверх
        mov     [wm_z + ecx * 4], ebp
        inc     dword [wm_zcount]
        mov     esi, ebx
        test    dword [esi + win.flags], WF_POPUP
        jnz     .no_focus               ; всплывающее фокус не берёт
        call    wm_set_focus
.no_focus:
        call    wm_dirty_window
        popad
        clc
        ret
.free_win:
        mov     eax, ebx
        call    kfree
.nomem:
        popad
        mov     eax, E_NOMEM
        stc
        ret
.inval:
        popad
        mov     eax, E_INVAL
        stc
        ret
.nowm:
        popad
        mov     eax, E_NOWM
        stc
        ret

; ----------------------------------------------------------------------------
;  wm_create_popup — всплывающее окно (шаг 25): выпадающий список, меню
;  Вход: ESI -> окно-хозяин, EAX = x, EDX = y (в его рабочей области),
;        ECX = ширина, EDI = высота, EBP = высота «якоря» (элемента, под
;        которым окно выпадает), EBX -> proc
;  Выход: как у wm_create
;
;  Без рамки и заголовка: на экране только рабочая область. Наверху, но
;  фокус не берёт (клавиатура — у хозяина), на панели задач его нет.
;  Не помещается ниже — встаёт над якорем; не выходит за экран. Щелчок
;  мимо всплывающего — хозяину WE_POPUP_END (wm_popup_end); хозяина
;  убрали — всплывающее тоже.
; ----------------------------------------------------------------------------
wm_create_popup:
        pushad
        test    dword [esi + win.flags], WF_POPUP
        jnz     .inval                  ; у всплывающего своих нет
        push    eax
        push    edx
        call    wm_client_screen        ; EAX, EDX — рабочая область хозяина
        pop     ebx                     ; y
        add     edx, ebx
        pop     ebx                     ; x
        add     eax, ebx
..@wm_create_popup.place:
        lea     ebx, [edx + edi]        ; ниже не помещается — над якорем
        cmp     ebx, WM_DESK_H
        jle     .y_ok
        sub     edx, ebp
        sub     edx, edi
.y_ok:
        test    edx, edx
        jns     .y_top
        xor     edx, edx
.y_top:
        lea     ebx, [eax + ecx]        ; правее экрана — сдвинуть влево
        cmp     ebx, GFX_WIDTH
        jle     .x_ok
        mov     eax, GFX_WIDTH
        sub     eax, ecx
.x_ok:
        test    eax, eax
        jns     .x_left
        xor     eax, eax
.x_left:
        sub     eax, WM_BORDER          ; внешний угол — как у окна с рамкой:
        sub     edx, WM_BORDER + WM_TITLE ; рабочая область встанет на место
        mov     ebx, [esi + win.id]
        mov     [wm_new_popup_of], ebx
        mov     esi, edi                ; высота
        mov     edi, str_wm_popup       ; заголовок (его не видно): пустой
        mov     ebx, [esp + 16]         ; proc (EBX из кадра PUSHAD)
        call    wm_create
        mov     dword [wm_new_popup_of], 0
        mov     [esp + 28], eax
        popad
        ret                             ; CF — от wm_create
.inval:
        popad
        mov     eax, E_INVAL
        stc
        ret

; wm_client_screen: ESI -> win -> EAX, EDX — левый верхний угол рабочей
; области на экране
wm_client_screen:
        mov     eax, [esi + win.x]
        add     eax, WM_BORDER
        mov     edx, [esi + win.y]
        add     edx, WM_BORDER + WM_TITLE
        ret

; ----------------------------------------------------------------------------
;  wm_popup_end — нажата кнопка мыши (EAX, EDX — указатель): каждому
;  всплывающему, мимо которого щёлкнули, — хозяину событие WE_POPUP_END
;  (data = id всплывающего). Закрывает его программа (библиотека USER).
;  Событие встаёт в очередь хозяина раньше самого щелчка — порядок верный.
; ----------------------------------------------------------------------------
wm_popup_end:
        pushad
        mov     edi, eax
        mov     ebp, edx
        xor     ecx, ecx
.next:
        mov     esi, [wm_windows + ecx * 4]
        test    esi, esi
        jz      .skip
        test    dword [esi + win.flags], WF_POPUP
        jz      .skip
        call    wm_client_screen        ; щёлкнули внутри — не мимо
        cmp     edi, eax
        jl      .outside
        cmp     ebp, edx
        jl      .outside
        add     eax, [esi + win.cw]
        cmp     edi, eax
        jge     .outside
        add     edx, [esi + win.ch]
        cmp     ebp, edx
        jl      .skip
.outside:
..@wm_popup_end.post:
        push    ecx
        mov     ebx, [esi + win.id]     ; data = id всплывающего
        mov     eax, [esi + win.popup_of]
        push    ebx
        xor     ebx, ebx
        call    wm_get                  ; ESI -> хозяин
        pop     ebx
        jc      .no_owner
        mov     eax, WE_POPUP_END
        xor     ecx, ecx
        xor     edx, edx
        call    wm_post
.no_owner:
        pop     ecx
.skip:
        inc     ecx
        cmp     ecx, WM_MAX_WINDOWS
        jb      .next
        popad
        ret

; ----------------------------------------------------------------------------
;  wm_set_timer — таймер окна (шаг 26)
;  Вход: ESI -> win, ECX = номер таймера (0..WIN_TIMERS − 1), EDX = период
;        в мс (0 — выключить)
;  Выход: CF = 1 — EAX = E_INVAL (номер)
;  Первый раз сработает через период. Период — в тиках по 10 мс, не меньше
;  одного.
; ----------------------------------------------------------------------------
wm_set_timer:
        cmp     ecx, WIN_TIMERS
        jae     .inval
        push    eax
        push    edx
        mov     eax, edx
        test    eax, eax
        jle     .off
        add     eax, TIMER_MS - 1       ; мс -> тики (вверх)
        xor     edx, edx
        push    ecx
        mov     ecx, TIMER_MS
        div     ecx
        pop     ecx
        mov     [esi + win.t_period + ecx * 4], eax
        add     eax, [timer_ticks]
        mov     [esi + win.t_due + ecx * 4], eax
        jmp     .done
.off:
        mov     dword [esi + win.t_period + ecx * 4], 0
.done:
        pop     edx
        pop     eax
        clc
        ret
.inval:
        mov     eax, E_INVAL
        stc
        ret

; ----------------------------------------------------------------------------
;  wm_timers_tick — сработавшим таймерам окон — WE_TIMER (шаг 26)
;  Зовёт wm_run в простое (и самопроверка). Сработавший — следующий раз
;  через период от «сейчас»: пропущенные срабатывания не копятся. Если в
;  очереди окна ещё лежит непрочитанный WE_TIMER этого же таймера, нового
;  не ставим: медленная программа не утонет в событиях таймера.
; ----------------------------------------------------------------------------
wm_timers_tick:
        pushad
        xor     ebp, ebp                ; EBP = слот
.window:
        mov     esi, [wm_windows + ebp * 4]
        test    esi, esi
        jz      .next_window
        xor     ecx, ecx                ; ECX = таймер
.timer:
        mov     eax, [esi + win.t_period + ecx * 4]
        test    eax, eax
        jz      .next_timer
        mov     edx, [timer_ticks]
        cmp     edx, [esi + win.t_due + ecx * 4]
        js      .next_timer             ; (со знаком: переход через 2^32)
..@wm_timers_tick.fire:
        add     eax, edx
        mov     [esi + win.t_due + ecx * 4], eax
        call    wm_timer_queued         ; уже ждёт в очереди?
        je      .next_timer
        push    ecx
        mov     ebx, ecx                ; data = номер таймера
        mov     eax, WE_TIMER
        xor     ecx, ecx
        xor     edx, edx
        call    wm_post
        pop     ecx
.next_timer:
        inc     ecx
        cmp     ecx, WIN_TIMERS
        jb      .timer
.next_window:
        inc     ebp
        cmp     ebp, WM_MAX_WINDOWS
        jb      .window
        popad
        ret

; wm_timer_queued: ESI -> win, ECX = таймер -> ZF = 1 — непрочитанный
; WE_TIMER этого таймера уже в очереди
wm_timer_queued:
        push    eax
        push    edx
        mov     eax, [esi + win.q_tail]
.next:
        cmp     eax, [esi + win.q_head]
        je      .none
        mov     edx, eax
        shl     edx, 4
        cmp     dword [esi + win.queue + edx + wevent.type], WE_TIMER
        jne     .skip
        cmp     [esi + win.queue + edx + wevent.data], ecx
        je      .done                   ; ZF = 1
.skip:
        inc     eax
        and     eax, WM_QUEUE - 1
        jmp     .next
.none:
        or      esp, esp                ; ZF = 0
.done:
        pop     edx
        pop     eax
        ret

; ----------------------------------------------------------------------------
;  wm_get — окно по id
;  Вход: EAX = id, EBX -> proc владельца (0 — любой)
;  Выход: CF = 0 — ESI -> win; CF = 1 — EAX = E_NOWM / E_BADWIN
; ----------------------------------------------------------------------------
wm_get:
        cmp     byte [wm_active], 0
        je      .nowm
        push    ecx
        movzx   ecx, al
        cmp     ecx, WM_MAX_WINDOWS
        jae     .bad
        mov     esi, [wm_windows + ecx * 4]
        test    esi, esi
        jz      .bad
        cmp     [esi + win.id], eax
        jne     .bad
        test    ebx, ebx
        jz      .ok
        cmp     [esi + win.owner], ebx
        jne     .bad
.ok:
        pop     ecx
        clc
        ret
.bad:
        pop     ecx
        mov     eax, E_BADWIN
        stc
        ret
.nowm:
        mov     eax, E_NOWM
        stc
        ret

; ----------------------------------------------------------------------------
;  wm_destroy — убрать окно
;  Вход: ESI -> win
; ----------------------------------------------------------------------------
wm_destroy:
        pushad
..@wm_destroy.popups:
        mov     eax, [esi + win.id]     ; сначала — его всплывающие (шаг 25)
        xor     ecx, ecx
.popups:
        mov     edi, [wm_windows + ecx * 4]
        test    edi, edi
        jz      .no_popup
        cmp     [edi + win.popup_of], eax
        jne     .no_popup
        push    esi
        mov     esi, edi
        call    wm_destroy
        pop     esi
.no_popup:
        inc     ecx
        cmp     ecx, WM_MAX_WINDOWS
        jb      .popups
        call    wm_dirty_window
        mov     ebp, [esi + win.slot]
        ; Из порядка окон
        xor     ecx, ecx
.find:
        cmp     ecx, [wm_zcount]
        jae     .removed
        cmp     [wm_z + ecx * 4], ebp
        je      .shift
        inc     ecx
        jmp     .find
.shift:
        mov     eax, [wm_z + ecx * 4 + 4]
        mov     [wm_z + ecx * 4], eax
        inc     ecx
        cmp     ecx, [wm_zcount]
        jb      .shift
        dec     dword [wm_zcount]
.removed:
        cmp     [wm_drag_slot], ebp     ; его тащили — бросить
        jne     .no_drag
        mov     dword [wm_drag], DRAG_NONE
.no_drag:
        cmp     [wm_hover], ebp         ; указатель был над ним — забыть
        jne     .no_hover
        mov     dword [wm_hover], -1
.no_hover:
        mov     dword [wm_windows + ebp * 4], 0
        mov     eax, [esi + win.buf]
        call    kfree
        mov     eax, esi
        call    kfree
        cmp     [wm_focus], ebp         ; фокус — верхнему видимому
        jne     .done
        mov     dword [wm_focus], -1
        call    wm_focus_top
.done:
        call    wm_dirty_taskbar
        popad
        ret

; wm_proc_exit: EBX -> proc — убрать все его окна (процесс завершается)
wm_proc_exit:
        pushad
        cmp     byte [wm_active], 0
        je      .done
        xor     ecx, ecx
.next:
        mov     esi, [wm_windows + ecx * 4]
        test    esi, esi
        jz      .skip
        cmp     [esi + win.owner], ebx
        jne     .skip
        call    wm_destroy
.skip:
        inc     ecx
        cmp     ecx, WM_MAX_WINDOWS
        jb      .next
.done:
        popad
        ret

; wm_raise: ESI -> win — наверх и в фокус
wm_raise:
        pushad
        mov     ebp, [esi + win.slot]
        xor     ecx, ecx
.find:
        cmp     [wm_z + ecx * 4], ebp
        je      .shift
        inc     ecx
        cmp     ecx, [wm_zcount]
        jb      .find
        jmp     .top
.shift:
        inc     ecx
        cmp     ecx, [wm_zcount]
        jae     .top
        mov     eax, [wm_z + ecx * 4]
        mov     [wm_z + ecx * 4 - 4], eax
        jmp     .shift
.top:
        mov     ecx, [wm_zcount]
        mov     [wm_z + ecx * 4 - 4], ebp
        call    wm_dirty_window
        call    wm_set_focus
        popad
        ret

; wm_set_focus: ESI -> win — фокус (заголовки старого и нового — перерисовать)
; Старому окну — WE_BLUR, новому — WE_FOCUS (шаг 20).
wm_set_focus:
        pushad
        mov     eax, [wm_focus]
        cmp     eax, [esi + win.slot]
        je      .done
        cmp     eax, -1
        je      .new
        push    esi
        mov     esi, [wm_windows + eax * 4]
        test    esi, esi
        jz      .old_gone
        call    wm_dirty_window
..@wm_set_focus.blur:
        mov     eax, WE_BLUR
        call    wm_post_plain
.old_gone:
        pop     esi
.new:
        mov     eax, [esi + win.slot]
        mov     [wm_focus], eax
        call    wm_dirty_window
        call    wm_dirty_taskbar
..@wm_set_focus.focus:
        mov     eax, WE_FOCUS
        call    wm_post_plain
.done:
        popad
        ret

; ----------------------------------------------------------------------------
;  wm_resize — новый размер рабочей области
;  Вход: ESI -> win, ECX = ширина, EDX = высота (подрезаются до пределов)
;  Новый буфер белый, старое содержимое — в левый верхний угол; программе —
;  событие WE_RESIZE (пусть перерисует). CF = 1 — нет памяти (размер прежний)
; ----------------------------------------------------------------------------
wm_resize:
        pushad
        cmp     ecx, WM_MIN_W
        jge     .w1
        mov     ecx, WM_MIN_W
.w1:
        cmp     ecx, WM_MAX_W
        jle     .w2
        mov     ecx, WM_MAX_W
.w2:
        cmp     edx, WM_MIN_H
        jge     .h1
        mov     edx, WM_MIN_H
.h1:
        cmp     edx, WM_MAX_H
        jle     .h2
        mov     edx, WM_MAX_H
.h2:
        mov     [wm_new_w], ecx
        mov     [wm_new_h], edx
        imul    ecx, edx
        push    ecx
        call    kmalloc
        pop     ecx
        jc      .fail
        mov     edi, eax                ; новый буфер — белый
        push    eax
        mov     al, WM_CLIENT_BG
        rep     stosb
        pop     edi                     ; EDI -> новый
        ; Старое — в новый холст (cv_blit отсечёт лишнее)
        push    esi
        mov     ebp, wm_tmp_canvas
        mov     eax, edi
        mov     ecx, [wm_new_w]
        mov     edx, [wm_new_h]
        call    cv_init
        mov     ebx, [esi + win.cw]     ; длина строки источника
        mov     ecx, ebx
        mov     edi, [esi + win.buf]
        mov     esi, [esi + win.ch]
        xor     eax, eax
        xor     edx, edx
        call    cv_blit
        pop     esi
        call    wm_dirty_window         ; старый размер
        mov     eax, [esi + win.buf]
        call    kfree
        mov     eax, [wm_tmp_canvas + canvas.buf]
        mov     [esi + win.buf], eax
        mov     eax, [wm_new_w]
        mov     [esi + win.cw], eax
        mov     eax, [wm_new_h]
        mov     [esi + win.ch], eax
        call    wm_dirty_window         ; новый
        mov     eax, WE_RESIZE
        mov     ecx, [wm_new_w]
        mov     edx, [wm_new_h]
        xor     ebx, ebx
        call    wm_post
        popad
        clc
        ret
.fail:
        popad
        stc
        ret

; ----------------------------------------------------------------------------
;  wm_draw — команда рисования в окне
;  Вход: ESI -> win, EDI -> wdraw (в памяти ядра; WD_TEXT/WD_PTEXT/WD_BLIT:
;        ptr уже проверен вызывающим).
;  Выход: CF = 0 — EAX = 0, у WD_PTEXT и WD_PTEXT_W — ширина строки;
;         CF = 1 — EAX = E_INVAL
;  Рисует в буфер окна и помечает грязным прямоугольник рисунка.
; ----------------------------------------------------------------------------
wm_draw:
        pushad
        mov     dword [esp + 28], 0     ; результат (EAX из кадра PUSHAD)
        mov     eax, [edi + wdraw.op]
        cmp     eax, WD_COUNT
        jae     .inval
        mov     ebp, wm_tmp_canvas
        push    eax
        mov     eax, [esi + win.buf]
        mov     ecx, [esi + win.cw]
        mov     edx, [esi + win.ch]
        call    cv_init
        pop     eax
        mov     [wm_draw_win], esi
..@wm_draw.clip:
        cmp     eax, WD_CLIP            ; WD_CLIP — запомнить, не рисовать
        je      .clip
        cmp     dword [esi + win.clip_on], 0
        je      .no_clip
        push    eax                     ; отсечение окна (шаг 24)
        mov     eax, [esi + win.clip_x0]
        mov     edx, [esi + win.clip_y0]
        mov     ecx, [esi + win.clip_x1]
        mov     esi, [esi + win.clip_y1]
        call    cv_set_clip
        pop     eax
        mov     esi, [wm_draw_win]
.no_clip:
        mov     bl, [edi + wdraw.color]
        and     bl, 15
..@wm_draw.dispatch:
        jmp     [.ops + eax * 4]
.fill:
        call    .rect_args
        call    cv_fill
        jmp     .dirty_rect
.frame:
        call    .rect_args
        call    cv_frame
        jmp     .dirty_rect
.pixel:
        mov     eax, [edi + wdraw.x]
        mov     edx, [edi + wdraw.y]
        call    cv_pixel
        mov     ecx, 1
        mov     esi, 1
        jmp     .dirty
.line:
        mov     eax, [edi + wdraw.x]
        mov     edx, [edi + wdraw.y]
        mov     ecx, [edi + wdraw.w]
        mov     esi, [edi + wdraw.h]
        call    cv_line
        ; грязное: ограничивающий прямоугольник
        cmp     eax, ecx
        jle     .lx
        xchg    eax, ecx
.lx:
        cmp     edx, esi
        jle     .ly
        xchg    edx, esi
.ly:
        sub     ecx, eax
        inc     ecx
        sub     esi, edx
        inc     esi
        jmp     .dirty
.text:
        mov     eax, [edi + wdraw.x]
        mov     edx, [edi + wdraw.y]
        mov     esi, [edi + wdraw.ptr]
        mov     bh, bl
        mov     cl, [edi + wdraw.color2]
        call    cv_text
        push    eax
        call    kstrlen                 ; ESI -> строка -> EAX = длина
        mov     ecx, eax
        shl     ecx, 3
        pop     eax
        mov     esi, VGA_FONT_HEIGHT
        jmp     .dirty
.blit:
        call    .rect_args
        push    edi
        mov     ebx, ecx                ; длина строки картинки = её ширина
        mov     edi, [edi + wdraw.ptr]
        call    cv_blit
        pop     edi
        jmp     .dirty_rect
..@wm_draw.ptext:
.ptext:                                 ; пропорциональный шрифт (шаг 21)
        mov     eax, [edi + wdraw.x]
        mov     edx, [edi + wdraw.y]
        mov     esi, [edi + wdraw.ptr]
        mov     bh, bl
        mov     cl, [edi + wdraw.color2]
        call    cv_ptext
        push    eax
        call    pf_width
        mov     ecx, eax
        mov     [esp + 4 + 28], eax     ; результат — ширина
        pop     eax
        mov     esi, PF_HEIGHT
        jmp     .dirty
..@wm_draw.bevel:
.bevel:                                 ; объёмная рамка (шаг 22): вид — цвет
        call    .rect_args
        call    cv_bevel
        jmp     .dirty_rect
.clip:                                  ; отсечение (шаг 24): w или h ≤ 0 —
        mov     dword [esi + win.clip_on], 0 ; снять
        mov     eax, [edi + wdraw.w]
        mov     edx, [edi + wdraw.h]
        test    eax, eax
        jle     .clip_done
        test    edx, edx
        jle     .clip_done
        add     eax, [edi + wdraw.x]
        add     edx, [edi + wdraw.y]
        mov     [esi + win.clip_x1], eax
        mov     [esi + win.clip_y1], edx
        mov     eax, [edi + wdraw.x]
        mov     [esi + win.clip_x0], eax
        mov     eax, [edi + wdraw.y]
        mov     [esi + win.clip_y0], eax
        mov     dword [esi + win.clip_on], 1
.clip_done:
        popad
        clc
        ret
.dither:                                ; клетка (шаг 25)
        call    .rect_args
        mov     bh, [edi + wdraw.color2]
        and     bh, 15
        call    cv_dither
        jmp     .dirty_rect
..@wm_draw.focus:
.focus:                                 ; рамка фокуса (шаг 23)
        call    .rect_args
        call    cv_dotframe
        jmp     .dirty_rect
.ptext_w:                               ; только ширина
        mov     esi, [edi + wdraw.ptr]
        call    pf_width
        mov     [esp + 28], eax
        popad
        clc
        ret
.rect_args:
        mov     eax, [edi + wdraw.x]
        mov     edx, [edi + wdraw.y]
        mov     ecx, [edi + wdraw.w]
        mov     esi, [edi + wdraw.h]
        ret
.dirty_rect:
        call    .rect_args
.dirty:
        ; EAX, EDX, ECX, ESI — прямоугольник в рабочей области -> на экран
        mov     edi, [wm_draw_win]
        call    wm_dirty_client
        popad
        clc
        ret
.inval:
        popad
        mov     eax, E_INVAL
        stc
        ret
        align   4
.ops:   dd      .fill, .frame, .line, .pixel, .text, .blit, .ptext, .ptext_w
        dd      .bevel, .focus, .clip, .dither
%if ($ - .ops) / 4 != WD_COUNT
%error "wm_draw: таблица .ops не совпадает с WD_COUNT"
%endif
%if CV_BEVEL_COUNT != WB_COUNT || CV_BEVEL_WINDOW != WB_WINDOW || CV_BEVEL_THIN != WB_THIN
%error "WB_* (include/syscall.inc.asm) и CV_BEVEL_* (canvas) разошлись"
%endif

; ----------------------------------------------------------------------------
;  wm_post — событие в очередь окна, разбудить владельца
;  Вход: ESI -> win, EAX = тип, ECX = x, EDX = y, EBX = данные
;  Движение мыши склеивается с последним непрочитанным движением.
;
;  Очередь полна — событие теряется, окно считает потери (win.lost). Когда
;  место появится, перед следующим событием встанет WE_LOST с числом
;  потерянных: программа узнает, что пропустила, например, WE_MOUSE_UP, и
;  сбросит своё состояние (шаг 20). Для этого нужно два свободных места.
; ----------------------------------------------------------------------------
wm_post:
        pushad
        mov     edi, [esi + win.q_head]
        cmp     dword [esi + win.lost], 0 ; были потери — не склеивать: новое
        jne     .new                    ; движение — уже после дыры
        cmp     eax, WE_MOUSE_MOVE
        jne     .new
        cmp     edi, [esi + win.q_tail]
        je      .new
        lea     ebp, [edi - 1]
        and     ebp, WM_QUEUE - 1
        shl     ebp, 4
        lea     ebp, [esi + win.queue + ebp]
        cmp     dword [ebp + wevent.type], WE_MOUSE_MOVE
        jne     .new
..@wm_post.replace:
        mov     [ebp + wevent.x], cx    ; заменить координаты
        mov     [ebp + wevent.y], dx
        mov     [ebp + wevent.data], ebx
        jmp     .wake
.new:
        ; свободных мест: WM_QUEUE − 1 − занятые (одно место всегда пусто:
        ; так полная очередь отличается от пустой)
        mov     ebp, edi
        sub     ebp, [esi + win.q_tail]
        and     ebp, WM_QUEUE - 1
        neg     ebp
        add     ebp, WM_QUEUE - 1
..@wm_post.room:
        cmp     dword [esi + win.lost], 0
        je      .one
        cmp     ebp, 2                  ; WE_LOST и само событие
        jb      .lost
..@wm_post.lost_event:
        push    eax
        push    ebx
        push    ecx
        push    edx
        mov     eax, WE_LOST
        mov     ebx, [esi + win.lost]
        xor     ecx, ecx
        xor     edx, edx
        call    .put
        mov     dword [esi + win.lost], 0
        pop     edx
        pop     ecx
        pop     ebx
        pop     eax
        jmp     .store
.one:
        test    ebp, ebp
        jz      .lost
.store:
        call    .put
        jmp     .wake
.lost:
..@wm_post.lost:
        inc     dword [esi + win.lost]  ; очередь полна
        inc     dword [wm_lost_events]
        jmp     .done
; .put: EAX, ECX, EDX, EBX — событие в голову очереди ESI. Портит EDI, EBP
.put:
        mov     edi, [esi + win.q_head]
..@wm_post.seq:
        mov     ebp, [wm_seq]           ; номер по порядку среди всех событий
        inc     dword [wm_seq]          ; (шаг 26)
        mov     [esi + win.qseq + edi * 4], ebp
        lea     ebp, [edi + 1]
        and     ebp, WM_QUEUE - 1
        mov     [esi + win.q_head], ebp
        shl     edi, 4
        lea     edi, [esi + win.queue + edi]
        mov     [edi + wevent.type], eax
        mov     ebp, [esi + win.id]
        mov     [edi + wevent.win], ebp
        mov     [edi + wevent.x], cx
        mov     [edi + wevent.y], dx
        mov     [edi + wevent.data], ebx
        ret
.wake:
        mov     eax, [esi + win.owner]  ; канал — поле wm_chan владельца
        add     eax, proc.wm_chan
        call    sched_wakeup
.done:
        popad
        ret

; wm_post_plain: ESI -> win, EAX = тип — событие без координат и данных
wm_post_plain:
        pushad
        xor     ecx, ecx
        xor     edx, edx
        xor     ebx, ebx
        call    wm_post
        popad
        ret

; wm_post_state: ESI -> win — WE_STATE с флагами WS_MIN / WS_MAX (шаг 20)
wm_post_state:
        pushad
        mov     ebx, [esi + win.flags]
        and     ebx, WF_MIN | WF_MAX
        mov     eax, WE_STATE
        xor     ecx, ecx
        xor     edx, edx
        call    wm_post
        popad
        ret

; wm_take: ESI -> win, EDI -> куда (wevent). CF = 1 — очередь пуста
wm_take:
        push    ecx
        push    esi
        push    edi
        mov     ecx, [esi + win.q_tail]
        cmp     ecx, [esi + win.q_head]
        je      .empty
        push    ecx
        inc     ecx
        and     ecx, WM_QUEUE - 1
        mov     [esi + win.q_tail], ecx
        pop     ecx
        shl     ecx, 4
        lea     esi, [esi + win.queue + ecx]
        mov     ecx, wevent_size / 4
        rep     movsd
        pop     edi
        pop     esi
        pop     ecx
        clc
        ret
.empty:
        pop     edi
        pop     esi
        pop     ecx
        stc
        ret

; ============================================================================
;  Геометрия
; ============================================================================

; wm_outer: ESI -> win -> EAX = x, EDX = y, ECX = ширина, EBX = высота
; (внешний прямоугольник)
wm_outer:
        mov     eax, [esi + win.x]
        mov     edx, [esi + win.y]
        mov     ecx, [esi + win.cw]
        add     ecx, 2 * WM_BORDER
        mov     ebx, [esi + win.ch]
        add     ebx, 2 * WM_BORDER + WM_TITLE
        ret

; ----------------------------------------------------------------------------
;  wm_hit — что под точкой экрана
;  Вход: EAX = x, EDX = y
;  Выход: ESI -> win (0 — рабочий стол), ECX = HT_*
;  Окна проверяются сверху вниз: верхнее закрывает нижние.
; ----------------------------------------------------------------------------
wm_hit:
        push    ebx
        push    edi
        push    ebp
        mov     edi, eax                ; EDI, EBP = точка
        mov     ebp, edx
        mov     ecx, [wm_zcount]
        cmp     edx, WM_DESK_H          ; панель задач — не окна
        jge     .none
.next:
        dec     ecx
        js      .none
        push    ecx
        mov     eax, [wm_z + ecx * 4]
        mov     esi, [wm_windows + eax * 4]
        test    dword [esi + win.flags], WF_MIN
        jnz     .miss                   ; свёрнутого на экране нет
..@wm_hit.popup:
        test    dword [esi + win.flags], WF_POPUP
        jz      .framed
        call    wm_client_screen        ; всплывающее — только рабочая
        cmp     edi, eax                ; область
        jl      .miss
        cmp     ebp, edx
        jl      .miss
        add     eax, [esi + win.cw]
        cmp     edi, eax
        jge     .miss
        add     edx, [esi + win.ch]
        cmp     ebp, edx
        jge     .miss
        pop     eax
        mov     ecx, HT_CLIENT
        jmp     .found
.framed:
        call    wm_outer                ; EAX, EDX, ECX, EBX
        ; Внутри внешнего прямоугольника? (со знаком)
        cmp     edi, eax
        jl      .miss
        cmp     ebp, edx
        jl      .miss
        add     ecx, eax                ; x1
        add     ebx, edx                ; y1
        cmp     edi, ecx
        jge     .miss
        cmp     ebp, ebx
        jge     .miss
        pop     eax                     ; (номер в порядке — не нужен)
        ; Уголок: последние WM_GRIP точек по обеим осям
..@wm_hit.grip:
        mov     eax, ecx
        sub     eax, WM_GRIP
        cmp     edi, eax
        jl      .not_grip
        mov     eax, ebx
        sub     eax, WM_GRIP
        cmp     ebp, eax
        jl      .not_grip
        mov     ecx, HT_GRIP
        jmp     .found
.not_grip:
        ; Кнопки заголовка: ×, развернуть, свернуть — справа налево
        mov     eax, [esi + win.y]
        add     eax, WM_BORDER + 1
        cmp     ebp, eax
        jl      .not_button
        add     eax, WM_BUTTON
        cmp     ebp, eax
        jge     .not_button
        lea     eax, [ecx - WM_BORDER - WM_BUTTON - 1] ; × (ECX = x1)
        mov     ebx, HT_CLOSE
        call    .button
        je      .found_button
        sub     eax, WM_BUTTON + 2
        mov     ebx, HT_MAX
        call    .button
        je      .found_button
        sub     eax, WM_BUTTON + 2
        mov     ebx, HT_MIN
        call    .button
        je      .found_button
.not_button:
        ; Рабочая область
        mov     eax, [esi + win.x]
        add     eax, WM_BORDER
        cmp     edi, eax
        jl      .border
        add     eax, [esi + win.cw]
        cmp     edi, eax
        jge     .border
        mov     eax, [esi + win.y]
        add     eax, WM_BORDER
        cmp     ebp, eax
        jl      .border
        add     eax, WM_TITLE
        cmp     ebp, eax
        jl      .title
        add     eax, [esi + win.ch]
        cmp     ebp, eax
        jge     .border
        mov     ecx, HT_CLIENT
        jmp     .found
.found_button:
        mov     ecx, ebx
        jmp     .found
.title:
        mov     ecx, HT_TITLE
        jmp     .found
.border:
        mov     ecx, HT_BORDER
        jmp     .found
.miss:
        pop     ecx
        jmp     .next
.none:
        xor     esi, esi
        mov     ecx, HT_NONE
.found:
        mov     eax, edi
        mov     edx, ebp
        pop     ebp
        pop     edi
        pop     ebx
        ret
; .button: EAX = левый край кнопки. ZF = 1 — EDI в [EAX, EAX + WM_BUTTON)
.button:
        cmp     edi, eax
        jl      .button_no
        push    eax
        add     eax, WM_BUTTON
        cmp     edi, eax
        pop     eax
        jge     .button_no
        cmp     eax, eax                ; ZF = 1
        ret
.button_no:
        or      esp, esp                ; ZF = 0
        ret

; ============================================================================
;  Грязные прямоугольники и композиция
; ============================================================================

; ----------------------------------------------------------------------------
;  wm_dirty — пометить прямоугольник экрана
;  Вход: EAX = x, EDX = y, ECX = ширина, ESI = высота (со знаком)
;  Подрезается до экрана; x0 и x1 — до границ байта плоскости (по 8 точек).
;  Пересекающийся или касающийся прямоугольник из списка — объединяется;
;  список полон — всё объединяется в один.
; ----------------------------------------------------------------------------
wm_dirty:
        pushad
        add     ecx, eax                ; x1, y1
        add     esi, edx
        test    eax, eax
        jns     .a
        xor     eax, eax
.a:
        test    edx, edx
        jns     .b
        xor     edx, edx
.b:
        cmp     ecx, GFX_WIDTH
        jle     .c
        mov     ecx, GFX_WIDTH
.c:
        cmp     esi, GFX_HEIGHT
        jle     .d
        mov     esi, GFX_HEIGHT
.d:
        cmp     eax, ecx
        jge     .done
        cmp     edx, esi
        jge     .done
        and     eax, ~7
        add     ecx, 7
        and     ecx, ~7
        ; Объединить с пересекающимся?
        xor     ebx, ebx
.merge:
        cmp     ebx, [wm_dirty_count]
        jae     .add
        mov     edi, ebx                ; 16 байт на прямоугольник
        shl     edi, 4
        add     edi, wm_dirty_list
        cmp     eax, [edi + 8]          ; x0 > x1' — не касается
        jg      .next
        cmp     ecx, [edi]
        jl      .next
        cmp     edx, [edi + 12]
        jg      .next
        cmp     esi, [edi + 4]
        jl      .next
        call    .union
        jmp     .done
.next:
        inc     ebx
        jmp     .merge
.add:
        cmp     dword [wm_dirty_count], WM_DIRTY_MAX
        jb      .room
        xor     ebx, ebx                ; полон: объединить всё в первый
        mov     edi, wm_dirty_list
        call    .union
.all:
        inc     ebx
        cmp     ebx, WM_DIRTY_MAX
        jae     .collapsed
        mov     ebp, ebx
        shl     ebp, 4
        mov     eax, [wm_dirty_list + ebp]
        mov     edx, [wm_dirty_list + ebp + 4]
        mov     ecx, [wm_dirty_list + ebp + 8]
        mov     esi, [wm_dirty_list + ebp + 12]
        call    .union
        jmp     .all
.collapsed:
        mov     dword [wm_dirty_count], 1
        jmp     .done
.room:
        mov     ebx, [wm_dirty_count]
        shl     ebx, 4
        mov     [wm_dirty_list + ebx], eax
        mov     [wm_dirty_list + ebx + 4], edx
        mov     [wm_dirty_list + ebx + 8], ecx
        mov     [wm_dirty_list + ebx + 12], esi
        inc     dword [wm_dirty_count]
.done:
        popad
        ret
; .union: [EDI] ∪= (EAX, EDX, ECX, ESI) — x0, y0, x1, y1
.union:
        cmp     eax, [edi]
        jge     .u1
        mov     [edi], eax
.u1:
        cmp     edx, [edi + 4]
        jge     .u2
        mov     [edi + 4], edx
.u2:
        cmp     ecx, [edi + 8]
        jle     .u3
        mov     [edi + 8], ecx
.u3:
        cmp     esi, [edi + 12]
        jle     .u4
        mov     [edi + 12], esi
.u4:
        ret

wm_dirty_all:
        pushad
        xor     eax, eax
        xor     edx, edx
        mov     ecx, GFX_WIDTH
        mov     esi, GFX_HEIGHT
        call    wm_dirty
        popad
        ret

; wm_dirty_window: ESI -> win — весь внешний прямоугольник
wm_dirty_window:
        pushad
        call    wm_outer
        mov     esi, ebx
        call    wm_dirty
        popad
        ret

; wm_dirty_client: EDI -> win; EAX, EDX, ECX, ESI — прямоугольник в
; рабочей области (подрезается по ней) -> на экран
wm_dirty_client:
        pushad
        add     ecx, eax
        add     esi, edx
        test    eax, eax
        jns     .a
        xor     eax, eax
.a:
        test    edx, edx
        jns     .b
        xor     edx, edx
.b:
        cmp     ecx, [edi + win.cw]
        jle     .c
        mov     ecx, [edi + win.cw]
.c:
        cmp     esi, [edi + win.ch]
        jle     .d
        mov     esi, [edi + win.ch]
.d:
        sub     ecx, eax
        jle     .done
        sub     esi, edx
        jle     .done
        add     eax, [edi + win.x]
        add     eax, WM_BORDER
        add     edx, [edi + win.y]
        add     edx, WM_BORDER + WM_TITLE
        call    wm_dirty
.done:
        popad
        ret

; ----------------------------------------------------------------------------
;  wm_flush — собрать и вывести все грязные прямоугольники
; ----------------------------------------------------------------------------
wm_flush:
        pushad
        cmp     byte [wm_active], 0
        je      .done
        cmp     dword [wm_dirty_count], 0
        je      .done
        xor     ebx, ebx
.next:
        cmp     ebx, [wm_dirty_count]
        jae     .count
        mov     ebp, ebx
        shl     ebp, 4
        mov     eax, [wm_dirty_list + ebp]
        mov     edx, [wm_dirty_list + ebp + 4]
        mov     ecx, [wm_dirty_list + ebp + 8]
        mov     esi, [wm_dirty_list + ebp + 12]
        call    wm_compose
        call    wm_blit
        inc     ebx
        jmp     .next
.count:
        inc     dword [wm_frames]       ; кадр — проход, где что-то менялось
.clear:
        mov     dword [wm_dirty_count], 0
.done:
        popad
        ret

; ----------------------------------------------------------------------------
;  wm_compose — собрать прямоугольник экрана в буфере экрана
;  Вход: EAX = x0, EDX = y0, ECX = x1, ESI = y1
;  Фон, окна снизу вверх, контур изменения размера, указатель.
; ----------------------------------------------------------------------------
wm_compose:
        pushad
        mov     ebp, wm_screen
        call    cv_set_clip
        ; Рабочий стол
        xor     eax, eax
        xor     edx, edx
        mov     ecx, GFX_WIDTH
        mov     esi, GFX_HEIGHT
        mov     bl, WM_DESKTOP
        call    cv_fill
        mov     eax, 8
        mov     edx, WM_DESK_H - 16
        mov     esi, str_wm_desktop
        mov     bh, 15
        mov     cl, CV_TRANSPARENT
        call    cv_ptext
        ; Окна
        xor     edi, edi
.window:
        cmp     edi, [wm_zcount]
        jae     .overlay
        mov     eax, [wm_z + edi * 4]
        mov     esi, [wm_windows + eax * 4]
        test    dword [esi + win.flags], WF_MIN
        jnz     .skip_window
        call    wm_draw_window
.skip_window:
        inc     edi
        jmp     .window
.overlay:
        call    wm_draw_taskbar
        cmp     byte [wm_menu_open], 0
        je      .outline
        call    wm_draw_menu
.outline:
        cmp     dword [wm_drag], DRAG_RESIZE
        jne     .cursor
        mov     eax, [wm_rx]
        mov     edx, [wm_ry]
        mov     ecx, [wm_rw]
        mov     esi, [wm_rh]
        mov     bl, 0
        call    cv_frame
        inc     eax
        inc     edx
        sub     ecx, 2
        sub     esi, 2
        mov     bl, 15
        call    cv_frame
.cursor:
        mov     eax, [wm_cur_x]
        mov     edx, [wm_cur_y]
        mov     esi, cursor_shape
        mov     ecx, CURSOR_HEIGHT
        xor     edi, edi
        mov     bl, 0
        call    cv_mask                 ; чёрный контур
        mov     edi, 2
        mov     bl, 15
        call    cv_mask                 ; белая заливка
        popad
        ret

; wm_draw_window: ESI -> win — рамка, заголовок, рабочая область (в холст
; экрана, EBP = wm_screen). Вид — как у Windows 98 (шаг 22)
wm_draw_window:
        pushad
..@wm_draw_window.popup:
        test    dword [esi + win.flags], WF_POPUP
        jz      .framed
        call    wm_client_screen        ; всплывающее — только буфер (шаг 25)
        mov     ecx, [esi + win.cw]
        mov     ebx, ecx
        mov     edi, [esi + win.buf]
        mov     esi, [esi + win.ch]
        call    cv_blit
        popad
        ret
.framed:
        call    wm_outer                ; EAX, EDX, ECX, EBX
        mov     esi, ebx
        mov     bl, WM_FRAME
        call    cv_fill                 ; всё окно — серое
..@wm_draw_window.frame:
        mov     bl, CV_BEVEL_WINDOW     ; рамка: светлая и белая сверху-слева,
        call    cv_bevel                ; чёрная и тёмно-серая снизу-справа
        mov     esi, [esp + 4]          ; ESI -> win (из кадра PUSHAD)
        ; Заголовок
        mov     eax, [esi + win.x]
        add     eax, WM_BORDER
        mov     edx, [esi + win.y]
        add     edx, WM_BORDER
        mov     ecx, [esi + win.cw]
        mov     bl, WM_INACTIVE
        mov     bh, WM_INACTIVE_TEXT
        mov     edi, [esi + win.slot]
        cmp     edi, [wm_focus]
        jne     .title_color
        mov     bl, WM_ACTIVE
        mov     bh, 15
.title_color:
        push    esi
        mov     esi, WM_TITLE
        call    cv_fill
        pop     esi
        push    esi
        add     eax, 5                  ; заголовок — пропорциональным
        add     edx, WM_TEXT_Y          ; шрифтом (шаг 21), полужирным
        lea     esi, [esi + win.title]
        mov     cl, CV_TRANSPARENT
        call    wm_bold_text
        pop     esi
        ; Кнопки: ×, развернуть, свернуть (справа налево)
..@wm_draw_window.buttons:
        mov     eax, [esi + win.x]
        add     eax, [esi + win.cw]
        add     eax, WM_BORDER - WM_BUTTON - 1
        mov     edx, [esi + win.y]
        add     edx, WM_BORDER + 2
        mov     ebx, HT_CLOSE
        call    wm_draw_button
        sub     eax, WM_BUTTON + 2
        mov     ebx, HT_MAX
        call    wm_draw_button
        sub     eax, WM_BUTTON + 2
        mov     ebx, HT_MIN
        call    wm_draw_button
        ; Рабочая область — буфер окна
        mov     eax, [esi + win.x]
        add     eax, WM_BORDER
        mov     edx, [esi + win.y]
        add     edx, WM_BORDER + WM_TITLE
        mov     ecx, [esi + win.cw]
        mov     ebx, ecx
        mov     edi, [esi + win.buf]
        push    esi
        mov     esi, [esi + win.ch]
        call    cv_blit
        pop     esi
        ; Уголок: три пары диагоналей у правого нижнего угла — белая и
        ; тёмно-серая рядом, «рёбра» (как у Windows 98)
        call    wm_outer
        add     eax, ecx
        add     edx, ebx
        push    eax                     ; [esp + 4] = x1, [esp] = y1
        push    edx
        mov     edi, 4
.grip:
        mov     eax, [esp + 4]
        sub     eax, 3
        mov     ecx, eax
        sub     eax, edi                ; (x1 − 3 − k, y1 − 3) —
        mov     edx, [esp]              ; (x1 − 3, y1 − 3 − k)
        sub     edx, 3
        mov     esi, edx
        sub     esi, edi
        mov     bl, 8
        call    cv_line
        dec     eax                     ; рядом, на точку выше-левее — белая
        dec     esi
        mov     bl, 15
        call    cv_line
        add     edi, 4
        cmp     edi, 12
        jbe     .grip
        add     esp, 8
        popad
        ret

; ----------------------------------------------------------------------------
;  wm_draw_button — кнопка заголовка (шаг 22)
;  Вход: ESI -> win, EAX, EDX — левый верхний угол, EBX = HT_CLOSE, HT_MAX
;        или HT_MIN. Кнопка WM_BUTTON × WM_BUTTON_H: серая, выпуклая; пока
;  её держат нажатой и указатель над ней — вдавленная, значок на точку
;  правее и ниже.
; ----------------------------------------------------------------------------
wm_draw_button:
        pushad
        mov     ebp, wm_screen
        mov     edi, ebx                ; EDI = какая кнопка
        push    esi
        mov     ecx, WM_BUTTON
        mov     esi, WM_BUTTON_H
        mov     bl, WM_FRAME
        call    cv_fill
        pop     esi
        push    esi
        mov     ebx, edi
        call    wm_btn_pressed          ; ZF = 1 — нажата
        mov     bl, CV_BEVEL_RAISED
        jne     .bevel
..@wm_draw_button.pressed:
        mov     bl, CV_BEVEL_PRESSED
.bevel:
        mov     esi, WM_BUTTON_H
        call    cv_bevel
        pop     esi
        cmp     bl, CV_BEVEL_PRESSED    ; нажата — значок на точку правее
        jne     .glyph                  ; и ниже
        inc     eax
        inc     edx
.glyph:
        mov     bl, 0                   ; значки — чёрные
        cmp     edi, HT_CLOSE
        je      .close
        cmp     edi, HT_MIN
        je      .min
        test    dword [esi + win.flags], WF_MAX
        jnz     .restore
..@wm_draw_button.glyphs:
        ; □ развернуть: рамка 9 × 9, верх толщиной 2
        add     eax, 3
        add     edx, 2
        mov     ecx, 9
        mov     esi, 9
        call    cv_frame
        mov     esi, 2
        call    cv_fill
        jmp     .done
.restore:
        ; ❐ вернуть: две рамки 6 × 6 — задняя правее-выше, передняя поверх
        add     eax, 5
        add     edx, 1
        mov     ecx, 6
        mov     esi, 6
        call    cv_frame
        mov     esi, 2
        call    cv_fill
        sub     eax, 3
        add     edx, 3
        mov     esi, 6
        mov     bl, WM_FRAME
        call    cv_fill
        mov     bl, 0
        call    cv_frame
        mov     esi, 2
        call    cv_fill
        jmp     .done
.min:
        ; _ свернуть: черта 6 × 2 внизу
        add     eax, 4
        add     edx, 9
        mov     ecx, 6
        mov     esi, 2
        call    cv_fill
        jmp     .done
.close:
        ; × закрыть: две диагонали 7 × 7, каждая толщиной 2
        add     eax, 4
        add     edx, 3
        lea     ecx, [eax + 6]
        lea     esi, [edx + 6]
        call    cv_line                 ; \
        inc     eax
        inc     ecx
        call    cv_line
        dec     eax
        dec     ecx
        xchg    edx, esi
        call    cv_line                 ; /
        inc     eax
        inc     ecx
        call    cv_line
.done:
        popad
        ret

; wm_btn_pressed: ESI -> win, EBX = HT_CLOSE/HT_MAX/HT_MIN -> ZF = 1, если
; эту кнопку держат нажатой и указатель над ней (вид «вдавлена»)
wm_btn_pressed:
        push    eax
        push    ecx
        push    edx
        push    esi
        cmp     dword [wm_drag], DRAG_BUTTON
        jne     .no
        mov     eax, [esi + win.slot]
        cmp     eax, [wm_drag_slot]
        jne     .no
        cmp     ebx, [wm_drag_part]
        jne     .no
        mov     eax, [wm_cur_x]
        mov     edx, [wm_cur_y]
        push    esi
        call    wm_hit
        mov     eax, esi
        pop     esi
        cmp     eax, esi
        jne     .no
        cmp     ecx, ebx                ; ZF
        jmp     .ret
.no:
        or      esp, esp                ; ZF = 0
.ret:
        pop     esi
        pop     edx
        pop     ecx
        pop     eax
        ret

; wm_bold_text: «полужирная» строка — пропорциональный шрифт дважды, со
; сдвигом на точку вправо. Вход — как у cv_ptext (EBP, EAX, EDX, ESI, BH, CL)
wm_bold_text:
        call    cv_ptext
        push    eax
        push    ecx
        inc     eax
        mov     cl, CV_TRANSPARENT
        call    cv_ptext
        pop     ecx
        pop     eax
        ret

; ----------------------------------------------------------------------------
;  wm_blit — прямоугольник буфера экрана -> в 4 плоскости VGA
;  Вход: EAX = x0, EDX = y0, ECX = x1, ESI = y1 (x0, x1 кратны 8)
;  Для каждой строки: 8 точек (байтов буфера) -> по биту в 4 байта
;  плоскостей; затем каждая плоскость пишется отдельно (SEQ Map Mask),
;  Set/Reset выключен, маска FFh — байт ложится в плоскость как есть.
; ----------------------------------------------------------------------------
wm_blit:
        pushad
        call    gfx_end
        shr     eax, 3                  ; столбцы байтов
        shr     ecx, 3
        sub     ecx, eax                ; ECX = байт в строке
        jle     .done
        mov     [wm_blit_bx], eax
        mov     [wm_blit_n], ecx
        mov     [wm_blit_y1], esi
.row:
        ; --- Строка: точки -> 4 строки плоскостей ---
        mov     esi, edx
        imul    esi, GFX_WIDTH
        mov     eax, [wm_blit_bx]
        lea     esi, [esi + eax * 8]
        add     esi, [wm_screen_buf]    ; ESI -> первая точка
        xor     edi, edi                ; номер байта в строке
.byte:
        mov     ecx, 8
.pixel:
        lodsb                           ; цвет: биты 0..3 — плоскости 0..3
        shr     al, 1
        rcl     bl, 1                   ; плоскость 0
        shr     al, 1
        rcl     bh, 1                   ; 1
        shr     al, 1
        rcl     ah, 1                   ; 2  (AH живёт, пока AL сдвигается)
        shr     al, 1
        rcl     ebp, 1                  ; 3
        loop    .pixel
        mov     [wm_planes + edi], bl
        mov     [wm_planes + GFX_STRIDE + edi], bh
        mov     [wm_planes + 2 * GFX_STRIDE + edi], ah
        mov     eax, ebp
        mov     [wm_planes + 3 * GFX_STRIDE + edi], al
        inc     edi
        cmp     edi, [wm_blit_n]
        jb      .byte
        ; --- 4 плоскости ---
        push    edx
        mov     edi, edx
        imul    edi, GFX_STRIDE
        add     edi, [wm_blit_bx]
        add     edi, GFX_VRAM           ; EDI -> байт видеопамяти
        mov     ebx, 1                  ; маска плоскости
        mov     esi, wm_planes
.plane:
        SEQ_OUT SEQ_MAP_MASK, bl
        push    esi
        push    edi
        mov     ecx, [wm_blit_n]
        rep     movsb
        pop     edi
        pop     esi
        add     esi, GFX_STRIDE
        shl     ebx, 1
        cmp     ebx, 0x10
        jb      .plane
        pop     edx
        inc     edx
        cmp     edx, [wm_blit_y1]
        jb      .row
        SEQ_OUT SEQ_MAP_MASK, 0x0F
.done:
        popad
        ret

; ============================================================================
;  Мышь и клавиатура
; ============================================================================

; ----------------------------------------------------------------------------
;  wm_mouse — событие мыши
;  Вход: ESI -> mouse_event
; ----------------------------------------------------------------------------
wm_mouse:
        pushad
        mov     ebp, esi
        ; Указатель: старое и новое место — грязные
        mov     eax, [wm_cur_x]
        mov     edx, [wm_cur_y]
        call    wm_dirty_cursor
        movzx   eax, word [ebp + mouse_event.x]
        movzx   edx, word [ebp + mouse_event.y]
        cmp     eax, [wm_cur_x]         ; сдвинулся ли указатель (только колесо —
        setne   cl                      ; не движение: WE_MOUSE_MOVE не нужен)
        cmp     edx, [wm_cur_y]
        setne   ch
        or      cl, ch
        mov     [wm_moved], cl
        mov     [wm_cur_x], eax
        mov     [wm_cur_y], edx
        call    wm_dirty_cursor
        movzx   ebx, byte [ebp + mouse_event.buttons]
        mov     [wm_buttons], ebx
        movzx   edi, byte [ebp + mouse_event.changed]
        mov     [wm_changed], edi
        movsx   ecx, byte [ebp + mouse_event.wheel]
        mov     [wm_wheel], ecx
..@wm_mouse.hover:
        cmp     dword [wm_drag], DRAG_NONE ; указатель над другим окном? —
        jne     .drag_mode              ; WE_MOUSE_LEAVE / WE_MOUSE_ENTER
        call    wm_update_hover         ; (пока что-то тащим — не следим)
.drag_mode:
..@wm_mouse.drag_mode:
        mov     ecx, [wm_drag]
        jmp     [.modes + ecx * 4]

; --- Ничего не тащим ---
.none:
        mov     ecx, edi
        and     ecx, ebx                ; нажатые сейчас кнопки
        jnz     .press
..@wm_mouse.menu_hover:
        cmp     byte [wm_menu_open], 0  ; меню открыто — подсветка пункта
        je      .move_over
        call    wm_menu_hover
        jmp     .done
.move_over:
        cmp     byte [wm_moved], 0      ; не сдвинулся — не движение
        je      .done
        call    wm_hit                  ; просто движение: окну под указателем
        cmp     ecx, HT_CLIENT
        jne     .done
        mov     eax, WE_MOUSE_MOVE
        call    wm_post_mouse
        jmp     .done
.press:
..@wm_mouse.popup_end:
        call    wm_popup_end            ; щелчок мимо всплывающих — хозяевам
        cmp     byte [wm_menu_open], 0  ; меню «Пуск» открыто — щелчок ему
        je      .no_menu
..@wm_mouse.menu:
        call    wm_menu_click
        jmp     .done
.no_menu:
        cmp     edx, WM_DESK_H          ; панель задач
        jl      .windows
..@wm_mouse.taskbar:
        call    wm_taskbar_click
        jmp     .done
.windows:
        call    wm_hit
        test    esi, esi
        jz      .done                   ; рабочий стол
        test    dword [esi + win.flags], WF_POPUP
        jnz     .no_raise               ; всплывающее: фокус — у хозяина
        call    wm_raise
.no_raise:
        mov     eax, [esi + win.slot]
        mov     [wm_drag_slot], eax
..@wm_mouse.part:
        cmp     ecx, HT_TITLE
        je      .start_move
        cmp     ecx, HT_CLOSE
        je      .start_button
        cmp     ecx, HT_MIN
        je      .start_button
        cmp     ecx, HT_MAX
        je      .start_button
        cmp     ecx, HT_GRIP
        je      .start_resize
        cmp     ecx, HT_CLIENT
        jne     .done
        mov     dword [wm_drag], DRAG_CLIENT
        mov     eax, WE_MOUSE_DOWN
        call    wm_post_mouse
        jmp     .done
.start_move:
        mov     eax, [wm_cur_x]
        sub     eax, [esi + win.x]
        mov     [wm_drag_dx], eax
        mov     eax, [wm_cur_y]
        sub     eax, [esi + win.y]
        mov     [wm_drag_dy], eax
        mov     dword [wm_drag], DRAG_MOVE
        jmp     .done
.start_button:
        mov     [wm_drag_part], ecx
        mov     dword [wm_drag], DRAG_BUTTON
        call    wm_dirty_window         ; кнопка — вдавленной
        jmp     .done
.start_resize:
        call    wm_outer
        mov     [wm_rx], eax
        mov     [wm_ry], edx
        mov     [wm_rw], ecx
        mov     [wm_rh], ebx
        sub     ecx, [wm_cur_x]         ; где в уголке взялись
        add     ecx, eax
        mov     [wm_drag_dx], ecx
        sub     ebx, [wm_cur_y]
        add     ebx, edx
        mov     [wm_drag_dy], ebx
        mov     dword [wm_drag], DRAG_RESIZE
        call    wm_dirty_outline
        jmp     .done

; --- Тащим окно за заголовок ---
.move:
        call    .drag_win
        test    dword [wm_buttons], MP_LEFT | MP_RIGHT | MP_MIDDLE
        jz      .release
        call    wm_dirty_window         ; старое место
        mov     eax, [wm_cur_x]
        sub     eax, [wm_drag_dx]
        mov     [esi + win.x], eax
        mov     eax, [wm_cur_y]
        sub     eax, [wm_drag_dy]
        cmp     eax, 0                  ; заголовок не уводим ни за верх,
        jge     .move_low               ; ни под панель задач
        xor     eax, eax
.move_low:
        cmp     eax, WM_DESK_H - WM_BORDER - WM_TITLE
        jle     .move_y
        mov     eax, WM_DESK_H - WM_BORDER - WM_TITLE
.move_y:
        mov     [esi + win.y], eax
        call    wm_dirty_window         ; новое
        jmp     .done

; --- Тянем уголок: меняется только контур; размер — при отпускании ---
.resize:
        call    .drag_win
        call    wm_dirty_outline
        mov     eax, [wm_cur_x]
        add     eax, [wm_drag_dx]
        sub     eax, [wm_rx]
        mov     [wm_rw], eax
        mov     eax, [wm_cur_y]
        add     eax, [wm_drag_dy]
        sub     eax, [wm_ry]
        mov     [wm_rh], eax
        call    wm_dirty_outline
        test    dword [wm_buttons], MP_LEFT | MP_RIGHT | MP_MIDDLE
        jnz     .done
        mov     ecx, [wm_rw]
        sub     ecx, 2 * WM_BORDER
        mov     edx, [wm_rh]
        sub     edx, 2 * WM_BORDER + WM_TITLE
        mov     dword [wm_drag], DRAG_NONE
        call    wm_resize
        jmp     .done

; --- Нажали кнопку заголовка: действие, если отпустили над ней же ---
.close:
        call    .drag_win               ; кнопка вдавлена, пока указатель над
        call    wm_dirty_window         ; ней: перерисовать (шаг 22)
        test    dword [wm_buttons], MP_LEFT | MP_RIGHT | MP_MIDDLE
        jnz     .done
        mov     dword [wm_drag], DRAG_NONE
        call    .drag_win
        push    esi
        mov     eax, [wm_cur_x]
        mov     edx, [wm_cur_y]
        call    wm_hit
        mov     eax, esi
        pop     esi
        cmp     eax, esi
        jne     .done
        cmp     ecx, [wm_drag_part]
        jne     .done                   ; увели на другую — ничего
        cmp     ecx, HT_MIN
        je      .do_min
        cmp     ecx, HT_MAX
        je      .do_max
        mov     eax, WE_CLOSE           ; × — программа решает сама
        xor     ecx, ecx
        xor     edx, edx
        xor     ebx, ebx
        call    wm_post
        jmp     .done
.do_min:
        call    wm_minimize
        jmp     .done
.do_max:
        call    wm_toggle_max
        jmp     .done

; --- Кнопка нажата в рабочей области: все события — этому окну ---
.client:
        call    .drag_win
        mov     eax, WE_MOUSE_MOVE
        test    edi, edi
        jnz     .client_button
        cmp     byte [wm_moved], 0      ; ни кнопок, ни движения (колесо)
        jne     .client_post
        jmp     .done
.client_button:
        mov     eax, WE_MOUSE_DOWN      ; изменились кнопки: нажали ещё одну
        test    edi, [wm_buttons]       ; или отпустили
        jnz     .client_post
        mov     eax, WE_MOUSE_UP
.client_post:
        call    wm_post_mouse
        test    dword [wm_buttons], MP_LEFT | MP_RIGHT | MP_MIDDLE
        jnz     .done
.release:
        mov     dword [wm_drag], DRAG_NONE
.done:
..@wm_mouse.wheel:
        cmp     dword [wm_wheel], 0     ; колесо — окну под указателем
        je      .no_wheel               ; (с захватом — захватившему)
        call    wm_wheel_target
        test    esi, esi
        jz      .no_wheel
        mov     eax, WE_WHEEL
        call    wm_post_mouse
.no_wheel:
        cmp     dword [wm_drag], DRAG_NONE ; кнопку отпустили — указатель,
        jne     .exit                   ; может быть, уже над другим окном
        call    wm_update_hover
.exit:
        popad
        ret
; .drag_win: ESI -> окно, которое тащим (wm_drag_slot)
.drag_win:
        mov     eax, [wm_drag_slot]
        mov     esi, [wm_windows + eax * 4]
        ret
        align   4
.modes: dd      .none, .move, .resize, .close, .client

; ============================================================================
;  Свернуть, развернуть (шаг 19)
; ============================================================================

; wm_minimize: ESI -> win — свернуть: на экране только кнопка на панели
wm_minimize:
        pushad
        call    wm_dirty_window
        or      dword [esi + win.flags], WF_MIN
        call    wm_post_state           ; WE_STATE, затем (если был) WE_BLUR
        mov     eax, [esi + win.slot]
        cmp     eax, [wm_focus]
        jne     .done
        call    wm_focus_top            ; фокус — верхнему видимому
.done:
        call    wm_dirty_taskbar
        popad
        ret

; wm_restore: ESI -> win — развернуть из свёрнутого, наверх, в фокус
wm_restore:
        and     dword [esi + win.flags], ~WF_MIN
        call    wm_post_state           ; WE_STATE, затем WE_FOCUS
        call    wm_raise
        jmp     wm_dirty_taskbar

; ----------------------------------------------------------------------------
;  wm_toggle_max — развернуть на весь рабочий стол или вернуть как было
;  Вход: ESI -> win. Размер меняет wm_resize (программе — WE_RESIZE).
; ----------------------------------------------------------------------------
wm_toggle_max:
        pushad
        call    wm_dirty_window
        test    dword [esi + win.flags], WF_MAX
        jnz     .restore
..@wm_toggle_max.save:
        mov     eax, [esi + win.x]      ; запомнить место и размер
        mov     [esi + win.save_x], eax
        mov     eax, [esi + win.y]
        mov     [esi + win.save_y], eax
        mov     eax, [esi + win.cw]
        mov     [esi + win.save_w], eax
        mov     eax, [esi + win.ch]
        mov     [esi + win.save_h], eax
        mov     dword [esi + win.x], 0
        mov     dword [esi + win.y], 0
        mov     ecx, WM_MAX_W
        mov     edx, WM_MAX_H
..@wm_toggle_max.resize:
        call    wm_resize
        jc      .done
        or      dword [esi + win.flags], WF_MAX
        call    wm_post_state           ; после WE_RESIZE
        jmp     .done
.restore:
        mov     eax, [esi + win.save_x]
        mov     [esi + win.x], eax
        mov     eax, [esi + win.save_y]
        mov     [esi + win.y], eax
        mov     ecx, [esi + win.save_w]
        mov     edx, [esi + win.save_h]
        call    wm_resize
        and     dword [esi + win.flags], ~WF_MAX
        call    wm_post_state
.done:
        call    wm_dirty_window
        popad
        ret

; wm_focus_top: фокус — верхнему несвёрнутому окну (нет такого — никому)
wm_focus_top:
        pushad
        mov     ecx, [wm_zcount]
.next:
        dec     ecx
        js      .nobody
        mov     eax, [wm_z + ecx * 4]
        mov     esi, [wm_windows + eax * 4]
        test    dword [esi + win.flags], WF_MIN
        jnz     .next
        call    wm_set_focus
        jmp     .done
.nobody:
        mov     eax, [wm_focus]         ; у прежнего (свёрнутого) — WE_BLUR
        cmp     eax, -1
        je      .no_old
        mov     esi, [wm_windows + eax * 4]
        test    esi, esi
        jz      .no_old
        mov     eax, WE_BLUR
        call    wm_post_plain
.no_old:
        mov     dword [wm_focus], -1
        call    wm_dirty_taskbar
.done:
        popad
        ret

; ============================================================================
;  Панель задач (шаг 19)
;
;    [Пуск] [окно 1] [окно 2] ...                              [чч:мм]
;
;  Кнопка окна: щелчок по свёрнутому — развернуть; по окну в фокусе —
;  свернуть; по остальным — поднять наверх.
; ============================================================================

wm_dirty_taskbar:
        pushad
        xor     eax, eax
        mov     edx, TB_Y
        mov     ecx, GFX_WIDTH
        mov     esi, WM_TASKBAR
        call    wm_dirty
        popad
        ret

; wm_tb_layout: -> ECX = число окон, EBX = ширина кнопки окна
wm_tb_layout:
        push    eax
        push    edx
        push    esi
        xor     ecx, ecx
        xor     esi, esi
.count:
        mov     eax, [wm_windows + esi * 4]
        test    eax, eax
        jz      .skip
        test    dword [eax + win.flags], WF_POPUP
        jnz     .skip                   ; всплывающих на панели нет
        inc     ecx
.skip:
        inc     esi
        cmp     esi, WM_MAX_WINDOWS
        jb      .count
        mov     ebx, TB_BTN_MAX
        jecxz   .done
        mov     eax, TB_BTN_END - TB_BTN_X
        xor     edx, edx
        div     ecx
        cmp     eax, ebx
        jae     .done
        mov     ebx, eax
.done:
        pop     esi
        pop     edx
        pop     eax
        ret

; ----------------------------------------------------------------------------
;  wm_draw_taskbar — панель задач (в холст экрана)
; ----------------------------------------------------------------------------
wm_draw_taskbar:
        pushad
        xor     eax, eax
        mov     edx, TB_Y
        mov     ecx, GFX_WIDTH
        mov     esi, WM_TASKBAR
        mov     bl, WM_FRAME
        call    cv_fill
..@wm_draw_taskbar.edge:
        inc     edx                     ; кромка: серая, под ней белая
        mov     esi, 1
        mov     bl, 15
        call    cv_fill
        ; Пуск — выпуклая; меню открыто — вдавленная
        mov     eax, 2
        mov     edx, TB_Y + 3
        mov     ecx, TB_START_W
        mov     bl, [wm_menu_open]
        call    wm_tb_button
        movzx   edi, bl                 ; нажата — надпись на точку ниже
        mov     esi, str_wm_start       ; «Start» — посередине, полужирным
        call    pf_width
        neg     eax
        add     eax, TB_START_W - 1
        shr     eax, 1
        add     eax, 2
        add     eax, edi
        mov     edx, TB_Y + 3 + WM_TEXT_Y
        add     edx, edi
        mov     bh, 0
        mov     cl, CV_TRANSPARENT
        call    wm_bold_text
        ; Кнопки окон — по порядку слотов
        call    wm_tb_layout            ; ECX = окон, EBX = ширина
        mov     [wm_tb_w], ebx
        mov     eax, TB_BTN_X
        xor     edi, edi
.window:
        mov     esi, [wm_windows + edi * 4]
        test    esi, esi
        jz      .next
        test    dword [esi + win.flags], WF_POPUP
        jnz     .next
        push    eax
        push    edi
        mov     edx, TB_Y + 3
        mov     ecx, [wm_tb_w]
        sub     ecx, 2
        xor     edi, edi                ; EDI = 1 — окно в фокусе
        mov     ebp, [esi + win.slot]
        cmp     ebp, [wm_focus]
        jne     .btn
        inc     edi
..@wm_draw_taskbar.focused:
.btn:
        mov     ebp, wm_screen
        lea     ebx, [edi + edi]        ; в фокусе — вдавленная, «в клетку»
        call    wm_tb_button
        ; Заголовок, сколько влезет по ширине (иначе — с «..» в конце)
        push    esi
        push    edi
        lea     esi, [esi + win.title]
        mov     edi, wm_tb_text
        mov     ecx, [wm_tb_w]
        sub     ecx, 13
        call    pf_fit
        pop     edi
        pop     esi
        add     eax, 5
        add     eax, edi                ; вдавленная — надпись правее и ниже
        mov     edx, TB_Y + 3 + WM_TEXT_Y
        add     edx, edi
        mov     bh, 0
        test    dword [esi + win.flags], WF_MIN
        jz      .label
        mov     bh, 8                   ; свёрнутое — тёмно-серым
.label:
        mov     cl, CV_TRANSPARENT
        mov     esi, wm_tb_text
        test    edi, edi
        jz      .plain
        call    wm_bold_text            ; в фокусе — полужирным
        jmp     .labeled
.plain:
        call    cv_ptext
.labeled:
        pop     edi
        pop     eax
        add     eax, [wm_tb_w]
.next:
        inc     edi
        cmp     edi, WM_MAX_WINDOWS
        jb      .window
        ; Часы — во вдавленной рамке у правого края
..@wm_draw_taskbar.clock:
        mov     eax, GFX_WIDTH - 2 - TB_CLOCK_W
        mov     edx, TB_Y + 3
        mov     ecx, TB_CLOCK_W
        mov     esi, 18
        mov     bl, CV_BEVEL_THIN
        call    cv_bevel
        movzx   eax, byte [wm_clock_hour]
        movzx   ecx, byte [wm_clock_minute]
        KSPRINTF wm_tb_text, `%02u:%02u`, eax, ecx
        mov     esi, wm_tb_text         ; посередине рамки
        call    pf_width
        neg     eax
        add     eax, TB_CLOCK_W
        shr     eax, 1
        add     eax, GFX_WIDTH - 2 - TB_CLOCK_W
        mov     edx, TB_Y + 3 + WM_TEXT_Y
        mov     bh, 0
        mov     cl, CV_TRANSPARENT
        call    cv_ptext
        popad
        ret

; wm_tb_button: кнопка панели задач. EAX = x, EDX = y, ECX = ширина
; (высота — 18), BL = 0 — выпуклая, 1 — вдавленная, 2 — вдавленная, поле
; «в клетку» из белого и серого (так Windows 98 рисует окно в фокусе)
wm_tb_button:
        pushad
        mov     esi, 18
        mov     bh, bl
        cmp     bh, 2
        jne     .face
        mov     bl, 15
        mov     bh, WM_FRAME
        call    cv_dither
        mov     bh, 2
        jmp     .edge
.face:
        mov     bl, WM_FRAME
        call    cv_fill
.edge:
        mov     bl, CV_BEVEL_RAISED
        test    bh, bh
        jz      .bevel
        mov     bl, CV_BEVEL_PRESSED
.bevel:
        call    cv_bevel
        popad
        ret

; ----------------------------------------------------------------------------
;  wm_taskbar_click — нажатие на панели задач (EAX = x, EDX = y)
; ----------------------------------------------------------------------------
wm_taskbar_click:
        pushad
        cmp     eax, 2 + TB_START_W
        jae     .windows
..@wm_taskbar_click.open_menu:
        mov     byte [wm_menu_open], 1  ; Пуск — открыть меню
        mov     dword [wm_menu_hot], -1
        call    wm_dirty_menu
        call    wm_dirty_taskbar
        jmp     .done
.windows:
        sub     eax, TB_BTN_X
        jb      .done
        call    wm_tb_layout            ; EBX = ширина кнопки
        xor     edx, edx
        div     ebx                     ; EAX = номер кнопки
        mov     ecx, eax
        xor     edi, edi
.find:
        mov     esi, [wm_windows + edi * 4]
        test    esi, esi
        jz      .next
        test    dword [esi + win.flags], WF_POPUP
        jnz     .next
        dec     ecx
        js      .found
.next:
        inc     edi
        cmp     edi, WM_MAX_WINDOWS
        jb      .find
        jmp     .done
.found:
        test    dword [esi + win.flags], WF_MIN
        jz      .shown
..@wm_taskbar_click.restore:
        call    wm_restore
        jmp     .done
.shown:
        mov     eax, [esi + win.slot]
        cmp     eax, [wm_focus]
        jne     .raise
..@wm_taskbar_click.minimize:
        call    wm_minimize             ; в фокусе — свернуть
        jmp     .done
.raise:
        call    wm_raise
.done:
        popad
        ret

; wm_clock_tick: раз в секунду — часы CMOS; минута сменилась — панель грязная
wm_clock_tick:
        pushad
        mov     eax, [timer_ticks]
        sub     eax, [wm_clock_last]
        cmp     eax, 100
        jb      .done
        mov     eax, [timer_ticks]
        mov     [wm_clock_last], eax
        call    rtc_read
        mov     al, [rtc_now_minute]
        cmp     al, [wm_clock_minute]
        je      .done
        mov     [wm_clock_minute], al
        mov     al, [rtc_now_hour]
        mov     [wm_clock_hour], al
        call    wm_dirty_taskbar
.done:
        popad
        ret

; ============================================================================
;  Меню «Пуск» (шаг 19)
;
;  Пункты — из файла /MENU.TXT, строки «Подпись=программа» (программа —
;  как для run: имя из /BIN или путь). Нет файла — пункты по умолчанию.
;  Последний пункт — выход из оконной системы.
; ============================================================================

; wm_menu_load: прочитать /MENU.TXT (или взять пункты по умолчанию)
wm_menu_load:
        pushad
        mov     dword [wm_menu_count], 0
        mov     edi, [cur_proc]         ; fs_lock — если ещё не наш
        xor     ebp, ebp
        cmp     [fs_lock_owner], edi
        je      .locked
        call    fs_lock_acquire
        inc     ebp
.locked:
        mov     esi, str_wm_menu_file
        xor     eax, eax
        call    fs_open
        jc      .no_file
        mov     ebx, eax
        mov     edi, wm_menu_text
        mov     ecx, WM_MENU_FILE_MAX - 1
        call    fs_read                 ; EAX = прочитано
        jnc     .read
        xor     eax, eax
.read:
        mov     byte [wm_menu_text + eax], 0
        xchg    eax, ebx
        call    fs_close
        test    ebp, ebp
        jz      .parse
        call    fs_lock_release
        xor     ebp, ebp
.parse:
        mov     esi, wm_menu_text
        call    wm_menu_parse
        cmp     dword [wm_menu_count], 0
        jne     .done
        jmp     .defaults
.no_file:
        test    ebp, ebp
        jz      .defaults
        call    fs_lock_release
.defaults:
        mov     esi, str_wm_menu_default
        call    wm_menu_parse
.done:
        popad
        ret

; wm_menu_parse: ESI -> текст «Подпись=программа» по строкам -> wm_menu
wm_menu_parse:
        pushad
.line:
        cmp     dword [wm_menu_count], WM_MENU_MAX
        jae     .done
        mov     al, [esi]
        test    al, al
        jz      .done
        cmp     al, 13
        je      .skip_char
        cmp     al, 10
        je      .skip_char
        cmp     al, '#'                 ; комментарий
        je      .skip_line
        ; Подпись — до «=»
        imul    edi, [wm_menu_count], WM_MENU_ENTRY
        add     edi, wm_menu
        mov     ecx, WM_MENU_LABEL - 1
.label:
        lodsb
        cmp     al, '='
        je      .prog
        test    al, al
        jz      .done
        cmp     al, 10
        je      .line                   ; строка без «=» — пропустить
        jecxz   .label
        stosb
        dec     ecx
        jmp     .label
.prog:
        mov     byte [edi], 0
        imul    edi, [wm_menu_count], WM_MENU_ENTRY
        add     edi, wm_menu + WM_MENU_LABEL
        mov     ecx, WM_MENU_PROG - 1
.prog_char:
        lodsb
        test    al, al
        jz      .prog_end0
        cmp     al, 13
        je      .prog_char
        cmp     al, 10
        je      .prog_end
        jecxz   .prog_char
        stosb
        dec     ecx
        jmp     .prog_char
.prog_end0:
        dec     esi
.prog_end:
        mov     byte [edi], 0
        inc     dword [wm_menu_count]
        jmp     .line
.skip_line:
        lodsb
        test    al, al
        jz      .done
        cmp     al, 10
        jne     .skip_line
        jmp     .line
.skip_char:
        inc     esi
        jmp     .line
.done:
        popad
        ret

; wm_menu_rect: -> EAX = x, EDX = y, ECX = ширина, ESI = высота меню
wm_menu_rect:
        mov     esi, [wm_menu_count]
        inc     esi                     ; + «Выход»
        imul    esi, WM_MENU_ITEM
        add     esi, 4
        mov     edx, TB_Y
        sub     edx, esi
        mov     eax, 2
        mov     ecx, WM_MENU_W
        ret

wm_dirty_menu:
        pushad
        call    wm_menu_rect
        call    wm_dirty
        popad
        ret

; wm_draw_menu: меню над кнопкой «Пуск». Рамка — как у окна; слева —
; синяя полоса с надписью «AsmOS» снизу вверх (шаг 22)
wm_draw_menu:
        pushad
        call    wm_menu_rect
        mov     bl, WM_FRAME
        call    cv_fill
        mov     bl, CV_BEVEL_WINDOW
        call    cv_bevel
        add     eax, 2
        add     edx, 2
..@wm_draw_menu.banner:
        push    eax
        push    edx
        sub     esi, 4
        mov     ecx, WM_MENU_BAN
        mov     bl, WM_ACTIVE
        call    cv_fill
        add     eax, (WM_MENU_BAN - PF_HEIGHT) / 2
        lea     edx, [edx + esi - 5]
        mov     esi, str_wm_banner
        mov     bh, 15
        call    cv_ptext_up
        inc     eax                     ; полужирная: ещё раз, на точку правее
        call    cv_ptext_up
        pop     edx
        pop     eax
        add     eax, WM_MENU_BAN
        xor     edi, edi
.item:
        cmp     edi, [wm_menu_count]
        ja      .done
        push    eax
        push    edx
        cmp     edi, [wm_menu_hot]      ; под указателем — синим
        jne     .text
        push    esi
        mov     ecx, WM_MENU_W - 4 - WM_MENU_BAN
        mov     esi, WM_MENU_ITEM
        mov     bl, WM_ACTIVE
        call    cv_fill
        pop     esi
.text:
        imul    esi, edi, WM_MENU_ENTRY
        add     esi, wm_menu
        cmp     edi, [wm_menu_count]
        jne     .label
        mov     esi, str_wm_menu_exit
.label:
        add     eax, 8
        add     edx, WM_TEXT_Y
        mov     bh, 0
        cmp     edi, [wm_menu_hot]
        jne     .color
        mov     bh, 15
.color:
        mov     cl, CV_TRANSPARENT
        call    cv_ptext
        pop     edx
        pop     eax
        add     edx, WM_MENU_ITEM
        inc     edi
        jmp     .item
.done:
        popad
        ret

; wm_menu_item: EAX = x, EDX = y -> ECX = номер пункта (-1 — мимо меню)
wm_menu_item:
        push    eax
        push    ebx
        push    edx
        push    esi
        push    edi
        mov     edi, eax
        mov     ebx, edx                ; y (wm_menu_rect портит ECX)
        call    wm_menu_rect
        cmp     edi, eax
        jl      .miss
        add     eax, WM_MENU_W
        cmp     edi, eax
        jge     .miss
        mov     ecx, ebx
        sub     ecx, edx
        sub     ecx, 2
        js      .miss
        mov     eax, ecx
        xor     edx, edx
        mov     ecx, WM_MENU_ITEM
        div     ecx
        mov     ecx, eax
        cmp     ecx, [wm_menu_count]
        ja      .miss
        jmp     .done
.miss:
        mov     ecx, -1
.done:
        pop     edi
        pop     esi
        pop     edx
        pop     ebx
        pop     eax
        ret

; wm_menu_hover: EAX = x, EDX = y — подсветить пункт под указателем
wm_menu_hover:
        pushad
        call    wm_menu_item
        cmp     ecx, [wm_menu_hot]
        je      .done
        mov     [wm_menu_hot], ecx
        call    wm_dirty_menu
.done:
        popad
        ret

; ----------------------------------------------------------------------------
;  wm_menu_click — нажатие при открытом меню (EAX = x, EDX = y)
;  Пункт — запустить программу (в фоне, ждать не будем) или выйти;
;  мимо меню — просто закрыть его.
; ----------------------------------------------------------------------------
wm_menu_click:
        pushad
        call    wm_menu_item            ; ECX = пункт
        mov     byte [wm_menu_open], 0
        call    wm_dirty_menu
        call    wm_dirty_taskbar
        cmp     ecx, -1
        je      .done
..@wm_menu_click.exit_item:
        cmp     ecx, [wm_menu_count]
        jne     .launch
..@wm_menu_click.exit:
        mov     byte [wm_exit], 1       ; «Выход» — как F12
        jmp     .done
.launch:
        imul    esi, ecx, WM_MENU_ENTRY
        add     esi, wm_menu + WM_MENU_LABEL
        xor     eax, eax                ; путь — от корня
        xor     edx, edx                ; родитель — ядро
        mov     ecx, 1                  ; ждать не будем
        call    proc_spawn
        jnc     .done
        inc     dword [wm_launch_errors]
.done:
        popad
        ret

; ----------------------------------------------------------------------------
;  wm_post_mouse — событие мыши окну
;  Вход: ESI -> win, EAX = тип (WE_MOUSE_*, WE_WHEEL)
;  x, y — указатель в рабочей области. data — по байту (шаг 20):
;    кнопки | число щелчков (DOWN/UP) или шаги колеса (WHEEL) << 8 |
;    модификаторы клавиатуры << 16
; ----------------------------------------------------------------------------
wm_post_mouse:
        pushad
        mov     ecx, [wm_cur_x]
        sub     ecx, [esi + win.x]
        sub     ecx, WM_BORDER
        mov     edx, [wm_cur_y]
        sub     edx, [esi + win.y]
        sub     edx, WM_BORDER + WM_TITLE
        mov     ebx, [wm_buttons]
        cmp     eax, WE_MOUSE_DOWN
        jne     .not_down
        call    wm_click                ; щелчок: первый, двойной, ...
.not_down:
        cmp     eax, WE_MOUSE_DOWN
        je      .clicks
        cmp     eax, WE_MOUSE_UP
        je      .clicks
        cmp     eax, WE_WHEEL
        jne     .mods
..@wm_post_mouse.wheel:
        movzx   edi, byte [wm_wheel]    ; шаги колеса со знаком — байт 1
        jmp     .byte1
.clicks:
        movzx   edi, byte [wm_click_count]
.byte1:
        shl     edi, 8
        or      ebx, edi
.mods:
..@wm_post_mouse.mods:
        push    eax
        call    kbd_modifiers           ; AL = KMOD_*
        movzx   edi, al
        pop     eax
        shl     edi, 16
        or      ebx, edi
        call    wm_post
        popad
        ret

; ----------------------------------------------------------------------------
;  wm_click — посчитать щелчки (шаг 20). Вход: ESI -> win, нажатие кнопки
;  Нажата та же кнопка в том же окне, не позже WM_DCLICK_TICKS после
;  прошлого нажатия и не дальше WM_DCLICK_DIST точек — wm_click_count + 1
;  (двойной, тройной щелчок…), иначе 1. Порог один на всю систему.
; ----------------------------------------------------------------------------
wm_click:
        pushad
        mov     ebx, [wm_changed]       ; какая кнопка нажата сейчас
        and     ebx, [wm_buttons]
        mov     eax, [timer_ticks]
        cmp     ebx, [wm_click_btn]
        jne     .first
        mov     ecx, [esi + win.id]
        cmp     ecx, [wm_click_win]
        jne     .first
..@wm_click.time:
        mov     ecx, eax
        sub     ecx, [wm_click_time]
        cmp     ecx, WM_DCLICK_TICKS
        ja      .first
..@wm_click.dist:
        mov     ecx, [wm_cur_x]         ; |dx| ≤ DIST: dx + DIST в [0, 2·DIST]
        sub     ecx, [wm_click_x]
        add     ecx, WM_DCLICK_DIST
        cmp     ecx, 2 * WM_DCLICK_DIST
        ja      .first
        mov     ecx, [wm_cur_y]
        sub     ecx, [wm_click_y]
        add     ecx, WM_DCLICK_DIST
        cmp     ecx, 2 * WM_DCLICK_DIST
        ja      .first
        cmp     byte [wm_click_count], 255
        je      .save
..@wm_click.again:
        inc     byte [wm_click_count]
        jmp     .save
.first:
        mov     byte [wm_click_count], 1
.save:
        mov     [wm_click_btn], ebx
        mov     ecx, [esi + win.id]
        mov     [wm_click_win], ecx
        mov     [wm_click_time], eax
        mov     ecx, [wm_cur_x]
        mov     [wm_click_x], ecx
        mov     ecx, [wm_cur_y]
        mov     [wm_click_y], ecx
        popad
        ret

; ----------------------------------------------------------------------------
;  wm_update_hover — над рабочей областью какого окна указатель (шаг 20)
;  Сменилось окно — прежнему WE_MOUSE_LEAVE, новому WE_MOUSE_ENTER. Над
;  рамкой, заголовком, панелью, открытым меню — ни над каким.
; ----------------------------------------------------------------------------
wm_update_hover:
        pushad
        mov     ebx, -1                 ; новое окно: слот или -1
        cmp     byte [wm_menu_open], 0
        jne     .have
        mov     eax, [wm_cur_x]
        mov     edx, [wm_cur_y]
        call    wm_hit
        cmp     ecx, HT_CLIENT
        jne     .have
        mov     ebx, [esi + win.slot]
.have:
        mov     eax, [wm_hover]
        cmp     eax, ebx
        je      .done
        mov     [wm_hover], ebx
        cmp     eax, -1
        je      .enter
..@wm_update_hover.leave:
        mov     esi, [wm_windows + eax * 4]
        test    esi, esi
        jz      .enter
        mov     eax, WE_MOUSE_LEAVE
        call    wm_post_mouse
.enter:
        cmp     ebx, -1
        je      .done
..@wm_update_hover.enter:
        mov     esi, [wm_windows + ebx * 4]
        mov     eax, WE_MOUSE_ENTER
        call    wm_post_mouse
.done:
        popad
        ret

; wm_wheel_target: -> ESI -> окно для колеса или 0. С захватом (кнопка
; нажата в рабочей области) — захватившее; иначе окно под указателем, если
; указатель над его рабочей областью
wm_wheel_target:
        push    eax
        push    ecx
        push    edx
        xor     esi, esi
        mov     eax, [wm_drag]
        cmp     eax, DRAG_CLIENT
        je      .captured
        cmp     eax, DRAG_NONE
        jne     .done                   ; тащим окно — колесо никому
        cmp     byte [wm_menu_open], 0
        jne     .done
        mov     eax, [wm_cur_x]
        mov     edx, [wm_cur_y]
        call    wm_hit
        cmp     ecx, HT_CLIENT
        je      .done
        xor     esi, esi
        jmp     .done
.captured:
        mov     eax, [wm_drag_slot]
        mov     esi, [wm_windows + eax * 4]
.done:
        pop     edx
        pop     ecx
        pop     eax
        ret

; wm_dirty_cursor: EAX = x, EDX = y — место указателя
wm_dirty_cursor:
        pushad
        mov     ecx, 16
        mov     esi, CURSOR_HEIGHT
        call    wm_dirty
        popad
        ret

; wm_dirty_outline: контур изменения размера
wm_dirty_outline:
        pushad
        mov     eax, [wm_rx]
        mov     edx, [wm_ry]
        mov     ecx, [wm_rw]
        mov     esi, [wm_rh]
        call    wm_dirty
        popad
        ret

; ----------------------------------------------------------------------------
;  wm_key — событие клавиатуры. Выход: CF = 1 — F12: выйти из оконной системы
;  Вход: EAX = событие. Остальные — окну в фокусе (WE_KEY).
; ----------------------------------------------------------------------------
wm_key:
        pushad
        test    eax, KEV_RELEASED
        jnz     .post
        cmp     ah, KEY_F12
        je      .exit
.post:
        mov     ecx, [wm_focus]
        cmp     ecx, -1
        je      .done
        mov     esi, [wm_windows + ecx * 4]
        test    esi, esi
        jz      .done
        mov     ebx, eax
        mov     eax, WE_KEY
        xor     ecx, ecx
        xor     edx, edx
        call    wm_post
.done:
        popad
        clc
        ret
.exit:
        popad
        stc
        ret

; ----------------------------------------------------------------------------
;  wm_run — цикл оконной системы (процесс 0, команда wm)
;  Выход — по F12.
; ----------------------------------------------------------------------------
wm_run:
        pushad
.loop:
        cli
        call    kbd_poll
        jz      .mouse
        sti
        call    wm_key
        jc      .exit
        jmp     .loop
.mouse:
        mov     edi, wm_mouse_event
        call    mouse_poll
        jc      .idle
        sti
        mov     esi, wm_mouse_event
        call    wm_mouse
..@wm_run.exit_check:
        cmp     byte [wm_exit], 0       ; «Выход» в меню
        jne     .exit
        jmp     .loop
.idle:
        sti
        call    wm_clock_tick
        call    wm_timers_tick          ; таймеры окон (шаг 26)
..@wm_run.flush:
        call    wm_flush                ; события разобраны — на экран
        cli
..@wm_run.sleep:
        mov     eax, mouse_queue        ; до события мыши, но не дольше тика:
        mov     edx, 1                  ; клавиатура и программы будят
        call    sched_sleep             ; не этот канал
        sti
        jmp     .loop
.exit:
        popad
        ret

        section .rodata
str_wm_start    db 'Start', 0
str_wm_banner   db 'AsmOS', 0
str_wm_popup    db 0
str_wm_menu_exit db 'Exit to monitor', 0
str_wm_menu_file db '/MENU.TXT', 0
str_wm_menu_default:
        db      'Terminal=term', 10, 'Clock=clock', 10, 'Paint=wpaint', 10
        db      'Hello=winhello', 10, 'Events=events', 10, 0
str_wm_desktop  db 'AsmOS desktop - programs: Start menu; F12: back to the monitor', 0

        section .bss
        alignb  4
wm_screen       resb canvas_size        ; холст экрана
wm_tmp_canvas   resb canvas_size        ; холст окна (рисование, resize)
wm_screen_buf   resd 1
wm_windows      resd WM_MAX_WINDOWS     ; слот -> win (0 — пусто)
wm_gen          resd WM_MAX_WINDOWS     ; поколения слотов
wm_z            resd WM_MAX_WINDOWS     ; слоты снизу вверх
wm_zcount       resd 1
wm_focus        resd 1                  ; слот или -1
wm_drag         resd 1                  ; DRAG_*
wm_drag_slot    resd 1
wm_new_popup_of resd 1                  ; wm_create: хозяин нового всплывающего
wm_seq          resd 1                  ; следующий номер события (шаг 26)
wm_drag_dx      resd 1
wm_drag_dy      resd 1
wm_rx           resd 1                  ; контур изменения размера
wm_ry           resd 1
wm_rw           resd 1
wm_rh           resd 1
wm_cur_x        resd 1                  ; где нарисован указатель
wm_cur_y        resd 1
wm_buttons      resd 1
wm_new_w        resd 1
wm_new_h        resd 1
wm_draw_win     resd 1
wm_lost_events  resd 1
wm_frames       resd 1
wm_dirty_count  resd 1
wm_dirty_list   resd WM_DIRTY_MAX * 4   ; x0, y0, x1, y1
wm_blit_bx      resd 1
wm_blit_n       resd 1
wm_blit_y1      resd 1
wm_mouse_event  resb mouse_event_size
wm_planes       resb 4 * GFX_STRIDE
wm_drag_part    resd 1                  ; какая кнопка заголовка нажата
wm_tb_w         resd 1                  ; ширина кнопки окна на панели
wm_menu_hot     resd 1                  ; пункт меню под указателем
wm_menu_count   resd 1
wm_clock_last   resd 1
wm_launch_errors resd 1
wm_changed      resd 1                  ; кнопки, изменившиеся в событии мыши
wm_wheel        resd 1                  ; шаги колеса в событии мыши
wm_hover        resd 1                  ; слот окна под указателем или -1
wm_click_btn    resd 1                  ; прошлое нажатие: кнопка, окно,
wm_click_win    resd 1                  ; время, место — для двойного щелчка
wm_click_time   resd 1
wm_click_x      resd 1
wm_click_y      resd 1
wm_menu         resb WM_MENU_MAX * WM_MENU_ENTRY
wm_menu_text    resb WM_MENU_FILE_MAX
wm_tb_text      resb WM_TITLE_LEN + 4    ; + «..» (pf_fit)
wm_active       resb 1
wm_menu_open    resb 1
wm_exit         resb 1                  ; «Выход» из меню
wm_clock_hour   resb 1
wm_clock_minute resb 1
wm_click_count  resb 1                  ; щелчков подряд
wm_moved        resb 1                  ; указатель сдвинулся в этом событии

        section .text
