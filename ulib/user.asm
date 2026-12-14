; ============================================================================
;  AsmOS
;  ulib/user.asm — библиотека USER: элементы интерфейса (шаг 23)
;
;  Код кольца 3. Собирается в плоский образ build/ulib/user.bin; ядро
;  несёт его в себе и отображает в каждый процесс (kernel/ulib.inc.asm):
;
;     ULIB_BASE  заголовок, таблица функций, код, константы — общие для
;                всех процессов, только чтение
;     ULIB_DATA  данные (секция .bss) — свои у каждого процесса, обнулены
;
;  Библиотека не знает о программе ничего, кроме того, что та передаёт в
;  вызовах; окна и рисование — системными вызовами, как у программы.
;  Интерфейс — include/ui.inc.asm, описание — doc/23_controls.md.
;
;  Элемент — запись uie в таблице ui_elems; номер элемента = место + 1.
;  У каждого окна с элементами — запись uiw: какой элемент в фокусе и
;  активно ли окно (рамку фокуса видно только в активном окне).
; ============================================================================

        cpu     386
        bits    32

%include "keys.inc.asm"
%include "syscall.inc.asm"
%include "ui.inc.asm"

        section .text progbits start=0 vstart=ULIB_BASE
        section .bss  nobits start=ULIB_DATA

%macro SYSCALL 1
        mov     eax, %1
        int     SYSCALL_VECTOR
%endmacro

; Элемент (внутренняя запись)
struc uie
.type       resd 1      ; UI_* (0 — место свободно)
.win        resd 1      ; id окна
.x          resd 1
.y          resd 1
.w          resd 1
.h          resd 1
.value      resd 1      ; флажок: 0 / 1
.flags      resd 1      ; UIE_*
.text       resb UI_TEXT_MAX
endstruc

UIE_PRESSED     equ 1   ; держат мышью (захват)
UIE_HOT         equ 2   ; ... и указатель над ним

; Окно с элементами
struc uiw
.win        resd 1      ; id окна (0 — место свободно)
.focus      resd 1      ; номер элемента в фокусе (0 — нет)
.active     resd 1      ; 1 — окно в фокусе (было WE_FOCUS)
endstruc

UI_MAX_WIN      equ 8   ; окон с элементами в процессе

PF_H            equ WD_PTEXT_H  ; высота строки (11)
BOX             equ 13          ; квадрат флажка
BOX_GAP         equ 5           ; от квадрата до текста

; ============================================================================
;  Заголовок образа и таблица функций — по ULIB_BASE
; ============================================================================
        section .text
ulib_header_start:
        dd      ULIB_MAGIC
        dd      ULIB_VERSION
        dd      UI_FN_COUNT
        dd      ulib_bss_end - ulib_bss_start
ulib_table:
        dd      lib_create              ; UI_FN_CREATE
        dd      lib_destroy             ; UI_FN_DESTROY
        dd      lib_event               ; UI_FN_EVENT
        dd      lib_paint               ; UI_FN_PAINT
        dd      lib_get                 ; UI_FN_GET
        dd      lib_set                 ; UI_FN_SET
        dd      lib_set_text            ; UI_FN_SET_TEXT
        dd      lib_focus               ; UI_FN_FOCUS
        dd      lib_destroy_win         ; UI_FN_DESTROY_WIN
%if ($ - ulib_table) / 4 != UI_FN_COUNT
%error "таблица функций не совпадает с UI_FN_COUNT"
%endif
%if ulib_table - ulib_header_start != ulib_header.table
%error "заголовок образа не совпадает с ulib_header"
%endif

; ============================================================================
;  ui_create — новый элемент
;  Вход: ESI -> uidesc
;  Выход: EAX = номер элемента (1..UI_MAX) или −E_INVAL (тип, размер),
;         −E_NOMEM (нет места), −E_BADWIN (нет такого окна)
;  Элемент сразу рисуется. Первый кнопка или флажок окна получает фокус.
; ============================================================================
lib_create:
        pushad
        mov     ebp, esi                ; EBP -> uidesc
..@lib_create.check:
        mov     eax, [ebp + uidesc.type]
        test    eax, eax
        jz      .inval
        cmp     eax, UI_TYPES
        jae     .inval
        cmp     dword [ebp + uidesc.w], 0
        jle     .inval
        cmp     dword [ebp + uidesc.h], 0
        jle     .inval
        ; свободное место
        mov     edi, ui_elems
        mov     ecx, UI_MAX
.slot:
        cmp     dword [edi + uie.type], 0
        je      .have_slot
        add     edi, uie_size
        loop    .slot
        jmp     .nomem
