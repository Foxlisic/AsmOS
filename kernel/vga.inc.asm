; ============================================================================
;  AsmOS
;  kernel/vga.inc.asm — видеоадаптер VGA: режимы без BIOS и графика 640×480×16
;
;  В защищённом режиме BIOS недоступен (INT 10h — код реального режима),
;  поэтому режим видеоадаптера ядро выставляет само: записывает все
;  60 с лишним регистров VGA. Режим — это просто набор их значений:
;
;    VGA_MODE_TEXT  текст 80×25, символ 9×16, 16 цветов (режим BIOS 03h)
;    VGA_MODE_GFX   графика 640×480, 16 цветов, 4 плоскости (режим 12h)
;
;  Группы регистров:
;    Miscellaneous Output  3C2h (чтение — 3CCh): частота пикселей,
;                          полярность синхронизации, порты 3Dx/3Bx
;    Sequencer (SEQ)       3C4h индекс / 3C5h данные: сброс, ширина
;                          символа, маска записи плоскостей, режим памяти
;    CRT Controller (CRTC) 3D4h / 3D5h: развёртка — сколько пикселей и
;                          строк, где синхроимпульсы, курсор, начало экрана
;    Graphics Controller   3CEh / 3CFh: как процессор читает и пишет
;    (GC)                  плоскости, окно памяти (A0000h или B8000h),
;                          текст или графика
;    Attribute Controller  3C0h (индекс и данные по очереди), чтение —
;    (AC)                  3C1h: 16 регистров палитры, режим, цвет рамки
;    DAC                   3C8h индекс / 3C9h R, G, B (по 6 бит): цвета
;
;  Текст в VGA лежит в тех же 256 КиБ памяти, что и графика, только
;  иначе: плоскость 0 — коды символов, 1 — атрибуты, 2 — шрифт. Графика
;  640×480×16 занимает все четыре плоскости и затирает и текст, и шрифт.
;  Поэтому:
;    - при запуске шрифт BIOS копируется из плоскости 2 в память ядра
;      и загружается обратно при каждом возврате в текст;
;    - экран консоли на время графики переезжает в теневой буфер:
;      con_vram указывает на него, и всё, что выводится в графике
;      (сообщения фоновых программ, строка состояния), копится там и
;      появляется на экране при возврате в текст.
; ============================================================================

; --- Порты ---
VGA_AC_INDEX        equ 0x3C0           ; запись: индекс и данные по очереди
VGA_AC_READ         equ 0x3C1
VGA_MISC_WRITE      equ 0x3C2
VGA_SEQ_INDEX       equ 0x3C4
VGA_DAC_READ_INDEX  equ 0x3C7
VGA_DAC_WRITE_INDEX equ 0x3C8
VGA_DAC_DATA        equ 0x3C9
VGA_MISC_READ       equ 0x3CC
VGA_GC_INDEX        equ 0x3CE
VGA_CRTC_INDEX      equ 0x3D4
VGA_INSTAT1         equ 0x3DA           ; чтение сбрасывает триггер AC

; --- Число регистров в группах и раскладка таблицы режима ---
VGA_SEQ_COUNT       equ 5
VGA_CRTC_COUNT      equ 25
VGA_GC_COUNT        equ 9
VGA_AC_COUNT        equ 21
VGA_T_MISC          equ 0
VGA_T_SEQ           equ VGA_T_MISC + 1
VGA_T_CRTC          equ VGA_T_SEQ + VGA_SEQ_COUNT
VGA_T_GC            equ VGA_T_CRTC + VGA_CRTC_COUNT
VGA_T_AC            equ VGA_T_GC + VGA_GC_COUNT
VGA_REGS_SIZE       equ VGA_T_AC + VGA_AC_COUNT     ; 61 байт

; Регистры, к которым обращаемся по имени
SEQ_RESET           equ 0x00
SEQ_MAP_MASK        equ 0x02            ; в какие плоскости идёт запись
SEQ_MEMORY_MODE     equ 0x04
CRTC_H_BLANK_END    equ 0x03            ; бит 7 — доступ к 10h, 11h
CRTC_V_RETRACE_END  equ 0x11            ; бит 7 — запрет записи 0..7
GC_SET_RESET        equ 0x00            ; цвет для записи
GC_ENABLE_SET_RESET equ 0x01            ; в каких плоскостях брать его
GC_DATA_ROTATE      equ 0x03
GC_READ_MAP         equ 0x04            ; какую плоскость читать
GC_MODE             equ 0x05            ; режим записи и чтения
GC_MISC             equ 0x06            ; окно памяти, текст/графика
GC_BIT_MASK         equ 0x08            ; какие пиксели байта менять
AC_PAS              equ 0x20            ; бит индекса AC: палитра у экрана

