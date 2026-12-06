; ============================================================================
;  AsmOS
;  user/lib.inc.asm — начало каждой программы и маленькая библиотека
;
;  Программа кольца 3 — плоский образ: ядро копирует его по адресу
;  USER_BASE и передаёт управление на первый байт. Поэтому этот файл
;  подключается первым: он задаёт ORG, переходит на метку start
;  программы, а дальше лежат общие подпрограммы.
;
;  У программы нет доступа ни к чему, кроме своей памяти: консоль,
;  клавиатура, файлы, время — только через системные вызовы (INT 80h,
;  include/syscall.inc.asm).
; ============================================================================

        bits    32
        cpu     386

%include "syscall.inc.asm"

        org     USER_BASE
        jmp     start

; SYSCALL номер — системный вызов (аргументы уже в EBX, ECX, ...)
%macro SYSCALL 1
        mov     eax, %1
        int     SYSCALL_VECTOR
%endmacro

; PRINT `текст` — вывести строку (регистры сохраняются)
%macro PRINT 1
        jmp     %%after
  %%str: db %1, 0
  %%after:
        push    esi
        mov     esi, %%str
        call    print
        pop     esi
%endmacro

; EXIT код
%macro EXIT 1
        mov     ebx, %1
        SYSCALL SYS_EXIT
%endmacro

; ----------------------------------------------------------------------------
;  print — вывести строку ASCIIZ на консоль
;  Вход: ESI -> строка. Регистры сохраняются.
; ----------------------------------------------------------------------------
print:
        pushad
        mov     edi, esi
        xor     al, al
        mov     ecx, -1
        repne   scasb
        not     ecx
        dec     ecx                     ; длина без нуля
        mov     edx, ecx
        mov     ecx, esi
        mov     ebx, STDOUT
        SYSCALL SYS_WRITE
        popad
        ret

; ----------------------------------------------------------------------------
;  print_char — вывести символ AL. Регистры сохраняются.
; ----------------------------------------------------------------------------
print_char:
        pushad
        push    eax                     ; символ — в стек, это и есть буфер
        mov     ecx, esp
        mov     edx, 1
        mov     ebx, STDOUT
        SYSCALL SYS_WRITE
        pop     eax
        popad
        ret

; ----------------------------------------------------------------------------
;  print_uint — вывести EAX десятичным числом без знака. Регистры
;  сохраняются.
; ----------------------------------------------------------------------------
print_uint:
        pushad
        sub     esp, 12
        lea     edi, [esp + 11]
        mov     byte [edi], 0
        mov     ecx, 10
.digit:
        xor     edx, edx
        div     ecx
        add     dl, '0'
        dec     edi
        mov     [edi], dl
        test    eax, eax
        jnz     .digit
        mov     esi, edi
        call    print
        add     esp, 12
        popad
        ret

; ----------------------------------------------------------------------------
;  print_int — вывести EAX десятичным числом со знаком
; ----------------------------------------------------------------------------
print_int:
        push    eax
        test    eax, eax
        jns     .positive
        push    eax
        mov     al, '-'
        call    print_char
        pop     eax
        neg     eax
.positive:
        call    print_uint
        pop     eax
        ret
