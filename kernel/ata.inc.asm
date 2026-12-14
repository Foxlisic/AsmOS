; ============================================================================
;  AsmOS
;  kernel/ata.inc.asm — жёсткий диск: ATA PIO по прерываниям
;
;  BIOS остался в реальном режиме, и с диском ядро работает само, через
;  порты контроллера IDE. Два канала, на каждом до двух устройств:
;
;     канал       порты         управление   IRQ   диски
;     первичный   1F0h..1F7h    3F6h         14    0 (master), 1 (slave)
;     вторичный   170h..177h    376h         15    2 (master), 3 (slave)
;
;  Регистры канала (смещение от базы):
;     +0 данные (16 бит)        +4 LBA 15..8  / цилиндр, младший байт
;     +1 ошибка / features      +5 LBA 23..16 / цилиндр, старший байт
;     +2 число секторов         +6 устройство: master/slave, LBA/CHS,
;     +3 LBA 7..0  / сектор        LBA 27..24 / головка
;     +7 состояние (чтение) / команда (запись)
;  Регистр управления (3F6h): запись — nIEN (запрет прерываний), SRST
;  (программный сброс); чтение — «альтернативное состояние»: то же, что
;  +7, но не снимает запрос прерывания.
;
;  PIO — данные идут через процессор (REP INSW / REP OUTSW), но не в
;  цикле ожидания: о готовности каждого сектора диск сообщает
;  прерыванием, и сектор переносит обработчик IRQ.
;
;  Асинхронная схема:
;    ata_read / ata_write   ставят запрос в очередь и СРАЗУ возвращают
;                           номер события (kernel/event.inc.asm);
;    IRQ 14/15              переносит сектора; последний сектор —
;                           событие сигналится с кодом результата;
;    event_wait / event_test — вызывающий ждёт или проверяет событие.
;  Запросы выполняются по одному, в порядке очереди; закончился один —
;  обработчик сразу запускает следующий.
;
;  Сторож: ata_tick на каждом тике таймера. Диск молчит дольше
;  ATA_TIMEOUT — запрос завершается с ATA_E_TIMEOUT, канал сбрасывается
;  (SRST), очередь идёт дальше. Зависший диск не вешает ядро.
;
;  Адресация. LBA28 — сектор по номеру. Старые диски (а на 386 они
;  встречаются) понимают только CHS — цилиндр, головку, сектор; для них
;  номер пересчитывается по геометрии из IDENTIFY.
;
;  Без DMA: каждый байт проходит через процессор. DMA (контроллер 8237
;  для ISA или Bus Master IDE для PCI) — позже, вместе с процессами,
;  когда процессору будет чем заняться, пока диск работает.
; ============================================================================

; --- Порты и регистры ---
ATA_PRIMARY_IO      equ 0x1F0
ATA_PRIMARY_CTRL    equ 0x3F6
ATA_SECONDARY_IO    equ 0x170
ATA_SECONDARY_CTRL  equ 0x376
IRQ_ATA_PRIMARY     equ 14
IRQ_ATA_SECONDARY   equ 15

ATA_REG_DATA        equ 0
ATA_REG_ERROR       equ 1
ATA_REG_COUNT       equ 2
ATA_REG_LBA0        equ 3               ; CHS: сектор
ATA_REG_LBA1        equ 4               ; CHS: цилиндр, младший байт
ATA_REG_LBA2        equ 5               ; CHS: цилиндр, старший байт
ATA_REG_DEVICE      equ 6
ATA_REG_STATUS      equ 7               ; чтение
ATA_REG_COMMAND     equ 7               ; запись

ATA_SR_BSY          equ 0x80            ; занят: остальные биты не верны
ATA_SR_DRDY         equ 0x40            ; готов принимать команды
ATA_SR_DF           equ 0x20            ; отказ устройства
ATA_SR_DRQ          equ 0x08            ; готов передать / принять данные
ATA_SR_ERR          equ 0x01            ; ошибка: подробности в +1

ATA_ER_ABRT         equ 0x04            ; команда отвергнута

ATA_CTRL_NIEN       equ 0x02            ; 1 — не выдавать прерывания
ATA_CTRL_SRST       equ 0x04            ; 1 — программный сброс канала

ATA_DEV_BASE        equ 0xA0            ; биты 7 и 5 — всегда 1 (наследие)
ATA_DEV_SLAVE       equ 0x10
ATA_DEV_LBA         equ 0x40

