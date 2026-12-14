; ============================================================================
;  AsmOS
;  boot/loader/a20.inc.asm — включение адресной линии A20
;
;  Зачем это нужно. У 8086 было 20 адресных линий (A0..A19) — 1 МиБ.
;  Адрес FFFF:0010 = 0x100000 не помещался в 20 бит и «заворачивался»
;  в 0x00000, и некоторые программы DOS на это рассчитывали. У 286 и 386
;  адресных линий больше, и чтобы старые программы не сломались, IBM AT
;  при включении держит линию A20 принудительно в нуле. Пока A20 выключена,
;  бит 20 любого адреса равен 0: обращение к 0x100000 попадает в 0x000000,
;  к 0x300000 — в 0x200000, и т. д. Ядро, которое мы будем грузить на
;  1 МиБ, без включённой A20 работать не может.
;
;  Способы включения (пробуем по порядку, после каждого проверяем):
;    1. Уже включена — так делают многие BIOS.
;    2. INT 15h AX=2401h — функция BIOS. На машинах эпохи 386 её обычно
;       нет, на поздних есть.
;    3. Контроллер клавиатуры 8042 — классический способ IBM AT: линия
;       A20 выведена на бит 1 его «выходного порта». Есть на любой AT-
;       совместимой машине, в том числе на 386.
;    4. Порт 92h («System Control Port A», fast A20) — появился в PS/2,
;       есть на большинстве машин с начала 90-х. На старых ISA-платах
;       порта может не быть, поэтому пробуем его последним.
; ============================================================================

; Адрес для проверки «заворачивания»: байт 0000:7DFE (сигнатура VBR, уже
; не нужна) и его «двойник» на 1 МиБ выше — FFFF:7E0E = 0x107DFE.
A20_TEST_LOW_OFF    equ 0x7DFE          ; в сегменте 0x0000
A20_TEST_HIGH_OFF   equ 0x7E0E          ; в сегменте 0xFFFF

KBC_DATA            equ 0x60            ; порт данных 8042
KBC_STATUS          equ 0x64            ; чтение: состояние
KBC_COMMAND         equ 0x64            ; запись: команда
KBC_STAT_OBF        equ 0x01            ; выходной буфер полон (есть байт)
KBC_STAT_IBF        equ 0x02            ; входной буфер полон (занят)
KBC_CMD_DISABLE_KBD equ 0xAD
KBC_CMD_ENABLE_KBD  equ 0xAE
KBC_CMD_READ_OUT    equ 0xD0            ; прочитать выходной порт
KBC_CMD_WRITE_OUT   equ 0xD1            ; записать выходной порт
KBC_OUT_A20         equ 0x02            ; бит 1 выходного порта — A20

PORT_SYS_CTRL_A     equ 0x92
SYS_CTRL_RESET      equ 0x01            ; бит 0 — сброс процессора!
SYS_CTRL_A20        equ 0x02            ; бит 1 — A20

; ----------------------------------------------------------------------------
;  a20_check — включена ли A20
;  Выход: CF = 0 — включена, CF = 1 — выключена. Регистры сохраняются.
;
;  Пишем разные значения в 0000:7DFE и FFFF:7E0E. Если A20 выключена, это
;  одна и та же ячейка, и второе значение затрёт первое. Исходные байты
;  восстанавливаем.
; ----------------------------------------------------------------------------
a20_check:
        pusha
        push    ds
        push    es

        xor     ax, ax
        mov     ds, ax                  ; DS = 0x0000
        not     ax
        mov     es, ax                  ; ES = 0xFFFF
        mov     si, A20_TEST_LOW_OFF
        mov     di, A20_TEST_HIGH_OFF

        mov     bl, [ds:si]             ; сохраняем исходные байты
        mov     bh, [es:di]
        mov     byte [ds:si], 0x00
        mov     byte [es:di], 0xFF
..@a20_check.compare:
        cmp     byte [ds:si], 0xFF      ; ZF = 1 — память «завернулась»
..@a20_check.restore:
        mov     [es:di], bh             ; восстанавливаем (MOV не меняет
        mov     [ds:si], bl             ; флаги)

        pop     es
        pop     ds
        popa
        je      .disabled
        clc
        ret
.disabled:
        stc
        ret

; ----------------------------------------------------------------------------
;  a20_wait — ждать, пока A20 включится (контроллер 8042 делает это не
;  мгновенно). Выход: CF = 0 — включена, CF = 1 — так и не включилась.
; ----------------------------------------------------------------------------
a20_wait:
        push    cx
        mov     cx, 0xFFFF
.retry:
        call    a20_check
        jnc     .done
        out     0x80, al                ; задержка ~1 мкс: порт 80h — POST-
        loop    .retry                  ; индикатор, запись в него безвредна
        stc
.done:
        pop     cx
        ret

; ----------------------------------------------------------------------------
;  enable_a20
;  Выход: CF = 0 — включена, AL = способ (A20_*)
;         CF = 1 — не удалось ни одним способом
; ----------------------------------------------------------------------------
enable_a20:
%ifdef A20_TEST
        ; ОТЛАДКА (make LOADERFLAGS=-DA20_TEST=n): выключаем A20 через
        ; порт 92h и пропускаем все способы с номером меньше n.
        ; Так в эмуляторе, где BIOS уже включил A20, можно проверить
        ; каждый способ по отдельности.
        in      al, PORT_SYS_CTRL_A
        and     al, ~(SYS_CTRL_A20 | SYS_CTRL_RESET) & 0xFF
        out     PORT_SYS_CTRL_A, al
