; ============================================================================
;  AsmOS
;  kernel/idt.inc.asm — прерывания и исключения
;
;  Путь любого прерывания (исключения процессора, IRQ, команды INT):
;
;    процессор ──► шлюз IDT ──► isr_stub_N ──► isr_common ──► int_dispatch
;                                                                │
;                       обработчик, зарегистрированный для N ◄───┤
;                       или отчёт int_panic (как kpanic)     ◄───┘
;
;  isr_stub_N (по одной на каждый из 256 векторов) кладёт в стек номер
;  вектора и, если процессор не положил код ошибки сам, — фиктивный код 0.
;  Так у всех прерываний кадр в стеке одинаковый. isr_common сохраняет
;  все регистры, вызывает диспетчер и возвращается командой IRETD.
;
;  Обработчики регистрируются в таблице int_handlers:
;    int_set_handler (EAX = вектор, EDX = адрес) — для любого вектора;
;    irq_set_handler (EAX = IRQ,    EDX = адрес) — для аппаратной линии.
;  Обработчик получает в EBX адрес кадра прерывания (struc int_frame),
;  может читать и менять в нём регистры прерванного кода и вправе портить
;  любые регистры, кроме ESP: isr_common всё восстановит из кадра.
; ============================================================================

; ----------------------------------------------------------------------------
;  Кадр прерывания — содержимое стека, когда isr_common вызывает диспетчер.
;  Поля перечислены от младших адресов к старшим (обратно порядку PUSH).
; ----------------------------------------------------------------------------
struc int_frame
    .edi        resd 1                  ; ┐
    .esi        resd 1                  ; │
    .ebp        resd 1                  ; │
    .esp0       resd 1                  ; │ PUSHAD (ESP — значение внутри
    .ebx        resd 1                  ; │ isr_common, для отчёта не годится)
    .edx        resd 1                  ; │
    .ecx        resd 1                  ; │
    .eax        resd 1                  ; ┘
    .gs         resd 1                  ; ┐ сегментные регистры: PUSH sreg
    .fs         resd 1                  ; │ занимает 4 байта, значимы
    .es         resd 1                  ; │ младшие 16 бит
    .ds         resd 1                  ; ┘
    .vector     resd 1                  ; кладёт isr_stub_N
    .error      resd 1                  ; процессор или isr_stub_N (0)
    .eip        resd 1                  ; ┐
    .cs         resd 1                  ; │ кладёт процессор
    .eflags     resd 1                  ; ┘
    .user_esp   resd 1                  ; ┐ только при переходе из кольца 3
    .user_ss    resd 1                  ; ┘ в кольцо 0
endstruc

; Номер вектора у kpanic: не прерывание, а вызов
VECTOR_PANIC    equ -1

; ============================================================================
;  Заглушки входа: isr_stub_0 .. isr_stub_255
;  Генерируются циклом %rep. %[v] — подстановка текущего значения v.
; ============================================================================
        section .text

..@interrupt.stubs:
%assign v 0
%rep IDT_ENTRIES
isr_stub_%[v]:
  %if !EXC_HAS_ERROR_CODE(v)
        push    0                       ; фиктивный код ошибки
  %endif
        push    v                       ; номер вектора
        jmp     isr_common
  %assign v v + 1
%endrep

; ----------------------------------------------------------------------------
;  isr_common — общая часть входа в прерывание
; ----------------------------------------------------------------------------
isr_common:
        push    ds
        push    es
        push    fs
        push    gs
        pushad

        ; Прерванный код мог работать с другими сегментами (позже —
        ; программы в кольце 3). Ядру нужны свои.
        mov     ax, KERNEL_DS
        mov     ds, ax
        mov     es, ax
        cld                             ; соглашение ядра: DF = 0

        mov     ebx, esp                ; EBX -> кадр
        call    int_dispatch

        ; Возврат в программу (кольцо 3)? Тогда это точка вытеснения:
        ; истёк квант или процесс убит — разбирается sched_user_return
..@interrupt.ring_check:
        mov     ebx, esp
        test    byte [ebx + int_frame.cs], 3
        jz      isr_return
..@interrupt.to_user:
        call    sched_user_return

        ; Сюда же приходит новый процесс: первый sched_switch на него
        ; «возвращается» в proc_first_run, а та — сюда, к IRETD в кольцо 3
isr_return:
        popad                           ; регистры — из кадра: обработчик
        pop     gs                      ; мог их изменить
        pop     fs
        pop     es
        pop     ds
        add     esp, 8                  ; номер вектора и код ошибки
        iretd                           ; EIP, CS, EFLAGS (и ESP, SS)

; ----------------------------------------------------------------------------
;  int_dispatch — выбрать, кто обработает прерывание
;  Вход: EBX -> кадр
; ----------------------------------------------------------------------------
int_dispatch:
        mov     eax, [ebx + int_frame.vector]
        inc     dword [int_counts + eax * 4]

        ; Аппаратное прерывание?
