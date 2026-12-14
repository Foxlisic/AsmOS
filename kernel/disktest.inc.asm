; ============================================================================
;  AsmOS
;  kernel/disktest.inc.asm — команды монитора для дисков
;
;    disks              найденные устройства и счётчики драйвера
;    disk <n>           выбрать диск для остальных команд
;    sector <lba> [256] показать половину сектора (байты 0..255 или
;                       256..511), с номером события и временем ответа
;    disktest [w]       скорость чтения (по одному запросу и очередью);
;                       с w — проверка записи на служебном секторе
; ============================================================================

DT_CHUNK        equ 64                  ; секторов в запросе (32 КиБ)
DT_TOTAL        equ 1024                ; секторов в замере (512 КиБ)
DT_QUEUED       equ 4                   ; запросов в очереди одновременно

        section .text

; ----------------------------------------------------------------------------
;  print_disks — строки о дисках (для info и disks)
;  Вход: ECX = 1 — отметить текущий диск монитора
; ----------------------------------------------------------------------------
print_disks:
        pushad
        xor     edx, edx
.drive:
        imul    ebx, edx, ata_drive_size
        add     ebx, ata_drives
        mov     al, ' '                 ; «  disk» или «* disk»
        test    ecx, ecx
        jz      .mark
        cmp     edx, [mon_disk]
        jne     .mark
        mov     al, '*'
.mark:
        movzx   eax, al
        cmp     byte [ebx + ata_drive.type], ATA_TYPE_ATA
        je      .ata
        cmp     byte [ebx + ata_drive.type], ATA_TYPE_ATAPI
        jne     .next
        KPRINTF `%c disk %u     : ATAPI device (CD-ROM?), not supported yet\n`, \
                eax, edx
        jmp     .next
.ata:
        lea     esi, [ebx + ata_drive.model]
        mov     edi, [ebx + ata_drive.sectors]
        mov     ebp, edi
        shr     ebp, 11                 ; МиБ = секторы / 2048
        KPRINTF `%c disk %u     : %s, %u MB (%u sectors)\n`, \
                eax, edx, esi, ebp, edi
        movzx   eax, word [ebx + ata_drive.cyls]
        movzx   esi, word [ebx + ata_drive.heads]
        movzx   edi, word [ebx + ata_drive.spt]
        movzx   ebp, byte [ebx + ata_drive.channel]
        movzx   ebp, byte [ata_channel_irq + ebp]
        push    eax
        mov     eax, str_dt_lba
        cmp     byte [ebx + ata_drive.lba], 0
        jne     .mode
        mov     eax, str_dt_chs
.mode:
        mov     [dt_mode_str], eax
        pop     eax
        KPRINTF `               %s, geometry %u/%u/%u, IRQ %u\n`, \
                dword [dt_mode_str], eax, esi, edi, ebp
.next:
        inc     edx
        cmp     edx, ATA_DRIVES
        jb      .drive
        popad
        ret

; ----------------------------------------------------------------------------
;  disks
; ----------------------------------------------------------------------------
cmd_disks:
        mov     ecx, 1
        call    print_disks
        KPRINTF `  driver   : %u IRQs (%u unexpected), %u timeouts, %u failed requests\n`, \
                dword [ata_irqs], dword [ata_unexpected], \
                dword [ata_timeouts], dword [ata_errors]
        KPRINTF `  (* - disk used by sector and disktest; change with disk <n>)\n`
        ret

; ----------------------------------------------------------------------------
;  disk <n>
; ----------------------------------------------------------------------------
cmd_disk:
        call    parse_uint
        jc      .usage
        mov     edx, eax
        call    ata_drive_ptr
        jc      .no
        mov     [mon_disk], edx
        KPRINTF `  disk %u selected\n`, edx
        ret
.no:
        KPRINTF `  no hard disk %u\n`, edx
        ret
.usage:
        KPRINTF `Usage: disk <0..3>\n`
        ret

; ----------------------------------------------------------------------------
;  sector <lba> [256]
;  Показывает асинхронную схему по шагам: запрос, номер события,
;  ожидание, результат.
; ----------------------------------------------------------------------------
cmd_sector:
        call    parse_uint
        jc      .usage
        mov     [dt_lba], eax
        xor     ebp, ebp                ; смещение в секторе
        call    skip_spaces
        call    parse_uint
        jc      .offset_ok
        cmp     eax, 256
        jne     .usage
        mov     ebp, eax