.have_slot:
        mov     ebx, [ebp + uidesc.win]
        call    win_find_or_add         ; ESI -> uiw
        jc      .nomem
..@lib_create.fill:
        mov     eax, [ebp + uidesc.type]
        mov     [edi + uie.type], eax
        mov     [edi + uie.win], ebx
        mov     eax, [ebp + uidesc.x]
        mov     [edi + uie.x], eax
        mov     eax, [ebp + uidesc.y]
        mov     [edi + uie.y], eax
        mov     eax, [ebp + uidesc.w]
        mov     [edi + uie.w], eax
        mov     eax, [ebp + uidesc.h]
        mov     [edi + uie.h], eax
        mov     eax, [ebp + uidesc.value]
        call    norm_value
        mov     [edi + uie.value], eax
        mov     dword [edi + uie.flags], 0
        push    esi
        mov     esi, [ebp + uidesc.text]
        call    copy_text
        pop     esi
        call    elem_id                 ; EAX = номер
        mov     edx, eax
        ; первый, кто может принять фокус, — получает его
..@lib_create.focus:
        cmp     dword [esi + uiw.focus], 0
        jne     .draw
        call    focusable
        jc      .draw
        mov     [esi + uiw.focus], edx
.draw:
        call    draw_elem               ; EAX < 0 — окна нет
        test    eax, eax
        js      .bad_win
        mov     [esp + 28], edx
        popad
        ret
.bad_win:
        mov     [esp + 28], eax
        mov     eax, edx
        call    free_elem
        popad
        ret
.inval:
        mov     dword [esp + 28], -E_INVAL
        popad
        ret
.nomem:
        mov     dword [esp + 28], -E_NOMEM
        popad
        ret

; ============================================================================
;  ui_destroy — убрать элемент. Вход: EAX = номер. Выход: EAX = 0 / −E_INVAL
;  Его место в окне не закрашивается: окно — программы.
; ============================================================================
lib_destroy:
        pushad
        call    elem_ptr
        jc      .inval
        call    free_elem
        mov     dword [esp + 28], 0
        popad
        ret
.inval:
        mov     dword [esp + 28], -E_INVAL
        popad
        ret

; ============================================================================
;  ui_destroy_win — убрать все элементы окна. Вход: EBX = id окна.
;  Вызывайте перед win_destroy. Выход: EAX = 0
; ============================================================================
lib_destroy_win:
        pushad
        mov     edi, ui_elems
        mov     ecx, UI_MAX
.next:
        cmp     dword [edi + uie.type], 0
        je      .skip
        cmp     [edi + uie.win], ebx
        jne     .skip
        call    elem_id
        call    free_elem
.skip:
        add     edi, uie_size
        loop    .next
        mov     dword [esp + 28], 0
        popad
        ret

; ============================================================================
;  ui_paint — нарисовать заново все элементы окна. Вход: EBX = id окна
;  Нужно после WE_RESIZE: буфер окна новый, программа рисует фон и своё,
;  потом зовёт ui_paint. Выход: EAX = 0
; ============================================================================
lib_paint:
        pushad
        mov     edi, ui_elems
        mov     ecx, UI_MAX
.next:
        cmp     dword [edi + uie.type], 0
        je      .skip
        cmp     [edi + uie.win], ebx
        jne     .skip
        call    draw_elem
.skip:
        add     edi, uie_size
        loop    .next
        mov     dword [esp + 28], 0
        popad
        ret

; ============================================================================
;  ui_get — значение. Вход: EAX = номер. Выход: EAX = значение / −E_INVAL
;  ui_set — новое значение (флажок: 0 или 1; другое — 1), перерисовать.
;           Вход: EAX = номер, EDX = значение. Выход: EAX = 0 / −E_INVAL.
;           Событие WE_CHANGED не создаётся: его шлёт только пользователь.
; ============================================================================
lib_get:
        pushad
        call    elem_ptr
        jc      .inval
        mov     eax, [edi + uie.value]
        mov     [esp + 28], eax
        popad
        ret
.inval:
        mov     dword [esp + 28], -E_INVAL
        popad
        ret

lib_set:
        pushad
        call    elem_ptr
        jc      .inval
        mov     eax, edx
        call    norm_value
        mov     [edi + uie.value], eax
        call    draw_elem
        mov     dword [esp + 28], 0
        popad
        ret
.inval:
        mov     dword [esp + 28], -E_INVAL
        popad
        ret

