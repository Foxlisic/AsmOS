; ============================================================================
;  AsmOS
;  kernel/printf.inc.asm — форматированный вывод (аналог printf из C)
;
;  Формат: %[флаги][ширина]преобразование
;    флаги:  -   выравнивание влево (по умолчанию вправо)
;            0   дополнять нулями, а не пробелами (только для чисел)
;    ширина: минимальное число символов поля
;    преобразования:
;      %d   знаковое десятичное         %u   беззнаковое десятичное
;      %x   шестнадцатеричное (abcdef)  %X   шестнадцатеричное (ABCDEF)
;      %p   указатель: 0x и 8 цифр      %c   символ
;      %s   строка (0 — печатается «(null)»)
;      %%   сам символ %
;  Неизвестное преобразование печатается как есть: «%q» -> «%q».
;  Все аргументы — двойные слова (32 бита).
;
;  Соглашение о вызове kprintf и ksprintf — как cdecl в C:
;    аргументы кладутся в стек справа налево, последним — формат;
;    после возврата стек очищает вызывающий. Удобнее всего вызывать
;    через макрос KPRINTF (kernel/macros.inc.asm), он делает всё это сам:
;
;        KPRINTF `memory: %u KB\n`, eax
;
;  Сердце модуля — kvprintf: он разбирает формат, а символы отдаёт
;  функции вывода, адрес которой получает в EDI. Так одна и та же
;  логика печатает на экран (kprintf) и в буфер (ksprintf).
; ============================================================================

FMT_LEFT        equ 0x01                ; флаг «-»
FMT_ZERO        equ 0x02                ; флаг «0»

; Локальные переменные kvprintf — в стеке, относительно EBP.
; В стеке, а не в BSS: когда появятся прерывания, обработчик сможет
; вызвать kprintf, прервав другой kprintf, и они не испортят друг другу
; переменные.
LV_DIGITS       equ -16                 ; 16 байт: цифры числа
LV_DIGITS_END   equ 0                   ; (буфер кончается у EBP)
LV_FLAGS        equ -20                 ; флаги FMT_*
LV_WIDTH        equ -24                 ; ширина поля
LV_PREFIX       equ -28                 ; знак '-' перед числом (0 — нет)
LV_ALPHA        equ -32                 ; поправка для цифр a..f / A..F
LV_STR          equ -36                 ; текст поля
LV_LEN          equ -40                 ; длина текста поля
LV_PAD          equ -44                 ; сколько символов дополнения
LV_SIZE         equ 44

        section .text

; ----------------------------------------------------------------------------
;  kprintf(формат, ...) — вывод на консоль. Соглашение cdecl.
; ----------------------------------------------------------------------------
kprintf:
        push    ebp
        mov     ebp, esp
        pushad
        mov     esi, [ebp + 8]          ; формат
        lea     ebx, [ebp + 12]         ; первый аргумент
        mov     edi, con_putc
        call    kvprintf
        call    con_update_cursor
        popad
        pop     ebp
        ret

; ----------------------------------------------------------------------------
;  ksprintf(буфер, формат, ...) — вывод в строку. Соглашение cdecl.
;  Буфер должен вмещать результат и завершающий ноль: длина не
;  проверяется. Не реентерабельна (указатель записи в BSS).
; ----------------------------------------------------------------------------
ksprintf:
        push    ebp
        mov     ebp, esp
        pushad
        mov     eax, [ebp + 8]
        mov     [sprintf_ptr], eax
        mov     esi, [ebp + 12]
        lea     ebx, [ebp + 16]
        mov     edi, sprintf_putc
        call    kvprintf
        mov     eax, [sprintf_ptr]
        mov     byte [eax], 0
        popad
        pop     ebp
        ret

; Функция вывода для ksprintf: AL -> [sprintf_ptr++]
sprintf_putc:
        push    edx
        mov     edx, [sprintf_ptr]
        mov     [edx], al
        inc     edx
        mov     [sprintf_ptr], edx
        pop     edx
        ret

; ----------------------------------------------------------------------------
;  kvprintf — разбор формата
;  Вход: ESI -> формат, EBX -> первый аргумент (массив двойных слов),
;        EDI = функция вывода: принимает символ в AL, сохраняет регистры
;  Регистры сохраняются.
; ----------------------------------------------------------------------------
kvprintf:
        push    ebp
        mov     ebp, esp
        sub     esp, LV_SIZE
        pushad

.next:
        lodsb
        test    al, al
        jz      .done
        cmp     al, '%'
        je      .spec
.emit:
        call    edi
        jmp     .next

; --- Разбор %[флаги][ширина]преобразование ---
.spec:
        xor     eax, eax
        mov     [ebp + LV_FLAGS], eax
        mov     [ebp + LV_WIDTH], eax
        mov     [ebp + LV_PREFIX], eax
        mov     dword [ebp + LV_ALPHA], 'a' - '9' - 1

.flag:
        lodsb
        cmp     al, '-'
        jne     .not_minus
        or      byte [ebp + LV_FLAGS], FMT_LEFT
        jmp     .flag
.not_minus:
        cmp     al, '0'
        jne     .width
        or      byte [ebp + LV_FLAGS], FMT_ZERO
        jmp     .flag

.width:
        cmp     al, '0'
        jb      .conversion
        cmp     al, '9'
        ja      .conversion
        movzx   eax, al
        sub     eax, '0'
        mov     edx, [ebp + LV_WIDTH]
        imul    edx, 10
        add     edx, eax
        mov     [ebp + LV_WIDTH], edx
        lodsb
        jmp     .width