ATA_CMD_READ        equ 0x20            ; READ SECTORS (PIO)
ATA_CMD_WRITE       equ 0x30            ; WRITE SECTORS (PIO)
ATA_CMD_FLUSH       equ 0xE7            ; FLUSH CACHE (ATA-4+)
ATA_CMD_IDENTIFY    equ 0xEC

ATA_SECTOR          equ 512
ATA_MAX_COUNT       equ 256             ; секторов в одном запросе
ATA_LBA28_LIMIT     equ 0x10000000

; --- Коды результата (младший байт события; для ATA_E_DEVICE в битах
;     8..15 — регистр ошибки, в 16..23 — регистр состояния) ---
ATA_OK              equ 0
ATA_E_DEVICE        equ 1               ; диск сообщил об ошибке
ATA_E_PROTOCOL      equ 2               ; диск повёл себя не по протоколу
ATA_E_TIMEOUT       equ 3               ; диск не ответил вовремя
ATA_E_NODRIVE       equ 4               ; ata_read/ata_write: нет диска
ATA_E_RANGE         equ 5               ; ...: сектора за концом диска
ATA_E_BUSY          equ 6               ; ...: очередь или события кончились

; --- Сроки ---
ATA_TIMEOUT_TICKS   equ 5 * TIMER_HZ    ; 5 с на сектор (раскрутка диска)
ATA_RESET_TICKS     equ 10 * TIMER_HZ
ATA_INIT_TICKS      equ 2 * TIMER_HZ    ; IDENTIFY при запуске
ATA_DRQ_SPIN        equ 100000          ; первый DRQ записи — обычно сразу

ATA_DRIVES          equ 4
ATA_QUEUE           equ 8               ; запросов в очереди

ATA_TYPE_NONE       equ 0
ATA_TYPE_ATA        equ 1               ; жёсткий диск
ATA_TYPE_ATAPI      equ 2               ; CD-ROM и т. п. (пока не поддержан)

struc ata_drive
.type       resb 1                      ; ATA_TYPE_*
.lba        resb 1                      ; 1 — понимает LBA
.channel    resb 1                      ; 0 / 1
.slave      resb 1                      ; 0 / 1
.io         resw 1
.ctrl       resw 1
.sectors    resd 1                      ; всего секторов
.cyls       resw 1                      ; геометрия CHS
.heads      resw 1
.spt        resw 1
.spare      resw 1
.model      resb 41                     ; название, без хвостовых пробелов
            alignb 4
endstruc

; Фазы обработки очереди
ATA_PH_IDLE         equ 0               ; очередь пуста
ATA_PH_WAIT         equ 1               ; есть запрос, канал ещё занят
ATA_PH_RUN          equ 2               ; запрос выполняется, ждём IRQ
ATA_PH_WRITE_DRQ    equ 3               ; запись: ждём DRQ первого сектора
ATA_PH_RESET        equ 4               ; канал сбрасывается после сбоя

struc ata_req
.event      resd 1                      ; ID события
.drive      resd 1                      ; -> ata_drive
.lba        resd 1
.count      resd 1                      ; секторов осталось
.buffer     resd 1                      ; следующий сектор в памяти
.cmd        resd 1                      ; ATA_CMD_READ / WRITE / FLUSH
endstruc

        section .text

; ----------------------------------------------------------------------------
;  ata_init — найти диски, настроить прерывания
;  Вызывается при разрешённых прерываниях (сроки IDENTIFY — по тикам).
; ----------------------------------------------------------------------------
ata_init:
        pushad
        mov     dword [ata_timeout_ticks], ATA_TIMEOUT_TICKS
        mov     dword [ata_reset_ticks], ATA_RESET_TICKS
        xor     ebp, ebp                ; номер диска 0..3
.drive:
        mov     ebx, ebp
        imul    ebx, ebx, ata_drive_size
        add     ebx, ata_drives
        mov     eax, ebp
        shr     eax, 1
        mov     [ebx + ata_drive.channel], al
        mov     dx, [ata_channel_io + eax * 2]
        mov     [ebx + ata_drive.io], dx
        mov     dx, [ata_channel_ctrl + eax * 2]
        mov     [ebx + ata_drive.ctrl], dx
        mov     eax, ebp
        and     al, 1
        mov     [ebx + ata_drive.slave], al
        ; На время опроса прерывания от канала запрещены (nIEN)
        mov     al, ATA_CTRL_NIEN
        out     dx, al
        call    ata_identify
        inc     ebp
        cmp     ebp, ATA_DRIVES
        jb      .drive

        ; Обработчики и сторож
