; ============================================================================
;  AsmOS
;  kernel/console.inc.asm — драйвер текстовой консоли
;
;  Работает с видеопамятью текстового режима, который оставил BIOS.
;  Видеоадаптер определяется по области данных BIOS:
;    - цветной (CGA, EGA, VGA): видеопамять 0xB8000, CRTC на портах 3D4h/3D5h;
;    - монохромный (MDA, Hercules): видеопамять 0xB0000, CRTC на 3B4h/3B5h.
;  На машинах эпохи 386 монохромный адаптер Hercules встречался часто.
;
;  Каждая позиция экрана — два байта: код символа и атрибут.
;    атрибут: бит 7 — мигание (или яркий фон), биты 6..4 — фон,
;             биты 3..0 — цвет символа
;
;  Управляющие символы:
;    10 (\n) — перевод строки: в начало следующей строки
;    13 (\r) — возврат каретки: в начало текущей строки
;     9 (\t) — табуляция: к следующему столбцу, кратному 8
;     8 (\b) — шаг назад (символ не стирается)
;     7 (\a) — звуковой сигнал (если таймер уже запущен)
;
;  Отложенный перенос. Символ, попавший в последний столбец, не переводит
;  строку сразу: позиция становится «за краем» (con_col = con_cols), и
;  перенос происходит только перед следующим печатным символом. Иначе
;  строка ровно во всю ширину, завершённая \n, давала бы лишнюю пустую
;  строку — сначала автоматический перенос, затем ещё один от \n.
;  Так ведут себя и настоящие терминалы (VT100 и наследники).
;
;  Курсор видеоадаптера обновляется не после каждого символа (это две
;  пары медленных команд OUT), а в конце con_puts, kprintf и т. п.
;  Тот, кто выводит посимвольно через con_putc, вызывает
;  con_update_cursor сам.
;
;  Все подпрограммы сохраняют регистры, если не сказано иное.
; ============================================================================

; Цвета для атрибутов
COLOR_BLACK         equ 0x0
COLOR_BLUE          equ 0x1
COLOR_GREEN         equ 0x2
COLOR_CYAN          equ 0x3
COLOR_RED           equ 0x4
COLOR_MAGENTA       equ 0x5
COLOR_BROWN         equ 0x6
COLOR_LIGHT_GRAY    equ 0x7
COLOR_DARK_GRAY     equ 0x8
COLOR_LIGHT_BLUE    equ 0x9
COLOR_LIGHT_GREEN   equ 0xA
COLOR_LIGHT_CYAN    equ 0xB
COLOR_LIGHT_RED     equ 0xC
COLOR_LIGHT_MAGENTA equ 0xD
COLOR_YELLOW        equ 0xE
COLOR_WHITE         equ 0xF

; Макрос ATTR(символ, фон) для сборки байта атрибута — в macros.inc.asm

ATTR_DEFAULT        equ ATTR(COLOR_LIGHT_GRAY, COLOR_BLACK)

; Область данных BIOS (BDA)
BDA_SCREEN_COLS     equ 0x44A           ; dw: столбцов на экране
BDA_CURSOR_COL      equ 0x450           ; db: столбец курсора (страница 0)
BDA_CURSOR_ROW      equ 0x451           ; db: строка курсора
BDA_CRTC_PORT       equ 0x463           ; dw: порт индекса CRTC: 3D4h или 3B4h
BDA_SCREEN_ROWS     equ 0x484           ; db: строк минус 1 (EGA и новее)

VRAM_COLOR          equ 0xB8000
VRAM_MONO           equ 0xB0000
CRTC_PORT_COLOR     equ 0x3D4
CRTC_PORT_MONO      equ 0x3B4
CRTC_CURSOR_HI      equ 0x0E
CRTC_CURSOR_LO      equ 0x0F

TAB_WIDTH           equ 8
BELL_FREQUENCY      equ 880             ; Гц, нота ля второй октавы
BELL_DURATION       equ 100             ; мс

; Порт отладочной консоли эмулятора (Bochs, QEMU с -debugcon): байт,
; записанный в него, выводится на стороне хоста. На реальной машине
; этот порт ничем не занят, но писать в него мы будем, только если
; ядро собрано с ключом -DDEBUGCON.
DEBUGCON_PORT       equ 0xE9

        section .text

; ----------------------------------------------------------------------------
;  con_init — определить видеоадаптер и подхватить позицию курсора BIOS
; ----------------------------------------------------------------------------
con_init:
        pushad
        ; Цветной или монохромный: по базовому порту CRTC из BDA
        mov     dword [con_vram], VRAM_COLOR
        mov     word [con_crtc], CRTC_PORT_COLOR
        mov     byte [con_mono], 0
        cmp     word [BDA_CRTC_PORT], CRTC_PORT_MONO
        jne     .size
