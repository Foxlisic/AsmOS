; ============================================================================
;  AsmOS
;  kernel/rtc.inc.asm — часы реального времени (CMOS RTC, MC146818)
;
;  Часы на батарейке идут и при выключенном компьютере. Доступ — через
;  два порта: 70h — номер регистра, 71h — его значение.
;
;     00h секунды   02h минуты   04h часы
;     07h день      08h месяц    09h год (две цифры)
;     0Ah регистр A: бит 7 — идёт обновление (UIP), читать нельзя
;     0Bh регистр B: бит 2 — двоичный формат (иначе BCD),
;                    бит 1 — 24 часа (иначе 12 и бит 7 часов — «PM»)
;
;  Бит 7 порта 70h запрещает NMI. После запуска ядро NMI держит
;  разрешённым (nmi_enable), поэтому номер регистра пишется без бита 7.
;
;  Нужны файловой системе: даты создания и изменения файлов.
; ============================================================================

CMOS_INDEX      equ 0x70
CMOS_DATA       equ 0x71
RTC_SECONDS     equ 0x00
RTC_MINUTES     equ 0x02
RTC_HOURS       equ 0x04
RTC_DAY         equ 0x07
RTC_MONTH       equ 0x08
RTC_YEAR        equ 0x09
RTC_STATUS_A    equ 0x0A
RTC_STATUS_B    equ 0x0B
RTC_A_UIP       equ 0x80
RTC_B_BINARY    equ 0x04
RTC_B_24H       equ 0x02
RTC_PM          equ 0x80

        section .text

; ----------------------------------------------------------------------------
;  rtc_read — текущие дата и время
;  Выход: rtc_now_* (год 2000..2079 или 1980..1999, месяц, день, часы,
;         минуты, секунды)
;
;  Раз в секунду часы обновляют регистры (~2 мс), и посреди обновления
;  можно прочитать, например, старые минуты и новые часы. Поэтому:
;  дождаться конца обновления, прочитать всё, прочитать ещё раз — и
;  повторять, пока два чтения подряд не совпадут.
; ----------------------------------------------------------------------------
rtc_read:
        pushad
        pushfd
        cli
.again:
        call    rtc_snapshot
        mov     esi, rtc_raw
        mov     edi, rtc_raw_prev
        mov     ecx, 6
        rep     movsb
        call    rtc_snapshot
        mov     esi, rtc_raw
        mov     edi, rtc_raw_prev
        mov     ecx, 6
        repe    cmpsb
        jne     .again
        mov     al, RTC_STATUS_B
        call    rtc_get
        mov     bl, al                  ; BL = регистр B
        ; BCD -> двоичное, если надо (часы — без бита PM)
        mov     esi, rtc_raw
        mov     ecx, 6
.convert:
        mov     al, [esi]
        cmp     ecx, 4                  ; третий байт — часы
        jne     .not_hours
        and     al, ~RTC_PM
.not_hours:
        test    bl, RTC_B_BINARY
        jnz     .binary
        mov     ah, al                  ; BCD: старшая цифра * 10 + младшая
        shr     ah, 4
        and     al, 0x0F
        aad                             ; AL = AH * 10 + AL
.binary:
        mov     [esi + rtc_bin - rtc_raw], al
        inc     esi
        loop    .convert
        ; 12-часовой формат: 12 AM = 0, 12 PM = 12, 1 PM = 13 ...
        test    bl, RTC_B_24H
        jnz     .h24
        mov     al, [rtc_bin + 2]
        cmp     al, 12
        jne     .not_12
        xor     al, al
.not_12:
        test    byte [rtc_raw + 2], RTC_PM
        jz      .am
        add     al, 12
.am:
        mov     [rtc_bin + 2], al
.h24:
        ; Год: две цифры. 80..99 — 1980-е и 1990-е (раньше FAT не бывает),
        ; 00..79 — 2000..2079
        movzx   eax, byte [rtc_bin + 5]
        add     eax, 2000
        cmp     eax, 2080
        jb      .year
        sub     eax, 100
.year:
        mov     [rtc_now_year], eax
        mov     al, [rtc_bin + 4]
        mov     [rtc_now_month], al
        mov     al, [rtc_bin + 3]
        mov     [rtc_now_day], al
        mov     al, [rtc_bin + 2]
        mov     [rtc_now_hour], al
        mov     al, [rtc_bin + 1]
        mov     [rtc_now_minute], al
        mov     al, [rtc_bin]
        mov     [rtc_now_second], al
        popfd
        popad
        ret

; rtc_snapshot: дождаться конца обновления, прочитать 6 регистров
; в rtc_raw: секунды, минуты, часы, день, месяц, год
rtc_snapshot:
.wait:
        mov     al, RTC_STATUS_A
        call    rtc_get
        test    al, RTC_A_UIP
        jnz     .wait
        mov     edi, rtc_raw
        mov     esi, rtc_regs
        mov     ecx, 6
.reg:
        lodsb
        call    rtc_get
        stosb
        loop    .reg
        ret

; rtc_get: AL = номер регистра -> AL = значение
rtc_get:
        out     CMOS_INDEX, al
        in      al, CMOS_DATA
        ret

; ----------------------------------------------------------------------------
;  rtc_fat_datetime — текущие дата и время в формате FAT
;  Выход: AX = дата, DX = время
;    дата: (год - 1980) << 9 | месяц << 5 | день
;    время: часы << 11 | минуты << 5 | секунды / 2
; ----------------------------------------------------------------------------
rtc_fat_datetime:
        push    ecx
        call    rtc_read
        mov     eax, [rtc_now_year]
        sub     eax, 1980
        shl     eax, 4
        or      al, [rtc_now_month]
        shl     eax, 5
        or      al, [rtc_now_day]
        movzx   edx, byte [rtc_now_hour]
        shl     edx, 6
        or      dl, [rtc_now_minute]
        shl     edx, 5
        movzx   ecx, byte [rtc_now_second]
        shr     ecx, 1
        or      edx, ecx
        pop     ecx
        ret

        section .rodata
rtc_regs        db RTC_SECONDS, RTC_MINUTES, RTC_HOURS, RTC_DAY, RTC_MONTH, RTC_YEAR

        section .bss
rtc_raw         resb 6
rtc_raw_prev    resb 6
rtc_bin         resb 6
        alignb  4
rtc_now_year    resd 1
rtc_now_month   resb 1
rtc_now_day     resb 1
rtc_now_hour    resb 1
rtc_now_minute  resb 1
rtc_now_second  resb 1

        section .text
