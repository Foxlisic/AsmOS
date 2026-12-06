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
WM_BUTTON       equ 16                  ; кнопка × — квадрат
WM_GRIP         equ 14                  ; уголок изменения размера
WM_MIN_W        equ 64                  ; рабочая область: от 64 × 16
WM_MIN_H        equ 16
WM_MAX_W        equ GFX_WIDTH - 2 * WM_BORDER
WM_MAX_H        equ GFX_HEIGHT - 2 * WM_BORDER - WM_TITLE
WM_QUEUE        equ 32                  ; событий в очереди окна
WM_TITLE_LEN    equ 32
WM_DIRTY_MAX    equ 16

WM_DESKTOP      equ 3                   ; цвета
WM_FRAME        equ 7
WM_ACTIVE       equ 1
WM_INACTIVE     equ 8
WM_CLIENT_BG    equ 15

; Части окна (wm_hit)
HT_NONE         equ 0
HT_BORDER       equ 1
HT_TITLE        equ 2
HT_CLOSE        equ 3
HT_GRIP         equ 4
HT_CLIENT       equ 5

; Что делает мышь (wm_drag)
DRAG_NONE       equ 0
DRAG_MOVE       equ 1                   ; тащим за заголовок
DRAG_RESIZE     equ 2                   ; тянем уголок (рамка-контур)
DRAG_CLOSE      equ 3                   ; нажали ×, ждём отпускания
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
        mov     ebp, wm_screen
        mov     eax, [wm_screen_buf]
        mov     ecx, GFX_WIDTH
        mov     edx, GFX_HEIGHT
        call    cv_init
        mov     dword [wm_zcount], 0
        mov     dword [wm_focus], -1
        mov     dword [wm_drag], DRAG_NONE
        mov     dword [wm_dirty_count], 0
        mov     eax, [mouse_x]
        mov     [wm_cur_x], eax
        mov     eax, [mouse_y]
        mov     [wm_cur_y], eax
        mov     byte [wm_active], 1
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
        inc     dword [wm_gen + ebp * 4]
        mov     eax, [wm_gen + ebp * 4]
        shl     eax, 8
        or      eax, ebp
        mov     [ebx + win.id], eax
        mov     [esp + 28], eax         ; результат
        mov     [wm_windows + ebp * 4], ebx
        mov     ecx, [wm_zcount]        ; наверх
        mov     [wm_z + ecx * 4], ebp
        inc     dword [wm_zcount]
        mov     esi, ebx
        call    wm_set_focus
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
        mov     dword [wm_windows + ebp * 4], 0
        mov     eax, [esi + win.buf]
        call    kfree
        mov     eax, esi
        call    kfree
        cmp     [wm_focus], ebp         ; фокус — верхнему
        jne     .done
        mov     dword [wm_focus], -1
        mov     ecx, [wm_zcount]
        test    ecx, ecx
        jz      .done
        mov     eax, [wm_z + ecx * 4 - 4]
        mov     esi, [wm_windows + eax * 4]
        call    wm_set_focus
.done:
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
.old_gone:
        pop     esi
.new:
        mov     eax, [esi + win.slot]
        mov     [wm_focus], eax
        call    wm_dirty_window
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
;  Вход: ESI -> win, EDI -> wdraw (в памяти ядра; WD_TEXT/WD_BLIT: ptr уже
;        проверен вызывающим). Выход: CF = 1 — EAX = E_INVAL
;  Рисует в буфер окна и помечает грязным прямоугольник рисунка.
; ----------------------------------------------------------------------------
wm_draw:
        pushad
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
        mov     bl, [edi + wdraw.color]
        and     bl, 15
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
.ops:   dd      .fill, .frame, .line, .pixel, .text, .blit

; ----------------------------------------------------------------------------
;  wm_post — событие в очередь окна, разбудить владельца
;  Вход: ESI -> win, EAX = тип, ECX = x, EDX = y, EBX = данные
;  Движение мыши склеивается с последним непрочитанным движением.
; ----------------------------------------------------------------------------
wm_post:
        pushad
        mov     edi, [esi + win.q_head]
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
        mov     [ebp + wevent.x], cx    ; заменить координаты
        mov     [ebp + wevent.y], dx
        mov     [ebp + wevent.data], ebx
        jmp     .wake