.offset_ok:
        mov     ecx, ATA_SECTOR
        call    kmalloc
        jc      .nomem
        mov     edi, eax                ; EDI = буфер
        call    timer_get_us
        mov     [dt_time], eax
        mov     eax, [dt_lba]
        mov     edx, [mon_disk]
        mov     ecx, 1
        call    ata_read                ; EAX = событие
        jc      .refused
        KPRINTF `  request queued, event 0x%X; waiting for IRQ...`, eax
        xor     edx, edx
        call    event_wait
        jc      .failed
..@cmd_sector.timing:
        call    timer_get_us
        sub     eax, [dt_time]
        KPRINTF ` done in %u us\n`, eax
        lea     esi, [edi + ebp]
        mov     eax, ebp
        call    dump_256
        mov     eax, edi
        call    kfree
        ret
.failed:
        KPRINTF ` failed\n`
        call    print_ata_result
        mov     eax, edi
        call    kfree
        ret
.refused:
        call    print_ata_result
        mov     eax, edi
        call    kfree
        ret
.nomem:
        KPRINTF `  out of memory\n`
        ret
.usage:
        KPRINTF `Usage: sector <lba> [256]\n`
        ret

; dump_256: ESI -> 256 байт, EAX = смещение для подписи строк
dump_256:
        pushad
        mov     ebp, 16                 ; строк
.line:
        KPRINTF `  %03X:`, eax
        xor     ecx, ecx
.hex:
        movzx   edx, byte [esi + ecx]
        KPRINTF ` %02X`, edx
        inc     ecx
        cmp     ecx, 16
        jb      .hex
        KPRINTF `  `
        xor     ecx, ecx
.ascii:
        movzx   edx, byte [esi + ecx]
        cmp     dl, ' '
        jb      .dot
        cmp     dl, '~'
        jbe     .char
.dot:
        mov     dl, '.'
.char:
        KPRINTF `%c`, edx
        inc     ecx
        cmp     ecx, 16
        jb      .ascii
        KPRINTF `\n`
        add     esi, 16
        add     eax, 16
        dec     ebp
        jnz     .line
        popad
        ret

; print_ata_result: EAX = код ATA_E_* или EVENT_E_* -> строка с описанием
print_ata_result:
        pushad
        movzx   ecx, al
        cmp     eax, EVENT_E_TIMEOUT
        jae     .event
        cmp     ecx, ATA_E_BUSY
        ja      .event
        mov     esi, [ata_error_names + ecx * 4]
        mov     edx, eax
        shr     edx, 8
        movzx   ebx, dl                 ; регистр ошибки
        shr     edx, 8
        movzx   edx, dl                 ; регистр состояния
        KPRINTF `  error %u: %s (status %02X, error %02X)\n`, ecx, esi, edx, ebx
        popad
        ret
.event:
        KPRINTF `  error 0x%X\n`, eax
        popad
        ret

; ----------------------------------------------------------------------------
;  disktest [w]
; ----------------------------------------------------------------------------
cmd_disktest:
        mov     al, [esi]
        mov     [dt_write], al
        mov     edx, [mon_disk]
        call    ata_drive_ptr
        jnc     .have_disk
        KPRINTF `  no hard disk selected\n`
        ret
.have_disk:
        mov     ecx, DT_CHUNK * ATA_SECTOR * DT_QUEUED
        call    kmalloc
        jnc     .have_buffer
        KPRINTF `  out of memory\n`
        ret
.have_buffer:
        mov     [dt_buffer], eax
        mov     eax, [ata_irqs]
        mov     [dt_irqs], eax

        ; --- 1. По одному запросу: отправить, дождаться, следующий ---
        mov     ecx, DT_TOTAL
        cmp     ecx, [ebx + ata_drive.sectors]
        jbe     .total_ok
        mov     ecx, [ebx + ata_drive.sectors]
        and     ecx, ~(DT_CHUNK - 1)