..@ata_init.handlers:
        mov     eax, IRQ_ATA_PRIMARY
        mov     edx, ata_irq_primary
        call    irq_set_handler
        mov     eax, IRQ_ATA_SECONDARY
        mov     edx, ata_irq_secondary
        call    irq_set_handler
        mov     edx, ata_tick
        call    timer_add_hook

        ; Каналы с дисками: разрешить прерывания у канала и в PIC
        xor     ecx, ecx
.channel:
        mov     ebx, ecx
        imul    ebx, ebx, 2 * ata_drive_size
        add     ebx, ata_drives
        cmp     byte [ebx + ata_drive.type], ATA_TYPE_ATA
        je      .enable
        cmp     byte [ebx + ata_drive_size + ata_drive.type], ATA_TYPE_ATA
        jne     .next_channel
.enable:
        mov     dx, [ata_channel_ctrl + ecx * 2]
        xor     al, al                  ; nIEN = 0
        out     dx, al
        mov     dx, [ata_channel_io + ecx * 2]
        add     dx, ATA_REG_STATUS
        in      al, dx                  ; снять возможный старый запрос
        movzx   eax, byte [ata_channel_irq + ecx]
        call    pic_unmask
.next_channel:
        inc     ecx
        cmp     ecx, 2
        jb      .channel
        popad
        ret

; ----------------------------------------------------------------------------
;  ata_identify — опросить устройство командой IDENTIFY
;  Вход: EBX -> ata_drive (channel, slave, io, ctrl заполнены)
;  Выход: поля type, lba, sectors, геометрия, model
; ----------------------------------------------------------------------------
ata_identify:
        pushad
        mov     byte [ebx + ata_drive.type], ATA_TYPE_NONE
        movzx   esi, word [ebx + ata_drive.io]

        ; Канала нет вовсе: «плавающая» шина читается как FFh
..@ata_identify.floating:
        lea     edx, [esi + ATA_REG_STATUS]
        in      al, dx
        cmp     al, 0xFF
        je      .done

        ; Выбрать устройство и подождать 400 нс, пока оно отзовётся
        mov     al, ATA_DEV_BASE
        cmp     byte [ebx + ata_drive.slave], 0
        je      .master
        or      al, ATA_DEV_SLAVE
.master:
        lea     edx, [esi + ATA_REG_DEVICE]
        out     dx, al
        call    ata_delay400

        xor     al, al                  ; адресные регистры = 0 (так велит
        lea     edx, [esi + ATA_REG_COUNT] ; стандарт: по ним потом видно
        out     dx, al                  ; ATAPI)
        inc     edx
        out     dx, al
        inc     edx
        out     dx, al
        inc     edx
        out     dx, al
        mov     al, ATA_CMD_IDENTIFY
        lea     edx, [esi + ATA_REG_COMMAND]
        out     dx, al
        call    ata_delay400
..@ata_identify.status:
        in      al, dx
        test    al, al                  ; 0 — устройства нет
        jz      .done
        cmp     al, 0xFF
        je      .done

        ; Ждать снятия BSY
        mov     ecx, ATA_INIT_TICKS
        add     ecx, [timer_ticks]
.busy:
        in      al, dx
        test    al, ATA_SR_BSY
        jz      .not_busy
        mov     edi, [timer_ticks]
        sub     edi, ecx
        jns     .done                   ; не дождались
        jmp     .busy
.not_busy:
        ; ATAPI (CD-ROM) на IDENTIFY отвечает отказом и подписью 14h/EBh
        ; в регистрах цилиндра
        push    eax
        lea     edx, [esi + ATA_REG_LBA1]
        in      al, dx
        mov     ah, al
        inc     edx
        in      al, dx
        or      ah, al
        pop     eax
        jz      .ata
        mov     byte [ebx + ata_drive.type], ATA_TYPE_ATAPI
        jmp     .done
.ata:
        lea     edx, [esi + ATA_REG_STATUS]
.drq:                                   ; ждать DRQ или ошибку
        in      al, dx
        test    al, ATA_SR_ERR
        jnz     .done
        test    al, ATA_SR_DRQ
        jnz     .read
        mov     edi, [timer_ticks]
        sub     edi, ecx
        jns     .done
        jmp     .drq
.read:
        mov     edi, ata_ident
        lea     edx, [esi + ATA_REG_DATA]
        mov     ecx, 256
        rep     insw                    ; 512 байт ответа

        ; Разбор: слово 49 бит 9 — LBA; 60..61 — секторов в LBA28;
        ; 1, 3, 6 — цилиндры, головки, секторы на дорожке
