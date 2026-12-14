; ============================================================================
;  AsmOS
;  kernel/event.inc.asm — события: «запрос отправлен — жду ответа»
;
;  Медленные устройства (диск, позже сеть, мышь) отвечают не сразу.
;  Запрос уходит в устройство, процессор свободен, а ответ приходит
;  прерыванием. Чтобы связать ответ с тем, кто его ждёт, служит событие:
;
;    1. тот, кто начинает операцию, заводит событие (event_alloc) и
;       получает его номер — ID;
;    2. ID отдаётся вызывающему: «вот номер, по нему узнаешь результат»;
;    3. обработчик прерывания, закончив работу, сигналит событие
;       (event_signal) и кладёт в него код результата;
;    4. вызывающий ждёт событие (event_wait) или время от времени
;       проверяет его (event_test), не останавливаясь.
;
;  С шага 14 event_wait усыпляет процесс (sched_sleep, канал — ID
;  события), а event_signal его будит (sched_wakeup): пока процесс ждёт
;  диск, процессор работает на другие процессы. Интерфейс остался тем же,
;  что и на шаге 11, когда ожидание было циклом HLT.
;
;  Номер события. Ячеек EVENT_SLOTS; ID = (поколение << 6) | ячейка.
;  Поколение растёт при каждом event_alloc. Если кто-то держит ID давно
;  освобождённого события, а ячейка уже отдана другому, ID не совпадёт
;  с сохранённым в ячейке, и чужое событие не будет ни ожидаться, ни
;  сигналиться по ошибке.
;
;  Состояния: FREE -> PENDING (event_alloc) -> SIGNALED (event_signal)
;             -> FREE (event_wait забрал результат, или event_free).
; ============================================================================

EVENT_SLOTS     equ 64
EVENT_SLOT_BITS equ 6                   ; 2^6 = 64
EVENT_SLOT_MASK equ EVENT_SLOTS - 1

EVENT_FREE      equ 0
EVENT_PENDING   equ 1
EVENT_SIGNALED  equ 2

; Коды event_wait сверх кодов того, кто сигналит событие
EVENT_E_INVALID equ 0xFFFFFFFF          ; нет такого события
EVENT_E_TIMEOUT equ 0xFFFFFFFE          ; не дождались (событие осталось)

struc event
.id     resd 1
.state  resd 1
.result resd 1
.spare  resd 1
endstruc

        section .text

; ----------------------------------------------------------------------------
;  event_alloc — завести событие
;  Выход: CF = 0 — EAX = ID; CF = 1 — свободных ячеек нет
; ----------------------------------------------------------------------------
event_alloc:
        push    ecx
        push    edi
        pushfd
        cli
        xor     ecx, ecx
        mov     edi, events
.find:
        cmp     dword [edi + event.state], EVENT_FREE
        je      .found
        add     edi, event_size
        inc     ecx
        cmp     ecx, EVENT_SLOTS
        jb      .find
        popfd
        pop     edi
        pop     ecx
        xor     eax, eax
        stc
        ret
.found:
        inc     dword [event_generation]
        mov     eax, [event_generation]
        shl     eax, EVENT_SLOT_BITS
        or      eax, ecx                ; ID (никогда не 0: поколение >= 1)
        mov     [edi + event.id], eax
        mov     dword [edi + event.result], 0
        mov     dword [edi + event.state], EVENT_PENDING
        inc     dword [events_used]
        popfd
        pop     edi
        pop     ecx
        clc
        ret

; ----------------------------------------------------------------------------
;  event_find — ячейка события по ID
;  Вход: EAX = ID. Выход: CF = 0 — EDI -> ячейка; CF = 1 — нет такого
;  Вызывать при запрещённых прерываниях.
; ----------------------------------------------------------------------------
event_find:
        mov     edi, eax
        and     edi, EVENT_SLOT_MASK
        shl     edi, 4                  ; event_size = 16
        add     edi, events
..@event_find.id_match:
        cmp     [edi + event.id], eax
        jne     .bad
        cmp     dword [edi + event.state], EVENT_FREE
        je      .bad
        clc
        ret
.bad:
        stc
        ret

; ----------------------------------------------------------------------------
;  event_signal — событие произошло
;  Вход: EAX = ID, EDX = код результата (0 — успех; смысл задаёт тот,
;        кто сигналит)
;  Выход: CF = 1 — нет такого события (его уже отменили — не ошибка
;         для того, кто сигналит: результат просто никому не нужен)
;  Можно вызывать из обработчика прерывания.
; ----------------------------------------------------------------------------
event_signal:
        push    edi
        pushfd
        cli
        call    event_find
        jc      .done
..@event_signal.pending:
        cmp     dword [edi + event.state], EVENT_PENDING
        jne     .twice
..@event_signal.result:
        mov     [edi + event.result], edx ; сначала результат,
        mov     dword [edi + event.state], EVENT_SIGNALED ; потом состояние
..@event_signal.wakeup:
        call    sched_wakeup            ; канал — ID (он в EAX)
        popfd
        pop     edi
        clc
        ret
.twice:                                 ; уже сигналено: первый результат
        stc                             ; остаётся