; ============================================================================
;  ui_set_text — новый текст. Вход: EAX = номер, ESI -> текст UTF-8.
;  Выход: EAX = 0 / −E_INVAL. Длиннее UI_TEXT_MAX − 1 байт — обрезается
;  (по границе символа)
; ============================================================================
lib_set_text:
        pushad
        call    elem_ptr
        jc      .inval
        call    copy_text
        call    draw_elem
        mov     dword [esp + 28], 0
        popad
        ret
.inval:
        mov     dword [esp + 28], -E_INVAL
        popad
        ret

; ============================================================================
;  ui_focus — фокус клавиатуры элементу. Вход: EAX = номер (кнопка или
;  флажок). Выход: EAX = 0 / −E_INVAL
; ============================================================================
lib_focus:
        pushad
        call    elem_ptr
        jc      .inval
        call    focusable
        jc      .inval
        mov     edx, eax
        mov     ebx, [edi + uie.win]
        call    win_find                ; ESI -> uiw
        jc      .inval
        mov     eax, edx
        call    set_focus
        mov     dword [esp + 28], 0
        popad
        ret
.inval:
        mov     dword [esp + 28], -E_INVAL
        popad
        ret

; ============================================================================
;  ui_event — событие окна: сначала библиотеке
;  Вход: ESI -> wevent (то, что вернул SYS_WIN_EVENT)
;  Выход: EAX = 1 — событие для программы (может быть заменено на
;         WE_COMMAND / WE_CHANGED); EAX = 0 — библиотека его забрала
;
;  Мышь: нажатие левой кнопки над кнопкой или флажком — захват, элемент
;  вдавлен, фокус ему; движение — вдавлен, пока указатель над ним;
;  отпустили над ним — WE_COMMAND (кнопка) или WE_CHANGED (флажок).
;  Клавиатура: Tab / Shift+Tab — фокус к следующему / предыдущему;
;  пробел — нажать элемент в фокусе; Enter — нажать кнопку в фокусе.
;  WE_FOCUS / WE_BLUR — рамка фокуса видна / не видна; программе тоже.
; ============================================================================
lib_event:
        pushad
        mov     ebp, esi                ; EBP -> событие
        mov     ebx, [ebp + wevent.win]
        mov     eax, [ebp + wevent.type]
..@lib_event.dispatch:
        cmp     eax, WE_MOUSE_DOWN
        je      ev_down
        cmp     eax, WE_MOUSE_MOVE
        je      ev_move
        cmp     eax, WE_MOUSE_UP
        je      ev_up
        cmp     eax, WE_KEY
        je      ev_key
        cmp     eax, WE_FOCUS
        je      ev_active
        cmp     eax, WE_BLUR
        je      ev_active
        cmp     eax, WE_LOST
        je      ev_lost
ev_pass:                                ; событие — программе
        mov     dword [esp + 28], 1
        popad
        ret
ev_take:                                ; событие забрала библиотека
        mov     dword [esp + 28], 0
        popad
        ret

; WE_FOCUS / WE_BLUR: окно активно или нет — перерисовать элемент в фокусе
ev_active:
        call    win_find
        jc      ev_pass
        xor     edx, edx
        cmp     eax, WE_FOCUS
        sete    dl
        mov     [esi + uiw.active], edx
        mov     eax, [esi + uiw.focus]
        call    draw_id
        jmp     ev_pass

; WE_LOST: могли пропасть отпускание кнопки — захват сбросить
ev_lost:
        call    drop_capture
        jmp     ev_pass

; WE_MOUSE_DOWN
ev_down:
..@ev_down.capture:
        cmp     dword [ui_capture], 0   ; уже держат элемент — другие кнопки
        jne     ev_take                 ; мыши ему не мешают
        test    byte [ebp + WEV_BUTTONS], 1
        jz      ev_pass                 ; не левая
        movsx   eax, word [ebp + wevent.x]
        movsx   edx, word [ebp + wevent.y]
        call    elem_at                 ; EDI -> элемент
        jc      ev_pass
        mov     dword [edi + uie.flags], UIE_PRESSED | UIE_HOT
        call    elem_id
        mov     [ui_capture], eax
        call    win_find                ; ESI -> uiw (EBX = окно)
        jc      .draw
        call    set_focus               ; фокус — нажатому
.draw:
        call    draw_elem
        jmp     ev_take

; WE_MOUSE_MOVE: держим элемент — вдавлен, пока указатель над ним
ev_move:
        call    capture_elem            ; EDI -> элемент этого окна
        jc      ev_pass
        movsx   eax, word [ebp + wevent.x]
        movsx   edx, word [ebp + wevent.y]
        call    set_hot
        jmp     ev_take