%else
  %define A20_TEST 0
%endif

%if A20_TEST <= 1
        mov     al, A20_ALREADY
        call    a20_check
        jnc     .done
%endif

%if A20_TEST <= 2
        ; --- BIOS ---
..@enable_a20.bios:
        mov     ax, 0x2401
        int     0x15                    ; результат не важен — проверим сами
        mov     al, A20_BIOS
        call    a20_wait
        jnc     .done
%endif

%if A20_TEST <= 3
        ; --- Контроллер клавиатуры ---
        call    a20_kbc
        mov     al, A20_KBC
        call    a20_wait
        jnc     .done
%endif

        ; --- Порт 92h ---
        call    a20_fast
        mov     al, A20_FAST
        call    a20_wait
.done:
        ret

; ----------------------------------------------------------------------------
;  a20_kbc — включение через контроллер клавиатуры 8042
;
;  Выходной порт 8042 — это 8 линий, разведённых по плате:
;    бит 0 — сброс процессора (0 = сброс!), бит 1 — A20, остальные —
;    служебные линии клавиатуры и мыши.
;  Поэтому нельзя просто записать в него константу: сначала читаем,
;  меняем только бит 1, записываем обратно.
;
;  Последовательность:
;    AD          отключить клавиатуру, чтобы нажатия не мешали обмену
;    D0 -> чтение 60h   прочитать выходной порт
;    D1 -> запись 60h   записать выходной порт с установленным битом 1
;    AE          включить клавиатуру
;  Перед каждой записью ждём, пока контроллер освободит входной буфер.
; ----------------------------------------------------------------------------
a20_kbc:
        pusha
        cli                             ; обработчик клавиатуры BIOS не
                                        ; должен читать порт 60h за нас
        call    kbc_wait_write
        jc      .exit
        mov     al, KBC_CMD_DISABLE_KBD
        out     KBC_COMMAND, al

..@a20_kbc.flush:
        call    kbc_flush               ; выбросить нажатые ранее клавиши

..@a20_kbc.read_out:
        call    kbc_wait_write
        jc      .enable_kbd
        mov     al, KBC_CMD_READ_OUT
        out     KBC_COMMAND, al
        call    kbc_wait_read
        jc      .enable_kbd
        in      al, KBC_DATA
        mov     ah, al                  ; AH = текущий выходной порт

..@a20_kbc.write_out:
        call    kbc_wait_write
        jc      .enable_kbd
        mov     al, KBC_CMD_WRITE_OUT
        out     KBC_COMMAND, al
        call    kbc_wait_write
        jc      .enable_kbd
        mov     al, ah
        or      al, KBC_OUT_A20 | 0x01  ; A20 = 1; бит сброса тоже 1 —
        out     KBC_DATA, al            ; на всякий случай

.enable_kbd:
        call    kbc_wait_write
        jc      .exit
        mov     al, KBC_CMD_ENABLE_KBD
        out     KBC_COMMAND, al
        call    kbc_wait_write
.exit:
        sti
        popa
        ret

; kbc_wait_write — ждать, пока входной буфер 8042 освободится.
; CF = 1 — тайм-аут (контроллера нет или он завис).
kbc_wait_write:
        push    ax
        push    cx
        mov     cx, 0xFFFF
.poll:
        in      al, KBC_STATUS
        test    al, KBC_STAT_IBF
        jz      .ready                  ; TEST сбросил CF
        loop    .poll
        stc
.ready:
        pop     cx
        pop     ax
        ret

; kbc_wait_read — ждать, пока в выходном буфере 8042 появится байт.
; CF = 1 — тайм-аут.
kbc_wait_read:
        push    ax
        push    cx
        mov     cx, 0xFFFF
.poll:
        in      al, KBC_STATUS
        test    al, KBC_STAT_OBF
        jnz     .ready                  ; TEST сбросил CF
        loop    .poll
        stc
.ready:
        pop     cx
        pop     ax
        ret

; kbc_flush — прочитать и выбросить всё, что лежит в выходном буфере.
; Иначе ответ на команду D0 можно спутать со старым скан-кодом.
kbc_flush:
        push    ax
        push    cx
        mov     cx, 16                  ; буфер 8042 — один байт, но после
.poll:                                  ; чтения может прийти следующий
        in      al, KBC_STATUS
        test    al, KBC_STAT_OBF
        jz      .done
        in      al, KBC_DATA
        out     0x80, al                ; небольшая задержка
        loop    .poll
.done:
        pop     cx
        pop     ax
        ret

; ----------------------------------------------------------------------------
;  a20_fast — включение через порт 92h
;  Бит 0 этого порта сбрасывает процессор, поэтому записываем его нулём.
; ----------------------------------------------------------------------------
a20_fast:
        push    ax
        in      al, PORT_SYS_CTRL_A
        test    al, SYS_CTRL_A20
        jnz     .done                   ; уже установлен
        or      al, SYS_CTRL_A20
        and     al, ~SYS_CTRL_RESET & 0xFF
        out     PORT_SYS_CTRL_A, al
.done:
        pop     ax
        ret