; --- Режимы ---
VGA_MODE_NONE       equ 0               ; VGA нет (монохромный адаптер и т. п.)
VGA_MODE_TEXT       equ 1
VGA_MODE_GFX        equ 2

GFX_WIDTH           equ 640
GFX_HEIGHT          equ 480
GFX_STRIDE          equ GFX_WIDTH / 8   ; 80 байт на строку в каждой плоскости
GFX_VRAM            equ 0xA0000
GFX_TRANSPARENT     equ 0xFF            ; «цвет» фона: не рисовать

VGA_FONT_CHARS      equ 256
VGA_FONT_STRIDE     equ 32              ; в плоскости 2 под символ — 32 байта
VGA_FONT_HEIGHT     equ 16              ; из них используются 16
VGA_TEXT_COLS       equ 80
VGA_TEXT_ROWS       equ 25
VGA_TEXT_SIZE       equ VGA_TEXT_COLS * VGA_TEXT_ROWS * 2

; GC_OUT индекс, значение (регистр или константа 8 бит) — запись в GC.
; Слово в порт 3CEh: младший байт — индекс, старший — в 3CFh. Портит AX, DX
%macro GC_OUT 2
        mov     dx, VGA_GC_INDEX
        mov     al, %1
        mov     ah, %2
        out     dx, ax
%endmacro

%macro SEQ_OUT 2
        mov     dx, VGA_SEQ_INDEX
        mov     al, %1
        mov     ah, %2
        out     dx, ax
%endmacro

        section .text

; ----------------------------------------------------------------------------
;  vga_init — запомнить состояние, оставленное BIOS, и шрифт
;  Работаем, только если BIOS оставил цветной текст 80×25 (иначе
;  vga_mode = VGA_MODE_NONE и графика недоступна).
; ----------------------------------------------------------------------------
vga_init:
        pushad
        mov     byte [vga_mode], VGA_MODE_NONE
        cmp     byte [con_mono], 0
        jne     .done
        cmp     dword [con_cols], VGA_TEXT_COLS
        jne     .done
        cmp     dword [con_rows], VGA_TEXT_ROWS
        jne     .done
        mov     edi, vga_bios_regs      ; регистры BIOS — для команды vga
        call    vga_read_regs
        call    vga_plane2_open         ; шрифт — из плоскости 2
..@vga_init.font:
        mov     esi, GFX_VRAM
        mov     edi, vga_font
        mov     ecx, VGA_FONT_CHARS * VGA_FONT_STRIDE / 4
        rep     movsd
..@vga_init.close:
        call    vga_plane2_close
        mov     byte [vga_mode], VGA_MODE_TEXT
.done:
        popad
        ret

; ----------------------------------------------------------------------------
;  vga_set_mode — включить режим
;  Вход: AL = VGA_MODE_TEXT или VGA_MODE_GFX
;  Выход: CF = 1 — VGA не поддерживается или неизвестный режим
;  Можно вызывать с запрещёнными прерываниями (паника) — не спит.
; ----------------------------------------------------------------------------
vga_set_mode:
        pushad
        cmp     byte [vga_mode], VGA_MODE_NONE
        je      .fail
..@vga_set_mode.which:
        cmp     al, VGA_MODE_TEXT
        je      .text
        cmp     al, VGA_MODE_GFX
        jne     .fail
        ; --- В графику ---
        cmp     byte [vga_mode], VGA_MODE_GFX
        je      .ok
..@vga_set_mode.shadow:
        pushfd                          ; консоль — в теневой буфер:
        cli                             ; копия экрана и переключение
        mov     esi, [con_vram]         ; con_vram атомарно для прерываний
        mov     edi, vga_shadow
        mov     ecx, VGA_TEXT_SIZE / 4
        rep     movsd
        mov     dword [con_vram], vga_shadow
        mov     byte [vga_mode], VGA_MODE_GFX
        popfd
        mov     esi, vga_mode_gfx
        call    vga_write_regs
        call    vga_set_palette
        mov     al, 0
        call    gfx_clear               ; во всех плоскостях — нули
        call    gfx_end                 ; GC — снова как в таблице
        jmp     .ok
.text:
        ; --- В текст ---
        cmp     byte [vga_mode], VGA_MODE_TEXT
        je      .ok
        mov     esi, vga_mode_text
        call    vga_write_regs
        call    vga_set_palette
        call    vga_plane2_open         ; шрифт — обратно в плоскость 2
        mov     esi, vga_font
        mov     edi, GFX_VRAM
        mov     ecx, VGA_FONT_CHARS * VGA_FONT_STRIDE / 4
        rep     movsd