; WE_MOUSE_UP
ev_up:
        call    capture_elem
        jc      ev_pass
        test    byte [ebp + WEV_BUTTONS], 1
        jnz     ev_take                 ; отпустили не левую — держим дальше
        movsx   eax, word [ebp + wevent.x]
        movsx   edx, word [ebp + wevent.y]
        call    set_hot
        mov     ecx, [edi + uie.flags]
        mov     dword [edi + uie.flags], 0
        mov     dword [ui_capture], 0
..@ev_up.over:
        test    ecx, UIE_HOT
        jz      .away
        mov     ecx, UI_BY_MOUSE
        call    activate                ; событие заменено
        jmp     ev_pass
.away:
        call    draw_elem               ; увели и отпустили — ничего
        jmp     ev_take

; WE_KEY
ev_key:
        call    win_find                ; ESI -> uiw
        jc      ev_pass
        mov     eax, [ebp + wevent.data]
..@ev_key.tab:
        cmp     ah, KEY_TAB
        jne     .not_tab
        test    eax, KEV_RELEASED
        jnz     ev_take
        mov     edx, 1                  ; вперёд; с Shift — назад
        test    eax, KMOD_SHIFT << 16
        jz      .move
        mov     edx, -1
.move:
        call    next_focus              ; EAX = номер (0 — некуда)
        test    eax, eax
        jz      ev_pass                 ; в окне нет элементов с фокусом
        call    set_focus
        jmp     ev_take
.not_tab:
        mov     ecx, eax
        mov     eax, [esi + uiw.focus]
        test    eax, eax
        jz      ev_pass
        call    elem_ptr                ; EDI -> элемент в фокусе
        jc      ev_pass
..@ev_key.press:
        cmp     ch, KEY_SPACE
        je      .press
        cmp     ch, KEY_ENTER           ; Enter — только кнопке
        jne     ev_pass
        cmp     dword [edi + uie.type], UI_BUTTON
        jne     ev_pass
.press:
        test    ecx, KEV_RELEASED
        jnz     ev_take
        mov     ecx, UI_BY_KEY
        call    activate
        jmp     ev_pass

; ============================================================================
;  Внутренние подпрограммы
; ============================================================================

; activate: EDI -> элемент, ECX = UI_BY_*, EBP -> событие — нажать
; элемент: кнопка — WE_COMMAND, флажок — переключить, WE_CHANGED.
; Событие в буфере программы заменяется
activate:
        push    eax
        mov     dword [ebp + wevent.type], WE_COMMAND
        mov     dword [ebp + wevent.data], 0
        cmp     dword [edi + uie.type], UI_CHECKBOX
        jne     .fill
        xor     dword [edi + uie.value], 1
        mov     eax, [edi + uie.value]
        mov     [ebp + wevent.data], eax
        mov     dword [ebp + wevent.type], WE_CHANGED
.fill:
        call    elem_id
        mov     [ebp + wevent.elem], ax
        mov     [ebp + wevent.how], cx
        call    draw_elem
        pop     eax
        ret

; capture_elem: EBX = окно -> EDI -> захваченный элемент этого окна;
; CF = 1 — захвата нет (или он у другого окна)
capture_elem:
        push    eax
        mov     eax, [ui_capture]
        test    eax, eax
        jz      .no
        call    elem_ptr
        jc      .no
        cmp     [edi + uie.win], ebx
        jne     .no
        pop     eax
        clc
        ret
.no:
        pop     eax
        stc
        ret

; drop_capture: захват сбросить, элемент перерисовать выпуклым
drop_capture:
        push    eax
        push    edi
        mov     eax, [ui_capture]
        test    eax, eax
        jz      .done
        mov     dword [ui_capture], 0
        call    elem_ptr
        jc      .done
        mov     dword [edi + uie.flags], 0
        call    draw_elem
.done:
        pop     edi
        pop     eax
        ret

; set_hot: EDI -> элемент, EAX, EDX — указатель: UIE_HOT = указатель над
; элементом; изменилось — перерисовать
set_hot:
        push    ecx
        mov     ecx, [edi + uie.flags]
        and     dword [edi + uie.flags], ~UIE_HOT
        call    inside
        jc      .out
        or      dword [edi + uie.flags], UIE_HOT
.out:
        cmp     ecx, [edi + uie.flags]
        je      .same
        call    draw_elem
.same:
        pop     ecx
        ret

; inside: EDI -> элемент, EAX, EDX — точка -> CF = 0 — внутри
inside:
        push    ecx
        mov     ecx, eax
        sub     ecx, [edi + uie.x]
        jl      .no
        cmp     ecx, [edi + uie.w]
        jge     .no
        mov     ecx, edx
        sub     ecx, [edi + uie.y]
        jl      .no
        cmp     ecx, [edi + uie.h]
        jge     .no
        pop     ecx
        clc
        ret