..@ata_identify.parse:
        mov     byte [ebx + ata_drive.type], ATA_TYPE_ATA
        mov     ax, [ata_ident + 1 * 2]
        mov     [ebx + ata_drive.cyls], ax
        mov     ax, [ata_ident + 3 * 2]
        mov     [ebx + ata_drive.heads], ax
        mov     ax, [ata_ident + 6 * 2]
        mov     [ebx + ata_drive.spt], ax
        test    word [ata_ident + 49 * 2], 1 << 9
        jz      .chs
        mov     byte [ebx + ata_drive.lba], 1
        mov     eax, [ata_ident + 60 * 2]
        jmp     .size
.chs:
        mov     byte [ebx + ata_drive.lba], 0
        movzx   eax, word [ebx + ata_drive.cyls]
        movzx   ecx, word [ebx + ata_drive.heads]
        imul    eax, ecx
        movzx   ecx, word [ebx + ata_drive.spt]
        imul    eax, ecx
.size:
        mov     [ebx + ata_drive.sectors], eax

        ; Название: слова 27..46, в каждом слове байты переставлены
        ; (первая буква — в старшем байте)
        lea     edi, [ebx + ata_drive.model]
        mov     esi, ata_ident + 27 * 2
        mov     ecx, 20
.model:
        lodsw
        xchg    al, ah
        stosw
        loop    .model
        mov     byte [edi], 0
.trim:                                  ; убрать хвостовые пробелы
        dec     edi
        lea     eax, [ebx + ata_drive.model]
        cmp     edi, eax
        jb      .done
        cmp     byte [edi], ' '
        jne     .done
        mov     byte [edi], 0
        jmp     .trim
.done:
        popad
        ret

; ata_delay400: ~400 нс после выбора устройства или команды — четыре
; чтения альтернативного состояния (каждое на шине ISA не короче 100 нс)
; Вход: ESI = база канала
ata_delay400:
        push    eax
        push    edx
        lea     edx, [esi + ATA_PRIMARY_CTRL - ATA_PRIMARY_IO]
        in      al, dx
        in      al, dx
        in      al, dx
        in      al, dx
        pop     edx
        pop     eax
        ret

; ----------------------------------------------------------------------------
;  ata_read / ata_write — поставить запрос в очередь
;  Вход: EDX = номер диска (0..3), EAX = первый сектор (LBA),
;        ECX = число секторов (1..256),
;        ata_read: EDI -> буфер; ata_write: ESI -> данные
;  Выход: CF = 0 — EAX = ID события (ждать: event_wait / event_test;
;         результат — ATA_OK или код ATA_E_*);
;         CF = 1 — запрос не принят, EAX = ATA_E_NODRIVE / RANGE / BUSY
;  Буфер должен оставаться доступным до события: его заполняет
;  обработчик прерывания. Адрес — в пространстве ядра.
; ----------------------------------------------------------------------------
ata_read:
        push    ebx
        mov     ebx, edi
        push    dword ATA_CMD_READ
        jmp     ata_submit
ata_write:
        push    ebx
        mov     ebx, esi
        push    dword ATA_CMD_WRITE
ata_submit:                             ; в стеке: команда, EBX
        push    edx
        push    esi
        push    edi
        ; --- Проверка аргументов ---
..@ata_submit.args:
        cmp     edx, ATA_DRIVES
        jae     .no_drive
        imul    esi, edx, ata_drive_size
        add     esi, ata_drives         ; ESI -> ata_drive
        cmp     byte [esi + ata_drive.type], ATA_TYPE_ATA
        jne     .no_drive
        test    ecx, ecx
        jz      .range
        cmp     ecx, ATA_MAX_COUNT
        ja      .range
        mov     edx, eax
        add     edx, ecx
        jc      .range
        cmp     edx, [esi + ata_drive.sectors]
        ja      .range
        cmp     edx, ATA_LBA28_LIMIT
        ja      .range

        ; --- В очередь ---
        pushfd
        cli
..@ata_submit.room:
        cmp     dword [ata_q_count], ATA_QUEUE
        jae     .busy