.new:
        lea     ebp, [edi + 1]
        and     ebp, WM_QUEUE - 1
        cmp     ebp, [esi + win.q_tail]
        jne     .room
        inc     dword [wm_lost_events]  ; очередь полна
        jmp     .done
.room:
        mov     [esi + win.q_head], ebp
        shl     edi, 4
        lea     edi, [esi + win.queue + edi]
        mov     [edi + wevent.type], eax
        mov     eax, [esi + win.id]
        mov     [edi + wevent.win], eax
        mov     [edi + wevent.x], cx
        mov     [edi + wevent.y], dx
        mov     [edi + wevent.data], ebx
.wake:
        mov     eax, [esi + win.owner]  ; канал — поле wm_chan владельца
        add     eax, proc.wm_chan
        call    sched_wakeup
.done:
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
.next:
        dec     ecx
        js      .none
        push    ecx
        mov     eax, [wm_z + ecx * 4]
        mov     esi, [wm_windows + eax * 4]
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
        ; Кнопка ×
        mov     eax, ecx
        sub     eax, WM_BORDER + WM_BUTTON + 1
        cmp     edi, eax
        jl      .not_close
        add     eax, WM_BUTTON
        cmp     edi, eax
        jge     .not_close
        mov     eax, [esi + win.y]
        add     eax, WM_BORDER + 1
        cmp     ebp, eax
        jl      .not_close
        add     eax, WM_BUTTON
        cmp     ebp, eax
        jge     .not_close
        mov     ecx, HT_CLOSE
        jmp     .found
.not_close:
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
        mov     edx, GFX_HEIGHT - 20
        mov     esi, str_wm_desktop
        mov     bh, 15
        mov     cl, CV_TRANSPARENT
        call    cv_text
        ; Окна
        xor     edi, edi
.window:
        cmp     edi, [wm_zcount]
        jae     .overlay
        mov     eax, [wm_z + edi * 4]
        mov     esi, [wm_windows + eax * 4]
        call    wm_draw_window
        inc     edi
        jmp     .window
.overlay:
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
; экрана, EBP = wm_screen)
wm_draw_window:
        pushad
        call    wm_outer                ; EAX, EDX, ECX, EBX
        push    ebx
        mov     esi, ebx
        mov     bl, WM_FRAME
        call    cv_fill                 ; всё окно — серое
        mov     bl, 0
        call    cv_frame                ; чёрный контур
        inc     eax
        inc     edx
        sub     ecx, 2
        sub     esi, 2
        mov     bl, 15                  ; светлая кромка сверху и слева —
        push    esi                     ; объём, как у кнопки
        mov     esi, 1
        call    cv_fill
        pop     esi
        push    ecx
        mov     ecx, 1
        call    cv_fill
        pop     ecx
        pop     ebx
        mov     esi, [esp + 4]          ; ESI -> win (из кадра PUSHAD)
        ; Заголовок
        mov     eax, [esi + win.x]
        add     eax, WM_BORDER
        mov     edx, [esi + win.y]
        add     edx, WM_BORDER
        mov     ecx, [esi + win.cw]
        mov     bl, WM_INACTIVE
        mov     edi, [esi + win.slot]
        cmp     edi, [wm_focus]
        jne     .title_color
        mov     bl, WM_ACTIVE
.title_color:
        push    esi
        mov     esi, WM_TITLE
        call    cv_fill
        pop     esi
        push    esi
        add     eax, 4
        inc     edx
        lea     esi, [esi + win.title]
        mov     bh, 15
        mov     cl, CV_TRANSPARENT
        call    cv_text
        pop     esi
        ; Кнопка ×
        mov     eax, [esi + win.x]
        add     eax, [esi + win.cw]
        add     eax, WM_BORDER - WM_BUTTON - 1
        mov     edx, [esi + win.y]
        add     edx, WM_BORDER + 1
        push    esi
        mov     ecx, WM_BUTTON
        mov     esi, WM_BUTTON
        mov     bl, WM_FRAME
        call    cv_fill
        mov     bl, 0
        call    cv_frame
        add     eax, 4
        mov     bl, 'x'
        mov     bh, 0
        mov     cl, CV_TRANSPARENT
        call    cv_char
        pop     esi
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
        ; Уголок: три диагонали у правого нижнего угла
        call    wm_outer
        add     eax, ecx
        add     edx, ebx
        push    eax                     ; [esp + 4] = x1, [esp] = y1
        push    edx
        mov     edi, 4