.no:
        pop     ecx
        stc
        ret

; elem_at: EBX = окно, EAX, EDX — точка -> EDI -> кнопка или флажок под
; ней (последний созданный — сверху); CF = 1 — нет
elem_at:
        push    ecx
        mov     edi, ui_elems + (UI_MAX - 1) * uie_size
        mov     ecx, UI_MAX
.next:
        cmp     [edi + uie.win], ebx
        jne     .skip
        push    eax
        call    focusable               ; (свободное место — тоже CF = 1)
        pop     eax
        jc      .skip
        call    inside
        jnc     .found
.skip:
        sub     edi, uie_size
        loop    .next
        pop     ecx
        stc
        ret
.found:
        pop     ecx
        clc
        ret

; focusable: EDI -> элемент -> CF = 0 — может принять фокус (кнопка,
; флажок). Портит EAX
focusable:
        mov     eax, [edi + uie.type]
        cmp     eax, UI_BUTTON
        je      .yes
        cmp     eax, UI_CHECKBOX
        je      .yes
        stc
        ret
.yes:
        clc
        ret

; next_focus: ESI -> uiw, EDX = 1 / −1 -> EAX = номер следующего
; (предыдущего) элемента окна, который принимает фокус; по кругу.
; Фокуса нет — первый (последний). 0 — таких элементов нет
next_focus:
        push    ecx
        push    edi
        mov     eax, [esi + uiw.focus]  ; место = номер − 1; нет фокуса —
        dec     eax                     ; начинаем «до первого» / «за
        jns     .start                  ; последним»
        mov     eax, UI_MAX
        cmp     edx, 1
        jne     .start
        mov     eax, -1
.start:
        mov     ecx, UI_MAX
.step:
        add     eax, edx
        jns     .not_neg
        add     eax, UI_MAX
.not_neg:
        cmp     eax, UI_MAX
        jb      .in_range
        sub     eax, UI_MAX
.in_range:
        imul    edi, eax, uie_size
        add     edi, ui_elems
        push    eax
        mov     eax, [esi + uiw.win]
        cmp     [edi + uie.win], eax
        jne     .no
        call    focusable
        jc      .no
        pop     eax
        inc     eax                     ; номер = место + 1
        jmp     .done
.no:
        pop     eax
        loop    .step
        xor     eax, eax
.done:
        pop     edi
        pop     ecx
        ret

; set_focus: ESI -> uiw, EAX = номер — фокус ему; прежний и новый
; перерисовать
set_focus:
        push    eax
        push    edx
        mov     edx, [esi + uiw.focus]
        mov     [esi + uiw.focus], eax
        cmp     edx, eax
        je      .same
        xchg    eax, edx
        call    draw_id                 ; прежний — без рамки фокуса
        xchg    eax, edx
.same:
        call    draw_id
        pop     edx
        pop     eax
        ret

; free_elem: EAX = номер — освободить место; фокус и захват — сбросить.
; Окно без элементов — убрать из списка окон
free_elem:
        pushad
        call    elem_ptr
        jc      .done
        mov     edx, eax
        cmp     [ui_capture], eax
        jne     .no_capture
        mov     dword [ui_capture], 0
.no_capture:
        mov     ebx, [edi + uie.win]
        mov     dword [edi + uie.type], 0
        mov     dword [edi + uie.win], 0
        call    win_find                ; ESI -> uiw
        jc      .done
        cmp     [esi + uiw.focus], edx
        jne     .gc
        mov     dword [esi + uiw.focus], 0
        mov     edx, 1                  ; фокус — следующему
        call    next_focus
        mov     [esi + uiw.focus], eax
        call    draw_id
.gc:
        ; остались ли у окна элементы?
        mov     edi, ui_elems
        mov     ecx, UI_MAX
.any:
        cmp     dword [edi + uie.type], 0
        je      .skip
        cmp     [edi + uie.win], ebx
        je      .done
.skip:
        add     edi, uie_size
        loop    .any
        mov     dword [esi + uiw.win], 0
.done:
        popad
        ret

; elem_ptr: EAX = номер -> EDI -> элемент; CF = 1 — нет такого
elem_ptr:
        push    eax
        dec     eax
        cmp     eax, UI_MAX
        jae     .bad
        imul    edi, eax, uie_size
        add     edi, ui_elems
        cmp     dword [edi + uie.type], 0
        je      .bad
        pop     eax
        clc
        ret
.bad:
        pop     eax
        stc
        ret