..@int_dispatch.is_irq:
        mov     ecx, eax
        sub     ecx, IRQ_BASE
        cmp     ecx, IRQ_COUNT
        jb      .irq

..@int_dispatch.handler:
        mov     edx, [int_handlers + eax * 4]
        test    edx, edx
        jz      .unhandled
..@int_dispatch.call:
        call    edx
        ret

.unhandled:
        jmp     int_panic               ; не возвращается

; --- IRQ: ECX = номер линии ---
.irq:
        mov     eax, ecx
        call    pic_is_spurious
        jc      .spurious
        mov     edx, [int_handlers + IRQ_BASE * 4 + eax * 4]
        test    edx, edx
        jz      .irq_eoi                ; линия открыта, но обработчика
        push    eax                     ; нет — просто подтверждаем
        call    edx
        pop     eax
.irq_eoi:
        call    pic_eoi
        ret
.spurious:
        inc     dword [spurious_irqs]
        ret

; ----------------------------------------------------------------------------
;  int_set_handler — назначить обработчик вектору
;  Вход: EAX = вектор (0..255), EDX = адрес обработчика (0 — снять)
;  irq_set_handler — то же для аппаратной линии
;  Вход: EAX = IRQ (0..15), EDX = адрес обработчика
;  Обработчик IRQ не посылает EOI сам — это делает диспетчер.
; ----------------------------------------------------------------------------
int_set_handler:
        mov     [int_handlers + eax * 4], edx
        ret

irq_set_handler:
        mov     [int_handlers + IRQ_BASE * 4 + eax * 4], edx
        ret

; ----------------------------------------------------------------------------
;  idt_init — заполнить IDT шлюзами на isr_stub_N и загрузить IDTR
; ----------------------------------------------------------------------------
idt_init:
        pushad
        xor     ecx, ecx
.gate:
        mov     edx, [isr_stub_table + ecx * 4]
        lea     edi, [idt + ecx * 8]
        mov     [edi], dx                       ; смещение 15..0
        mov     word [edi + 2], KERNEL_CS       ; селектор кода
        mov     byte [edi + 4], 0
        mov     byte [edi + 5], GATE_KERNEL_INT ; P, DPL 0, шлюз прерывания
        shr     edx, 16
        mov     [edi + 6], dx                   ; смещение 31..16
        inc     ecx
        cmp     ecx, IDT_ENTRIES
        jb      .gate

..@idt_init.lidt:
        lidt    [idt_ptr]
        popad
        ret

; ============================================================================
;  int_panic — отчёт о прерывании, для которого нет обработчика
;  Вход: EBX -> кадр. Не возвращается.
;
;  Регистры в отчёте — из кадра, то есть регистры прерванного кода в момент
;  прерывания, а не диспетчера.
; ============================================================================
int_panic:
        ; Исключение в программе (кольцо 3) — не паника: виновата программа,
        ; а не ядро. Её завершают, система работает дальше
        test    byte [ebx + int_frame.cs], 3
        jz      .kernel
        cmp     dword [ebx + int_frame.vector], EXC_COUNT
        jb      proc_fault
.kernel:
        call    panic_begin
        mov     eax, [ebx + int_frame.vector]
        cmp     eax, EXC_COUNT
        jb      .exception
        KPRINTF `Interrupt 0x%02X has no handler\n`, eax
        jmp     panic_dump_frame

.exception:
        mov     edx, [exception_table + eax * 8]       ; мнемоника
        mov     esi, [exception_table + eax * 8 + 4]   ; название
        KPRINTF `Exception %u (#%s): %s`, eax, edx, esi

        ; Код ошибки есть только у части исключений
        cmp     eax, EXC_DF
        je      .error_code
        cmp     eax, EXC_TS
        jb      .no_error_code
        cmp     eax, EXC_PF
        jbe     .error_code
        cmp     eax, EXC_AC
        jne     .no_error_code
.error_code:
        KPRINTF `, error code 0x%X`, dword [ebx + int_frame.error]
        call    explain_error_code
.no_error_code:
        mov     al, 10
        call    con_putc
        jmp     panic_dump_frame        ; регистры и останов

; ----------------------------------------------------------------------------
;  explain_error_code — расшифровать код ошибки
;  Вход: EBX -> кадр, EAX = вектор
;
;  У #TS, #NP, #SS, #GP код ошибки описывает виноватый селектор:
;    бит 0     EXT — причина вне программы (внешнее прерывание)
;    бит 1     IDT — индекс относится к IDT (тогда бит 2 не важен)
;    бит 2     TI  — 0: GDT, 1: LDT
;    биты 3..15 индекс дескриптора
;  У #PF свой формат (константы PF_ERR_*), а адрес, вызвавший ошибку,
;  лежит в CR2:
;    бит 0  P   — 0: страницы нет; 1: страница есть, нарушены права
;    бит 1  W/R — 0: чтение; 1: запись
;    бит 2  U/S — 0: в кольце 0 (ядро); 1: в кольце 3 (программа)
; ----------------------------------------------------------------------------
explain_error_code:
        mov     edx, [ebx + int_frame.error]
        cmp     eax, EXC_PF
        je      .page_fault
        cmp     eax, EXC_TS
        jb      .done
        cmp     eax, EXC_GP
        ja      .done
        test    edx, edx
        jz      .done                   ; 0 — селектор ни при чём

        mov     ecx, edx
        shr     ecx, 3                  ; индекс
        mov     esi, str_gdt
        test    edx, 2
        jz      .not_idt
        mov     esi, str_idt
        jmp     .print
