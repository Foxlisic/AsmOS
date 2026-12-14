; ============================================================================
;  AsmOS
;  kernel/timer.inc.asm — системный таймер 8254 и динамик
;
;  Микросхема 8254 (PIT, Programmable Interval Timer) — три независимых
;  16-битных счётчика, на каждый подаётся частота 1 193 182 Гц (кварц
;  14,31818 МГц, делённый на 12 — наследие IBM PC). Счётчик считает от
;  заданного делителя до нуля и снова заряжается.
;
;    канал 0  выход на IRQ 0 — системный таймер
;    канал 1  исторически регенерация памяти, не трогаем
;    канал 2  выход на динамик (через вентиль в порту 61h)
;
;  Порты:  40h, 41h, 42h — данные каналов 0, 1, 2
;          43h          — управляющее слово (только запись)
;
;  Управляющее слово:
;    биты 7..6  канал (00, 01, 10)
;    биты 5..4  доступ: 11 — сначала младший байт делителя, затем старший
;    биты 3..1  режим: 010 — генератор импульсов (rate generator),
;                      011 — меандр (square wave)
;    бит  0     0 — двоичный счёт (1 — двоично-десятичный)
;
;  BIOS оставил канал 0 с делителем 65536: 18,2 прерывания в секунду,
;  тик ~55 мс. Ядро ставит 100 Гц: тик 10 мс — удобно считать время.
; ============================================================================

PIT_FREQUENCY   equ 1193182             ; входная частота счётчиков, Гц
PIT_CHANNEL0    equ 0x40
PIT_CHANNEL2    equ 0x42
PIT_COMMAND     equ 0x43

PIT_CMD_CH0     equ 00b << 6
PIT_CMD_CH2     equ 10b << 6
PIT_CMD_LATCH   equ 00b << 4            ; защёлкнуть текущее значение
PIT_CMD_LOHI    equ 11b << 4            ; младший, затем старший байт
PIT_CMD_RATE    equ 010b << 1           ; режим 2: генератор импульсов
PIT_CMD_SQUARE  equ 011b << 1           ; режим 3: меандр

TIMER_HZ        equ 100                 ; частота системного таймера
TIMER_MS        equ 1000 / TIMER_HZ     ; миллисекунд в тике
; Делитель с округлением: 1193182 / 100 = 11931,82 -> 11932,
; фактическая частота 99,9985 Гц — часы ядра отстают ~1 мс в минуту
TIMER_DIVISOR   equ (PIT_FREQUENCY + TIMER_HZ / 2) / TIMER_HZ

; Порт 61h (System Control Port B): биты управления динамиком
SPEAKER_PORT    equ 0x61
SPEAKER_GATE    equ 0x01                ; вентиль канала 2: счёт разрешён
SPEAKER_DATA    equ 0x02                ; выход канала 2 идёт на динамик

        section .text

; ----------------------------------------------------------------------------
;  timer_init — запрограммировать канал 0 на TIMER_HZ и подключить IRQ 0
; ----------------------------------------------------------------------------
timer_init:
        pushad
        mov     dword [timer_ticks], 0

        pushfd                          ; делитель пишется двумя байтами:
        cli                             ; прерывание между ними недопустимо
..@timer_init.mode:
        mov     al, PIT_CMD_CH0 | PIT_CMD_LOHI | PIT_CMD_RATE
        out     PIT_COMMAND, al
..@timer_init.divisor:
        mov     ax, TIMER_DIVISOR
        out     PIT_CHANNEL0, al        ; младший байт
        mov     al, ah
        out     PIT_CHANNEL0, al        ; старший байт
        popfd

..@timer_init.irq:
        mov     eax, IRQ_TIMER
        mov     edx, timer_irq
        call    irq_set_handler
        call    pic_unmask
        mov     byte [timer_ready], 1
        popad
        ret

; ----------------------------------------------------------------------------
;  timer_irq — обработчик IRQ 0, вызывается 100 раз в секунду
;  Вход: EBX -> кадр прерывания (не используется)
; ----------------------------------------------------------------------------
timer_irq:
        inc     dword [timer_ticks]     ; 32 бита при 100 Гц переполнятся
                                        ; через 497 суток
        ; Подписчики на тик (сторож диска и т. п.)
        xor     esi, esi
.hook:
        mov     edx, [timer_hooks + esi * 4]
        test    edx, edx
        jz      .hook_next
        push    esi
        call    edx
        pop     esi