; elem_id: EDI -> элемент -> EAX = номер
elem_id:
        push    edx
        mov     eax, edi
        sub     eax, ui_elems
        xor     edx, edx
        push    ecx
        mov     ecx, uie_size
        div     ecx
        pop     ecx
        inc     eax
        pop     edx
        ret

; win_find: EBX = id окна -> ESI -> uiw; CF = 1 — у окна нет элементов
win_find:
        push    ecx
        mov     esi, ui_wins
        mov     ecx, UI_MAX_WIN
.next:
        cmp     [esi + uiw.win], ebx
        je      .found
        add     esi, uiw_size
        loop    .next
        pop     ecx
        stc
        ret
.found:
        test    ebx, ebx                ; окно 0 — свободное место, не окно
        jz      .none
        pop     ecx
        clc
        ret
.none:
        pop     ecx
        stc
        ret

; win_find_or_add: EBX = id окна -> ESI -> uiw (новая — пустая, окно
; неактивно до WE_FOCUS); CF = 1 — мест нет
win_find_or_add:
        call    win_find
        jnc     .done
        push    ecx
        mov     esi, ui_wins
        mov     ecx, UI_MAX_WIN
.free:
        cmp     dword [esi + uiw.win], 0
        je      .take
        add     esi, uiw_size
        loop    .free
        pop     ecx
        stc
        ret
.take:
        mov     [esi + uiw.win], ebx
        mov     dword [esi + uiw.focus], 0
        mov     dword [esi + uiw.active], 0
        pop     ecx
        clc
.done:
        ret

; norm_value: EAX -> 0 или 1
norm_value:
        neg     eax
        sbb     eax, eax
        neg     eax
        ret

; copy_text: ESI -> текст (0 — пусто), EDI -> элемент. Не длиннее
; UI_TEXT_MAX − 1 байт; обрезанный хвост — по границе символа UTF-8
copy_text:
        pushad
        lea     edi, [edi + uie.text]
        mov     ebx, edi
        mov     ecx, UI_TEXT_MAX - 1
        test    esi, esi
        jz      .end
.copy:
        lodsb
        test    al, al
        jz      .end
        stosb
        loop    .copy
        cmp     byte [esi], 0           ; влезло ровно — не обрезано
        je      .end
..@copy_text.utf8:
        ; Обрезано (EDI = EBX + UI_TEXT_MAX − 1): недописанный символ в
        ; конце убрать. Назад по байтам продолжения (10xxxxxx) до начала
        ; символа; по нему — сколько байт должно быть
        mov     edx, edi
.back:
        cmp     edx, ebx
        je      .cut                    ; одни продолжения — убрать всё
        mov     al, [edx - 1]
        and     al, 0xC0
        cmp     al, 0x80
        jne     .lead
        dec     edx
        jmp     .back
.lead:
        dec     edx                     ; EDX -> начальный байт символа
        mov     al, [edx]
        cmp     al, 0xC0
        jb      .end                    ; ASCII — хвост цел
        mov     ecx, 2                  ; 110xxxxx — 2 байта, 1110xxxx — 3,
        cmp     al, 0xE0                ; 11110xxx — 4
        jb      .need
        inc     ecx
        cmp     al, 0xF0
        jb      .need
        inc     ecx
.need:
        mov     eax, edi
        sub     eax, edx                ; сколько байт символа влезло
        cmp     eax, ecx
        jae     .end
.cut:
        mov     edi, edx                ; не целиком — убрать символ
.end:
        mov     byte [edi], 0
        popad
        ret

; ============================================================================
;  Рисование
; ============================================================================

; draw_id: EAX = номер (0 — ничего) — перерисовать
draw_id:
        push    edi
        test    eax, eax
        jz      .done
        call    elem_ptr
        jc      .done
        call    draw_elem
.done:
        pop     edi
        ret

; draw_elem: EDI -> элемент — нарисовать. Выход: EAX = результат первой
; команды рисования (< 0 — окна нет)
draw_elem:
        pushad
        mov     eax, [edi + uie.win]
        mov     [ui_dwin], eax
        ; в фокусе ли (и окно активно)
        mov     dword [ui_dfocus], 0
        mov     ebx, eax
        call    win_find
        jc      .no_focus
        cmp     dword [esi + uiw.active], 0
        je      .no_focus
        call    elem_id
        cmp     [esi + uiw.focus], eax
        jne     .no_focus
        mov     dword [ui_dfocus], 1