.done:
        popfd                           ; POPFD восстанавливает и CF —
        pop     edi                     ; поэтому флаг ставим заново
        stc
        ret

; ----------------------------------------------------------------------------
;  event_test — проверить, не ожидая
;  Вход: EAX = ID
;  Выход: CF = 1 — нет такого события;
;         иначе ZF = 1 — произошло (EDX = код результата), ZF = 0 — ещё нет
;  Событие остаётся: забрать его — event_wait (вернёт сразу) или
;  event_free.
; ----------------------------------------------------------------------------
event_test:
        push    edi
        pushfd
        cli
        call    event_find
        jc      .bad
        mov     edx, [edi + event.result]
        cmp     dword [edi + event.state], EVENT_SIGNALED
        jne     .pending
        popfd
        pop     edi
        cmp     eax, eax                ; ZF = 1, CF = 0
        ret
.pending:
        popfd
        pop     edi
        or      edi, edi                ; EDI -> ячейка, не 0: ZF = 0, CF = 0
        ret
.bad:
        popfd
        pop     edi
        stc
        ret

; ----------------------------------------------------------------------------
;  event_wait — ждать события
;  Вход: EAX = ID, EDX = предельное время в мс (0 — без предела)
;  Выход: EAX = код результата; CF = 0 — код 0 (успех), CF = 1 — иначе.
;         Особые коды: EVENT_E_INVALID — нет такого события,
;         EVENT_E_TIMEOUT — не дождались (событие осталось, его можно
;         ждать снова или освободить event_free).
;  Дождались — событие освобождается.
;  Вызывать при разрешённых прерываниях: иначе событие не наступит никогда.
;
;  Ожидание без потерь. Наивный цикл «проверить; уснуть» теряет сигнал,
;  пришедший между проверкой и засыпанием. Поэтому проверка идёт при CLI,
;  а sched_sleep помечает процесс спящим ещё при CLI: сигнал, пришедший
;  после, найдёт его уже в списке спящих и разбудит.
; ----------------------------------------------------------------------------
event_wait:
        push    ecx
        push    edi
        pushfd
        test    dword [esp], EFLAGS_IF
        jnz     .if_ok
..@event_wait.no_irq:
        KPANIC  `event_wait with interrupts disabled`
.if_ok:
..@event_wait.deadline:
        ; Срок в тиках: вверх до тика и ещё один — неполный первый тик
        xor     ecx, ecx                ; 0 — без срока
        test    edx, edx
        jz      .loop
        lea     ecx, [edx + TIMER_MS - 1]
        push    eax
        push    edx
        mov     eax, ecx
        xor     edx, edx
        mov     ecx, TIMER_MS
        div     ecx
        lea     ecx, [eax + 1]
        add     ecx, [timer_ticks]      ; ECX = тик-срок
        pop     edx
        pop     eax
        test    ecx, ecx
        jnz     .loop
        inc     ecx                     ; 0 занят под «без срока»
.loop:
        cli
        call    event_find
        jc      .invalid
..@event_wait.check:
        cmp     dword [edi + event.state], EVENT_SIGNALED
        je      .signaled
        test    ecx, ecx
        jz      .sleep
        mov     edi, [timer_ticks]
        sub     edi, ecx
        jns     .timeout                ; срок прошёл (разность со знаком)
.sleep:
        ; Уснуть до event_signal (или до срока). Проверка выше и засыпание
        ; идут при CLI: сигнал между ними не потеряется — sched_sleep
        ; разрешит прерывания, только когда процесс уже помечен спящим
        push    eax
        push    edx
        xor     edx, edx
        jecxz   .no_limit
        mov     edx, ecx
        sub     edx, [timer_ticks]      ; осталось тиков (> 0)
.no_limit:
        call    sched_sleep             ; EAX = канал = ID
        pop     edx
        pop     eax
        jmp     .loop
.signaled:
        mov     eax, [edi + event.result]
        mov     dword [edi + event.state], EVENT_FREE
        dec     dword [events_used]
        popfd                           ; IF как был (разрешены)
        pop     edi
        pop     ecx
        test    eax, eax
        jz      .ok
        stc
        ret
.ok:
        clc
        ret
.invalid:
        mov     eax, EVENT_E_INVALID
        jmp     .fail
.timeout:
        mov     eax, EVENT_E_TIMEOUT
.fail:
        popfd
        pop     edi
        pop     ecx
        stc
        ret

; ----------------------------------------------------------------------------
;  event_free — отказаться от события (ожидаемого или уже наступившего)
;  Вход: EAX = ID. Выход: CF = 1 — нет такого
;  Если событие потом всё-таки сигналят, event_signal его не найдёт.
; ----------------------------------------------------------------------------
event_free:
        push    edi
        pushfd
        cli
        call    event_find
        jc      .bad
        mov     dword [edi + event.state], EVENT_FREE
        dec     dword [events_used]
        popfd
        pop     edi
        clc
        ret
.bad:
        popfd
        pop     edi
        stc
        ret

        section .bss
        alignb  16
events              resb EVENT_SLOTS * event_size
event_generation    resd 1
events_used         resd 1              ; занятых ячеек

        section .text
