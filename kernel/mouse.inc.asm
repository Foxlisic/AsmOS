; ============================================================================
;  AsmOS
;  kernel/mouse.inc.asm — мышь PS/2
;
;  Мышь подключена ко второму («вспомогательному», AUX) порту того же
;  контроллера 8042, что и клавиатура: те же порты 60h (данные) и 64h
;  (состояние и команды), но своё прерывание — IRQ 12. Бит 5 регистра
;  состояния (AUX) говорит, чей байт лежит в порту 60h: 1 — мыши,
;  0 — клавиатуры.
;
;  Команду мыши нельзя просто записать в порт 60h — она уйдёт клавиатуре.
;  Перед каждым байтом для мыши контроллеру даётся команда D4h («следующий
;  байт — во второй порт»). Мышь отвечает на каждый байт подтверждением
;  FAh (ACK).
;
;  Мышь шлёт пакеты по 3 байта (с колесом — по 4):
;
;    байт 0:  Yo Xo Ys Xs 1  M  R  L    переполнение Y/X, знаки Y/X,
;                                       всегда 1, кнопки
;    байт 1:  X — 8 младших бит смещения (9-й — Xs)
;    байт 2:  Y — 8 младших бит смещения (9-й — Ys); вверх — плюс!
;    байт 3:  Z — колесо, 4 бита со знаком (только IntelliMouse, ID 3)
;
;  Смещения — относительные: мышь сообщает, на сколько сдвинулась, а
;  координату указателя ведёт драйвер (и ограничивает краями экрана).
;
;  Драйвер только собирает пакеты и кладёт события в очередь; рисует
;  указатель тот, кто события читает (сейчас — монитор, потом —
;  оконная система). Рисовать из обработчика прерывания нельзя: он мог
;  прервать рисование на середине, а у VGA одно состояние регистров на
;  всех.
; ============================================================================

; --- Контроллер 8042 (порты и биты — в keyboard.inc.asm) ---
KBC_ST_AUX          equ 0x20            ; байт в 60h — от мыши
KBC_CMD_READ_CFG    equ 0x20            ; прочитать байт конфигурации
KBC_CMD_WRITE_CFG   equ 0x60            ; записать байт конфигурации
KBC_CMD_AUX_DISABLE equ 0xA7
KBC_CMD_AUX_ENABLE  equ 0xA8
KBC_CMD_AUX_TEST    equ 0xA9            ; проверка порта: 00h — исправен
KBC_CMD_WRITE_KBD_OUT equ 0xD2          ; байт — как будто от клавиатуры
KBC_CMD_WRITE_AUX_OUT equ 0xD3          ; байт — как будто от мыши
KBC_CMD_WRITE_AUX   equ 0xD4            ; следующий байт — мыши
KBC_CFG_IRQ1        equ 0x01            ; прерывание от клавиатуры
KBC_CFG_IRQ12       equ 0x02            ; прерывание от мыши
KBC_CFG_AUX_CLOCK_OFF equ 0x20          ; порт мыши выключен

; --- Команды мыши ---
MOUSE_CMD_RESET     equ 0xFF            ; ответ: FAh, AAh (самотест), 00h (ID)
MOUSE_CMD_DEFAULTS  equ 0xF6
MOUSE_CMD_DISABLE   equ 0xF5            ; не слать пакеты
MOUSE_CMD_ENABLE    equ 0xF4            ; слать пакеты
MOUSE_CMD_RATE      equ 0xF3            ; + пакетов в секунду
MOUSE_CMD_GET_ID    equ 0xF2            ; ответ: FAh, ID
MOUSE_CMD_RESOLUTION equ 0xE8           ; + 0..3: 1, 2, 4, 8 отсчётов на мм
MOUSE_ACK           equ 0xFA
MOUSE_RESEND        equ 0xFE
MOUSE_SELFTEST_OK   equ 0xAA