.no_focus:
        ; фон — по всему прямоугольнику элемента
        mov     eax, [edi + uie.x]
        mov     edx, [edi + uie.y]
        mov     ecx, [edi + uie.w]
        mov     esi, [edi + uie.h]
        mov     bl, UI_FACE
        call    d_fill
        mov     eax, [ui_dres]
        mov     [esp + 28], eax
        test    eax, eax
        js      .done
        mov     eax, [edi + uie.type]
        cmp     eax, UI_BUTTON
        je      .button
        cmp     eax, UI_CHECKBOX
        je      .checkbox
        call    draw_label
        jmp     .done
.button:
        call    draw_button
        jmp     .done
.checkbox:
        call    draw_checkbox
.done:
        popad
        ret

; ui_pressed: EDI -> элемент -> ZF = 1 — вдавлен (держат, указатель над ним)
ui_pressed:
        push    eax
        mov     eax, [edi + uie.flags]
        and     eax, UIE_PRESSED | UIE_HOT
        cmp     eax, UIE_PRESSED | UIE_HOT
        pop     eax
        ret

; Кнопка: выпуклая; вдавленная, пока держат; в фокусе — чёрная рамка
; вокруг и пунктир внутри (как кнопка по умолчанию в Windows 98)
;
;   ┌──────────────┐  ┌──────────────┐ чёрная (фокус)
;   │  выпуклая    │  │┌────────────┐│
;   │    OK        │  ││ ┌╌╌╌╌╌╌╌╌┐ ││ пунктир — на 4 точки внутри
;   │              │  ││ ╎   OK   ╎ ││
;   └──────────────┘  ││ └╌╌╌╌╌╌╌╌┘ ││
;                     │└────────────┘│
;                     └──────────────┘
draw_button:
..@draw_button.edge:
        mov     eax, [edi + uie.x]
        mov     edx, [edi + uie.y]
        mov     ecx, [edi + uie.w]
        mov     esi, [edi + uie.h]
        cmp     dword [ui_dfocus], 0
        je      .bevel
        mov     bl, 0
        call    d_frame                 ; в фокусе — чёрная рамка,
        inc     eax                     ; объём — внутри неё
        inc     edx
        sub     ecx, 2
        sub     esi, 2
.bevel:
        mov     bl, WB_RAISED
        call    ui_pressed
        jne     .draw_bevel
        mov     bl, WB_PRESSED
.draw_bevel:
        call    d_bevel
        ; текст посередине; вдавлена — на точку правее и ниже
        lea     esi, [edi + uie.text]
        call    d_width                 ; EAX = ширина текста
        mov     ecx, [edi + uie.w]
        sub     ecx, eax
        sar     ecx, 1
        add     ecx, [edi + uie.x]
        mov     edx, [edi + uie.h]
        sub     edx, PF_H
        sar     edx, 1
        add     edx, [edi + uie.y]
        mov     eax, ecx
        call    ui_pressed
        jne     .text
        inc     eax
        inc     edx
.text:
        mov     bl, 0
        call    d_text
        ; рамка фокуса
        cmp     dword [ui_dfocus], 0
        je      .done
..@draw_button.focus:
        mov     eax, [edi + uie.x]
        add     eax, 4
        mov     edx, [edi + uie.y]
        add     edx, 4
        mov     ecx, [edi + uie.w]
        sub     ecx, 8
        mov     esi, [edi + uie.h]
        sub     esi, 8
        mov     bl, 0
        call    d_focus
.done:
        ret

; Надпись: текст слева, посередине по высоте
draw_label:
        mov     eax, [edi + uie.x]
        mov     edx, [edi + uie.h]
        sub     edx, PF_H
        sar     edx, 1
        add     edx, [edi + uie.y]
        lea     esi, [edi + uie.text]
        mov     bl, 0
        call    d_text
        ret

; Флажок: вдавленный белый квадрат 13 × 13 (держат — серый), галочка,
; текст справа; в фокусе — пунктир вокруг текста
;
;   ┌───────────┐
;   │ ┌───────┐ │        квадрат: WB_SUNKEN, внутри 9 × 9 белое
;   │ │      ▪│ │        галочка 7 × 7: семь столбцов по 3 точки
;   │ │▪   ▪▪▪│ │
;   │ │▪▪ ▪▪▪ │ │ Текст
;   │ │▪▪▪▪▪  │ │
;   │ │ ▪▪▪   │ │
;   │ └───────┘ │
;   └───────────┘
draw_checkbox:
        mov     eax, [edi + uie.x]      ; квадрат: слева, посередине по высоте
        mov     edx, [edi + uie.h]
        sub     edx, BOX
        sar     edx, 1
        add     edx, [edi + uie.y]
        push    eax
        push    edx
        add     eax, 2
        add     edx, 2
        mov     ecx, BOX - 4
        mov     esi, BOX - 4
        mov     bl, 15
        call    ui_pressed
        jne     .inside
        mov     bl, UI_FACE
