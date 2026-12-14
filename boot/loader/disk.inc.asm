; ============================================================================
;  AsmOS
;  boot/loader/disk.inc.asm — чтение секторов через BIOS (INT 13h)
;
;  То же, что в MBR и VBR, но без экономии байтов: LBA через EDD, если BIOS
;  его поддерживает, иначе CHS; три попытки со сбросом контроллера.
;
;  Геометрию для CHS берём из BPB: VBR уже заменил в нём значения от
;  mkfs.fat на те, что сообщил BIOS (INT 13h AH=08h).
;
;  Соглашение об ошибках во всём загрузчике:
;    CF = 0 — успех; CF = 1 — ошибка, DS:SI -> текст сообщения.
; ============================================================================

DISK_RETRIES    equ 3

; ----------------------------------------------------------------------------
;  disk_init
;  Вход: DL = номер диска BIOS, DS:SI -> BPB
; ----------------------------------------------------------------------------
disk_init:
        pushad
        mov     [disk_drive], dl
        mov     ax, [si + BPB_SEC_PER_TRACK]
        mov     [disk_spt], ax
        mov     ax, [si + BPB_NUM_HEADS]
        mov     [disk_heads], ax

..@disk_init.edd:
        mov     byte [disk_edd], 0
        mov     ah, 0x41
        mov     bx, 0x55AA
        int     0x13
        jc      .done
        cmp     bx, 0xAA55
        jne     .done
        test    cl, 1
        jz      .done
        mov     byte [disk_edd], 1
.done:
        popad
        ret

; ----------------------------------------------------------------------------
;  disk_read — прочитать один сектор
;  Вход : EAX = LBA, ES:BX = буфер
;  Выход: CF = 0 — успех; CF = 1 — ошибка, SI -> сообщение.
;         Остальные регистры сохраняются.
; ----------------------------------------------------------------------------
disk_read:
        pushad
        mov     [dap_lba], eax
        mov     [dap_offset], bx
        mov     [dap_segment], es
        mov     di, DISK_RETRIES

.attempt:
        cmp     byte [disk_edd], 0
        je      .chs

..@disk_read.lba:
        mov     si, dap                 ; LBA: DS:SI -> пакет
        mov     dl, [disk_drive]
        mov     ah, 0x42
        int     0x13
..@disk_read.lba_ok:
        jnc     .ok
        jmp     .retry

.chs:
        mov     eax, [dap_lba]
        xor     edx, edx
        movzx   ecx, word [disk_spt]
        div     ecx                     ; EAX = LBA / SPT, EDX = остаток
        mov     cl, dl
        inc     cl                      ; CL = сектор (1..63)
        xor     edx, edx
        movzx   esi, word [disk_heads]
        div     esi                     ; EAX = цилиндр, EDX = головка
        cmp     eax, 1023
        ja      .out_of_range
        mov     dh, dl                  ; DH = головка
        mov     ch, al                  ; CH = биты 7..0 цилиндра
        shl     ah, 6
        or      cl, ah                  ; CL[7:6] = биты 9..8 цилиндра
        mov     dl, [disk_drive]
        mov     bx, [dap_offset]
        mov     ax, 0x0201
        int     0x13
        jnc     .ok

.retry:
        dec     di
        jz      .error
        xor     ah, ah                  ; сброс контроллера
        mov     dl, [disk_drive]
        int     0x13
        jmp     .attempt

.ok:
        popad
        clc
        ret

.out_of_range:
        popad
        mov     si, msg_disk_chs
        stc
        ret
.error:
        popad
        mov     si, msg_disk_error
        stc
        ret

msg_disk_error  db 'disk read error', 0
msg_disk_chs    db 'sector is beyond CHS limit (1024 cylinders)', 0

; Disk Address Packet для INT 13h AH=42h
        align   4
dap             db 0x10                 ; размер пакета
                db 0
                dw 1                    ; число секторов
dap_offset      dw 0
dap_segment     dw 0
dap_lba         dd 0
                dd 0

disk_drive      db 0
disk_edd        db 0
disk_spt        dw 0
disk_heads      dw 0