.hook_next:
        inc     esi
        cmp     esi, TIMER_HOOKS
        jb      .hook

        ; Отложенное выключение динамика (см. speaker_beep)
..@timer_irq.speaker_check:
        mov     eax, [speaker_off_tick]
        test    eax, eax
        jz      .done
        cmp     [timer_ticks], eax      ; знак разности — см. timer_sleep
        js      .done
..@timer_irq.speaker_off:
        mov     dword [speaker_off_tick], 0
        call    speaker_off
.done:
        ret

; ----------------------------------------------------------------------------
;  timer_add_hook — вызывать подпрограмму на каждом тике (100 раз в секунду)
;  Вход: EDX = подпрограмма. Выход: CF = 1 — мест нет
;  Подпрограмма работает внутри IRQ 0 при запрещённых прерываниях: она
;  должна быть короткой и может портить любые регистры.
; ----------------------------------------------------------------------------
TIMER_HOOKS     equ 4

timer_add_hook:
        push    eax
        pushfd
        cli
        xor     eax, eax
.find:
        cmp     dword [timer_hooks + eax * 4], 0
        je      .found
        inc     eax
        cmp     eax, TIMER_HOOKS
        jb      .find
        popfd
        pop     eax
        stc
        ret
.found:
        mov     [timer_hooks + eax * 4], edx
        popfd
        pop     eax
        clc
        ret

; ----------------------------------------------------------------------------
;  timer_uptime_ms — время с запуска таймера
;  Выход: EAX = миллисекунды
; ----------------------------------------------------------------------------
timer_uptime_ms:
        mov     eax, [timer_ticks]
        imul    eax, TIMER_MS
        ret

; ----------------------------------------------------------------------------
;  timer_get_us — время с запуска таймера в микросекундах
;  Выход: EAX = микросекунды (32 бита: переполняется через 71 минуту,
;         для измерения интервалов берите разность — она верна и после
;         переполнения, если интервал короче 71 минуты)
;
;  Тик — 10 мс, а замерять хочется быстрее. Счётчик канала 0 тикает
;  с частотой 1 193 182 Гц (шаг 0,84 мкс) от TIMER_DIVISOR вниз до 1,
;  и его можно прочитать на ходу:
;      мкс = тики * 10000 + (TIMER_DIVISOR - счётчик) * 10000 / TIMER_DIVISOR
;
;  Защёлка (latch). Команда «защёлкнуть» в порт 43h фиксирует значение
;  счётчика, и два чтения порта 40h возвращают его младший и старший
;  байты — без защёлки счётчик мог бы измениться между ними.
;
;  Тонкость: счётчик уже перезарядился, а IRQ 0 ещё не обработан
;  (прерывания запрещены — мы сами сделали CLI). Тогда timer_ticks
;  отстаёт на один тик, и время «прыгнуло» бы назад на 10 мс. Признак:
;  запрос IRQ 0 висит в регистре IRR контроллера, а счётчик только что
;  начал новый круг (больше половины делителя). Тогда добавляем тик.
; ----------------------------------------------------------------------------
timer_get_us:
        push    ebx
        push    ecx
        push    edx
        pushfd
        cli
        mov     al, PIT_CMD_CH0 | PIT_CMD_LATCH
        out     PIT_COMMAND, al
..@timer_get_us.read_count:
        in      al, PIT_CHANNEL0        ; младший байт
        mov     cl, al
        in      al, PIT_CHANNEL0        ; старший байт
        mov     ch, al
        movzx   ecx, cx                 ; ECX = счётчик (TIMER_DIVISOR..1)
        mov     ebx, [timer_ticks]

..@timer_get_us.irr:
        mov     al, OCW3_READ_IRR       ; есть необработанный IRQ 0?
        out     PIC1_COMMAND, al
        in      al, PIC1_COMMAND
        test    al, 1 << IRQ_TIMER
        jz      .compute
        cmp     ecx, TIMER_DIVISOR / 2
        jbe     .compute
..@timer_get_us.lost_tick:
        inc     ebx                     ; тик уже наступил, но не сосчитан
.compute:
        popfd
        mov     eax, TIMER_DIVISOR
        sub     eax, ecx                ; прошло отсчётов в текущем тике
        jnc     .in_range
        xor     eax, eax                ; на всякий случай (счётчик > делителя)