..@vga_set_mode.close:
        call    vga_plane2_close
..@vga_set_mode.restore:
        pushfd
        cli
        mov     esi, vga_shadow         ; экран консоли — из теневого буфера
        mov     edi, VRAM_COLOR
        mov     ecx, VGA_TEXT_SIZE / 4
        rep     movsd
        mov     dword [con_vram], VRAM_COLOR
        mov     byte [vga_mode], VGA_MODE_TEXT
        popfd
        call    con_update_cursor
.ok:
        popad
        clc
        ret
.fail:
        popad
        stc
        ret

; vga_panic_text: паника в графике — вернуть текст, чтобы её было видно
vga_panic_text:
        cmp     byte [vga_mode], VGA_MODE_GFX
        jne     .done
        push    eax
        mov     al, VGA_MODE_TEXT
        call    vga_set_mode
        pop     eax
.done:
        ret

; ----------------------------------------------------------------------------
;  vga_write_regs — записать все регистры из таблицы режима
;  Вход: ESI -> таблица (VGA_REGS_SIZE байт: MISC, SEQ, CRTC, GC, AC)
; ----------------------------------------------------------------------------
vga_write_regs:
        pushad
        ; Sequencer — в сброс на время смены частоты (MISC): иначе
        ; память VGA может потерять содержимое
        SEQ_OUT SEQ_RESET, 0x01
..@vga_write_regs.misc:
        mov     dx, VGA_MISC_WRITE
        mov     al, [esi + VGA_T_MISC]
        out     dx, al
        mov     ecx, 1                  ; SEQ 1..4, затем 0 — снять сброс
.seq:
        mov     dx, VGA_SEQ_INDEX
        mov     al, cl
        mov     ah, [esi + VGA_T_SEQ + ecx]
        out     dx, ax
        inc     ecx
        cmp     ecx, VGA_SEQ_COUNT
        jb      .seq
        mov     ah, [esi + VGA_T_SEQ + SEQ_RESET]
        SEQ_OUT SEQ_RESET, ah
        ; CRTC: снять защиту записи регистров 0..7 (бит 7 регистра 11h) и
        ; открыть 10h–11h (бит 7 регистра 3), затем записать все 25
..@vga_write_regs.unlock:
        mov     dx, VGA_CRTC_INDEX
        mov     al, CRTC_H_BLANK_END
        out     dx, al
        inc     dx
        in      al, dx
        or      al, 0x80
        out     dx, al
        dec     dx
        mov     al, CRTC_V_RETRACE_END
        out     dx, al
        inc     dx
        in      al, dx
        and     al, 0x7F
        out     dx, al
        xor     ecx, ecx
.crtc:
        mov     dx, VGA_CRTC_INDEX
        mov     al, cl
        mov     ah, [esi + VGA_T_CRTC + ecx]
        out     dx, ax
        inc     ecx
        cmp     ecx, VGA_CRTC_COUNT
        jb      .crtc
        ; Graphics Controller
        xor     ecx, ecx
.gc:
        mov     dx, VGA_GC_INDEX
        mov     al, cl
        mov     ah, [esi + VGA_T_GC + ecx]
        out     dx, ax
        inc     ecx
        cmp     ecx, VGA_GC_COUNT
        jb      .gc
        ; Attribute Controller: один порт и для индекса, и для данных.
        ; Чтение 3DAh ставит триггер на «индекс». Индекс без бита PAS
        ; отключает палитру от экрана (экран чёрный) — только так можно
        ; писать регистры палитры; в конце — PAS = 1, экран включён
        mov     dx, VGA_INSTAT1
        in      al, dx
        xor     ecx, ecx
.ac:
        mov     dx, VGA_AC_INDEX
        mov     al, cl
        out     dx, al
        mov     al, [esi + VGA_T_AC + ecx]
        out     dx, al
        inc     ecx
        cmp     ecx, VGA_AC_COUNT
        jb      .ac
..@vga_write_regs.pas:
        mov     dx, VGA_INSTAT1
        in      al, dx
        mov     dx, VGA_AC_INDEX
        mov     al, AC_PAS
        out     dx, al
        popad
        ret

; ----------------------------------------------------------------------------
;  vga_read_regs — прочитать все регистры (в формате таблицы режима)
;  Вход: EDI -> буфер VGA_REGS_SIZE байт
; ----------------------------------------------------------------------------
vga_read_regs:
        pushad
        mov     dx, VGA_MISC_READ
        in      al, dx
        mov     [edi + VGA_T_MISC], al