MOUSE_ID_STANDARD   equ 0               ; 3 байта, 3 кнопки
MOUSE_ID_WHEEL      equ 3               ; IntelliMouse: 4 байта, колесо

; Биты байта 0 пакета
MP_LEFT             equ 0x01
MP_RIGHT            equ 0x02
MP_MIDDLE           equ 0x04
MP_ALWAYS1          equ 0x08
MP_X_SIGN           equ 0x10
MP_Y_SIGN           equ 0x20
MP_X_OVERFLOW       equ 0x40
MP_Y_OVERFLOW       equ 0x80

MOUSE_BUTTONS       equ MP_LEFT | MP_RIGHT | MP_MIDDLE
MOUSE_TIMEOUT       equ 100             ; тиков (1 с) на ответ мыши
MOUSE_QUEUE_SIZE    equ 64              ; событий; степень двойки

; Событие мыши
struc mouse_event
.x          resw 1                      ; координата указателя
.y          resw 1
.dx         resw 1                      ; сдвиг (со знаком; y — вниз плюс)
.dy         resw 1
.buttons    resb 1                      ; MP_LEFT | MP_RIGHT | MP_MIDDLE
.changed    resb 1                      ; какие кнопки изменились
.wheel      resb 1                      ; колесо (со знаком: направление прокрутки)
.pad        resb 5
endstruc

        section .text

; ----------------------------------------------------------------------------
;  mouse_init — найти и включить мышь
;  Вызывается после STI: ответы мыши ждём по тикам таймера. Мыши нет —
;  mouse_present = 0, система работает без неё.
;
;  1. Порт мыши включить, прерывание от него пока выключить.
;  2. Проверить порт (A9h).
;  3. Сброс мыши (FFh): FAh, AAh, ID.
;  4. Колесо: «тайный стук» частотами 200, 100, 80 — мышь IntelliMouse
;     после этого отвечает на GET_ID числом 3 и шлёт 4-байтные пакеты.
;  5. 100 пакетов в секунду, 4 отсчёта на мм, разрешить пакеты (F4h).
;  6. Только теперь — прерывание от мыши (конфигурация 8042 и PIC).
;  Пока прерывания от мыши нет, её ответы читаются опросом. Ответы
;  самого контроллера (байт конфигурации, A9h) приходят без бита AUX, и
;  их мог бы забрать обработчик клавиатуры, — эти шаги идут при CLI.
; ----------------------------------------------------------------------------
mouse_init:
        pushad
        mov     byte [mouse_present], 0
        mov     dword [mouse_max_x], GFX_WIDTH - 1
        mov     dword [mouse_max_y], GFX_HEIGHT - 1
        mov     dword [mouse_x], GFX_WIDTH / 2
        mov     dword [mouse_y], GFX_HEIGHT / 2
        ; --- 1, 2. Порт мыши ---
        pushfd
        cli
        mov     al, KBC_CMD_AUX_ENABLE
        call    kbc_command
        jc      .fail_cli
        call    kbc_read_config         ; AL = конфигурация
        jc      .fail_cli
        and     al, ~(KBC_CFG_AUX_CLOCK_OFF | KBC_CFG_IRQ12) & 0xFF
        mov     [mouse_kbc_config], al
        call    kbc_write_config
        jc      .fail_cli
..@mouse_init.aux_test:
        mov     al, KBC_CMD_AUX_TEST
        call    kbc_command
        jc      .fail_cli
        call    kbc_read_polled         ; ответ контроллера
        jc      .fail_cli
        test    al, al
        jnz     .fail_cli
        popfd
        ; --- 3. Сброс ---
        mov     al, MOUSE_CMD_RESET
        call    mouse_command
        jc      .fail
        call    mouse_read              ; AAh — самотест пройден
        jc      .fail
        cmp     al, MOUSE_SELFTEST_OK
        jne     .fail
        call    mouse_read              ; ID
        jc      .fail
        ; --- 4. Колесо ---