.total_ok:
        mov     [dt_total], ecx
        test    ecx, ecx
        jz      .write_test
        call    timer_get_us
        mov     [dt_time], eax
        xor     esi, esi                ; LBA
.sync:
        mov     eax, esi
        mov     edx, [mon_disk]
        mov     ecx, DT_CHUNK
        mov     edi, [dt_buffer]
        call    ata_read_sync
        jc      .error
        add     esi, DT_CHUNK
        cmp     esi, [dt_total]
        jb      .sync
        mov     esi, str_dt_sync
        call    dt_report

        ; --- 2. Очередью: DT_QUEUED запросов сразу, потом ждать все ---
        call    timer_get_us
        mov     [dt_time], eax
        xor     esi, esi
.batch:
        xor     ebp, ebp                ; номер запроса в пачке
.submit:
        mov     eax, ebp
        imul    eax, eax, DT_CHUNK
        add     eax, esi
        cmp     eax, [dt_total]
        jae     .submitted
        mov     edx, [mon_disk]
        mov     ecx, DT_CHUNK
        mov     edi, ebp
        imul    edi, edi, DT_CHUNK * ATA_SECTOR
        add     edi, [dt_buffer]
        call    ata_read
        jc      .error
        mov     [dt_events + ebp * 4], eax
        inc     ebp
        cmp     ebp, DT_QUEUED
        jb      .submit
.submitted:
        mov     ecx, ebp                ; отправлено
        xor     ebp, ebp
.wait:                                  ; ждать в порядке отправки
        cmp     ebp, ecx
        jae     .batch_done
        mov     eax, [dt_events + ebp * 4]
        xor     edx, edx
        call    event_wait
        jc      .error
        inc     ebp
        jmp     .wait
.batch_done:
        imul    ecx, ecx, DT_CHUNK
        add     esi, ecx
        cmp     esi, [dt_total]
        jb      .batch
        mov     esi, str_dt_queued
        call    dt_report

        mov     eax, [ata_irqs]
        sub     eax, [dt_irqs]
        KPRINTF `  %u IRQs for %u sectors read twice: one IRQ per sector\n`, \
                eax, dword [dt_total]

.write_test:
        cmp     byte [dt_write], 'w'
        jne     .done
        call    dt_write_test
.done:
        mov     eax, [dt_buffer]
        call    kfree
        ret
.error:
        call    print_ata_result
        jmp     .done

; dt_report: ESI -> подпись; время от [dt_time], [dt_total] секторов
dt_report:
        pushad
        call    timer_get_us
        sub     eax, [dt_time]
        mov     ecx, eax                ; ECX = мкс
        test    ecx, ecx
        jnz     .time_ok
        inc     ecx
.time_ok:
        mov     ebx, [dt_total]
        shr     ebx, 1                  ; EBX = КиБ (не больше 512)
        imul    eax, ebx, 1000000       ; < 2^32 при таком объёме
        xor     edx, edx
        div     ecx                     ; EAX = КиБ/с
        KPRINTF `  %s: %u KB in %u us, %u KB/s\n`, esi, ebx, ecx, eax
        popad
        ret

; ----------------------------------------------------------------------------
;  dt_write_test — запись на служебный сектор с восстановлением
;  Сектор перед загрузочным разделом (boot_info.part_lba - 1) не входит
;  ни в один раздел: на нашем образе это пустой промежуток после MBR.
;  Сектор сохраняется, затирается образцом, читается обратно и
;  восстанавливается.
;  Выход: CF = 1 — ошибка (сообщение уже напечатано)
; ----------------------------------------------------------------------------
dt_write_test:
        pushad
        mov     ebx, [boot_info_ptr]
        mov     eax, [ebx + boot_info.part_lba]
        cmp     eax, 2
        jb      .no_scratch
        dec     eax
        mov     [dt_lba], eax
        mov     dword [dt_count], 1
        KPRINTF `  write test on sector %u (before the boot partition):\n`, eax
        mov     edi, [dt_buffer]        ; оригинал, образец, прочитанное
        call    dt_write_test_core
        jc      .fail
        KPRINTF `  write, read back, compare, restore: OK\n`
        popad
        clc
        ret
.fail:
        KPRINTF `  write test FAILED: %s\n`, esi
        popad
        stc
        ret