..@vga_read_regs.groups:
        mov     bx, VGA_SEQ_INDEX
        mov     ecx, VGA_SEQ_COUNT
        lea     esi, [edi + VGA_T_SEQ]
        call    .group
        mov     bx, VGA_CRTC_INDEX
        mov     ecx, VGA_CRTC_COUNT
        lea     esi, [edi + VGA_T_CRTC]
        call    .group
        mov     bx, VGA_GC_INDEX
        mov     ecx, VGA_GC_COUNT
        lea     esi, [edi + VGA_T_GC]
        call    .group
        ; AC: индекс с PAS — экран не гаснет; данные — из 3C1h
        xor     ecx, ecx
.ac:
        mov     dx, VGA_INSTAT1
        in      al, dx
        mov     dx, VGA_AC_INDEX
        mov     al, cl
        or      al, AC_PAS
        out     dx, al
        mov     dx, VGA_AC_READ
        in      al, dx
        mov     [edi + VGA_T_AC + ecx], al
        inc     ecx
        cmp     ecx, VGA_AC_COUNT
        jb      .ac
        mov     dx, VGA_INSTAT1
        in      al, dx
        popad
        ret
; .group: BX = порт индекса, ECX = регистров, ESI -> куда
.group:
        xor     eax, eax
.reg:
        mov     dx, bx
        out     dx, al
        inc     dx
        push    eax
        in      al, dx
        mov     [esi], al
        pop     eax
        inc     esi
        inc     eax
        loop    .reg
        ret

; ----------------------------------------------------------------------------
;  vga_plane2_open / vga_plane2_close — доступ к плоскости 2 (шрифт)
;  В текстовом режиме память видна процессору «чётные-нечётные»: байты
;  по чётным адресам — в плоскость 0, по нечётным — в плоскость 1, окно —
;  B8000h. Чтобы добраться до шрифта, временно: запись — только в
;  плоскость 2, чтение — из неё, адресация плоская, окно — A0000h
;  (64 КиБ). close возвращает пять изменённых регистров как были.
; ----------------------------------------------------------------------------
vga_plane2_open:
        pushad
        mov     edi, vga_saved5
        mov     dx, VGA_SEQ_INDEX
        mov     al, SEQ_MAP_MASK
        call    .read
        mov     al, SEQ_MEMORY_MODE
        call    .read
        mov     dx, VGA_GC_INDEX
        mov     al, GC_READ_MAP
        call    .read
        mov     al, GC_MODE
        call    .read
        mov     al, GC_MISC
        call    .read
..@vga_plane2_open.seq:
        SEQ_OUT SEQ_MAP_MASK, 0x04      ; писать в плоскость 2
        SEQ_OUT SEQ_MEMORY_MODE, 0x06   ; без «чёт-нечет», без chain-4
..@vga_plane2_open.gc:
        GC_OUT  GC_READ_MAP, 2          ; читать плоскость 2
        GC_OUT  GC_MODE, 0x00           ; режим записи 0, без «чёт-нечет»
        GC_OUT  GC_MISC, 0x04           ; окно A0000h–AFFFFh, текст
        popad
        ret
.read:
        out     dx, al
        inc     dx
        push    eax
        in      al, dx
        stosb
        pop     eax
        dec     dx
        ret

vga_plane2_close:
        pushad
        mov     esi, vga_saved5
        SEQ_OUT SEQ_MAP_MASK, [esi]
        SEQ_OUT SEQ_MEMORY_MODE, [esi + 1]
        GC_OUT  GC_READ_MAP, [esi + 2]
        GC_OUT  GC_MODE, [esi + 3]
        GC_OUT  GC_MISC, [esi + 4]
        popad
        ret

; ----------------------------------------------------------------------------
;  vga_set_palette — 16 цветов в DAC
;  Регистр палитры AC номер i (i — цвет 0..15 в атрибуте или пикселе)
;  указывает строку DAC; в ней — R, G, B по 6 бит. Таблицы режимов
;  оставляют палитру AC такой, как у BIOS (00..05, 14h, 07, 38h..3Fh),
;  а сюда в эти строки DAC пишутся стандартные цвета EGA.
; ----------------------------------------------------------------------------
vga_set_palette:
        pushad
        mov     esi, vga_ega_colors
        xor     ecx, ecx
.color:
        mov     al, [vga_mode_text + VGA_T_AC + ecx] ; строка DAC
        mov     dx, VGA_DAC_WRITE_INDEX
        out     dx, al
        mov     dx, VGA_DAC_DATA
        lodsb
        out     dx, al                  ; R
        lodsb
        out     dx, al                  ; G
        lodsb
        out     dx, al                  ; B
        inc     ecx
        cmp     ecx, 16
        jb      .color
        popad
        ret