..@mouse_init.wheel:
        mov     al, 200
        call    mouse_set_rate
        mov     al, 100
        call    mouse_set_rate
        mov     al, 80
        call    mouse_set_rate
        mov     al, MOUSE_CMD_GET_ID
        call    mouse_command
        jc      .fail
        call    mouse_read
        jc      .fail
        mov     [mouse_id], al
        mov     byte [mouse_packet_size], 3
        cmp     al, MOUSE_ID_WHEEL
        jne     .rate
        mov     byte [mouse_packet_size], 4
.rate:
        ; --- 5. Частота, разрешение, пакеты ---
        mov     al, 100
        call    mouse_set_rate
        mov     al, MOUSE_CMD_RESOLUTION
        call    mouse_command
        mov     al, 2                   ; 4 отсчёта на мм
        call    mouse_command
        mov     al, MOUSE_CMD_ENABLE
        call    mouse_command
        jc      .fail
        ; --- 6. Прерывание ---
..@mouse_init.irq:
        mov     eax, IRQ_MOUSE
        mov     edx, mouse_irq
        call    irq_set_handler
        pushfd
        cli
        mov     byte [mouse_cycle], 0
        mov     al, [mouse_kbc_config]
        or      al, KBC_CFG_IRQ12
        mov     [mouse_kbc_config], al
        call    kbc_write_config
        popfd
        mov     eax, IRQ_MOUSE
        call    pic_unmask
        mov     byte [mouse_present], 1
        popad
        ret
.fail_cli:
        popfd
.fail:
        popad
        ret

; mouse_set_rate: AL = пакетов в секунду
mouse_set_rate:
        push    eax
        mov     al, MOUSE_CMD_RATE
        call    mouse_command
        pop     eax
        call    mouse_command
        ret

; ----------------------------------------------------------------------------
;  mouse_command — байт мыши (через D4h) и ждать подтверждения FAh
;  Вход: AL = байт. Выход: CF = 1 — нет ответа или ошибка
;  На FEh (повторите) — ещё попытка.
; ----------------------------------------------------------------------------
mouse_command:
        push    ecx
        push    edx
        mov     dl, al
        mov     ecx, 3                  ; попыток
.try:
        mov     al, KBC_CMD_WRITE_AUX
        call    kbc_command
        jc      .fail
        mov     al, dl
        call    kbc_write_data
        jc      .fail
        call    mouse_read
        jc      .fail
..@mouse_command.ack:
        cmp     al, MOUSE_ACK
        je      .ok
..@mouse_command.resend:
        cmp     al, MOUSE_RESEND
        jne     .fail
        loop    .try
.fail:
        pop     edx
        pop     ecx
        stc
        ret
.ok:
        pop     edx
        pop     ecx
        clc
        ret

; ----------------------------------------------------------------------------
;  mouse_read — дождаться байта от мыши (опросом, пока IRQ 12 выключено)
;  Выход: AL = байт; CF = 1 — нет за MOUSE_TIMEOUT
;  Байты клавиатуры (без бита AUX) не трогаем — их заберёт kbd_irq.
; ----------------------------------------------------------------------------
mouse_read:
        push    edx
        mov     edx, [timer_ticks]
        add     edx, MOUSE_TIMEOUT
.wait:
        in      al, KBC_STATUS_PORT
        and     al, KBC_ST_OBF | KBC_ST_AUX
        cmp     al, KBC_ST_OBF | KBC_ST_AUX
        je      .read
..@mouse_read.timeout_check:
        mov     eax, [timer_ticks]
        cmp     eax, edx
        jae     .timeout
        jmp     .wait
.read:
        in      al, KBC_DATA_PORT
        pop     edx
        clc
        ret
.timeout:
        pop     edx
        stc
        ret

; ----------------------------------------------------------------------------
;  Контроллер 8042: команды и данные (опрос, с ограничением ожидания)
;  kbc_command: AL -> порт 64h; kbc_write_data: AL -> порт 60h;
;  kbc_read_polled: AL <- порт 60h (любой байт, без проверки AUX);
;  kbc_read_config / kbc_write_config: AL — байт конфигурации.
;  Выход: CF = 1 — контроллер не ответил.
;  Ожидание — счётчиком (работает и при CLI, когда таймер стоит).
; ----------------------------------------------------------------------------
KBC_WAIT_LOOPS      equ 0x100000

kbc_wait_input:                         ; ждать, пока контроллер заберёт байт
        push    eax
        push    ecx
        mov     ecx, KBC_WAIT_LOOPS
.wait:
        in      al, KBC_STATUS_PORT
        test    al, KBC_ST_IBF
        jz      .ok
        loop    .wait
        pop     ecx
        pop     eax
        stc
        ret
.ok:
        pop     ecx
        pop     eax
        clc
        ret

kbc_command:
        call    kbc_wait_input
        jc      .done
        out     KBC_CMD_PORT, al
.done:
        ret

kbc_write_data:
        call    kbc_wait_input
        jc      .done
        out     KBC_DATA_PORT, al
.done:
        ret

kbc_read_polled:
        push    ecx
        mov     ecx, KBC_WAIT_LOOPS
.wait:
        in      al, KBC_STATUS_PORT
        test    al, KBC_ST_OBF
        jnz     .read
        loop    .wait
        pop     ecx
        stc
        ret
.read:
        in      al, KBC_DATA_PORT
        pop     ecx
        clc
        ret

kbc_read_config:
        mov     al, KBC_CMD_READ_CFG
        call    kbc_command
        jc      .done
        call    kbc_read_polled
.done:
        ret

kbc_write_config:
        push    eax
        mov     al, KBC_CMD_WRITE_CFG
        call    kbc_command
        pop     eax
        jc      .done
        call    kbc_write_data
.done:
        ret

; ----------------------------------------------------------------------------
;  mouse_irq — обработчик IRQ 12
;  Вход: EBX -> кадр. Регистры можно портить.
; ----------------------------------------------------------------------------
mouse_irq:
        in      al, KBC_STATUS_PORT
        test    al, KBC_ST_OBF
        jz      .spurious
        test    al, KBC_ST_AUX
        jz      .spurious               ; байт клавиатуры — для IRQ 1
..@mouse_irq.read:
        in      al, KBC_DATA_PORT
        jmp     mouse_byte
.spurious:
        inc     dword [mouse_spurious]
        ret

; ----------------------------------------------------------------------------
;  mouse_byte — очередной байт пакета
;  Вход: AL = байт. Вызывается из IRQ 12 (и из самопроверки).
;  Синхронизация: у байта 0 бит 3 всегда 1. Если пакет начинается с
;  байта без него, мы потеряли границу пакетов (байт пропал, мышь
;  подключили на ходу) — байт выбрасывается, пока не придёт подходящий.
; ----------------------------------------------------------------------------
mouse_byte:
        pushad
        movzx   ecx, byte [mouse_cycle]
        test    ecx, ecx
        jnz     .store
        test    al, MP_ALWAYS1
        jnz     .store
..@mouse_byte.resync:
        inc     dword [mouse_resyncs]
        jmp     .done
.store:
        mov     [mouse_packet + ecx], al
        inc     ecx
..@mouse_byte.complete:
        cmp     cl, [mouse_packet_size]
        jb      .more
        mov     byte [mouse_cycle], 0
        call    mouse_packet_done
        jmp     .done
.more:
        mov     [mouse_cycle], cl
.done:
        popad
        ret

; ----------------------------------------------------------------------------
;  mouse_packet_done — разобрать собранный пакет, сдвинуть указатель,
;  положить событие в очередь
; ----------------------------------------------------------------------------
mouse_packet_done:
        inc     dword [mouse_packets]
        movzx   ebx, byte [mouse_packet]
        test    bl, MP_X_OVERFLOW | MP_Y_OVERFLOW
        jz      .no_overflow
..@mouse_packet_done.overflow:
        inc     dword [mouse_overflows] ; сдвиг не поместился в 9 бит — не
        ret                             ; верим ему вовсе
.no_overflow:
        ; dx: 9 бит со знаком — байт 1 и бит знака из байта 0
        movzx   eax, byte [mouse_packet + 1]
        test    bl, MP_X_SIGN
        jz      .dx
        sub     eax, 256
.dx:
        movzx   edx, byte [mouse_packet + 2]
        test    bl, MP_Y_SIGN
        jz      .dy
        sub     edx, 256
.dy:
        neg     edx                     ; у мыши вверх — плюс, на экране — вниз
        ; колесо: 4 бита со знаком (у 4-байтного пакета)
..@mouse_packet_done.wheel:
        xor     ecx, ecx
        cmp     byte [mouse_packet_size], 4
        jne     .move
        mov     cl, [mouse_packet + 3]
        shl     cl, 4
        sar     cl, 4
        movsx   ecx, cl
.move:
        mov     [mouse_last_dx], eax
        mov     [mouse_last_dy], edx
        ; Указатель — в пределах экрана
        add     eax, [mouse_x]
        jns     .x_low
        xor     eax, eax
.x_low:
        cmp     eax, [mouse_max_x]
        jbe     .x_ok
        mov     eax, [mouse_max_x]
.x_ok:
        mov     [mouse_x], eax
        add     edx, [mouse_y]
        jns     .y_low
        xor     edx, edx
.y_low:
        cmp     edx, [mouse_max_y]
        jbe     .y_ok
        mov     edx, [mouse_max_y]
.y_ok:
        mov     [mouse_y], edx
        and     bl, MOUSE_BUTTONS
        mov     bh, [mouse_buttons]
        xor     bh, bl                  ; BH = изменившиеся кнопки
        mov     [mouse_buttons], bl
        call    mouse_queue_event       ; BL, BH, CL — кнопки, изменения, колесо
        ret

; ----------------------------------------------------------------------------
;  mouse_queue_event — событие в очередь
;  Вход: BL = кнопки, BH = изменившиеся, CL = колесо; координаты и сдвиг —
;  в mouse_x/y, mouse_last_dx/dy
;  Простое движение (кнопки не менялись, колесо стоит) склеивается с
;  последним ещё не прочитанным таким же событием: читателю, который не
;  успевает, важна текущая координата, а не каждый шаг. Поэтому очередь
;  переполняется, только если кнопками щёлкают быстрее, чем их читают.
; ----------------------------------------------------------------------------
mouse_queue_event:
        mov     esi, [mouse_q_head]
        cmp     esi, [mouse_q_tail]
        je      .new                    ; очередь пуста
        test    bh, bh
        jnz     .new
        test    cl, cl
        jnz     .new
        lea     edi, [esi - 1]          ; последнее событие
        and     edi, MOUSE_QUEUE_SIZE - 1
        shl     edi, 4
        add     edi, mouse_queue
        cmp     byte [edi + mouse_event.changed], 0
        jne     .new
        cmp     byte [edi + mouse_event.wheel], 0
        jne     .new
..@mouse_queue_event.merge:
        mov     eax, [mouse_last_dx]    ; склеить: сдвиги сложить,
        add     [edi + mouse_event.dx], ax ; координата — новая
        mov     eax, [mouse_last_dy]
        add     [edi + mouse_event.dy], ax
        jmp     .coords
.new:
        lea     eax, [esi + 1]
        and     eax, MOUSE_QUEUE_SIZE - 1
        cmp     eax, [mouse_q_tail]
        jne     .room
..@mouse_queue_event.lost:
        inc     dword [mouse_q_lost]    ; полна — событие теряется
        ret
.room:
        mov     edi, esi
        shl     edi, 4
        add     edi, mouse_queue
        mov     [mouse_q_head], eax
        mov     eax, [mouse_last_dx]
        mov     [edi + mouse_event.dx], ax
        mov     eax, [mouse_last_dy]
        mov     [edi + mouse_event.dy], ax
        mov     [edi + mouse_event.buttons], bl
        mov     [edi + mouse_event.changed], bh
        mov     [edi + mouse_event.wheel], cl
.coords:
        mov     eax, [mouse_x]
        mov     [edi + mouse_event.x], ax
        mov     eax, [mouse_y]
        mov     [edi + mouse_event.y], ax
        mov     eax, mouse_queue        ; разбудить ждущих мышь
        call    sched_wakeup
        ret

; ----------------------------------------------------------------------------
;  mouse_poll — взять событие из очереди
;  Вход: EDI -> буфер mouse_event_size. Выход: CF = 1 — событий нет
; ----------------------------------------------------------------------------
mouse_poll:
        pushfd
        push    ecx
        push    esi
        push    edi
        cli
        mov     esi, [mouse_q_tail]
        cmp     esi, [mouse_q_head]
        je      .empty
        lea     ecx, [esi + 1]
        and     ecx, MOUSE_QUEUE_SIZE - 1
        mov     [mouse_q_tail], ecx
        shl     esi, 4
        add     esi, mouse_queue
        mov     ecx, mouse_event_size / 4
        rep     movsd
        pop     edi
        pop     esi
        pop     ecx
        popfd
        clc
        ret
.empty:
        pop     edi
        pop     esi
        pop     ecx
        popfd
        stc
        ret

; mouse_flush: очистить очередь (координата и кнопки остаются)
mouse_flush:
        pushfd
        cli
        push    eax
        mov     eax, [mouse_q_head]
        mov     [mouse_q_tail], eax
        pop     eax
        popfd
        ret

; mouse_set_pos: EAX = x, EDX = y — поставить указатель (в пределах экрана)
mouse_set_pos:
        pushfd
        cli
        cmp     eax, [mouse_max_x]
        jbe     .x
        mov     eax, [mouse_max_x]
.x:
        cmp     edx, [mouse_max_y]
        jbe     .y
        mov     edx, [mouse_max_y]
.y:
        mov     [mouse_x], eax
        mov     [mouse_y], edx
        popfd
        ret

; ============================================================================
;  Указатель мыши в графике 640×480×16
;
;  Указатель рисуется поверх картинки, поэтому сначала сохраняется то,
;  что под ним: 19 строк по 3 байта (16 точек указателя со сдвигом до 7
;  ложатся на 3 байта) в каждой из 4 плоскостей. Убрать указатель —
;  вернуть эти байты на место. Двигать — убрать и нарисовать заново.
;  Кто рисует что-то ещё, сначала убирает указатель (cursor_hide), потом
;  показывает (cursor_show): иначе новый рисунок окажется «под» старым
;  сохранённым фоном.
; ============================================================================

CURSOR_HEIGHT       equ 19
CURSOR_BYTES        equ 3               ; байт на строку в каждой плоскости

; CURSOR_ROW "строка" — строка указателя: X — чёрная точка, o — белая,
; остальное — прозрачная. Даёт два слова: маски чёрных и белых точек
; (бит 15 — левая точка)
%macro CURSOR_ROW 1
  %assign %%black 0
  %assign %%white 0
  %assign %%i 1
  %rep %strlen(%1)
    %substr %%c %1 %%i
    %if %%c == 'X'
      %assign %%black %%black | (0x8000 >> (%%i - 1))
    %elif %%c == 'o'
      %assign %%white %%white | (0x8000 >> (%%i - 1))
    %endif
    %assign %%i %%i + 1
  %endrep
        dw      %%black, %%white
%endmacro

; ----------------------------------------------------------------------------
;  cursor_show — нарисовать указатель (горячая точка — левый верхний угол)
;  Вход: EAX = x, EDX = y. Уже показан — сначала убирается.
; ----------------------------------------------------------------------------
cursor_show:
        pushad
        cmp     byte [cursor_visible], 0
        je      .save
        call    cursor_hide
.save:
        mov     [cursor_x], eax
        mov     [cursor_y], edx
        ; --- Сохранить фон: плоскость за плоскостью ---
        mov     edi, cursor_saved
        xor     ebx, ebx                ; BL = плоскость
.plane:
        GC_OUT  GC_READ_MAP, bl
        mov     edx, [cursor_y]
        mov     ecx, CURSOR_HEIGHT
.save_row:
        call    cursor_row_addr         ; EDX = y -> ESI -> байт или CF
        jc      .save_skip
        push    ecx
        mov     ecx, CURSOR_BYTES
        mov     eax, [cursor_x]
        shr     eax, 3                  ; столбец байта
.save_byte:
        cmp     eax, GFX_STRIDE
        jae     .save_next
        mov     ah, [esi]
        mov     [edi], ah
        and     eax, 0xFF
.save_next:
        inc     esi
        inc     edi
        inc     eax
        loop    .save_byte
        pop     ecx
        jmp     .save_row_next
.save_skip:
        add     edi, CURSOR_BYTES
.save_row_next:
        inc     edx
        loop    .save_row
        inc     bl
        cmp     bl, 4
        jb      .plane
        ; --- Нарисовать: чёрные точки, потом белые ---
..@cursor_show.draw:
        mov     bl, 0
        mov     ebp, 0                  ; смещение маски в строке (0 — чёрные)
        call    .draw
        mov     bl, 15
        mov     ebp, 2                  ; белые
        call    .draw
        call    gfx_end
        mov     byte [cursor_visible], 1
        popad
        ret
; .draw: BL = цвет, EBP = 0 / 2 — какую маску строки брать
.draw:
        call    gfx_begin
        mov     edx, [cursor_y]
        mov     esi, cursor_shape
        mov     ecx, CURSOR_HEIGHT
.draw_row:
        push    ecx
        push    esi
        movzx   eax, word [esi + ebp]   ; маска строки, бит 15 — левая точка
        shl     eax, 16                 ; в биты 31..16
        mov     ecx, [cursor_x]
        and     ecx, 7
        shr     eax, cl                 ; байты 0, 1, 2 — биты 31..8
        push    eax
        call    cursor_row_addr         ; ESI -> первый байт строки
        pop     eax
        jc      .draw_next
        mov     edi, esi
        mov     ecx, [cursor_x]
        shr     ecx, 3                  ; ECX = столбец первого байта
        rol     eax, 8                  ; байт 0 (биты 31..24) — в AL
        call    .put
        rol     eax, 8                  ; байт 1
        call    .put
        rol     eax, 8                  ; байт 2
        call    .put
.draw_next:
        pop     esi
        pop     ecx
        add     esi, 4
        inc     edx
        loop    .draw_row
        ret
; .put: AL = маска, EDI -> байт, ECX = его столбец (за краем — пропуск)
.put:
        cmp     ecx, GFX_STRIDE
        jae     .put_next
        test    al, al
        jz      .put_next
        push    eax
        push    edx
        mov     ah, al
        GFX_MASK
        mov     al, [edi]               ; защёлки
        mov     [edi], al
        pop     edx
        pop     eax
.put_next:
        inc     edi
        inc     ecx
        ret

; ----------------------------------------------------------------------------
;  cursor_hide — убрать указатель: вернуть сохранённый фон
;  Пишем по одной плоскости (SEQ Map Mask), маска битов FFh, Set/Reset
;  выключен — байт процессора попадает в плоскость как есть.
; ----------------------------------------------------------------------------
cursor_hide:
        pushad
        cmp     byte [cursor_visible], 0
        je      .done
