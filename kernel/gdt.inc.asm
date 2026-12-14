; ============================================================================
;  AsmOS
;  kernel/gdt.inc.asm — глобальная таблица дескрипторов ядра
;
;  Загрузчик оставил свою GDT в своей памяти (0x8000..0xFFFF). Ядро
;  загружает собственную, чтобы эта память стала свободной, и сразу
;  резервирует места под всё, что понадобится позже:
;
;    № селектор  назначение
;    0  0x00     нулевой (обязателен)
;    1  0x08     код ядра, кольцо 0       (как у загрузчика)
;    2  0x10     данные ядра, кольцо 0    (как у загрузчика)
;    3  0x1B     код программ, кольцо 3   (RPL = 3)
;    4  0x23     данные программ, кольцо 3
;    5  0x28     TSS (шаг 14)
;
;  TSS (сегмент состояния задачи) нужен ровно для одного: при переходе
;  из кольца 3 в кольцо 0 (прерывание, системный вызов) процессор берёт
;  новый стек из полей SS0:ESP0 этого сегмента. Аппаратное переключение
;  задач (JMP на TSS) мы не используем: процессы переключает ядро само,
;  сменой стека и CR3 (kernel/sched.inc.asm). Поэтому TSS один на всю
;  систему, а планировщик перед запуском процесса пишет в ESP0 вершину
;  его стека ядра.
;
;  Все сегменты плоские: база 0, предел 4 ГиБ. Защита памяти — дело
;  страничной организации.
;
;  Шаблон таблицы лежит в .rodata, а рабочая копия — в BSS: команда LTR
;  ставит в дескрипторе TSS бит «занят», то есть пишет в GDT, а
;  .rodata с шага 09 — только для чтения. Адрес TSS тоже известен лишь
;  в BSS — дескриптор TSS собирается при запуске. У остальных
;  дескрипторов бит «accessed» установлен заранее: процессору не нужно
;  его ставить (это тоже была бы запись в GDT).
; ============================================================================

KERNEL_CS       equ SELECTOR(1, 0)      ; 0x08
KERNEL_DS       equ SELECTOR(2, 0)      ; 0x10
USER_CS         equ SELECTOR(3, 3)      ; 0x1B
USER_DS         equ SELECTOR(4, 3)      ; 0x23
TSS_SEL         equ SELECTOR(5, 0)      ; 0x28

; TSS процессора 386: 104 байта. Нужны только SS0:ESP0 и смещение
; карты разрешённых портов — за пределом сегмента: карты нет, и IN/OUT
; в кольце 3 (при IOPL = 0) — исключение #GP
TSS_SIZE        equ 104
TSS_ESP0        equ 4
TSS_SS0         equ 8
TSS_IOMAP       equ 102
DESC_ACC_TSS    equ 0x89                ; есть, DPL 0, тип 9: свободный TSS 386

GDT_FLAGS_32    equ DESC_GRAN_4K | DESC_32BIT

; Селекторы ядра обязаны совпадать с загрузчиковыми: ядро стартует с ними
%if KERNEL_CS != BOOT_SEL_CODE || KERNEL_DS != BOOT_SEL_DATA
    %error "селекторы ядра не совпадают с селекторами загрузчика"
%endif

        section .rodata
        align   8
kernel_gdt:
        dq      0
        DESCRIPTOR 0, 0xFFFFF, DESC_ACC_CODE0 | DESC_ACCESSED, GDT_FLAGS_32
        DESCRIPTOR 0, 0xFFFFF, DESC_ACC_DATA0 | DESC_ACCESSED, GDT_FLAGS_32
        DESCRIPTOR 0, 0xFFFFF, DESC_ACC_CODE3 | DESC_ACCESSED, GDT_FLAGS_32
        DESCRIPTOR 0, 0xFFFFF, DESC_ACC_DATA3 | DESC_ACCESSED, GDT_FLAGS_32
        dq      0                       ; TSS — заполняется в gdt_init
kernel_gdt_end:

GDT_ENTRIES     equ (kernel_gdt_end - kernel_gdt) / 8

        section .text

; ----------------------------------------------------------------------------
;  gdt_init — загрузить GDT ядра, перезагрузить сегментные регистры,
;  загрузить регистр задачи (TR)
;
;  После LGDT сегментные регистры продолжают пользоваться старыми
;  (теневыми) значениями — см. шаг 04. Перезагружаем все: CS — дальним
;  переходом (MOV в CS не существует), остальные — обычным MOV.
; ----------------------------------------------------------------------------
gdt_init:
        push    eax
        push    ecx
        push    esi
        push    edi
        ; Рабочая копия таблицы — в BSS
        mov     esi, kernel_gdt
        mov     edi, gdt_table
        mov     ecx, GDT_ENTRIES * 2
        rep     movsd
        ; TSS: стек ядра для переходов из кольца 3, карты портов нет
..@gdt_init.tss:
        mov     dword [tss + TSS_SS0], KERNEL_DS
        mov     dword [tss + TSS_ESP0], kernel_stack_top
        mov     word [tss + TSS_IOMAP], TSS_SIZE
        ; Дескриптор TSS: база = tss, предел = 103, байтовая гранулярность
..@gdt_init.tss_desc:
        mov     eax, tss
        mov     word [gdt_table + TSS_SEL + 0], TSS_SIZE - 1 ; предел 15..0
        mov     [gdt_table + TSS_SEL + 2], ax                ; база 15..0
        shr     eax, 16
        mov     [gdt_table + TSS_SEL + 4], al                ; база 23..16
        mov     byte [gdt_table + TSS_SEL + 5], DESC_ACC_TSS
        mov     byte [gdt_table + TSS_SEL + 6], 0            ; предел 19..16, флаги
        mov     [gdt_table + TSS_SEL + 7], ah                ; база 31..24
..@gdt_init.lgdt:
        mov     word [gdt_ptr], GDT_ENTRIES * 8 - 1
        mov     dword [gdt_ptr + 2], gdt_table
        lgdt    [gdt_ptr]
..@gdt_init.reload:
        jmp     KERNEL_CS:.reload_cs
.reload_cs:
        mov     ax, KERNEL_DS
        mov     ds, ax
        mov     es, ax
        mov     fs, ax
        mov     gs, ax
        mov     ss, ax                  ; стек тот же: база сегмента та же
        mov     ax, TSS_SEL
        ltr     ax                      ; регистр задачи -> наш TSS
        pop     edi
        pop     esi
        pop     ecx
        pop     eax
        ret

        section .bss
        alignb  8
gdt_table       resq GDT_ENTRIES        ; рабочая GDT
gdt_ptr         resb 6                  ; для LGDT
        alignb  4
tss             resb TSS_SIZE

        section .text