..@ata_submit.enqueue:
        mov     edx, eax                ; EDX = LBA
        call    event_alloc             ; EAX = ID
        jc      .busy
        mov     edi, [ata_q_head]
        add     edi, [ata_q_count]
        and     edi, ATA_QUEUE - 1
        imul    edi, edi, ata_req_size
        add     edi, ata_queue
        mov     [edi + ata_req.event], eax
        mov     [edi + ata_req.drive], esi
        mov     [edi + ata_req.lba], edx
        mov     [edi + ata_req.count], ecx
        mov     [edi + ata_req.buffer], ebx
        mov     edx, [esp + 4 * 4]      ; команда (за EFLAGS, EDI, ESI, EDX)
        mov     [edi + ata_req.cmd], edx
        inc     dword [ata_q_count]
..@ata_submit.idle:
        cmp     dword [ata_phase], ATA_PH_IDLE
        jne     .queued                 ; канал работает — дойдёт очередь
        mov     dword [ata_phase], ATA_PH_WAIT
        call    ata_renew_deadline      ; срок есть и у ожидания запуска
        call    ata_start
.queued:
        popfd
        pop     edi
        pop     esi
        pop     edx
        add     esp, 4                  ; команда
        pop     ebx
        clc
        ret
.busy:
        popfd
        mov     eax, ATA_E_BUSY
        jmp     .fail
.no_drive:
        mov     eax, ATA_E_NODRIVE
        jmp     .fail
.range:
        mov     eax, ATA_E_RANGE
.fail:
        pop     edi
        pop     esi
        pop     edx
        add     esp, 4
        pop     ebx
        stc
        ret

; ----------------------------------------------------------------------------
;  ata_read_sync / ata_write_sync — то же и дождаться
;  Вход: как у ata_read / ata_write. Выход: EAX = код, CF = 1 — ошибка
; ----------------------------------------------------------------------------
ata_read_sync:
        call    ata_read
        jc      .done
        push    edx
        xor     edx, edx                ; срок не нужен: сторож диска
        call    event_wait              ; всё равно сигналит событие
        pop     edx
.done:
        ret

ata_write_sync:
        call    ata_write
        jc      .done
        push    edx
        xor     edx, edx
        call    event_wait
        pop     edx
.done:
        ret

; ----------------------------------------------------------------------------
;  ata_start — запустить первый запрос очереди
;  Вызывается при запрещённых прерываниях: из ata_submit, из обработчика
;  IRQ по завершении запроса и из сторожа.
; ----------------------------------------------------------------------------
ata_start:
        pushad
        cmp     dword [ata_phase], ATA_PH_WAIT
        jne     .done
        cmp     dword [ata_q_count], 0
        jne     .have
        mov     dword [ata_phase], ATA_PH_IDLE
        jmp     .done
.have:
        call    ata_head                ; EDI -> запрос
        mov     ebx, [edi + ata_req.drive]
        movzx   esi, word [ebx + ata_drive.io]
        movzx   edx, word [ebx + ata_drive.ctrl]
..@ata_start.channel_free:
        in      al, dx                  ; альтернативное состояние
        test    al, ATA_SR_BSY | ATA_SR_DRQ
        jnz     .done                   ; канал занят — попробует сторож

        ; --- Адрес: LBA или CHS ---
..@ata_start.lba_mode:
        mov     eax, [edi + ata_req.lba]
        cmp     byte [ebx + ata_drive.lba], 0
        je      .chs
        mov     ecx, eax                ; LBA 27..24 — в регистр устройства
        shr     ecx, 24
        or      cl, ATA_DEV_BASE | ATA_DEV_LBA
        jmp     .device
.chs:
        call    ata_lba_to_chs
.device:                                ; EAX: LBA0..2, CL: регистр устройства
        cmp     byte [ebx + ata_drive.slave], 0
        je      .out_device
        or      cl, ATA_DEV_SLAVE
.out_device:
        lea     edx, [esi + ATA_REG_DEVICE]
        push    eax
        mov     al, cl
        out     dx, al
        call    ata_delay400
        lea     edx, [esi + ATA_REG_COUNT]
        mov     al, [edi + ata_req.count] ; 256 -> 0, как и надо
        out     dx, al
        pop     eax
        inc     edx                     ; +3
        out     dx, al
        shr     eax, 8
        inc     edx                     ; +4
        out     dx, al
        shr     eax, 8
        inc     edx                     ; +5
        out     dx, al
        mov     eax, [edi + ata_req.cmd]
        lea     edx, [esi + ATA_REG_COMMAND]
        out     dx, al
..@ata_start.deadline:
        call    ata_renew_deadline
        mov     dword [ata_phase], ATA_PH_RUN
..@ata_start.write:
        cmp     dword [edi + ata_req.cmd], ATA_CMD_WRITE
        jne     .done
        ; Запись: первый сектор диск ждёт сам, без прерывания —
        ; по готовности (DRQ) его надо отдать
