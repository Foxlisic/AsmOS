; ============================================================================
;  AsmOS — шаг 02
;  boot/vbr.asm — загрузочный сектор раздела FAT16 (Volume Boot Record)
;
;  Процессор : Intel 80386 (инструкции 486+ запрещены директивой CPU 386)
;  Режим     : 16-битный реальный режим
;
;  Что делает:
;    1. Определяет способ чтения диска: LBA (EDD) или CHS. Для CHS берёт
;       геометрию у BIOS и записывает её в BPB в памяти.
;    2. По полям BPB вычисляет, где лежат FAT, корневой каталог и
;       область данных.
;    3. Ищет в корневом каталоге файл LOADER.SYS.
;    4. Загружает его по цепочке кластеров на 0000:8000 (не более 32 КиБ).
;    5. Передаёт управление загрузчику.
;
;  Состояние на входе (его создаёт MBR):
;    CS:IP = 0000:7C00, DL = загрузочный диск
;    (DS:SI -> запись раздела — не используем: LBA раздела берём из BPB)
;
;  Соглашение о передаче управления в LOADER.SYS:
;    CS:IP = 0000:8000
;    DS = SS = 0, ES и SP не определены — загрузчик настраивает их сам
;    DL    = номер загрузочного диска BIOS
;    DS:SI = BPB раздела в памяти (0000:7C00), поля геометрии и номера
;            диска в нём исправлены по данным BIOS
;
;  Карта памяти:
;    0000:0500 .. 0000:06FF  буфер сектора (каталог, затем FAT)
;    0000:0700 .. 0000:7BF7  стек (растёт вниз от 7BF8)
;    0000:7BF8 .. 0000:7BFF  переменные: data_lba, fat_lba
;    0000:7C00 .. 0000:7DFF  этот сектор
;    0000:8000 .. 0000:FFFF  LOADER.SYS (до 32 КиБ)
;
;  Сборочные флаги:
;    -DFORCE_CHS — не проверять EDD, всегда читать через CHS
;
;  Структура сектора:
;    0x000..0x002  jmp short + nop      — пишем мы
;    0x003..0x03D  BPB + EBPB FAT16     — создаёт mkfs.fat, мы НЕ трогаем
;    0x03E..0x1FD  код и данные         — пишем мы
;    0x1FE..0x1FF  сигнатура 55 AA
; ============================================================================

        cpu     386
        bits    16
        org     0x7C00

%include "fat16.inc.asm"

; ----------------------------------------------------------------------------
;  Константы
; ----------------------------------------------------------------------------
VBR_ADDR        equ 0x7C00              ; здесь мы и наш BPB

; Переменные живут сразу под сектором, стек начинается ниже них.
; Адресуются через BP (= 7C00) с отрицательным смещением: [bp - 4] —
; на байт короче абсолютного адреса и не занимает места в секторе.
VAR_FAT_LBA     equ -4                  ; dd: LBA первой копии FAT
VAR_DATA_LBA    equ -8                  ; dd: LBA кластера номер 2
STACK_TOP       equ VBR_ADDR - 8

; Флаг «BIOS умеет LBA» храним в байте EBPB 0x25. Он зарезервирован
; (Windows NT держит там флаги проверки диска); меняем его только
; в памяти, на диск сектор не записывается.
VAR_USE_EDD     equ 0x25

SECTOR_BUF      equ 0x0500              ; буфер для секторов каталога и FAT
SECTOR_SIZE     equ 512

LOADER_SEG      equ 0x0800              ; LOADER.SYS грузится на 0800:0000
LOADER_OFFSET   equ 0x8000              ; = 0000:8000, туда и прыгаем
LOADER_END_SEG  equ 0x1000              ; граница 0x10000: максимум 32 КиБ


; ============================================================================
;  Заголовок сектора. Место под BPB заполнено нулями: Makefile переносит
;  на диск только байты 0..2 и 62..511, BPB остаётся от mkfs.fat.
; ============================================================================
        jmp     short start
        nop
        times   BPB_END - ($ - $$) db 0