; ============================================================================
;  Графика 640×480×16
;
;  Пиксель — 4 бита, по одному в каждой из четырёх плоскостей, по одному
;  адресу A0000h + y·80 + x/8 (бит 7 − x mod 8). Процессор пишет байт —
;  а VGA решает, что делать с каждой плоскостью. Используется режим
;  записи 0 с Set/Reset:
;    - GC Set/Reset = цвет, Enable Set/Reset = 1111b: в каждую плоскость
;      идёт бит цвета, а не бит записанного байта;
;    - GC Bit Mask: какие из 8 пикселей байта менять; остальные берутся
;      из защёлок (latches) — копии байта всех плоскостей, которую VGA
;      делает при каждом чтении. Поэтому перед записью байт читается.
;  Так один MOV меняет нужные пиксели во всех четырёх плоскостях сразу.
; ============================================================================

; gfx_begin: BL = цвет. Set/Reset для рисования (портит AX, DX)
gfx_begin:
        GC_OUT  GC_SET_RESET, bl
        GC_OUT  GC_ENABLE_SET_RESET, 0x0F
        ret

; gfx_end: Set/Reset выключить, маска — все пиксели (как в таблице режима)
gfx_end:
        push    eax
        push    edx
        GC_OUT  GC_SET_RESET, 0
        GC_OUT  GC_ENABLE_SET_RESET, 0
        GC_OUT  GC_BIT_MASK, 0xFF
        pop     edx
        pop     eax
        ret

; GFX_MASK: AH = маска пикселей (портит AL, DX)
%macro GFX_MASK 0
        mov     dx, VGA_GC_INDEX
        mov     al, GC_BIT_MASK
        out     dx, ax
%endmacro

; ----------------------------------------------------------------------------
;  gfx_pixel — поставить точку
;  Вход: EAX = x, EDX = y, CL = цвет. Вне экрана — ничего.
; ----------------------------------------------------------------------------
gfx_pixel:
        pushad
        cmp     eax, GFX_WIDTH
        jae     .done
        cmp     edx, GFX_HEIGHT
        jae     .done
        imul    edi, edx, GFX_STRIDE
        mov     ebx, eax
        shr     ebx, 3
        lea     edi, [edi + ebx + GFX_VRAM]
        mov     ebx, ecx                ; BL = цвет
        mov     ecx, eax
        and     ecx, 7
        mov     bh, 0x80
        shr     bh, cl                  ; BH = маска пикселя
        call    gfx_begin
        mov     ah, bh
        GFX_MASK
        mov     al, [edi]               ; загрузить защёлки
        mov     [edi], al
.done:
        popad
        ret

; ----------------------------------------------------------------------------
;  gfx_get_pixel — цвет точки
;  Вход: EAX = x, EDX = y. Выход: AL = цвет (вне экрана — 0)
;  Плоскости читаются по одной (GC Read Map Select), из каждой — бит.
; ----------------------------------------------------------------------------
gfx_get_pixel:
        push    ebx
        push    ecx
        push    edx
        push    esi
        cmp     eax, GFX_WIDTH
        jae     .outside
        cmp     edx, GFX_HEIGHT
        jae     .outside
        imul    esi, edx, GFX_STRIDE
        mov     ebx, eax
        shr     ebx, 3
        lea     esi, [esi + ebx + GFX_VRAM]
        mov     ecx, eax
        and     ecx, 7
        xor     cl, 7                   ; номер бита: 7 − x mod 8
        xor     bl, bl                  ; BL = цвет
        mov     bh, 3                   ; плоскости 3..0
.plane:
        GC_OUT  GC_READ_MAP, bh
        mov     al, [esi]
        shr     al, cl
        and     al, 1
        shl     bl, 1
        or      bl, al
        dec     bh
        jns     .plane
        movzx   eax, bl
        jmp     .done
.outside:
        xor     eax, eax
.done:
        pop     esi
        pop     edx
        pop     ecx
        pop     ebx
        ret

; ----------------------------------------------------------------------------
;  gfx_fill — закрасить прямоугольник
;  Вход: EAX = x, EDX = y, ECX = ширина, ESI = высота, BL = цвет
;  Обрезается краями экрана. В каждой строке: левый неполный байт,
;  полные байты (маска FFh: защёлки не нужны, REP STOSB) и правый.
; ----------------------------------------------------------------------------
gfx_fill:
        pushad
        ; Обрезка: x1 = min(x + w, 640), y1 = min(y + h, 480)
        cmp     eax, GFX_WIDTH
        jae     .done
        cmp     edx, GFX_HEIGHT
        jae     .done
        add     ecx, eax
        jc      .clip_x
        cmp     ecx, GFX_WIDTH
        jbe     .x_ok