.in_range:
        imul    eax, eax, TIMER_MS * 1000 ; < 11932 * 10000: в 32 бита влезает
        xor     edx, edx
        mov     ecx, TIMER_DIVISOR
        div     ecx                     ; EAX = мкс внутри тика
        imul    ebx, ebx, TIMER_MS * 1000
        add     eax, ebx
        pop     edx
        pop     ecx
        pop     ebx
        ret

; ----------------------------------------------------------------------------
;  timer_sleep — подождать
;  Вход: EAX = миллисекунды (округляются вверх до тиков)
;
;  Процесс засыпает (sched_sleep) со сроком; процессор тем временем
;  достаётся другим. Проснуться раньше срока процесс может, только если
;  его убивают (proc_kill) — тогда timer_sleep возвращается сразу.
;  Вызов при запрещённых прерываниях — почти наверняка ошибка в ядре:
;  ловим её сразу.
; ----------------------------------------------------------------------------
timer_sleep:
        pushad
        pushfd
        test    dword [esp], EFLAGS_IF
        jnz     .if_ok
        KPANIC  `timer_sleep called with interrupts disabled`
.if_ok:
        add     eax, TIMER_MS - 1
        xor     edx, edx
        mov     ecx, TIMER_MS
        div     ecx                     ; EAX = тиков
        mov     ebx, eax
        add     ebx, [timer_ticks]      ; до какого значения ждать
.wait:
        cli
        mov     esi, [cur_proc]
        cmp     dword [esi + proc.killed], 0
        jne     .done
        ; Осталось (цель − текущий) тиков. Знак разности, а не JB:
        ; так сравнение верно и после переполнения счётчика через 497
        ; суток (если цель ближе чем 2^31 тиков)
        mov     edx, ebx
        sub     edx, [timer_ticks]
        jle     .done
        mov     eax, timer_sleep        ; канал, который никто не будит
        call    sched_sleep
        jmp     .wait
.done:
        popfd
        popad
        ret

; ----------------------------------------------------------------------------
;  speaker_on — включить динамик
;  Вход: EAX = частота, Гц (20..20000)
;
;  Канал 2 в режиме меандра с делителем 1193182 / частота; бит 0 порта 61h
;  разрешает счёт канала 2, бит 1 подключает его выход к динамику.
; ----------------------------------------------------------------------------
speaker_on:
        pushad
        mov     ecx, eax
        mov     eax, PIT_FREQUENCY
        xor     edx, edx
        div     ecx                     ; EAX = делитель
        mov     ecx, eax
        pushfd
        cli
        mov     al, PIT_CMD_CH2 | PIT_CMD_LOHI | PIT_CMD_SQUARE
        out     PIT_COMMAND, al
        mov     al, cl
        out     PIT_CHANNEL2, al
        mov     al, ch
        out     PIT_CHANNEL2, al
        in      al, SPEAKER_PORT
        or      al, SPEAKER_GATE | SPEAKER_DATA
        out     SPEAKER_PORT, al
        popfd
        popad
        ret

; speaker_off — выключить динамик
speaker_off:
        push    eax
        in      al, SPEAKER_PORT
        and     al, ~(SPEAKER_GATE | SPEAKER_DATA) & 0xFF
        out     SPEAKER_PORT, al
        pop     eax
        ret

; ----------------------------------------------------------------------------
;  speaker_beep — короткий сигнал, не дожидаясь его конца
;  Вход: EAX = частота, Гц; EDX = длительность, мс
;  Динамик включается сразу, а выключает его timer_irq, когда наступит
;  нужный тик. Вызывающий не ждёт — консоль продолжает печатать.
; ----------------------------------------------------------------------------
speaker_beep:
        pushad
        call    speaker_on
        mov     eax, edx
        add     eax, TIMER_MS - 1
        xor     edx, edx
        mov     ecx, TIMER_MS
        div     ecx
        inc     eax                     ; хотя бы один полный тик
        add     eax, [timer_ticks]
        mov     [speaker_off_tick], eax
        popad
        ret

        section .bss
        alignb  4
timer_ticks         resd 1              ; тиков с запуска (по 10 мс)
timer_hooks         resd TIMER_HOOKS    ; подписчики на тик (0 — пусто)
speaker_off_tick    resd 1              ; когда выключить динамик (0 — не надо)
timer_ready         resb 1              ; 1 — таймер запущен

        section .text