; ============================================================================
;  Точка входа
; ============================================================================
start:
        xor     ax, ax
        mov     ds, ax
        mov     es, ax
        ; После MOV SS процессор (начиная с 8086 поздних выпусков и на всех
        ; 386) запрещает прерывания на одну инструкцию — следующую MOV SP.
        ; Поэтому пара SS:SP меняется атомарно и CLI/STI не нужны.
        mov     ss, ax
        mov     sp, STACK_TOP
        cld

        ; BP указывает на BPB: обращения [bp + смещение] короче на байт,
        ; чем [абсолютный адрес]. Адресация через BP идёт по SS, но SS = 0.
        mov     bp, VBR_ADDR
        mov     [bp + VAR_USE_EDD], al  ; AL = 0: пока считаем, что EDD нет

..@vbr.drive:
        ; Номер диска в BPB записан mkfs.fat «на всякий случай».
        ; Истинный номер — тот, что передал BIOS через MBR.
        mov     [bp + BPB_DRIVE_NUM], dl

; ----------------------------------------------------------------------------
;  Способ чтения диска: LBA (EDD) или CHS — так же, как в MBR
; ----------------------------------------------------------------------------
..@vbr.edd_check:
%ifndef FORCE_CHS
        mov     ah, 0x41                ; проверка расширений INT 13h
        mov     bx, 0x55AA
        int     0x13                    ; DL = диск
        jc      .no_edd
        cmp     bx, 0xAA55
        jne     .no_edd
        test    cl, 1                   ; поддерживаются AH=42h..44h?
        jz      .no_edd
        inc     byte [bp + VAR_USE_EDD] ; флаг = 1
        jmp     .layout
.no_edd:
%endif
        ; Геометрия из BPB записана при форматировании и может не совпасть
        ; с тем, как BIOS этой машины видит диск. Берём её у BIOS.
        mov     ah, 0x08                ; ES:DI = 0 — обход ошибок BIOS
        xor     di, di
        mov     dl, [bp + BPB_DRIVE_NUM]
        int     0x13                    ; DL на выходе = число дисков,
                                        ; номер диска храним в BPB
        jc      error_read
        push    ds
        pop     es                      ; ES = 0: BIOS мог его испортить
        and     cx, 0x003F              ; CL[5:0] = секторов на дорожку
        mov     [bp + BPB_SEC_PER_TRACK], cx
        movzx   dx, dh                  ; DH = номер последней головки
        inc     dx                      ; число головок
        mov     [bp + BPB_NUM_HEADS], dx

; ----------------------------------------------------------------------------
;  Разметка тома. Все адреса — абсолютные LBA от начала диска.
;
;    fat_lba  = hidden + reserved
;    root_lba = fat_lba + num_fats * fat_size
;    data_lba = root_lba + root_entries * 32 / 512
;
;  Сектор считаем 512-байтным: другие размеры у жёстких дисков эпохи
;  386 не встречались, а mkfs.fat мы вызываем с -S 512.
; ----------------------------------------------------------------------------
.layout:
        movzx   eax, word [bp + BPB_RSVD_SECS]
        add     eax, [bp + BPB_HIDDEN_SECS]
        mov     [bp + VAR_FAT_LBA], eax

        movzx   ecx, byte [bp + BPB_NUM_FATS]
        movzx   edx, word [bp + BPB_FAT_SIZE]
        imul    ecx, edx                ; ECX = секторов во всех копиях FAT
        add     eax, ecx                ; EAX = root_lba

        movzx   ecx, word [bp + BPB_ROOT_ENTRIES]
        shr     cx, 4                   ; 16 записей в секторе -> CX секторов
        lea     edx, [eax + ecx]
        mov     [bp + VAR_DATA_LBA], edx