..@ata_start.first_sector:
        mov     dword [ata_phase], ATA_PH_WRITE_DRQ
        call    ata_write_first
.done:
        popad
        ret

; ----------------------------------------------------------------------------
;  ata_lba_to_chs — номер сектора в цилиндр, головку, сектор
;  Вход: EAX = LBA, EBX -> ata_drive
;  Выход: EAX = регистры +3..+5: биты 0..7 — сектор, 8..23 — цилиндр;
;         CL = регистр устройства: ATA_DEV_BASE | головка
;    цилиндр = LBA / (головок * секторов на дорожке)
;    головка = остаток / секторов на дорожке
;    сектор  = остаток от него + 1 (секторы на дорожке — с единицы!)
; ----------------------------------------------------------------------------
ata_lba_to_chs:
        push    edx
        movzx   ecx, word [ebx + ata_drive.heads]
        movzx   edx, word [ebx + ata_drive.spt]
        imul    ecx, edx                ; секторов на цилиндр
        xor     edx, edx
        div     ecx                     ; EAX = цилиндр, EDX = остаток
        push    eax
        mov     eax, edx
        xor     edx, edx
        movzx   ecx, word [ebx + ata_drive.spt]
        div     ecx                     ; EAX = головка, EDX = сектор - 1
        mov     ecx, eax
        or      cl, ATA_DEV_BASE
        pop     eax                     ; цилиндр
        shl     eax, 8
        lea     eax, [eax + edx + 1]
        pop     edx
        ret

; ata_write_first: ждать DRQ первого сектора записи (недолго) и отдать
; сектор. Не дождались — фаза остаётся ATA_PH_WRITE_DRQ, продолжит сторож.
ata_write_first:
        pushad
        call    ata_head
        mov     ebx, [edi + ata_req.drive]
        movzx   esi, word [ebx + ata_drive.io]
        movzx   edx, word [ebx + ata_drive.ctrl]
        mov     ecx, ATA_DRQ_SPIN
.spin:
        in      al, dx
        test    al, ATA_SR_BSY
        jnz     .again
        test    al, ATA_SR_ERR | ATA_SR_DF
        jnz     .error
        test    al, ATA_SR_DRQ
        jnz     .ready
.again:
        loop    .spin
        popad
        ret
.ready:
        call    ata_put_sector
        mov     dword [ata_phase], ATA_PH_RUN
        popad
        ret
.error:
        call    ata_device_error        ; EDX = код результата
        call    ata_complete
        popad
        ret

; ata_put_sector / ata_get_sector: перенести сектор между буфером запроса
; (EDI -> ata_req) и регистром данных канала (ESI = база)
ata_put_sector:
        push    ecx
        push    edx
        push    esi
        lea     edx, [esi + ATA_REG_DATA]
        mov     esi, [edi + ata_req.buffer]
        mov     ecx, ATA_SECTOR / 2
        rep     outsw
        mov     [edi + ata_req.buffer], esi
        pop     esi
        pop     edx
        pop     ecx
        ret

ata_get_sector:
        push    ecx
        push    edx
        push    edi
        lea     edx, [esi + ATA_REG_DATA]
        mov     ecx, edi
        mov     edi, [edi + ata_req.buffer]
        push    ecx
        mov     ecx, ATA_SECTOR / 2
        rep     insw
        pop     ecx
        mov     [ecx + ata_req.buffer], edi
        pop     edi
        pop     edx
        pop     ecx
        ret

; ----------------------------------------------------------------------------
;  Обработчики IRQ 14 и 15
;  Чтение регистра состояния (+7) снимает запрос прерывания у диска.
; ----------------------------------------------------------------------------
ata_irq_primary:
        xor     ecx, ecx
        jmp     ata_irq
ata_irq_secondary:
        mov     ecx, 1
ata_irq:                                ; ECX = канал
        inc     dword [ata_irqs]
        movzx   esi, word [ata_channel_io + ecx * 2]
        lea     edx, [esi + ATA_REG_STATUS]
        in      al, dx                  ; снять запрос прерывания
        mov     bl, al                  ; BL = состояние

..@ata_irq.ours:
        cmp     dword [ata_phase], ATA_PH_RUN
        jne     .unexpected
        call    ata_head
        mov     eax, [edi + ata_req.drive]
        cmp     [eax + ata_drive.channel], cl
        jne     .unexpected