.inside:
        call    d_fill
        pop     edx
        pop     eax
        mov     ecx, BOX
        mov     esi, BOX
        mov     bl, WB_SUNKEN
        call    d_bevel
..@draw_checkbox.mark:
        cmp     dword [edi + uie.value], 0
        je      .text
        push    eax                     ; галочка: столбец c — 3 точки,
        push    edx                     ; начиная со строки check_top[c]
        add     eax, 3
        add     edx, 3
        xor     ecx, ecx
.mark:
        push    edx
        movzx   esi, byte [check_top + ecx]
        add     edx, esi
        lea     esi, [edx + 2]
        push    ecx
        mov     ecx, eax
        mov     bl, 0
        call    d_line                  ; (EAX, EDX) — (ECX, ESI)
        pop     ecx
        pop     edx
        inc     eax
        inc     ecx
        cmp     ecx, 7
        jb      .mark
        pop     edx
        pop     eax
.text:
        add     eax, BOX + BOX_GAP
        mov     edx, [edi + uie.h]
        sub     edx, PF_H
        sar     edx, 1
        add     edx, [edi + uie.y]
        lea     esi, [edi + uie.text]
        mov     bl, 0
        call    d_text
        cmp     dword [ui_dfocus], 0
        je      .done
..@draw_checkbox.focus:
        push    eax
        call    d_width                 ; рамка фокуса — вокруг текста
        mov     ecx, eax
        pop     eax
        sub     eax, 2
        add     ecx, 4
        dec     edx
        mov     esi, PF_H + 2
        mov     bl, 0
        call    d_focus
.done:
        ret

; --- Команды рисования в окно ui_dwin ---------------------------------------
; d_fill, d_frame, d_bevel, d_focus: EAX = x, EDX = y, ECX = ширина,
; ESI = высота, BL = цвет или вид; d_line: (EAX, EDX) — (ECX, ESI).
; Регистры сохраняются; результат SYS_WIN_DRAW — в ui_dres
d_fill:
        mov     dword [ui_wd + wdraw.op], WD_FILL
        jmp     d_rect
d_frame:
        mov     dword [ui_wd + wdraw.op], WD_FRAME
        jmp     d_rect
d_bevel:
        mov     dword [ui_wd + wdraw.op], WD_BEVEL
        jmp     d_rect
d_focus:
        mov     dword [ui_wd + wdraw.op], WD_FOCUS
        jmp     d_rect
d_line:
        mov     dword [ui_wd + wdraw.op], WD_LINE
d_rect:
        mov     [ui_wd + wdraw.x], eax
        mov     [ui_wd + wdraw.y], edx
        mov     [ui_wd + wdraw.w], ecx
        mov     [ui_wd + wdraw.h], esi
d_send:
        push    eax
        push    ebx
        push    ecx
        movzx   ebx, bl
        mov     [ui_wd + wdraw.color], ebx
        mov     ebx, [ui_dwin]
        mov     ecx, ui_wd
        SYSCALL SYS_WIN_DRAW
        mov     [ui_dres], eax
        pop     ecx
        pop     ebx
        pop     eax
        ret

; d_text: EAX = x, EDX = y, ESI -> строка UTF-8, BL = цвет; без фона
d_text:
        mov     dword [ui_wd + wdraw.op], WD_PTEXT
        mov     [ui_wd + wdraw.x], eax
        mov     [ui_wd + wdraw.y], edx
        mov     [ui_wd + wdraw.ptr], esi
        mov     dword [ui_wd + wdraw.color2], WD_TRANSPARENT
        jmp     d_send

; d_width: ESI -> строка -> EAX = ширина пропорциональным шрифтом
d_width:
        mov     dword [ui_wd + wdraw.op], WD_PTEXT_W
        mov     [ui_wd + wdraw.ptr], esi
        call    d_send
        mov     eax, [ui_dres]
        ret

; Галочка: первая строка каждого из 7 столбцов (в каждом — 3 точки)
check_top       db 2, 3, 4, 3, 2, 1, 0

; ============================================================================
;  Данные — по ULIB_DATA, свои у каждого процесса
; ============================================================================
        section .bss
ulib_bss_start:
        alignb  4
ui_elems        resb UI_MAX * uie_size
ui_wins         resb UI_MAX_WIN * uiw_size
ui_capture      resd 1                  ; номер элемента, который держат мышью
ui_dwin         resd 1                  ; окно для d_*
ui_dfocus       resd 1                  ; рисуемый элемент — в фокусе
ui_dres         resd 1                  ; результат последней команды d_*
ui_wd           resb wdraw_size
ulib_bss_end:
