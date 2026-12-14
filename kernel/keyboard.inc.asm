; ============================================================================
;  AsmOS
;  kernel/keyboard.inc.asm — драйвер клавиатуры
;
;  Устройство:
;
;    клавиатура ──► контроллер 8042 ──► IRQ 1 ──► kbd_irq
;                   (порты 60h, 64h)                 │
;                                       ответ клавиатуры (FA, FE, EE)?
;                                         да ──► светодиоды, эхо
;                                         нет ─► kbd_decode (скан-код)
;                                                    │ событие
;                                                    ▼
;                         kbd_wait_event ◄── кольцевой буфер событий
;                         kbd_getchar, kbd_readline
;
;  Скан-коды. Клавиатура сообщает не символы, а номера клавиш: при нажатии
;  — код нажатия (make), при отпускании — код отпускания (break) = код
;  нажатия | 80h. Контроллер 8042 по умолчанию переводит коды клавиатуры
;  в «набор 1» — тот, что был у IBM PC/XT. Клавиши, появившиеся позже
;  (стрелки отдельным блоком, правые Ctrl и Alt), передаются с префиксом
;  E0h. Pause — особая последовательность из шести байт E1 1D 45 E1 9D C5,
;  и кода отпускания у неё нет.
;
;  Удерживаемая клавиша повторяет код нажатия (автоповтор, typematic) —
;  это обычные события «нажата».
;
;  kbd_decode не обращается к оборудованию: ему можно подавать скан-коды
;  из теста. Исключения — светодиоды и Ctrl+Alt+Del.
; ============================================================================

KBC_DATA_PORT   equ 0x60
KBC_STATUS_PORT equ 0x64
KBC_CMD_PORT    equ 0x64
KBC_ST_OBF      equ 0x01                ; в порту 60h есть байт для нас
KBC_ST_IBF      equ 0x02                ; контроллер ещё не забрал наш байт
KBC_CMD_RESET   equ 0xFE                ; импульс на линию сброса процессора

; Команды клавиатуре (пишутся в порт 60h) и её ответы
KBD_CMD_LEDS    equ 0xED                ; следующим байтом — светодиоды
KBD_CMD_ECHO    equ 0xEE                ; клавиатура отвечает EEh
KBD_REPLY_ACK   equ 0xFA                ; команда принята
KBD_REPLY_RESEND equ 0xFE               ; повторите
KBD_REPLY_ECHO  equ 0xEE
KBD_REPLY_ERR1  equ 0x00                ; переполнение буфера клавиатуры
KBD_REPLY_ERR2  equ 0xFF

; Светодиоды: биты байта после команды EDh
KBD_LED_SCROLL  equ 0x01
KBD_LED_NUM     equ 0x02
KBD_LED_CAPS    equ 0x04

; Состояние отправки светодиодов
LED_IDLE        equ 0
LED_WAIT_CMD    equ 1                   ; отправлена EDh, ждём FAh
LED_WAIT_DATA   equ 2                   ; отправлен байт светодиодов, ждём FAh

; Флаги клавиатуры BIOS (BDA 417h): в каком состоянии BIOS оставил
; переключатели
BDA_KBD_FLAGS   equ 0x417
BDA_KF_SCROLL   equ 0x10
BDA_KF_NUM      equ 0x20
BDA_KF_CAPS     equ 0x40

KBD_BUFFER_SIZE equ 64                  ; событий; степень двойки

KEYMAP_SIZE     equ 0x59                ; скан-коды 00h..58h

        section .text

; ----------------------------------------------------------------------------
;  kbd_init — подготовить клавиатуру и подключить IRQ 1
; ----------------------------------------------------------------------------
kbd_init:
        pushad
        ; Выбросить всё, что накопилось в контроллере (нажатия во время
        ; загрузки) — иначе первое прерывание принесёт старый байт
        mov     ecx, 16
.flush:
        in      al, KBC_STATUS_PORT
        test    al, KBC_ST_OBF
        jz      .flushed
        in      al, KBC_DATA_PORT
        loop    .flush
.flushed:
        ; Переключатели — как их оставил BIOS
        xor     eax, eax
        mov     dl, [BDA_KBD_FLAGS]
        test    dl, BDA_KF_CAPS
        jz      .no_caps
        or      al, KMOD_CAPS
.no_caps:
        test    dl, BDA_KF_NUM
        jz      .no_num
        or      al, KMOD_NUM
.no_num:
        test    dl, BDA_KF_SCROLL
        jz      .no_scroll
        or      al, KMOD_SCROLL
.no_scroll:
        mov     [kbd_locks], al

..@kbd_init.irq:
        mov     eax, IRQ_KEYBOARD
        mov     edx, kbd_irq
        call    irq_set_handler
        call    pic_unmask

        pushfd                          ; светодиоды — под CLI: состояние
        cli                             ; отправки меняет и kbd_irq
        call    kbd_update_leds
        popfd
        popad
        ret

; ----------------------------------------------------------------------------
;  kbd_irq — обработчик IRQ 1
;  Вход: EBX -> кадр прерывания. Регистры можно портить.
; ----------------------------------------------------------------------------
kbd_irq:
        in      al, KBC_STATUS_PORT
        test    al, KBC_ST_OBF
        jz      .done                   ; байта нет — ложное срабатывание
..@kbd_irq.aux:
        test    al, KBC_ST_AUX
        jnz     .done                   ; байт мыши — его заберёт IRQ 12
..@kbd_irq.read:
        in      al, KBC_DATA_PORT

..@kbd_irq.ack:
        cmp     al, KBD_REPLY_ACK
        je      .ack
..@kbd_irq.resend:
        cmp     al, KBD_REPLY_RESEND
        je      .resend
..@kbd_irq.echo:
        cmp     al, KBD_REPLY_ECHO
        je      .echo
..@kbd_irq.err:
        cmp     al, KBD_REPLY_ERR1
        je      .error
        cmp     al, KBD_REPLY_ERR2
        je      .error
        ; Не ответ — скан-код. (AAh — тоже ответ, «самотест пройден»,
        ; но AAh ещё и код отпускания левого Shift, а самотест бывает
        ; только после сброса клавиатуры. Поэтому AAh — скан-код.)
        jmp     kbd_decode

.ack:
        ; Подтверждение приходит на каждый байт команды светодиодов
        cmp     byte [kbd_led_state], LED_WAIT_CMD
        jne     .ack_data
        mov     al, [kbd_led_byte]
        call    kbd_send
        mov     byte [kbd_led_state], LED_WAIT_DATA
        ret
.ack_data:
        cmp     byte [kbd_led_state], LED_WAIT_DATA
        jne     .done
        mov     byte [kbd_led_state], LED_IDLE
        cmp     byte [kbd_led_pending], 0
        je      .done
        mov     byte [kbd_led_pending], 0
        jmp     kbd_update_leds         ; пока отправляли, состояние снова
                                        ; изменилось — отправить заново
.resend:
        mov     al, [kbd_last_sent]
        jmp     kbd_send
.echo:
        mov     [kbd_last_reply], al
        ret
.error:
        inc     dword [kbd_errors]
.done:
        ret

; ----------------------------------------------------------------------------
;  kbd_decode — обработать скан-код
;  Вход: AL = байт от клавиатуры. Регистры можно портить (вызывается из
;  kbd_irq и из тестов через kbd_decode_byte).
; ----------------------------------------------------------------------------
kbd_decode:
        ; --- Pause: E1 и ещё пять байт ---
        cmp     byte [kbd_e1_skip], 0
        je      .not_e1_tail
        dec     byte [kbd_e1_skip]
        jnz     .done
        mov     eax, KEY_PAUSE << KEV_KEY_SHIFT   ; последний байт — событие
        jmp     .push_with_mods
.not_e1_tail:
        cmp     al, 0xE1
        jne     .not_e1
..@kbd_decode.e1_start:
        mov     byte [kbd_e1_skip], 5
        ret
.not_e1:
        cmp     al, 0xE0
        jne     .not_e0
..@kbd_decode.e0_prefix:
        mov     byte [kbd_e0], 1
        ret
.not_e0:
        ; --- Код клавиши и признак отпускания ---
        movzx   ecx, al
        and     ecx, 0x7F               ; ECX = скан-код без бита отпускания
        movzx   esi, al
        and     esi, 0x80               ; ESI = 80h, если отпущена
        cmp     byte [kbd_e0], 0
        je      .key
        mov     byte [kbd_e0], 0
        ; E0 2A / E0 36 — «поддельный Shift»: клавиатура сама «отпускает»
        ; и «нажимает» Shift вокруг клавиш вроде Print Screen. Пропускаем.
..@kbd_decode.fake_shift:
        cmp     ecx, KEY_LSHIFT
        je      .done
        cmp     ecx, KEY_RSHIFT
        je      .done
        or      ecx, KEY_EXT
.key:
        ; --- Модификаторы: запомнить, нажат или отпущен ---
        mov     edi, kbd_shift_l
        cmp     ecx, KEY_LSHIFT
        je      .modifier
        mov     edi, kbd_shift_r
        cmp     ecx, KEY_RSHIFT
        je      .modifier
        mov     edi, kbd_ctrl_l
        cmp     ecx, KEY_LCTRL
        je      .modifier
        mov     edi, kbd_ctrl_r
        cmp     ecx, KEY_RCTRL
        je      .modifier
        mov     edi, kbd_alt_l
        cmp     ecx, KEY_LALT
        je      .modifier
        mov     edi, kbd_alt_r
        cmp     ecx, KEY_RALT
        je      .modifier

        ; --- Переключатели: по нажатию меняют состояние ---
..@kbd_decode.locks:
        test    esi, esi
        jnz     .event                  ; отпускание — просто событие
        mov     dl, KMOD_CAPS
        cmp     ecx, KEY_CAPSLOCK
        je      .toggle
        mov     dl, KMOD_NUM
        cmp     ecx, KEY_NUMLOCK
        je      .toggle
        mov     dl, KMOD_SCROLL
        cmp     ecx, KEY_SCROLLLOCK
        je      .toggle

        ; --- Ctrl+Alt+Del ---
..@kbd_decode.reboot_keys:
        cmp     ecx, KEY_DELETE
        je      .maybe_reboot
        cmp     ecx, KEY_KP_DOT         ; Del цифрового блока — тоже
        jne     .event
.maybe_reboot:
        call    kbd_modifiers
        and     al, KMOD_CTRL | KMOD_ALT
        cmp     al, KMOD_CTRL | KMOD_ALT
        jne     .event
        jmp     system_reboot

.modifier:
        test    esi, esi
        setz    byte [edi]              ; 1 — нажата, 0 — отпущена
        jmp     .event

.toggle:
        xor     [kbd_locks], dl
        call    kbd_update_leds         ; вызываемся под CLI (из IRQ или
                                        ; из теста) — так и надо

; --- Собрать событие: символ, код, модификаторы, признак отпускания ---
.event:
        xor     eax, eax
        test    esi, esi
        jnz     .no_char                ; у отпускания символа нет
        call    kbd_translate           ; ECX = код -> AL = символ
.no_char:
        mov     ah, cl                  ; код клавиши
        shl     esi, 24                 ; 80h -> бит 31
        or      eax, esi
.push_with_mods:
        push    eax
        call    kbd_modifiers           ; AL = модификаторы
        movzx   edx, al
        pop     eax
        shl     edx, KEV_MOD_SHIFT
        or      eax, edx
        jmp     kbd_push
.done:
        ret

; ----------------------------------------------------------------------------
;  kbd_modifiers — текущие модификаторы
;  Выход: AL = KMOD_*
; ----------------------------------------------------------------------------
kbd_modifiers:
        mov     al, [kbd_locks]
        mov     ah, [kbd_shift_l]
        or      ah, [kbd_shift_r]
        jz      .no_shift
        or      al, KMOD_SHIFT
.no_shift:
        mov     ah, [kbd_ctrl_l]
        or      ah, [kbd_ctrl_r]
        jz      .no_ctrl
        or      al, KMOD_CTRL
.no_ctrl:
        mov     ah, [kbd_alt_l]
        or      ah, [kbd_alt_r]
        jz      .no_alt
        or      al, KMOD_ALT
.no_alt:
        ret

; ----------------------------------------------------------------------------
;  kbd_translate — код клавиши -> символ (раскладка US)
;  Вход: ECX = код клавиши. Выход: AL = символ или 0. Портит EDX.
;
;  Порядок:
;    1. клавиши с E0h: Enter и «/» цифрового блока, остальные без символа;
;    2. цифровой блок 47h..53h (кроме «-» и «+»): цифры, если Num Lock
;       включён, а Shift не нажат (или наоборот), иначе это стрелки —
;       без символа;
;    3. основная таблица: обычная или с Shift;
;    4. Caps Lock меняет регистр только букв;
;    5. Ctrl с буквой даёт управляющий символ: Ctrl+A = 1 ... Ctrl+Z = 26.
; ----------------------------------------------------------------------------
kbd_translate:
        push    ebx
        call    kbd_modifiers
        mov     bl, al                  ; BL = модификаторы

        ; 1. Клавиши с префиксом E0h
        test    ecx, KEY_EXT
        jz      .not_ext
..@kbd_translate.ext:
        xor     eax, eax
        cmp     ecx, KEY_KP_ENTER
        jne     .ext_slash
        mov     al, 10
.ext_slash:
        cmp     ecx, KEY_KP_SLASH
        jne     .done
        mov     al, '/'
        jmp     .done

.not_ext:
        cmp     ecx, KEYMAP_SIZE
        jae     .nothing

        ; 2. Цифровой блок
        cmp     ecx, KEY_KP7
        jb      .table
        cmp     ecx, KEY_KP_DOT
        ja      .table
        cmp     ecx, KEY_KP_MINUS
        je      .table
        cmp     ecx, KEY_KP_PLUS
        je      .table
..@kbd_translate.numpad:
        mov     al, bl
        and     al, KMOD_NUM
        setnz   dl                      ; DL = Num Lock
        mov     al, bl
        and     al, KMOD_SHIFT
        setnz   dh                      ; DH = Shift
        xor     dl, dh
        jz      .nothing                ; навигация, не цифра
        mov     al, [keymap_numpad + ecx - KEY_KP7]
        jmp     .done

        ; 3. Основная таблица
.table:
        mov     al, [keymap_normal + ecx]
        test    bl, KMOD_SHIFT
        jz      .caps
        mov     al, [keymap_shift + ecx]

        ; 4. Caps Lock — только для букв
.caps:
        test    bl, KMOD_CAPS
        jz      .ctrl
        mov     dl, al
        or      dl, 0x20                ; к строчной
        cmp     dl, 'a'
        jb      .ctrl
        cmp     dl, 'z'
        ja      .ctrl
        xor     al, 0x20                ; поменять регистр

        ; 5. Ctrl + буква
.ctrl:
        test    bl, KMOD_CTRL
        jz      .done
        mov     dl, al
        or      dl, 0x20
        cmp     dl, 'a'
        jb      .done
        cmp     dl, 'z'
        ja      .done
        and     al, 0x1F
        jmp     .done

.nothing:
        xor     eax, eax
.done:
        movzx   eax, al
        pop     ebx
        ret

; ----------------------------------------------------------------------------
;  kbd_push — положить событие в кольцевой буфер
;  Вход: EAX = событие
;
;  Буфер — кольцо на KBD_BUFFER_SIZE событий. Пишет только обработчик
;  прерывания (двигает kbd_head), читает только основной код (двигает
;  kbd_tail). При одном писателе и одном читателе на однопроцессорной
;  машине запрет прерываний не нужен: писатель сначала кладёт событие,
;  потом сдвигает голову одной командой; читатель сначала забирает
;  событие, потом сдвигает хвост.
; ----------------------------------------------------------------------------
kbd_push:
        ; Ctrl+C при работающей на переднем плане программе — не символ,
        ; а приказ: программу завершить (как в терминалах Unix)
        mov     edx, eax
        and     edx, KEV_RELEASED | KEV_CHAR_MASK
        cmp     edx, 3                  ; нажатие, символ 03h
        jne     .store
..@kbd_push.kill:
        mov     edx, [foreground]
        test    edx, edx
        jz      .store                  ; переднего плана нет — монитору
        push    eax
        push    ebx
        mov     eax, edx
        call    proc_kill
        pop     ebx
        pop     eax
        ret
.store:
        mov     edx, [kbd_head]
        lea     ecx, [edx + 1]
        and     ecx, KBD_BUFFER_SIZE - 1
        cmp     ecx, [kbd_tail]
        je      .full                   ; голова догнала хвост
..@kbd_push.put:
        mov     [kbd_buffer + edx * 4], eax
        mov     [kbd_head], ecx
..@kbd_push.wakeup:
        push    eax
        mov     eax, kbd_buffer         ; канал ожидающих клавиатуру
        call    sched_wakeup
        pop     eax
        ret
.full:
        inc     dword [kbd_overflows]   ; событие теряется
        ret

; ----------------------------------------------------------------------------
;  kbd_poll — взять событие, если есть, не дожидаясь
;  Выход: EAX = событие и ZF = 0; или EAX = 0 и ZF = 1 — событий нет
; ----------------------------------------------------------------------------
kbd_poll:
        push    edx
        mov     edx, [kbd_tail]
        cmp     edx, [kbd_head]
        je      .empty
        mov     eax, [kbd_buffer + edx * 4]
        inc     edx
        and     edx, KBD_BUFFER_SIZE - 1
        mov     [kbd_tail], edx
        pop     edx
        or      eax, eax                ; событие не бывает нулём: в нём
        ret                             ; всегда есть код клавиши
.empty:
        xor     eax, eax
        pop     edx
        ret

; ----------------------------------------------------------------------------
;  kbd_wait_event — дождаться события
;  Выход: EAX = событие
;  Пока ждём, процесс спит на канале kbd_buffer (kbd_push будит). Если
;  задан kbd_idle_hook, процесс просыпается и по таймеру, раз в тик, и
;  вызывает его (так обновляется строка состояния монитора).
; ----------------------------------------------------------------------------
kbd_wait_event:
        push    edx
        pushfd
.again:
        cli                             ; проверка и засыпание — без
        call    kbd_poll                ; прерываний между ними
..@kbd_wait_event.ready:
        jnz     .done
        xor     edx, edx                ; без хука — спать до клавиши
        mov     eax, [kbd_idle_hook]
        test    eax, eax
        jz      .sleep
        sti
        call    eax
        cli
        call    kbd_poll                ; пока работал хук, могли нажать
        jnz     .done
        mov     edx, 1                  ; с хуком — не дольше тика
.sleep:
        mov     eax, kbd_buffer
        call    sched_sleep
        jmp     .again
.done:
        popfd
        pop     edx
        ret

; ----------------------------------------------------------------------------
;  kbd_getchar — дождаться нажатия клавиши с символом
;  Выход: EAX = символ (AL), остальные события пропускаются
; ----------------------------------------------------------------------------
kbd_getchar:
        call    kbd_wait_event
        test    eax, KEV_RELEASED
        jnz     kbd_getchar
        and     eax, KEV_CHAR_MASK
        jz      kbd_getchar
        ret

; ----------------------------------------------------------------------------
;  kbd_readline — прочитать строку с клавиатуры, показывая её на экране
;  Вход : EDI -> буфер, ECX = его размер (вместе с завершающим нулём)
;  Выход: EAX = длина строки (без нуля)
;  Правка: Backspace — стереть символ, Esc — стереть всю строку,
;  Enter — закончить. Управляющие символы (Ctrl+буква) не принимаются.
; ----------------------------------------------------------------------------
kbd_readline:
        push    ebx
        push    ecx
        push    edx
        dec     ecx                     ; место под ноль
        xor     ebx, ebx                ; EBX = длина
.next:
        call    kbd_getchar
..@kbd_readline.enter:
        cmp     al, 10
        je      .enter
..@kbd_readline.erase:
        cmp     al, 8
        je      .backspace
        cmp     al, 27
        je      .escape
..@kbd_readline.printable:
        cmp     al, ' '
..@kbd_readline.skip:
        jb      .next                   ; прочие управляющие — мимо
        cmp     ebx, ecx
        jae     .next                   ; буфер полон
..@kbd_readline.store:
        mov     [edi + ebx], al
        inc     ebx
        call    con_putc
        call    con_update_cursor
        jmp     .next
.backspace:
        test    ebx, ebx
        jz      .next
        dec     ebx
        call    .erase_one
        jmp     .next
.escape:
        test    ebx, ebx
        jz      .next
        dec     ebx
        call    .erase_one
        jmp     .escape
.enter:
        mov     byte [edi + ebx], 0
        mov     al, 10
        call    con_putc
        call    con_update_cursor
        mov     eax, ebx
        pop     edx
        pop     ecx
        pop     ebx
        ret

; Стереть символ слева от курсора: назад, пробел, назад
.erase_one:
        mov     al, 8
        call    con_putc
        mov     al, ' '
        call    con_putc
        mov     al, 8
        call    con_putc
        jmp     con_update_cursor

; ----------------------------------------------------------------------------
;  kbd_update_leds — привести светодиоды в соответствие с kbd_locks
;  Вызывать при запрещённых прерываниях.
;
;  Команда клавиатуре — два байта: EDh и байт светодиодов. Клавиатура
;  подтверждает каждый байт ответом FAh, который приходит прерыванием
;  IRQ 1. Ждать ответа здесь нельзя (мы сами внутри прерывания), поэтому
;  отправка — конечный автомат: kbd_update_leds отправляет EDh, а
;  остальное делает kbd_irq по приходу подтверждений.
; ----------------------------------------------------------------------------
kbd_update_leds:
        push    eax
        ; Байт светодиодов из переключателей
        xor     al, al
        test    byte [kbd_locks], KMOD_SCROLL
        jz      .l1
        or      al, KBD_LED_SCROLL
.l1:
        test    byte [kbd_locks], KMOD_NUM
        jz      .l2
        or      al, KBD_LED_NUM
.l2:
        test    byte [kbd_locks], KMOD_CAPS
        jz      .l3
        or      al, KBD_LED_CAPS
.l3:
        mov     [kbd_led_byte], al

..@kbd_update_leds.idle:
        cmp     byte [kbd_led_state], LED_IDLE
        je      .send
..@kbd_update_leds.pending:
        mov     byte [kbd_led_pending], 1   ; отправка уже идёт — повторим
        pop     eax                         ; после её окончания
        ret
.send:
        mov     al, KBD_CMD_LEDS
        call    kbd_send
        mov     byte [kbd_led_state], LED_WAIT_CMD
        pop     eax
        ret

; ----------------------------------------------------------------------------
;  kbd_send — отправить байт клавиатуре
;  Вход: AL = байт. Ждёт, пока контроллер освободит входной буфер
;  (не дольше 65535 опросов).
; ----------------------------------------------------------------------------
kbd_send:
        push    eax
        push    ecx
        mov     ah, al
        mov     ecx, 0xFFFF
.wait:
        in      al, KBC_STATUS_PORT
        test    al, KBC_ST_IBF
        jz      .ready
        loop    .wait
.ready:
        mov     al, ah
        out     KBC_DATA_PORT, al
        mov     [kbd_last_sent], al
        pop     ecx
        pop     eax
        ret

; ----------------------------------------------------------------------------
;  system_reboot — перезагрузить машину
;
;  Классический способ IBM AT: команда FEh контроллеру 8042 даёт импульс
;  на линию сброса процессора (бит 0 его выходного порта — тот самый,
;  который мы берегли, включая A20). Если не сработало (контроллера нет),
;  — тройная ошибка: пустая IDT и любое прерывание.
; ----------------------------------------------------------------------------
system_reboot:
        cli
        mov     ecx, 0xFFFF
