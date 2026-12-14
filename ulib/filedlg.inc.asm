; ============================================================================
;  AsmOS
;  ulib/filedlg.inc.asm — библиотека USER: диалог открытия и сохранения
;  файла (шаг 26)
;
;     ┌ Открыть ───────────────────────────────┐
;     │ /BIN                                   │  папка
;     │ ┌────────────────────────────────────┐ │
;     │ │ [..]                               │ │  папки — в скобках,
;     │ │ CLOCK.EXE                          │ │  первыми
;     │ │ ...                                │ │
;     │ └────────────────────────────────────┘ │
;     │ Имя: [CLOCK.EXE_____________________]  │
;     │                  [Открыть] [Отмена]    │
;     └────────────────────────────────────────┘
;
;  ui_file_dialog не возвращается, пока диалог открыт: свой цикл событий.
;  События других окон программы на это время выбрасываются (их буферы
;  на экране остаются как были).
;
;  Щелчок по файлу — его имя в поле; двойной щелчок по папке или Enter с
;  именем папки — войти в неё; «[..]» — наверх; двойной щелчок по файлу,
;  Enter или «Открыть» — готово: путь = папка + имя. Esc, «Отмена», × —
;  отмена.
; ============================================================================

FD_X            equ 140         ; место и размер окна диалога
FD_Y            equ 90
FD_W            equ 360
FD_H            equ 250
FD_ROWS         equ 96          ; строк в списке, не больше
FD_PATH         equ 256         ; байт пути

; FD_NEW тип, x, y, w, h, текст — элемент в окне диалога -> EAX = номер
%macro FD_NEW 6
        push    esi
        mov     dword [fd_desc + uidesc.type], %1
        push    eax
        mov     eax, [fd_win]
        mov     [fd_desc + uidesc.win], eax
        pop     eax
        mov     dword [fd_desc + uidesc.x], %2
        mov     dword [fd_desc + uidesc.y], %3
        mov     dword [fd_desc + uidesc.w], %4
        mov     dword [fd_desc + uidesc.h], %5
        push    eax
        mov     eax, %6
        mov     [fd_desc + uidesc.text], eax
        pop     eax
        mov     dword [fd_desc + uidesc.value], 0
        mov     esi, fd_desc
        call    lib_create
        pop     esi
%endmacro

; ----------------------------------------------------------------------------
;  ui_file_dialog
;  Вход: ESI -> заголовок окна, EDI -> буфер пути (на входе — начальный
;        путь или имя, может быть пустым), ECX = размер буфера,
;        EDX = UI_FILE_OPEN / UI_FILE_SAVE (надпись на кнопке)
;  Выход: EAX = 1 — выбрано, путь в буфере; 0 — отмена; < 0 — ошибка
; ----------------------------------------------------------------------------
lib_file_dialog:
        pushad
        mov     [fd_buf], edi
        mov     [fd_size], ecx
        mov     [fd_mode], edx
        mov     [fd_title], esi
        call    menu_end                ; открытые меню и списки — закрыть
        call    pop_close
..@lib_file_dialog.split:
        ; Начальная папка и имя: до последней «/» — папка, после — имя
        mov     esi, edi
        mov     edi, fd_path
        mov     ecx, FD_PATH
        call    copy_str
        mov     dword [fd_dir], '/'     ; папка по умолчанию — корень
        mov     esi, fd_path
        mov     edx, -1                 ; EDX = место последней «/»
        xor     ecx, ecx
.scan:
        mov     al, [esi + ecx]
        test    al, al
        jz      .scanned
        cmp     al, '/'
        jne     .scan_next
        mov     edx, ecx
.scan_next:
        inc     ecx
        jmp     .scan
.scanned:
        lea     eax, [esi + edx + 1]    ; имя — за «/» (нет её — всё)
        mov     [fd_name_ptr], eax
        test    edx, edx
        jle     .window                 ; «/» нет или она первая — корень
        mov     byte [esi + edx], 0     ; папка — до «/»
        mov     edi, fd_dir
        mov     ecx, FD_PATH
        call    copy_str