..@con_init.mono:
        mov     dword [con_vram], VRAM_MONO
        mov     word [con_crtc], CRTC_PORT_MONO
        mov     byte [con_mono], 1

.size:
        ; Размер экрана. CGA и MDA не заполняют байт числа строк —
        ; там 0, и тогда считаем 25. Значения вне разумных пределов
        ; (мусор в BDA) тоже заменяем стандартными.
        movzx   eax, word [BDA_SCREEN_COLS]
        cmp     eax, 40
        jb      .default_cols
        cmp     eax, 132
        jbe     .cols_ok
.default_cols:
        mov     eax, 80
.cols_ok:
        mov     [con_cols], eax

        movzx   eax, byte [BDA_SCREEN_ROWS]
        inc     eax
        cmp     eax, 25
        jb      .default_rows
        cmp     eax, 60
        jbe     .rows_ok
.default_rows:
        mov     eax, 25
.rows_ok:
        mov     [con_rows], eax

        ; Позиция курсора, оставленная BIOS
..@con_init.cursor:
        movzx   eax, byte [BDA_CURSOR_ROW]
        cmp     eax, [con_rows]
        jb      .row_ok
        mov     eax, [con_rows]
        dec     eax
.row_ok:
        mov     [con_row], eax
        movzx   eax, byte [BDA_CURSOR_COL]
        cmp     eax, [con_cols]
        jb      .col_ok
        xor     eax, eax
.col_ok:
        mov     [con_col], eax

        mov     byte [con_attr], ATTR_DEFAULT
        popad
        ret

; ----------------------------------------------------------------------------
;  con_set_attr — установить атрибут для последующего вывода
;  Вход: AL = атрибут
;  con_get_attr — Выход: AL = текущий атрибут
; ----------------------------------------------------------------------------
con_set_attr:
        mov     [con_attr], al
        ret

con_get_attr:
        mov     al, [con_attr]
        ret

; ----------------------------------------------------------------------------
;  con_clear — очистить экран текущим атрибутом, курсор в левый верхний угол
; ----------------------------------------------------------------------------
con_clear:
        pushad
        mov     edi, [con_vram]
        mov     ecx, [con_cols]
        imul    ecx, [con_rows]
        mov     ah, [con_attr]
        mov     al, ' '
        rep     stosw
        mov     dword [con_row], 0
        mov     dword [con_col], 0
        call    con_update_cursor
        popad
        ret

; ----------------------------------------------------------------------------
;  con_putc — вывести символ
;  Вход: AL = символ (управляющие символы — см. начало файла)
; ----------------------------------------------------------------------------
con_putc:
        pushad
%ifdef DEBUGCON
        out     DEBUGCON_PORT, al       ; копия в отладочную консоль
%endif
        cmp     al, 10
        je      .newline
        cmp     al, 13
        je      .carriage_return
        cmp     al, 9
        je      .tab
        cmp     al, 8
        je      .backspace
        cmp     al, 7
        je      .bell

        ; Обычный символ. Если позиция за краем строки — сначала перенос.
        mov     edx, [con_col]
        cmp     edx, [con_cols]
        jb      .put
        call    con_newline
.put:
        ; В видеопамять по адресу vram + (строка * столбцов + столбец) * 2
        mov     edi, [con_row]
        imul    edi, [con_cols]
        add     edi, [con_col]
        add     edi, edi
        add     edi, [con_vram]
        mov     ah, [con_attr]
        mov     [edi], ax
        inc     dword [con_col]         ; может стать равным con_cols —
        jmp     .done                   ; это и есть «за краем»

.carriage_return:
        mov     dword [con_col], 0
        jmp     .done

.tab:
        mov     eax, [con_col]
        add     eax, TAB_WIDTH
        and     eax, ~(TAB_WIDTH - 1)   ; к следующему кратному 8
        cmp     eax, [con_cols]
        jbe     .tab_set
        mov     eax, [con_cols]         ; не дальше края строки
.tab_set:
        mov     [con_col], eax
        jmp     .done

.backspace:
        cmp     dword [con_col], 0
        je      .done
        dec     dword [con_col]
        jmp     .done

.bell:
        cmp     byte [timer_ready], 0   ; без таймера динамик некому
        je      .done                   ; было бы выключить
        mov     eax, BELL_FREQUENCY
        mov     edx, BELL_DURATION
        call    speaker_beep
        jmp     .done

.newline:
        call    con_newline
.done:
        popad
        ret