.clip_x:
        mov     ecx, GFX_WIDTH
.x_ok:
        add     esi, edx
        jc      .clip_y
        cmp     esi, GFX_HEIGHT
        jbe     .y_ok
.clip_y:
        mov     esi, GFX_HEIGHT
.y_ok:
        cmp     ecx, eax
        jbe     .done                   ; ширина 0
        cmp     esi, edx
        jbe     .done
        mov     [gfx_y1], esi
        ; Байты и маски краёв
        mov     ebp, eax
        shr     ebp, 3                  ; EBP = левый байт
        mov     [gfx_bx0], ebp
        lea     edi, [ecx - 1]
        shr     edi, 3
        mov     [gfx_bx1], edi          ; правый байт
        push    ecx
        mov     ecx, eax
        and     ecx, 7
        mov     al, 0xFF
        shr     al, cl
        mov     [gfx_lmask], al
        pop     ecx
        dec     ecx
        and     ecx, 7
        xor     cl, 7
        mov     al, 0xFF
        shl     al, cl
        mov     [gfx_rmask], al
        cmp     ebp, edi                ; один байт — маски вместе
        jne     .colors
        and     [gfx_lmask], al
.colors:
        push    edx
        call    gfx_begin
        pop     edx
        imul    ebx, edx, GFX_STRIDE
        add     ebx, GFX_VRAM           ; EBX -> начало строки y
        mov     esi, edx                ; ESI = y
.row:
        mov     edi, ebx
        add     edi, [gfx_bx0]
        mov     ah, [gfx_lmask]
        GFX_MASK
        mov     al, [edi]
        mov     [edi], al
        inc     edi
..@gfx_fill.middle:
        mov     ecx, [gfx_bx1]
        sub     ecx, [gfx_bx0]
        jz      .next                   ; один байт
        dec     ecx
        jz      .right
        mov     ah, 0xFF
        GFX_MASK
        rep     stosb                   ; AL — любой: пишется цвет Set/Reset
.right:
        mov     ah, [gfx_rmask]
        GFX_MASK
        mov     al, [edi]
        mov     [edi], al
.next:
        add     ebx, GFX_STRIDE
        inc     esi
        cmp     esi, [gfx_y1]
        jb      .row
.done:
        popad
        ret

; gfx_clear: AL = цвет — весь экран
gfx_clear:
        pushad
        mov     bl, al
        xor     eax, eax
        xor     edx, edx
        mov     ecx, GFX_WIDTH
        mov     esi, GFX_HEIGHT
        call    gfx_fill
        popad
        ret

; ----------------------------------------------------------------------------
;  gfx_frame — рамка толщиной 1
;  Вход: EAX = x, EDX = y, ECX = ширина, ESI = высота, BL = цвет
; ----------------------------------------------------------------------------
gfx_frame:
        pushad
        cmp     ecx, 0
        je      .done
        cmp     esi, 0
        je      .done
        push    esi
        mov     esi, 1
        call    gfx_fill                ; верх
        pop     esi
        push    edx
        lea     edx, [edx + esi - 1]
        push    esi
        mov     esi, 1
        call    gfx_fill                ; низ
        pop     esi
        pop     edx
        push    ecx
        mov     ecx, 1
        call    gfx_fill                ; лево
        pop     ecx
        lea     eax, [eax + ecx - 1]
        mov     ecx, 1
        call    gfx_fill                ; право
.done:
        popad
        ret

; ----------------------------------------------------------------------------
;  gfx_line — отрезок (алгоритм Брезенхэма)
;  Вход: EAX = x0, EDX = y0, ECX = x1, ESI = y1, BL = цвет
;  Только целые: на каждом шаге по главной оси ошибка накапливает
;  смещение по второй; перевалила за половину — шаг и по второй.
; ----------------------------------------------------------------------------
gfx_line:
        pushad
        mov     [gfx_lx1], ecx
        mov     [gfx_ly1], esi
        ; dx = |x1 − x0|, sx = ±1; dy = −|y1 − y0|, sy = ±1
        mov     edi, ecx
        sub     edi, eax
        mov     dword [gfx_sx], 1
        jge     .dx_ok
        neg     edi
        mov     dword [gfx_sx], -1