; ----------------------------------------------------------------------------
;  Поиск LOADER.SYS в корневом каталоге.
;  Читаем каталог по сектору и сравниваем имя каждой записи (11 байт).
;  Записи с атрибутами «метка тома» или «каталог» пропускаем — это же
;  отсекает и записи длинных имён (у них атрибут 0x0F содержит бит 0x08).
;
;  Метку конца каталога (первый байт имени 0x00) не проверяем ради
;  экономии места: по спецификации все записи после неё тоже свободны,
;  и поиск корректно дойдёт до конца каталога, просто медленнее.
; ----------------------------------------------------------------------------
.read_dir_sector:
        mov     bx, SECTOR_BUF
        call    read_sector             ; EAX = LBA сектора каталога
        mov     di, bx
.check_entry:
        test    byte [di + DIR_ATTR], ATTR_VOLUME_ID | ATTR_DIRECTORY
        jnz     .next_entry
        pusha                           ; сохраняем CX и DI (флаги popa
        mov     si, loader_name         ; не меняет)
        mov     cx, DIR_NAME_LEN
        repe    cmpsb                   ; ZF = 1, если все 11 байт совпали
        popa
        je      .found
.next_entry:
        add     di, DIR_ENTRY_SIZE
        cmp     di, SECTOR_BUF + SECTOR_SIZE
        jb      .check_entry
        inc     eax                     ; следующий сектор каталога
        loop    .read_dir_sector
..@vbr.found_check:
        jmp     error_not_found

; ----------------------------------------------------------------------------
;  Загрузка файла по цепочке кластеров.
;  Каждый сектор пишем по адресу ES:0000 и сдвигаем ES на 512/16 = 0x20
;  параграфов. Так смещение всегда 0 и никогда не переполняется.
; ----------------------------------------------------------------------------
.found:
        mov     ax, [di + DIR_FIRST_CLUSTER]
        push    LOADER_SEG
        pop     es
        xor     bx, bx                  ; буфер ES:0000

.load_cluster:
        cmp     ax, FAT16_EOC
        jae     .loaded                 ; конец цепочки
        push    ax                      ; номер кластера понадобится для FAT

        ; Номера 0, 1 и 0xFFF7 (повреждён) недопустимы. Вычитаем 2:
        ; допустимые кластеры 2..0xFFF6 дают 0..0xFFF4, а 0, 1 и 0xFFF7
        ; превращаются в 0xFFFE, 0xFFFF и 0xFFF5 — их ловит одно сравнение.
..@vbr.cluster_ok:
        dec     ax
        dec     ax
        cmp     ax, FAT16_BAD - FAT16_FIRST_DATA
        jae     error_fat

        ; LBA первого сектора кластера = data_lba + (N - 2) * sec_per_clus
        ; Умножение 16-битное: DX:AX = AX * CX, затем DX:AX -> EAX через
        ; стек. CX заодно становится счётчиком секторов кластера.
        movzx   cx, byte [bp + BPB_SEC_PER_CLUS]
        mul     cx
        push    dx
        push    ax
        pop     eax
        add     eax, [bp + VAR_DATA_LBA]

.load_sector:
        mov     dx, es
        cmp     dx, LOADER_END_SEG
        jae     error_too_big           ; файл не помещается (или цепочка
                                        ; зациклена)
        call    read_sector
        add     dx, SECTOR_SIZE / 16
        mov     es, dx
        inc     eax
        loop    .load_sector

        ; Следующий кластер. Элемент FAT16 — 2 байта, в секторе их 256:
        ;   сектор FAT = fat_lba + N / 256 = fat_lba + (старший байт N)
        ;   смещение   = (N mod 256) * 2   = (младший байт N) * 2
        pop     ax                      ; AX = N
        push    es
        push    ds
        pop     es                      ; ES = 0 для буфера FAT
        movzx   si, al                  ; SI = N mod 256
        movzx   eax, ah                 ; EAX = N / 256
        add     eax, [bp + VAR_FAT_LBA]
        mov     bx, SECTOR_BUF
        call    read_sector
        add     si, si                  ; * 2 байта на элемент
        mov     ax, [SECTOR_BUF + si]   ; AX = следующий кластер
        pop     es
        xor     bx, bx
        jmp     .load_cluster