.not_idt:
        test    edx, 4
        jz      .print
        mov     esi, str_ldt
.print:
        KPRINTF ` (%s entry 0x%X`, esi, ecx
        test    edx, 1
        jz      .close
        KPRINTF `, external event`
.close:
        KPRINTF `)`
        jmp     .done

.page_fault:
        mov     ecx, cr2
        mov     esi, str_pf_read
        test    edx, PF_ERR_WRITE
        jz      .pf_access
        mov     esi, str_pf_write
.pf_access:
        mov     edi, str_pf_absent
        test    edx, PF_ERR_PRESENT
        jz      .pf_kind
        mov     edi, str_pf_protect
.pf_kind:
        mov     eax, str_pf_kernel
        test    edx, PF_ERR_USER
        jz      .pf_who
        mov     eax, str_pf_user
.pf_who:
        KPRINTF `\n  %s %p: %s, %s`, esi, ecx, edi, eax
        cmp     ecx, PAGE_SIZE
        jae     .done
        KPRINTF ` (NULL pointer?)`
.done:
        ret

; ============================================================================
;  Таблицы
; ============================================================================
        section .rodata
        align   4

str_pf_read     db 'read from', 0
str_pf_write    db 'write to', 0
str_pf_absent   db 'page not present', 0
str_pf_protect  db 'access rights violation', 0
str_pf_kernel   db 'in kernel mode', 0
str_pf_user     db 'in user mode', 0

; Адреса заглушек для idt_init
isr_stub_table:
%assign v 0
%rep IDT_ENTRIES
        dd      isr_stub_%[v]
  %assign v v + 1
%endrep

idt_ptr:
        dw      IDT_ENTRIES * 8 - 1
        dd      idt

; Названия исключений: таблица пар адресов (мнемоника, название),
; 8 байт на исключение. Сами строки — ниже, отдельно от таблицы: если
; перемежать их с адресами, шаг таблицы перестанет быть 8 байт.
        align   4
exception_table:
%assign v 0
%rep EXC_COUNT
        dd      exc_mnemonic_%[v], exc_name_%[v]
  %assign v v + 1
%endrep

%macro EXCEPTION_NAME 3                 ; вектор, мнемоника, название
exc_mnemonic_%1 db %2, 0
exc_name_%1     db %3, 0
%endmacro

        EXCEPTION_NAME 0,  "DE",  "divide error"
        EXCEPTION_NAME 1,  "DB",  "debug"
        EXCEPTION_NAME 2,  "NMI", "non-maskable interrupt"
        EXCEPTION_NAME 3,  "BP",  "breakpoint"
        EXCEPTION_NAME 4,  "OF",  "overflow"
        EXCEPTION_NAME 5,  "BR",  "bound range exceeded"
        EXCEPTION_NAME 6,  "UD",  "invalid opcode"
        EXCEPTION_NAME 7,  "NM",  "coprocessor not available"
        EXCEPTION_NAME 8,  "DF",  "double fault"
        EXCEPTION_NAME 9,  "CSO", "coprocessor segment overrun"
        EXCEPTION_NAME 10, "TS",  "invalid TSS"
        EXCEPTION_NAME 11, "NP",  "segment not present"
        EXCEPTION_NAME 12, "SS",  "stack fault"
        EXCEPTION_NAME 13, "GP",  "general protection fault"
        EXCEPTION_NAME 14, "PF",  "page fault"
        EXCEPTION_NAME 15, "15",  "reserved"
        EXCEPTION_NAME 16, "MF",  "coprocessor error"
        EXCEPTION_NAME 17, "AC",  "alignment check"
        EXCEPTION_NAME 18, "MC",  "machine check"
        EXCEPTION_NAME 19, "XM",  "SIMD floating point"
%assign v 20
%rep EXC_COUNT - 20
        EXCEPTION_NAME v,  "??",  "reserved"
  %assign v v + 1
%endrep

str_gdt         db 'GDT', 0
str_ldt         db 'LDT', 0
str_idt         db 'IDT', 0

; ============================================================================
;  Изменяемые данные
; ============================================================================
        section .bss
        alignb  8
idt             resb IDT_ENTRIES * 8    ; сама таблица дескрипторов
int_handlers    resd IDT_ENTRIES        ; обработчики, 0 — нет
int_counts      resd IDT_ENTRIES        ; сколько раз пришёл каждый вектор
spurious_irqs   resd 1                  ; ложных IRQ 7 / IRQ 15

        section .text