.dx_ok:
        mov     [gfx_dx], edi
        mov     edi, esi
        sub     edi, edx
        mov     dword [gfx_sy], 1
        jge     .dy_ok
        neg     edi
        mov     dword [gfx_sy], -1
.dy_ok:
        neg     edi
        mov     [gfx_dy], edi           ; dy ≤ 0
        mov     ebp, [gfx_dx]
        add     ebp, edi                ; err = dx + dy
        mov     cl, bl
.step:
        call    gfx_pixel
        cmp     eax, [gfx_lx1]
        jne     .go
        cmp     edx, [gfx_ly1]
        je      .done
.go:
        lea     edi, [ebp + ebp]        ; e2 = 2·err
        cmp     edi, [gfx_dy]
        jl      .no_x
        add     ebp, [gfx_dy]
        add     eax, [gfx_sx]
.no_x:
        cmp     edi, [gfx_dx]
        jg      .step
        add     ebp, [gfx_dx]
        add     edx, [gfx_sy]
        jmp     .step
.done:
        popad
        ret

; ----------------------------------------------------------------------------
;  gfx_char — символ 8×16 шрифтом из плоскости 2 (сохранён в vga_font)
;  Вход: EAX = x (любой), EDX = y, BL = символ, BH = цвет, CL = фон
;        (GFX_TRANSPARENT — не закрашивать)
;  Строка символа — байт шрифта; при x, не кратном 8, она ложится на два
;  байта видеопамяти: левая часть (байт >> сдвиг) и правая (<< 8 − сдвиг).
; ----------------------------------------------------------------------------
gfx_char:
        pushad
        cmp     cl, GFX_TRANSPARENT
        je      .glyph
..@gfx_char.background:
        push    ebx
        push    ecx
        mov     bl, cl
        mov     ecx, 8
        mov     esi, VGA_FONT_HEIGHT
        call    gfx_fill
        pop     ecx
        pop     ebx
.glyph:
        movzx   esi, bl
        shl     esi, 5                  ; × VGA_FONT_STRIDE
        add     esi, vga_font           ; ESI -> строки символа
        mov     ecx, eax
        and     ecx, 7
        mov     [gfx_cshift], ecx       ; сдвиг внутри байта
        shr     eax, 3
        mov     ebp, eax                ; EBP = левый байт строки
        mov     bl, bh
        push    edx
        call    gfx_begin
        pop     edx
        mov     ecx, VGA_FONT_HEIGHT
.row:
        cmp     edx, GFX_HEIGHT
        jae     .done
        movzx   ebx, byte [esi]         ; строка шрифта
        test    ebx, ebx
        jz      .next
        cmp     ebp, GFX_STRIDE
        jae     .next                   ; правее экрана
        imul    edi, edx, GFX_STRIDE
        lea     edi, [edi + ebp + GFX_VRAM]
        push    ecx
        push    edx
        mov     ecx, [gfx_cshift]
        shl     ebx, 8
        shr     ebx, cl                 ; BH — левая часть, BL — правая
        mov     ah, bh
        GFX_MASK
        mov     al, [edi]               ; защёлки
        mov     [edi], al
        test    bl, bl
        jz      .row_done
        cmp     ebp, GFX_STRIDE - 1     ; правый байт — ещё на экране?
        jae     .row_done
        mov     ah, bl
        GFX_MASK
        mov     al, [edi + 1]
        mov     [edi + 1], al
.row_done:
        pop     edx
        pop     ecx
.next:
        inc     esi
        inc     edx
        loop    .row
.done:
        popad
        ret

; ----------------------------------------------------------------------------
;  gfx_text — строка символами 8×16
;  Вход: EAX = x, EDX = y, ESI -> строка ASCIIZ, BH = цвет, CL = фон
; ----------------------------------------------------------------------------
gfx_text:
        pushad
.next:
        mov     bl, [esi]
        test    bl, bl
        jz      .done
        call    gfx_char
        add     eax, 8
        inc     esi
        jmp     .next
.done:
        popad
        ret

        section .rodata
; Таблицы режимов: MISC, SEQ 0..4, CRTC 0..24, GC 0..8, AC 0..20.
; Значения — те же, что записывает VGA BIOS для режимов 03h и 12h.