..@cursor_hide.gfx_end:
        call    gfx_end                 ; Set/Reset выкл., маска FFh
        mov     esi, cursor_saved
        mov     bl, 1                   ; маска плоскости
.plane:
        SEQ_OUT SEQ_MAP_MASK, bl
        mov     edx, [cursor_y]
        mov     ecx, CURSOR_HEIGHT
.row:
        push    esi
        call    cursor_row_addr         ; ESI -> байт строки
        mov     edi, esi
        pop     esi
        jc      .skip
        push    ecx
        mov     ecx, CURSOR_BYTES
        mov     eax, [cursor_x]
        shr     eax, 3
.byte:
        cmp     eax, GFX_STRIDE
        jae     .next
        mov     ah, [esi]
        mov     [edi], ah
        and     eax, 0xFF
.next:
        inc     esi
        inc     edi
        inc     eax
        loop    .byte
        pop     ecx
        jmp     .row_next
.skip:
        add     esi, CURSOR_BYTES
.row_next:
        inc     edx
        loop    .row
        shl     bl, 1
        cmp     bl, 0x10
        jb      .plane
        SEQ_OUT SEQ_MAP_MASK, 0x0F
        mov     byte [cursor_visible], 0
.done:
        popad
        ret

; cursor_row_addr: EDX = y -> ESI -> байт (x указателя) / 8 этой строки;
; CF = 1 — строка за нижним краем
cursor_row_addr:
        cmp     edx, GFX_HEIGHT
        jae     .outside
        imul    esi, edx, GFX_STRIDE
        push    eax
        mov     eax, [cursor_x]
        shr     eax, 3
        lea     esi, [esi + eax + GFX_VRAM]
        pop     eax
        clc
        ret
.outside:
        stc
        ret

        section .rodata
        align   4
cursor_shape:                           ; стрелка 11 × 19
        CURSOR_ROW "X"
        CURSOR_ROW "XX"
        CURSOR_ROW "XoX"
        CURSOR_ROW "XooX"
        CURSOR_ROW "XoooX"
        CURSOR_ROW "XooooX"
        CURSOR_ROW "XoooooX"
        CURSOR_ROW "XooooooX"
        CURSOR_ROW "XoooooooX"
        CURSOR_ROW "XooooooooX"
        CURSOR_ROW "XoooooooooX"
        CURSOR_ROW "XooooooXXXXX"
        CURSOR_ROW "XoooXooX"
        CURSOR_ROW "XooXXooX"
        CURSOR_ROW "XoX  XooX"
        CURSOR_ROW "XX   XooX"
        CURSOR_ROW "X     XooX"
        CURSOR_ROW "      XooX"
        CURSOR_ROW "       XX"

        section .bss
        alignb  4
mouse_x             resd 1              ; указатель
mouse_y             resd 1
mouse_max_x         resd 1              ; пределы (сейчас — 640 × 480)
mouse_max_y         resd 1
mouse_last_dx       resd 1
mouse_last_dy       resd 1
mouse_packets       resd 1              ; статистика
mouse_overflows     resd 1
mouse_resyncs       resd 1
mouse_spurious      resd 1
mouse_q_lost        resd 1
mouse_q_head        resd 1              ; очередь: пишет IRQ 12, читает
mouse_q_tail        resd 1              ; mouse_poll
mouse_queue         resb MOUSE_QUEUE_SIZE * mouse_event_size
cursor_x            resd 1
cursor_y            resd 1
cursor_saved        resb 4 * CURSOR_HEIGHT * CURSOR_BYTES
mouse_packet        resb 4
mouse_present       resb 1
mouse_id            resb 1
mouse_packet_size   resb 1
mouse_cycle         resb 1              ; номер ожидаемого байта пакета
mouse_buttons       resb 1
mouse_kbc_config    resb 1
cursor_visible      resb 1

        section .text