; ----------------------------------------------------------------------------
;  con_write_at — вывести строку в заданное место экрана
;  Вход: EAX = строка, EDX = столбец, ESI -> строка, BL = атрибут
;  Позиция вывода и курсор не меняются, управляющие символы не
;  обрабатываются, строка обрезается по краю экрана. Для строки
;  состояния и подобных «табличек».
; ----------------------------------------------------------------------------
con_write_at:
        pushad
        cmp     eax, [con_rows]
        jae     .done
        mov     edi, eax
        imul    edi, [con_cols]
        add     edi, edx
        add     edi, edi
        add     edi, [con_vram]
        mov     ecx, [con_cols]
        sub     ecx, edx                ; сколько поместится до края
        jbe     .done
        mov     ah, bl
.next:
        lodsb
        test    al, al
        jz      .done
        stosw
        loop    .next
.done:
        popad
        ret

; ----------------------------------------------------------------------------
;  con_newline — перейти в начало следующей строки, при необходимости
;  прокрутив экран
; ----------------------------------------------------------------------------
con_newline:
        push    eax
        mov     dword [con_col], 0
        inc     dword [con_row]
        mov     eax, [con_row]
        cmp     eax, [con_rows]
        jb      .done
        call    con_scroll
        mov     eax, [con_rows]
        dec     eax
        mov     [con_row], eax
.done:
        pop     eax
        ret

; ----------------------------------------------------------------------------
;  con_scroll — сдвинуть экран на строку вверх, нижнюю очистить
;
;  Новая строка заполняется атрибутом по умолчанию, а не текущим: иначе
;  перевод строки сразу после цветного текста (например, красной полосы
;  kpanic) окрашивал бы всю следующую строку.
; ----------------------------------------------------------------------------
con_scroll:
        pushad
        mov     edi, [con_vram]         ; куда: строка 0
        mov     esi, [con_cols]
        lea     esi, [edi + esi * 2]    ; откуда: строка 1
        mov     ecx, [con_rows]
        dec     ecx
        imul    ecx, [con_cols]         ; столько символов (слов)
        rep     movsw
        mov     ecx, [con_cols]         ; EDI уже на последней строке
        mov     ah, ATTR_DEFAULT
        mov     al, ' '
        rep     stosw
        popad
        ret

; ----------------------------------------------------------------------------
;  con_puts — вывести строку
;  Вход: ESI -> строка, оканчивающаяся нулём
; ----------------------------------------------------------------------------
con_puts:
        push    eax
        push    esi
.next:
        lodsb
        test    al, al
        jz      .done
        call    con_putc
        jmp     .next
.done:
        call    con_update_cursor
        pop     esi
        pop     eax
        ret

; ----------------------------------------------------------------------------
;  con_set_cursor — установить позицию вывода
;  Вход: EAX = строка, EDX = столбец (обрезаются по размеру экрана)
; ----------------------------------------------------------------------------
con_set_cursor:
        push    eax
        push    edx
        cmp     eax, [con_rows]
        jb      .row_ok
        mov     eax, [con_rows]
        dec     eax
.row_ok:
        cmp     edx, [con_cols]
        jb      .col_ok
        mov     edx, [con_cols]
        dec     edx
.col_ok:
        mov     [con_row], eax
        mov     [con_col], edx
        call    con_update_cursor
        pop     edx
        pop     eax
        ret

; ----------------------------------------------------------------------------
;  con_update_cursor — передвинуть мигающий курсор видеоадаптера
;
;  Позиция курсора (номер символа от начала экрана) записывается
;  в регистры 0Eh (старший байт) и 0Fh (младший) контроллера ЭЛТ.
;  Номер регистра — в порт индекса (3D4h), значение — в следующий
;  порт (3D5h).
; ----------------------------------------------------------------------------
con_update_cursor:
        cmp     byte [vga_mode], VGA_MODE_GFX
        je      .gfx                    ; в графике курсора нет (экран
        pushad                          ; консоли — в теневом буфере)
        mov     eax, [con_col]
        cmp     eax, [con_cols]         ; позиция «за краем» — курсор
        jb      .col_ok                 ; показываем в последнем столбце
        mov     eax, [con_cols]
        dec     eax
.col_ok:
        mov     ebx, [con_row]
        imul    ebx, [con_cols]
        add     ebx, eax                ; BX = позиция
        mov     dx, [con_crtc]
        mov     al, CRTC_CURSOR_HI
        out     dx, al
        inc     dx
        mov     al, bh
        out     dx, al
        dec     dx
        mov     al, CRTC_CURSOR_LO
        out     dx, al
        inc     dx
        mov     al, bl
        out     dx, al
        popad
.gfx:
        ret

; ============================================================================
;  Состояние консоли
; ============================================================================
        section .bss
        alignb  4
con_vram        resd 1                  ; адрес видеопамяти
con_cols        resd 1                  ; размер экрана
con_rows        resd 1
con_row         resd 1                  ; позиция вывода
con_col         resd 1
con_crtc        resw 1                  ; порт индекса CRTC
con_attr        resb 1                  ; текущий атрибут
con_mono        resb 1                  ; 1 — монохромный адаптер

        section .text