..@lib_file_dialog.window:
.window:
        mov     ebx, FD_X | (FD_Y << 16)
        mov     ecx, FD_W | (FD_H << 16)
        mov     edx, [fd_title]
        SYSCALL SYS_WIN_CREATE
        test    eax, eax
        js      .error
        mov     [fd_win], eax
        mov     [ui_dwin], eax
        xor     eax, eax
        xor     edx, edx
        mov     ecx, FD_W
        mov     esi, FD_H
        mov     bl, UI_FACE
        call    d_fill
        ; Элементы
        FD_NEW  UI_LABEL, 10, 8, 340, 16, fd_dir
        mov     [fd_label], eax
        FD_NEW  UI_LIST, 10, 28, 340, 152, 0
        mov     [fd_list], eax
        FD_NEW  UI_LABEL, 10, 192, 40, 16, str_fd_name
        FD_NEW  UI_EDIT, 50, 190, 300, 21, [fd_name_ptr]
        mov     [fd_edit], eax
        mov     esi, str_fd_open
        cmp     dword [fd_mode], UI_FILE_SAVE
        jne     .ok_text
        mov     esi, str_fd_save
.ok_text:
        FD_NEW  UI_BUTTON, 194, 220, 75, 23, esi
        mov     [fd_ok], eax
        FD_NEW  UI_BUTTON, 275, 220, 75, 23, str_fd_cancel
        mov     [fd_cancel], eax
        mov     eax, [fd_ok]
        call    lib_set_default
        mov     eax, [fd_edit]          ; фокус — полю (а не списку)
        call    lib_focus
        call    fd_fill
..@lib_file_dialog.loop:
.loop:
        mov     ebx, 0                  ; любое окно программы
        mov     ecx, fd_ev
        mov     edx, -1
        SYSCALL SYS_WIN_EVENT
        cmp     eax, 1
        jne     .cancel
        mov     eax, [fd_ev + wevent.win]
        cmp     eax, [fd_win]
        je      .ours
        cmp     eax, [ui_pop]
        je      .ours
        mov     eax, [fd_ev + wevent.type] ; чужое окно: только фокус —
        cmp     eax, WE_FOCUS           ; библиотеке (рамка фокуса и курсор
        je      .foreign                ; гаснут), остальное — выбросить:
        cmp     eax, WE_BLUR            ; элементы программы не должны
        jne     .loop                   ; меняться без её ведома
.foreign:
        mov     esi, fd_ev
        call    lib_event
        jmp     .loop
.ours:
        mov     esi, fd_ev
        call    lib_event
        test    eax, eax
        jz      .loop
        mov     eax, [fd_ev + wevent.type]
        cmp     eax, WE_CLOSE
        je      .cancel
        cmp     eax, WE_KEY
        je      .key
        cmp     eax, WE_COMMAND
        je      .command
        cmp     eax, WE_CHANGED
        jne     .loop
        movzx   eax, word [fd_ev + wevent.elem] ; строка списка — имя файла
        cmp     eax, [fd_list]                  ; в поле
        jne     .loop
        mov     eax, [fd_ev + wevent.data]
        call    fd_entry                ; EAX = DT_*, имя — fd_dirent
        jc      .loop
        cmp     eax, DT_DIR
        je      .loop
        mov     eax, [fd_edit]
        mov     esi, fd_dirent + dirent.name
        call    lib_set_text
        jmp     .loop
.key:
        mov     eax, [fd_ev + wevent.data]
        test    eax, KEV_RELEASED
        jnz     .loop
        cmp     ah, KEY_ESC
        je      .cancel
        jmp     .loop
.command:
        movzx   eax, word [fd_ev + wevent.elem]
        cmp     eax, [fd_cancel]
        je      .cancel
        cmp     eax, [fd_list]
        je      .double
        cmp     eax, [fd_ok]
        jne     .loop