.grip:
        mov     eax, [esp + 4]
        sub     eax, 2
        mov     ecx, eax
        sub     eax, edi                ; (x1 − 2 − k, y1 − 2) —
        mov     edx, [esp]              ; (x1 − 2, y1 − 2 − k)
        sub     edx, 2
        mov     esi, edx
        sub     esi, edi
        mov     bl, 8
        call    cv_line
        add     edi, 4
        cmp     edi, 12
        jbe     .grip
        add     esp, 8
        popad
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
        mov     [wm_cur_x], eax
        mov     [wm_cur_y], edx
        call    wm_dirty_cursor
        movzx   ebx, byte [ebp + mouse_event.buttons]
        mov     [wm_buttons], ebx
        movzx   edi, byte [ebp + mouse_event.changed]
        mov     ecx, [wm_drag]
        jmp     [.modes + ecx * 4]

; --- Ничего не тащим ---
.none:
        mov     ecx, edi
        and     ecx, ebx                ; нажатые сейчас кнопки
        jnz     .press
        call    wm_hit                  ; просто движение: окну под указателем
        cmp     ecx, HT_CLIENT
        jne     .done
        mov     eax, WE_MOUSE_MOVE
        call    wm_post_mouse
        jmp     .done
.press:
        call    wm_hit
        test    esi, esi
        jz      .done                   ; рабочий стол
        call    wm_raise
        mov     eax, [esi + win.slot]
        mov     [wm_drag_slot], eax
        cmp     ecx, HT_TITLE
        je      .start_move
        cmp     ecx, HT_CLOSE
        je      .start_close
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
.start_close:
        mov     dword [wm_drag], DRAG_CLOSE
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
        cmp     eax, 0                  ; заголовок не уводим за верх
        jge     .move_y
        xor     eax, eax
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

; --- Нажали ×: закрыть, если отпустили над ней же ---
.close:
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
        cmp     ecx, HT_CLOSE
        jne     .done
        mov     eax, WE_CLOSE
        xor     ecx, ecx
        xor     edx, edx
        xor     ebx, ebx
        call    wm_post
        jmp     .done

; --- Кнопка нажата в рабочей области: все события — этому окну ---
.client:
        call    .drag_win
        mov     eax, WE_MOUSE_MOVE
        test    edi, edi
        jz      .client_post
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
        popad
        ret
; .drag_win: ESI -> окно, которое тащим (wm_drag_slot)
.drag_win:
        mov     eax, [wm_drag_slot]
        mov     esi, [wm_windows + eax * 4]
        ret
        align   4
.modes: dd      .none, .move, .resize, .close, .client

; wm_post_mouse: ESI -> win, EAX = тип — координаты указателя в рабочей
; области, кнопки
wm_post_mouse:
        pushad
        mov     ecx, [wm_cur_x]
        sub     ecx, [esi + win.x]
        sub     ecx, WM_BORDER
        mov     edx, [wm_cur_y]
        sub     edx, [esi + win.y]
        sub     edx, WM_BORDER + WM_TITLE
        mov     ebx, [wm_buttons]
        call    wm_post
        popad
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
        jmp     .loop
.idle:
        sti
        call    wm_flush                ; события разобраны — на экран
        cli
        mov     eax, mouse_queue        ; до события мыши, но не дольше тика:
        mov     edx, 1                  ; клавиатура и программы будят
        call    sched_sleep             ; не этот канал
        sti
        jmp     .loop
.exit:
        popad
        ret

        section .rodata
str_wm_desktop  db 'AsmOS window system - F12: back to the monitor', 0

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
wm_active       resb 1

        section .text