; Текст 80×25: пиксельная частота 28 МГц (720 точек в строке: 80
; символов по 9 точек), 400 строк, символ 9×16, окно B8000h, «чёт-нечет»
vga_mode_text:
        db      0x67                    ; MISC: 28 МГц, порты 3Dx, синхр. 400 строк
        db      0x03, 0x00, 0x03, 0x00, 0x02 ; SEQ: символ 9 точек; плоскости 0,1
        db      0x5F, 0x4F, 0x50, 0x82, 0x55, 0x81, 0xBF, 0x1F ; CRTC 00..07
        db      0x00, 0x4F, 0x0D, 0x0E, 0x00, 0x00, 0x00, 0x00 ; 08..0F: 16 строк
        db      0x9C, 0x8E, 0x8F, 0x28, 0x1F, 0x96, 0xB9, 0xA3 ; на символ, курсор
        db      0xFF                                           ; 13..15
        db      0x00, 0x00, 0x00, 0x00, 0x00, 0x10, 0x0E, 0x0F, 0xFF ; GC: B8000h
        ; (GC 7, Color Don't Care, важен только в режиме чтения 1: у IBM
        ; здесь 00h, VGA BIOS в QEMU пишет 0Fh — берём как у него)
        db      0x00, 0x01, 0x02, 0x03, 0x04, 0x05, 0x14, 0x07 ; AC: палитра
        db      0x38, 0x39, 0x3A, 0x3B, 0x3C, 0x3D, 0x3E, 0x3F
        db      0x0C, 0x00, 0x0F, 0x08, 0x00 ; текст, мигание, сдвиг 8 (9-я точка)

; Графика 640×480×16: 25 МГц, 480 строк, 4 плоскости, окно A0000h
vga_mode_gfx:
        db      0xE3                    ; MISC: 25 МГц, синхр. 480 строк
        db      0x03, 0x01, 0x0F, 0x00, 0x06 ; SEQ: 8 точек; все 4 плоскости
        db      0x5F, 0x4F, 0x50, 0x82, 0x54, 0x80, 0x0B, 0x3E ; CRTC 00..07
        db      0x00, 0x40, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00 ; 08..0F
        db      0xEA, 0x8C, 0xDF, 0x28, 0x00, 0xE7, 0x04, 0xE3 ; 10..17
        db      0xFF
        db      0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x05, 0x0F, 0xFF ; GC: A0000h
        db      0x00, 0x01, 0x02, 0x03, 0x04, 0x05, 0x14, 0x07
        db      0x38, 0x39, 0x3A, 0x3B, 0x3C, 0x3D, 0x3E, 0x3F
        db      0x01, 0x00, 0x0F, 0x00, 0x00 ; графика

%if ($ - vga_mode_gfx) != VGA_REGS_SIZE || (vga_mode_gfx - vga_mode_text) != VGA_REGS_SIZE
  %error "VGA mode table size"
%endif

; 16 цветов EGA: R, G, B по 6 бит (0..63)
vga_ega_colors:
        db      0x00, 0x00, 0x00        ; 0 чёрный
        db      0x00, 0x00, 0x2A        ; 1 синий
        db      0x00, 0x2A, 0x00        ; 2 зелёный
        db      0x00, 0x2A, 0x2A        ; 3 бирюзовый
        db      0x2A, 0x00, 0x00        ; 4 красный
        db      0x2A, 0x00, 0x2A        ; 5 фиолетовый
        db      0x2A, 0x15, 0x00        ; 6 коричневый
        db      0x2A, 0x2A, 0x2A        ; 7 светло-серый
        db      0x15, 0x15, 0x15        ; 8 тёмно-серый
        db      0x15, 0x15, 0x3F        ; 9 голубой
        db      0x15, 0x3F, 0x15        ; 10 светло-зелёный
        db      0x15, 0x3F, 0x3F        ; 11 светло-бирюзовый
        db      0x3F, 0x15, 0x15        ; 12 розовый
        db      0x3F, 0x15, 0x3F        ; 13 светло-фиолетовый
        db      0x3F, 0x3F, 0x15        ; 14 жёлтый
        db      0x3F, 0x3F, 0x3F        ; 15 белый

        section .bss
        alignb  4
vga_font        resb VGA_FONT_CHARS * VGA_FONT_STRIDE ; шрифт из плоскости 2
vga_shadow      resb VGA_TEXT_SIZE      ; экран консоли на время графики
vga_bios_regs   resb VGA_REGS_SIZE      ; регистры, оставленные BIOS
vga_saved5      resb 5
vga_mode        resb 1                  ; VGA_MODE_*
        alignb  4
gfx_y1          resd 1                  ; рабочие переменные рисования
gfx_bx0         resd 1                  ; (рисует только ядро, без сна)
gfx_bx1         resd 1
gfx_cshift      resd 1
gfx_dx          resd 1
gfx_dy          resd 1
gfx_sx          resd 1
gfx_sy          resd 1
gfx_lx1         resd 1
gfx_ly1         resd 1
gfx_lmask       resb 1
gfx_rmask       resb 1

        section .text