..@ata_irq.error:
        test    bl, ATA_SR_ERR | ATA_SR_DF
        jnz     .error
        call    ata_renew_deadline
..@ata_irq.cmd:
        mov     eax, [edi + ata_req.cmd]
        cmp     eax, ATA_CMD_READ
        je      .read
        cmp     eax, ATA_CMD_WRITE
        je      .write
        ; FLUSH CACHE выполнена
        xor     edx, edx
        jmp     ata_complete

.read:                                  ; сектор готов к чтению
        test    bl, ATA_SR_DRQ
        jz      .protocol
        call    ata_get_sector
        dec     dword [edi + ata_req.count]
        jnz     .done
        xor     edx, edx                ; последний — запрос выполнен
        jmp     ata_complete

.write:                                 ; предыдущий сектор записан
        dec     dword [edi + ata_req.count]
        jz      .flush
        test    bl, ATA_SR_DRQ
        jz      .protocol
        call    ata_put_sector
.done:
        ret
.flush:
        ; Всё отдано. Сбросить кэш записи диска на пластины: иначе при
        ; выключении питания «записанное» может пропасть
        mov     dword [edi + ata_req.cmd], ATA_CMD_FLUSH
        lea     edx, [esi + ATA_REG_COMMAND]
        mov     al, ATA_CMD_FLUSH
        out     dx, al
        ret

.error:
        lea     edx, [esi + ATA_REG_ERROR]
        in      al, dx
        cmp     dword [edi + ata_req.cmd], ATA_CMD_FLUSH
        jne     .device_error
        test    al, ATA_ER_ABRT         ; старый диск не знает FLUSH CACHE —
        jz      .device_error           ; кэша записи у него и нет
        xor     edx, edx
        jmp     ata_complete
.device_error:
        movzx   edx, bl                 ; состояние -> биты 16..23
        shl     edx, 8
        mov     dl, al                  ; ошибка -> биты 8..15
        shl     edx, 8
        mov     dl, ATA_E_DEVICE
        jmp     ata_complete
.protocol:
        mov     edx, ATA_E_PROTOCOL
        jmp     ata_complete
.unexpected:                            ; прерывание без нашего запроса
        inc     dword [ata_unexpected]  ; (например, от IDENTIFY у диска,
        ret                             ; не уважающего nIEN)

; ata_device_error: ESI = база канала -> EDX = ATA_E_DEVICE с регистрами
ata_device_error:
        push    eax
        lea     edx, [esi + ATA_REG_STATUS]
        in      al, dx
        mov     ah, al
        lea     edx, [esi + ATA_REG_ERROR]
        in      al, dx
        movzx   edx, ah
        shl     edx, 8
        mov     dl, al
        shl     edx, 8
        mov     dl, ATA_E_DEVICE
        pop     eax
        ret

; ----------------------------------------------------------------------------
;  ata_complete — запрос из головы очереди завершён
;  Вход: EDX = код результата. Сигналит событие, запускает следующий.
; ----------------------------------------------------------------------------
ata_complete:
        call    ata_dequeue
        mov     dword [ata_phase], ATA_PH_WAIT
        call    ata_renew_deadline
        call    ata_start
        ret

; ata_dequeue: EDX = код — сигналить событие головы и убрать её
ata_dequeue:
        push    eax
        push    edi
        call    ata_head
        mov     eax, [edi + ata_req.event]
        call    event_signal            ; CF — событие уже отменили: ничего
        test    edx, edx
        jz      .ok
        inc     dword [ata_errors]
.ok:
        mov     eax, [ata_q_head]
        inc     eax
        and     eax, ATA_QUEUE - 1
        mov     [ata_q_head], eax
        dec     dword [ata_q_count]
        pop     edi
        pop     eax
        ret

; ata_head: EDI -> первый запрос очереди
ata_head:
        mov     edi, [ata_q_head]
        imul    edi, edi, ata_req_size
        add     edi, ata_queue
        ret

; ata_renew_deadline: срок ответа диска — ata_timeout_ticks от сейчас
; (переменная, а не константа: самопроверка укорачивает срок, чтобы
; проверить сторожа быстро)
ata_renew_deadline:
        push    eax
        mov     eax, [timer_ticks]
        add     eax, [ata_timeout_ticks]
        mov     [ata_deadline], eax
        pop     eax
        ret