..@lib_file_dialog.ok:
        call    fd_ok_pressed           ; CF = 0 — готово
        jc      .loop
        jmp     .done
.double:                                ; двойной щелчок по строке
        mov     eax, [fd_ev + wevent.data]
        call    fd_entry
        jc      .loop
        mov     esi, fd_dirent + dirent.name
        call    fd_go                   ; папка — войти, файл — готово
        jc      .loop
        jmp     .done
.cancel:
        mov     dword [fd_result], 0
        jmp     .close
.done:
        mov     esi, fd_path            ; путь — в буфер программы
        mov     edi, [fd_buf]
        mov     ecx, [fd_size]
        call    copy_str
        mov     dword [fd_result], 1
.close:
        mov     ebx, [fd_win]
        call    lib_destroy_win
        SYSCALL SYS_WIN_DESTROY
        mov     eax, [fd_result]
        RET_EAX eax
.error:
        RET_EAX eax


; fd_ok_pressed: «Открыть» / Enter. Имя в поле: папка — войти, иначе —
; готово. Поле пустое — строка списка (папка — войти, файл — готово).
; CF = 0 — готово (путь — fd_path)
fd_ok_pressed:
        mov     eax, [fd_edit]
        mov     edi, fd_name
        mov     ecx, UI_TEXT_MAX
        call    lib_get_text
        test    eax, eax
        jz      .row
        mov     esi, fd_name
        jmp     fd_go
.row:
        mov     eax, [fd_list]
        call    lib_get
        test    eax, eax
        js      .not_done
        call    fd_entry
        jc      .not_done
        mov     esi, fd_dirent + dirent.name
        jmp     fd_go
.not_done:
        stc
        ret

; fd_go: ESI -> имя (или путь с «/» впереди) — «..» — наверх; папка —
; войти (CF = 1); иначе путь готов в fd_path (CF = 0)
fd_go:
        cmp     word [esi], '..'
        jne     .path
        cmp     byte [esi + 2], 0
        jne     .path
..@fd_go.up:
        mov     esi, fd_dir             ; наверх: отрезать последнюю часть
        xor     ecx, ecx
        xor     edx, edx                ; EDX = последняя «/»
.find:
        mov     al, [esi + ecx]
        test    al, al
        jz      .cut
        cmp     al, '/'
        jne     .find_next
        mov     edx, ecx
.find_next:
        inc     ecx
        jmp     .find
.cut:
        mov     byte [esi + edx], 0
        test    edx, edx
        jnz     .entered
        mov     word [esi], '/'         ; было «/A» — стал корень
        jmp     .entered
.path:
        call    fd_make_path            ; fd_path = папка + «/» + имя
..@fd_go.is_dir:
        mov     ebx, fd_path            ; папка? — открыть и прочитать
        mov     ecx, O_READ             ; нулевой элемент каталога
        SYSCALL SYS_OPEN
        test    eax, eax
        js      .file                   ; нет такого — новый файл
        mov     ebx, eax
        push    ebx
        xor     ecx, ecx
        mov     edx, fd_dirent
        SYSCALL SYS_DIR_READ            ; у файла — ошибка
        pop     ebx
        push    eax
        SYSCALL SYS_CLOSE
        pop     eax
        test    eax, eax
        js      .file
        mov     esi, fd_path            ; папка: войти
        mov     edi, fd_dir
        mov     ecx, FD_PATH
        call    copy_str
.entered:
        call    fd_fill
        mov     eax, [fd_edit]
        mov     esi, str_fd_empty
        call    lib_set_text
        stc
        ret
.file:
        clc
        ret

; fd_make_path: ESI -> имя -> fd_path: начинается с «/» — как есть, иначе
; папка + «/» (если папка — не корень) + имя
fd_make_path:
        pushad
        mov     edi, fd_path
        cmp     byte [esi], '/'
        je      .name
        push    esi
        mov     esi, fd_dir
        mov     ecx, FD_PATH - 1
        call    copy_str
        add     edi, eax
        pop     esi
        cmp     byte [edi - 1], '/'
        je      .name
        mov     byte [edi], '/'
        inc     edi
.name:
        mov     ecx, fd_path + FD_PATH
        sub     ecx, edi
        call    copy_str
        popad
        ret

; fd_entry: EAX = строка списка -> EAX = DT_DIR / DT_FILE, fd_dirent —
; её элемент каталога (прочитан заново: в списке имя может быть обрезано);
; CF = 1 — нет
fd_entry:
        push    ebx
        push    ecx
        push    edx
        cmp     eax, [fd_n]
        jae     .no
        mov     ecx, [fd_index + eax * 4]
        push    ecx
        mov     ebx, fd_dir
        mov     ecx, O_READ
        SYSCALL SYS_OPEN
        pop     ecx
        test    eax, eax
        js      .no
        mov     ebx, eax
        push    ebx
        mov     edx, fd_dirent
        SYSCALL SYS_DIR_READ
        pop     ebx
        push    eax
        SYSCALL SYS_CLOSE
        pop     eax
        cmp     eax, 1
        jne     .no
        movzx   eax, byte [fd_dirent + dirent.type]
        pop     edx
        pop     ecx
        pop     ebx
        clc
        ret
.no:
        pop     edx
        pop     ecx
        pop     ebx
        stc
        ret

; fd_fill: список — содержимое папки fd_dir: сначала папки («[имя]»),
; потом файлы; «.» не показывать. Надпись — путь папки
fd_fill:
        pushad
        mov     eax, [fd_label]
        mov     esi, fd_dir
        call    lib_set_text
        mov     eax, [fd_list]
        call    lib_list_clear
        mov     dword [fd_n], 0
        mov     ebx, fd_dir
        mov     ecx, O_READ
        SYSCALL SYS_OPEN
        test    eax, eax
        js      .done
        mov     ebp, eax                ; EBP = каталог
        mov     edi, DT_DIR             ; проход: папки, потом файлы
..@fd_fill.pass:
.pass:
        xor     esi, esi                ; ESI = номер элемента
.next:
        mov     ebx, ebp
        mov     ecx, esi
        mov     edx, fd_dirent
        SYSCALL SYS_DIR_READ
        cmp     eax, 1
        jne     .pass_done
        movzx   eax, byte [fd_dirent + dirent.type]
        cmp     eax, edi
        jne     .skip
        cmp     word [fd_dirent + dirent.name], '.'  ; «.» с нулём
        je      .skip
        cmp     dword [fd_n], FD_ROWS
        jae     .skip
        push    esi
        push    edi
        mov     edi, fd_tmp             ; строка списка: папка — «[имя]»
        cmp     eax, DT_DIR
        jne     .plain
        mov     byte [edi], '['
        inc     edi
.plain:
        mov     esi, fd_dirent + dirent.name
        mov     ecx, UI_ITEM_MAX - 2
        call    copy_str
        add     edi, eax
        cmp     byte [fd_dirent + dirent.type], DT_DIR
        jne     .add
        mov     word [edi], ']'
.add:
        mov     eax, [fd_list]
        mov     esi, fd_tmp
        call    lib_list_add
        pop     edi
        pop     esi
        test    eax, eax
        js      .skip                   ; запас строк кончился
        mov     ecx, [fd_n]
        mov     [fd_index + ecx * 4], esi
        inc     dword [fd_n]
.skip:
        inc     esi
        jmp     .next
.pass_done:
        cmp     edi, DT_DIR
        jne     .close
        mov     edi, DT_FILE
        jmp     .pass
.close:
        mov     ebx, ebp
        SYSCALL SYS_CLOSE
.done:
        popad
        ret

; Надписи диалога (константы — в коде библиотеки, общие)
str_fd_name     db 'Имя:', 0
str_fd_open     db 'Открыть', 0
str_fd_save     db 'Сохранить', 0
str_fd_cancel   db 'Отмена', 0
str_fd_empty    db 0