.no_scratch:
        KPRINTF `  no scratch sector: boot partition starts at %u\n`, eax
        popad
        stc
        ret

; dt_write_test_core: [dt_lba] — первый сектор, [dt_count] — секторов,
; [mon_disk] — диск, EDI -> буфер на 3 * [dt_count] секторов:
; оригинал, образец, прочитанное. CF = 1 — ESI -> что не так
dt_write_test_core:
        pushad
        mov     ebx, edi                ; EBX -> оригинал
        mov     ebp, [dt_count]
        shl     ebp, 9                  ; EBP = байт в одной части
        mov     edx, [mon_disk]
        ; 1. Сохранить оригинал
        mov     eax, [dt_lba]
        mov     ecx, [dt_count]
        mov     edi, ebx
        call    ata_read_sync
        mov     esi, str_dt_e_read
        jc      .fail
        ; 2. Образец: номер сектора, тик, номер слова
        lea     edi, [ebx + ebp]
        mov     ecx, ebp
        shr     ecx, 2
        mov     eax, [timer_ticks]
        xor     eax, [dt_lba]
.pattern:
        stosd
        add     eax, 0x01010101
        loop    .pattern
        lea     esi, [ebx + ebp]
        mov     eax, [dt_lba]
        mov     ecx, [dt_count]
        call    ata_write_sync
        mov     esi, str_dt_e_write
        jc      .restore
        ; 3. Прочитать и сравнить
        lea     edi, [ebx + ebp * 2]
        mov     eax, [dt_lba]
        mov     ecx, [dt_count]
        call    ata_read_sync
        mov     esi, str_dt_e_read
        jc      .restore
        lea     esi, [ebx + ebp]
        lea     edi, [ebx + ebp * 2]
        mov     ecx, ebp
        shr     ecx, 2
        repe    cmpsd
        mov     esi, str_dt_e_compare
        jne     .restore
        xor     esi, esi                ; ошибки не было
.restore:
        ; 4. Вернуть оригинал и проверить, что вернулся
        push    esi
        mov     esi, ebx
        mov     eax, [dt_lba]
        mov     ecx, [dt_count]
        call    ata_write_sync
        pop     esi
        jnc     .reread
        mov     esi, str_dt_e_restore
        jmp     .fail
.reread:
        push    esi
        lea     edi, [ebx + ebp * 2]
        mov     eax, [dt_lba]
        mov     ecx, [dt_count]
        call    ata_read_sync
        mov     esi, ebx
        mov     ecx, ebp
        shr     ecx, 2
        repe    cmpsd
        pop     esi
        je      .restored
        mov     esi, str_dt_e_restore
        jmp     .fail
.restored:
        test    esi, esi
        jnz     .fail
        popad
        clc
        ret
.fail:
        mov     [esp + 4], esi
        popad
        stc
        ret

        section .rodata
        align   4
ata_error_names:
        dd      str_ata_ok, str_ata_device, str_ata_protocol, str_ata_timeout
        dd      str_ata_nodrive, str_ata_range, str_ata_busy
str_ata_ok        db 'no error', 0
str_ata_device    db 'disk reported an error', 0
str_ata_protocol  db 'protocol violation', 0
str_ata_timeout   db 'disk did not respond (timeout)', 0
str_ata_nodrive   db 'no such hard disk', 0
str_ata_range     db 'sectors out of range', 0
str_ata_busy      db 'request queue is full', 0
str_dt_lba        db 'LBA', 0
str_dt_chs        db 'CHS only', 0
str_dt_sync       db 'one request at a time', 0
str_dt_queued     db '4 requests queued   ', 0
str_dt_e_read     db 'read error', 0
str_dt_e_write    db 'write error', 0
str_dt_e_compare  db 'data read back differs from data written', 0
str_dt_e_restore  db 'could not restore the original sector', 0

        section .bss
        alignb  4
mon_disk        resd 1                  ; диск монитора (по умолчанию 0)
dt_buffer       resd 1
dt_lba          resd 1
dt_count        resd 1
dt_total        resd 1
dt_time         resd 1
dt_irqs         resd 1
dt_mode_str     resd 1
dt_events       resd DT_QUEUED
dt_write        resb 1

        section .text
