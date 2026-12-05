; ============================================================================
;  AsmOS — шаг 02
;  boot/loader.asm — загрузчик второй стадии (файл LOADER.SYS)
;
;  ЗАГЛУШКА. На этом шаге загрузчик только доказывает, что VBR нашёл его
;  на FAT16 и загрузил ЦЕЛИКОМ и В ПРАВИЛЬНОМ ПОРЯДКЕ:
;    - печатает параметры, переданные VBR (диск, адрес BPB);
;    - проверяет тестовый блок данных, растянутый на несколько кластеров:
;      каждое двойное слово блока должно равняться TEST_MAGIC + индекс.
;      Если хоть один кластер не загружен или загружен не на своё место,
;      проверка покажет первое неверное значение и его адрес.
;  В следующих шагах здесь появятся A20, карта памяти и загрузка ядра.
;
;  Процессор : Intel 80386
;  Режим     : 16-битный реальный режим
;  Формат    : плоский двоичный файл, не более 32 КиБ
;
;  Состояние на входе (его создаёт VBR):
;    CS:IP = 0000:8000, DS = ES = SS = 0, SP = 7C00
;    DL    = номер загрузочного диска BIOS
;    DS:SI = BPB раздела в памяти (0000:7C00)
; ============================================================================

        cpu     386
        bits    16
        org     0x8000

%include "fat16.inc"

; ----------------------------------------------------------------------------
;  Константы
; ----------------------------------------------------------------------------
TEST_MAGIC      equ 0x4C440000          ; 'LD' в старшем слове
TEST_DWORDS     equ 1536                ; 6 КиБ тестовых данных: вместе
                                        ; с кодом файл займёт 4 кластера

; ============================================================================
;  Точка входа
; ============================================================================
start:
        ; VBR уже настроил сегменты и стек, но загрузчик не должен на это
        ; полагаться сверх объявленного соглашения — повторим.
        cli
        xor     ax, ax
        mov     ds, ax
        mov     es, ax
        mov     ss, ax
        mov     sp, 0x7C00
        sti
        cld

        mov     [boot_drive], dl
        mov     [bpb_ptr], si

        mov     si, msg_hello
        call    print_str

        ; --- Номер диска ---
        mov     si, msg_drive
        call    print_str
        mov     al, [boot_drive]
        call    print_hex8

        ; --- Адрес BPB и метка тома из него ---
        mov     si, msg_bpb
        call    print_str
        mov     ax, [bpb_ptr]
        call    print_hex16
        mov     si, msg_label
        call    print_str
        mov     si, [bpb_ptr]
        add     si, BPB_VOLUME_LABEL
        mov     cx, DIR_NAME_LEN
.label:
        lodsb
        call    print_char
        loop    .label
        mov     al, "'"
        call    print_char

        ; --- Размер файла (известен при сборке) ---
        mov     si, msg_size
        call    print_str
        mov     eax, LOADER_SIZE
        call    print_hex32
        mov     si, msg_bytes
        call    print_str

        ; --- Проверка тестового блока ---
        mov     si, msg_check
        call    print_str
        mov     si, test_data
        mov     eax, TEST_MAGIC
        mov     cx, TEST_DWORDS
.check:
        cmp     [si], eax
        jne     .bad
        add     si, 4
        inc     eax
        loop    .check

        mov     si, msg_ok
        call    print_str
        jmp     halt

.bad:
        ; Печатаем адрес ошибки, ожидаемое и фактическое значения.
        ; Ожидаемое храним в стеке: BIOS не обязан сохранять старшие
        ; половины 32-битных регистров.
        push    eax
        mov     di, si                  ; DI = адрес неверного значения
        mov     si, msg_bad
        call    print_str
        mov     ax, di
        call    print_hex16
        mov     si, msg_expected
        call    print_str
        pop     eax
        call    print_hex32
        mov     si, msg_found
        call    print_str
        mov     eax, [di]
        call    print_hex32
        jmp     halt

halt:
        mov     si, msg_halt
        call    print_str
.stop:
        cli
        hlt
        jmp     .stop

; ============================================================================
;  Подпрограммы вывода через BIOS (INT 10h AH=0Eh)
; ============================================================================

; print_str: DS:SI -> строка, оканчивающаяся нулём
print_str:
        lodsb
        test    al, al
        jz      .done
        call    print_char
        jmp     print_str
.done:
        ret

; print_char: AL = символ. Регистры сохраняются.
print_char:
        pusha
        mov     ah, 0x0E
        mov     bx, 0x0007
        int     0x10
        popa
        ret

; print_hex32 / print_hex16 / print_hex8 / print_hex4:
; печать EAX / AX / AL / AL[3:0] шестнадцатеричными цифрами.
; Каждая подпрограмма печатает старшую половину вызовом следующей,
; а младшую — продолжая выполнение в неё («проваливаясь»).
print_hex32:
        push    eax
        shr     eax, 16
        call    print_hex16
        pop     eax
print_hex16:
        push    ax
        mov     al, ah
        call    print_hex8
        pop     ax
print_hex8:
        push    ax
        shr     al, 4
        call    print_hex4
        pop     ax
print_hex4:
        push    ax
        and     al, 0x0F
        add     al, '0'
        cmp     al, '9'
        jbe     .out
        add     al, 'A' - '9' - 1
.out:
        call    print_char
        pop     ax
        ret

; ============================================================================
;  Данные
; ============================================================================
msg_hello       db 'AsmOS LOADER.SYS: started at 0000:8000', 13, 10, 0
msg_drive       db '  boot drive : ', 0
msg_bpb         db 13, 10, '  BPB        : 0000:', 0
msg_label       db ", label '", 0
msg_size        db 13, 10, '  file size  : ', 0
msg_bytes       db ' bytes', 0
msg_check       db 13, 10, '  self-check : ', 0
msg_ok          db 'OK, all clusters in place', 0
msg_bad         db 'FAILED at 0000:', 0
msg_expected    db ', expected ', 0
msg_found       db ', found ', 0
msg_halt        db 13, 10, 'System halted.', 0

boot_drive      db 0
bpb_ptr         dw 0

; ----------------------------------------------------------------------------
;  Тестовый блок: TEST_DWORDS двойных слов со значениями TEST_MAGIC + i.
;  Выравнивание на 4 байта — для наглядности дампа, не обязательно.
; ----------------------------------------------------------------------------
        align   4
test_data:
%assign i 0
%rep TEST_DWORDS
        dd      TEST_MAGIC + i
%assign i i + 1
%endrep

loader_end:
LOADER_SIZE     equ loader_end - $$

%if LOADER_SIZE > 0x8000
    %error "LOADER.SYS больше 32 КиБ: VBR его не загрузит"
%endif