; ----------------------------------------------------------------------------
;  ata_tick — сторож, на каждом тике таймера (IRQ 0)
;    WAIT       канал был занят — попробовать запустить запрос снова;
;               занят дольше срока — тоже ATA_E_TIMEOUT и сброс
;    WRITE_DRQ  ждём готовности первого сектора записи
;    RUN        диск молчит дольше срока — запрос завершить с
;               ATA_E_TIMEOUT, канал сбросить (SRST)
;    RESET      канал сбрасывается — ждать, пока снимется BSY
; ----------------------------------------------------------------------------
ata_tick:
..@ata_tick.phase:
        mov     eax, [ata_phase]
        cmp     eax, ATA_PH_IDLE
        je      .done
        cmp     eax, ATA_PH_WAIT
        je      .start
        cmp     eax, ATA_PH_RESET
        je      .reset
        ; RUN или WRITE_DRQ: не истёк ли срок?
..@ata_tick.expired:
        mov     edx, [timer_ticks]
        sub     edx, [ata_deadline]
        jns     .timeout
        cmp     eax, ATA_PH_WRITE_DRQ
        jne     .done
        jmp     ata_write_first
.start:
        call    ata_start
        cmp     dword [ata_phase], ATA_PH_WAIT
        jne     .done                   ; запустился (или очередь пуста)
        mov     edx, [timer_ticks]
        sub     edx, [ata_deadline]
        jns     .timeout                ; канал так и не освободился
        ret
.timeout:
        inc     dword [ata_timeouts]
        call    ata_head
        mov     ebx, [edi + ata_req.drive]
        movzx   edx, word [ebx + ata_drive.ctrl]
        mov     [ata_reset_ctrl], dx
        push    edx
        mov     edx, ATA_E_TIMEOUT
        call    ata_dequeue
        pop     edx
        ; Программный сброс канала: SRST = 1 не меньше 5 мкс, затем 0
        mov     al, ATA_CTRL_SRST | ATA_CTRL_NIEN
        out     dx, al
        mov     ecx, 10
.srst:
        IO_WAIT                         ; ~1 мкс каждая
        loop    .srst
        xor     al, al                  ; SRST = 0, прерывания разрешены
        out     dx, al
        mov     eax, [timer_ticks]
        add     eax, [ata_reset_ticks]
        mov     [ata_deadline], eax
        mov     dword [ata_phase], ATA_PH_RESET
        ret
.reset:
        mov     dx, [ata_reset_ctrl]
        in      al, dx
        test    al, ATA_SR_BSY
        jz      .reset_done
        mov     edx, [timer_ticks]
        sub     edx, [ata_deadline]
        js      .done
.reset_done:                            ; готов (или ждать бесполезно)
        mov     dword [ata_phase], ATA_PH_WAIT
        call    ata_renew_deadline
        jmp     ata_start
.done:
        ret

; ----------------------------------------------------------------------------
;  ata_drive_ptr — описание диска
;  Вход: EDX = номер диска. Выход: CF = 0 — EBX -> ata_drive жёсткого
;  диска; CF = 1 — такого нет
; ----------------------------------------------------------------------------
ata_drive_ptr:
        cmp     edx, ATA_DRIVES
        jae     .none
        imul    ebx, edx, ata_drive_size
        add     ebx, ata_drives
        cmp     byte [ebx + ata_drive.type], ATA_TYPE_ATA
        jne     .none
        clc
        ret
.none:
        stc
        ret

        section .rodata
        align   2
ata_channel_io      dw ATA_PRIMARY_IO, ATA_SECONDARY_IO
ata_channel_ctrl    dw ATA_PRIMARY_CTRL, ATA_SECONDARY_CTRL
ata_channel_irq     db IRQ_ATA_PRIMARY, IRQ_ATA_SECONDARY

        section .bss
        alignb  4
ata_drives      resb ATA_DRIVES * ata_drive_size
ata_queue       resb ATA_QUEUE * ata_req_size
ata_q_head      resd 1                  ; первый запрос
ata_q_count     resd 1                  ; запросов в очереди
ata_phase       resd 1                  ; ATA_PH_*
ata_deadline    resd 1                  ; тик, до которого ждём диск
ata_irqs        resd 1                  ; прерываний от дисков
ata_unexpected  resd 1                  ; из них — без запроса
ata_timeouts    resd 1                  ; сколько раз срабатывал сторож
ata_errors      resd 1                  ; запросов с ошибкой
ata_timeout_ticks resd 1                ; срок ответа диска
ata_reset_ticks resd 1                  ; срок сброса канала
ata_reset_ctrl  resw 1                  ; порт управления сбрасываемого канала
        alignb  2
ata_ident       resb ATA_SECTOR         ; ответ IDENTIFY

        section .text