.conversion:
        test    al, al
        jz      .done                   ; формат оборвался на «%»
        cmp     al, '%'
        je      .emit
        cmp     al, 'd'
        je      .signed
        cmp     al, 'u'
        je      .unsigned
        cmp     al, 'x'
        je      .hex
        cmp     al, 'X'
        je      .hex_upper
        cmp     al, 'p'
        je      .pointer
        cmp     al, 's'
        je      .string
        cmp     al, 'c'
        je      .char

        ; Неизвестное преобразование — печатаем как есть
        push    eax
        mov     al, '%'
        call    edi
        pop     eax
        jmp     .emit

; --- Строки и символы ---
.char:
        mov     eax, [ebx]
        add     ebx, 4
        mov     [ebp + LV_DIGITS], al   ; символ — во временный буфер
        lea     edx, [ebp + LV_DIGITS]
        mov     ecx, 1
        jmp     .text_field

.string:
        mov     edx, [ebx]
        add     ebx, 4
        test    edx, edx
        jnz     .strlen
        mov     edx, str_null
.strlen:
        xor     ecx, ecx
.strlen_loop:
        cmp     byte [edx + ecx], 0
        je      .text_field
        inc     ecx
        jmp     .strlen_loop

.text_field:
        and     byte [ebp + LV_FLAGS], ~FMT_ZERO & 0xFF ; текст — только
        jmp     .field                                  ; пробелами

; --- Числа ---
.signed:
        mov     eax, [ebx]
        add     ebx, 4
        test    eax, eax
        jns     .decimal
        neg     eax                     ; модуль; для 0x80000000 NEG даёт
        mov     byte [ebp + LV_PREFIX], '-' ; то же число, и как беззнаковое
        jmp     .decimal                ; оно и есть 2147483648

.unsigned:
        mov     eax, [ebx]
        add     ebx, 4
.decimal:
        mov     ecx, 10
        jmp     .convert

.pointer:
        push    eax
        mov     al, '0'
        call    edi
        mov     al, 'x'
        call    edi
        pop     eax
        mov     dword [ebp + LV_WIDTH], 8
        or      byte [ebp + LV_FLAGS], FMT_ZERO
        ; проваливаемся в .hex_upper

.hex_upper:
        mov     dword [ebp + LV_ALPHA], 'A' - '9' - 1
.hex:
        mov     eax, [ebx]
        add     ebx, 4
        mov     ecx, 16

; EAX = число, ECX = основание. Цифры пишутся в буфер с конца:
; деление даёт их от младшей к старшей.
.convert:
        push    esi                     ; ESI — указатель формата
        lea     esi, [ebp + LV_DIGITS_END]
.digit:
        xor     edx, edx
        div     ecx                     ; EAX = частное, EDX = цифра
        add     dl, '0'
        cmp     dl, '9'
        jbe     .store
        add     dl, [ebp + LV_ALPHA]
.store:
        dec     esi
        mov     [esi], dl
        test    eax, eax
        jnz     .digit
        mov     edx, esi                ; EDX -> первая цифра
        lea     ecx, [ebp + LV_DIGITS_END]
        sub     ecx, esi                ; ECX = число цифр
        pop     esi

; --- Вывод поля с выравниванием ---
; EDX -> текст, ECX = его длина; в LV_* — флаги, ширина и знак.
;   вправо, пробелы:  [пробелы][знак][текст]
;   вправо, нули:     [знак][нули][текст]
;   влево:            [знак][текст][пробелы]
.field:
        mov     [ebp + LV_STR], edx
        mov     [ebp + LV_LEN], ecx
        cmp     byte [ebp + LV_PREFIX], 0
        je      .no_prefix
        inc     ecx                     ; знак тоже занимает место
.no_prefix:
        mov     eax, [ebp + LV_WIDTH]
        sub     eax, ecx
        jg      .pad_count
        xor     eax, eax                ; поле шире ширины — без дополнения
.pad_count:
        mov     [ebp + LV_PAD], eax

        test    byte [ebp + LV_FLAGS], FMT_LEFT
        jnz     .left
        test    byte [ebp + LV_FLAGS], FMT_ZERO
        jnz     .zeros

        mov     al, ' '
        call    .pad
        call    .prefix
        call    .body
        jmp     .next
.zeros:
        call    .prefix
        mov     al, '0'
        call    .pad
        call    .body
        jmp     .next
.left:
        call    .prefix
        call    .body
        mov     al, ' '
        call    .pad
        jmp     .next

.done:
        popad
        mov     esp, ebp
        pop     ebp
        ret

; Вспомогательные подпрограммы поля (используют кадр kvprintf)
.pad:                                   ; AL = символ дополнения
        mov     ecx, [ebp + LV_PAD]
        jecxz   .pad_done
.pad_loop:
        call    edi
        loop    .pad_loop
.pad_done:
        ret

.prefix:
        mov     al, [ebp + LV_PREFIX]
        test    al, al
        jz      .prefix_done
        call    edi
.prefix_done:
        ret

.body:
        mov     edx, [ebp + LV_STR]
        mov     ecx, [ebp + LV_LEN]
        jecxz   .body_done
.body_loop:
        mov     al, [edx]
        call    edi
        inc     edx
        loop    .body_loop
.body_done:
        ret

; ============================================================================
        section .rodata
str_null        db '(null)', 0

        section .bss
        alignb  4
sprintf_ptr     resd 1                  ; куда ksprintf пишет следующий символ

        section .text