; ----------------------------------------------------------------------------
;  Передача управления загрузчику
; ----------------------------------------------------------------------------
.loaded:
        mov     si, bp                  ; DS:SI -> BPB
        mov     dl, [bp + BPB_DRIVE_NUM]
        jmp     0x0000:LOADER_OFFSET

; ============================================================================
;  read_sector — читает один сектор с загрузочного диска
;  Вход : EAX = LBA, ES:BX = буфер
;  Выход: все регистры сохранены. При ошибке — сообщение и останов.
;
;  Повторов при ошибке здесь нет (в отличие от MBR): на них не хватает
;  места, а контроллер жёсткого диска и BIOS повторяют чтение сами.
; ============================================================================
read_sector:
        pushad
        cmp     byte [bp + VAR_USE_EDD], 0
        jne     .lba

..@vbr_read.chs:
        ; --- CHS ---
        ;   сектор  = LBA mod SPT + 1
        ;   головка = (LBA / SPT) mod HEADS
        ;   цилиндр = (LBA / SPT) / HEADS
        xor     edx, edx
        movzx   ecx, word [bp + BPB_SEC_PER_TRACK]
        div     ecx                     ; EAX = LBA / SPT, EDX = остаток
        inc     dx
        mov     cx, dx                  ; CL = сектор (1..63), CH = 0
        xor     edx, edx
        movzx   esi, word [bp + BPB_NUM_HEADS]
        div     esi                     ; EAX = цилиндр, EDX = головка
        cmp     eax, 1023
        ja      error_read              ; вне досягаемости CHS
        mov     dh, dl                  ; DH = головка
        mov     ch, al                  ; CH = биты 7..0 цилиндра
        shl     ah, 6
        or      cl, ah                  ; CL[7:6] = биты 9..8 цилиндра
        mov     dl, [bp + BPB_DRIVE_NUM]
        mov     ax, 0x0201              ; чтение, 1 сектор, буфер ES:BX
        int     0x13
        jmp     .check

        ; --- LBA: пакет DAP собираем прямо в стеке ---
        ; Стек растёт вниз, поэтому поля кладём с конца пакета:
.lba:
        push    dword 0                 ; +12: LBA, старшие 32 бита
        push    eax                     ; +8:  LBA, младшие 32 бита
        push    es                      ; +6:  сегмент буфера
        push    bx                      ; +4:  смещение буфера
        push    byte 1                  ; +2:  число секторов
        push    byte 0x10               ; +0:  размер пакета (+1: резерв = 0)
        mov     si, sp                  ; DS:SI -> пакет (SS = DS = 0)
        mov     dl, [bp + BPB_DRIVE_NUM]
        mov     ah, 0x42
        int     0x13
        lea     sp, [si + 16]           ; убрать пакет; LEA не меняет CF

.check:
        jc      error_read
        popad
        ret

; ============================================================================
;  Обработка ошибок: сообщение и останов
; ============================================================================
error_not_found:
        mov     si, msg_not_found
        jmp     fatal
error_fat:
        mov     si, msg_fat
        jmp     fatal
error_too_big:
        mov     si, msg_too_big
        jmp     fatal
error_read:
        mov     si, msg_read

fatal:
        lodsb
        test    al, al
        jz      .halt
        mov     ah, 0x0E
        mov     bx, 0x0007
        int     0x10
        jmp     fatal
.halt:
        cli
        hlt
        jmp     .halt

; ============================================================================
;  Данные
; ============================================================================
loader_name     db 'LOADER  SYS'        ; имя в формате каталога: 8 + 3

; Сообщения короткие: место в секторе на исходе
msg_not_found   db 'No LOADER.SYS', 0   ; файла нет в корневом каталоге
msg_read        db 'Disk error', 0      ; BIOS не смог прочитать сектор
msg_fat         db 'Bad FAT', 0         ; недопустимый номер кластера
msg_too_big     db 'Too big', 0         ; файл длиннее 32 КиБ или цепочка
                                        ; кластеров зациклена

%if ($ - $$) > 510
    %error "VBR: код не помещается в сектор"
%endif
        times   510 - ($ - $$) db 0
        dw      0xAA55