.wait:
        in      al, KBC_STATUS_PORT
        test    al, KBC_ST_IBF
        jz      .ready
        loop    .wait
.ready:
        mov     al, KBC_CMD_RESET
        out     KBC_CMD_PORT, al
        mov     ecx, 0x100000           ; дать сбросу время
.delay:
        loop    .delay
..@system_reboot.triple_fault:
        lidt    [null_idt]              ; запасной путь: тройная ошибка
        int3
        hlt

; ============================================================================
;  Раскладка US. Таблицы по скан-кодам 00h..58h.
;  Enter = 10 (\n), Backspace = 8, Tab = 9, Esc = 27.
; ============================================================================
        section .rodata
keymap_normal:
        db 0,  27, '1','2','3','4','5','6','7','8','9','0','-','=', 8,  9   ; 00
        db 'q','w','e','r','t','y','u','i','o','p','[',']', 10, 0, 'a','s' ; 10
        db 'd','f','g','h','j','k','l',';',39, '`', 0, '\','z','x','c','v' ; 20
        db 'b','n','m',',','.','/', 0, '*', 0, ' ', 0,  0,  0,  0,  0,  0  ; 30
        db 0,  0,  0,  0,  0,  0,  0, '7','8','9','-','4','5','6','+','1'  ; 40
        db '2','3','0','.', 0,  0,  0,  0,  0                             ; 50
keymap_shift:
        db 0,  27, '!','@','#','$','%','^','&','*','(',')','_','+', 8,  9   ; 00
        db 'Q','W','E','R','T','Y','U','I','O','P','{','}', 10, 0, 'A','S' ; 10
        db 'D','F','G','H','J','K','L',':','"','~', 0, '|','Z','X','C','V' ; 20
        db 'B','N','M','<','>','?', 0, '*', 0, ' ', 0,  0,  0,  0,  0,  0  ; 30
        db 0,  0,  0,  0,  0,  0,  0, '7','8','9','-','4','5','6','+','1'  ; 40
        db '2','3','0','.', 0,  0,  0,  0,  0                             ; 50
; Цифровой блок 47h..53h при включённом Num Lock
keymap_numpad:
        db '7','8','9','-','4','5','6','+','1','2','3','0','.'

%if (keymap_shift - keymap_normal) != KEYMAP_SIZE
    %error "keymap_normal: неверная длина таблицы"
%endif
%if (keymap_numpad - keymap_shift) != KEYMAP_SIZE
    %error "keymap_shift: неверная длина таблицы"
%endif

        align   4
null_idt:
        dw      0                       ; предел 0: любое прерывание —
        dd      0                       ; исключение, и так до тройной ошибки

; ============================================================================
        section .bss
        alignb  4
kbd_buffer      resd KBD_BUFFER_SIZE    ; кольцо событий
kbd_head        resd 1                  ; куда писать (обработчик IRQ)
kbd_tail        resd 1                  ; откуда читать (основной код)
kbd_overflows   resd 1                  ; потеряно событий: буфер полон
kbd_errors      resd 1                  ; ответов 00h / FFh от клавиатуры
kbd_idle_hook   resd 1                  ; вызывается, пока ждём событие
kbd_shift_l     resb 1                  ; 1 — клавиша нажата
kbd_shift_r     resb 1
kbd_ctrl_l      resb 1
kbd_ctrl_r      resb 1
kbd_alt_l       resb 1
kbd_alt_r       resb 1
kbd_locks       resb 1                  ; KMOD_CAPS / NUM / SCROLL
kbd_e0          resb 1                  ; был префикс E0h
kbd_e1_skip     resb 1                  ; сколько байт Pause осталось
kbd_led_state   resb 1                  ; LED_*
kbd_led_byte    resb 1                  ; что отправляем
kbd_led_pending resb 1                  ; нужна ещё одна отправка
kbd_last_sent   resb 1                  ; для ответа FEh (повторить)
kbd_last_reply  resb 1                  ; последний ответ EEh (эхо)

        section .text
