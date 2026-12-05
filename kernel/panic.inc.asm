; ============================================================================
;  AsmOS
;  kernel/panic.inc.asm — аварийный останов ядра
;
;  kpanic(формат, ...) вызывается, когда ядро обнаружило, что дальше
;  работать нельзя: испорчены данные, не хватает памяти, нарушено
;  ожидаемое состояние. Она печатает сообщение и состояние процессора
;  и останавливает машину навсегда. Вызывать через макрос:
;
;        KPANIC `free page list is corrupted at %p`, eax
;
;  Регистры в отчёте — те, что были в момент вызова: KPANIC кладёт
;  в стек только аргументы, регистры при этом не меняются, а kpanic
;  первым делом сохраняет их командой PUSHAD.
; ============================================================================

PANIC_ATTR_BANNER   equ ATTR(COLOR_WHITE, COLOR_RED)
PANIC_ATTR_TEXT     equ ATTR(COLOR_WHITE, COLOR_BLACK)

; Кадр kpanic после PUSHFD и PUSHAD (относительно EBP = ESP после них)
PF_EDI              equ 0
PF_ESI              equ 4
PF_EBP              equ 8
PF_ESP              equ 12              ; ESP после PUSHFD
PF_EBX              equ 16
PF_EDX              equ 20
PF_ECX              equ 24
PF_EAX              equ 28
PF_EFLAGS           equ 32
PF_RETURN           equ 36              ; адрес возврата из kpanic
PF_FORMAT           equ 40              ; первый аргумент
PF_ARGS             equ 44

CALL_REL32_SIZE     equ 5               ; длина команды CALL rel32

        section .text

kpanic:
        pushfd                          ; флаги — до CLI, чтобы в отчёте
        cli                             ; был настоящий IF; дальше нас
        pushad                          ; ничто не должно прерывать
        mov     ebp, esp

        ; Если паника случилась до инициализации консоли — инициализируем
        cmp     dword [con_vram], 0
        jne     .console_ready
        call    con_init
.console_ready:

        ; Начинаем с новой строки
        cmp     dword [con_col], 0
        je      .banner
        mov     al, 10
        call    con_putc

        ; Красная полоса во всю ширину экрана
.banner:
        mov     al, PANIC_ATTR_BANNER
        call    con_set_attr
        mov     esi, msg_panic_banner
        call    con_puts
.fill:
        mov     eax, [con_col]          ; пробелы до конца строки
        cmp     eax, [con_cols]
        jae     .filled
        mov     al, ' '
        call    con_putc
        jmp     .fill
.filled:
        mov     al, 10
        call    con_putc

        ; Сообщение — через kvprintf с аргументами самого kpanic
        mov     al, PANIC_ATTR_TEXT
        call    con_set_attr
        mov     esi, [ebp + PF_FORMAT]
        lea     ebx, [ebp + PF_ARGS]
        mov     edi, con_putc
        call    kvprintf
        mov     al, ATTR_DEFAULT
        call    con_set_attr

        ; Регистры общего назначения
        KPRINTF `\n\nEAX=%08X  EBX=%08X  ECX=%08X  EDX=%08X\n`, \
                dword [ebp + PF_EAX], dword [ebp + PF_EBX], \
                dword [ebp + PF_ECX], dword [ebp + PF_EDX]

        ; ESP до вызова: сохранённый PUSHAD + PUSHFD + адрес возврата.
        ; Аргументы KPANIC в нём ещё учтены (лежат в стеке).
        mov     eax, [ebp + PF_ESP]
        add     eax, 8
        KPRINTF `ESI=%08X  EDI=%08X  EBP=%08X  ESP=%08X\n`, \
                dword [ebp + PF_ESI], dword [ebp + PF_EDI], \
                dword [ebp + PF_EBP], eax

        ; Откуда вызвана паника: адрес команды CALL = возврат - 5
        mov     eax, [ebp + PF_RETURN]
        sub     eax, CALL_REL32_SIZE
        KPRINTF `EIP=%08X  EFLAGS=%08X\n`, \
                eax, dword [ebp + PF_EFLAGS]

        ; Управляющие регистры. CR2 — адрес последней страничной ошибки,
        ; CR3 — каталог страниц; пока страничной организации нет, оба
        ; ничего не значат, но позже пригодятся.
        mov     eax, cr0
        mov     ebx, cr2
        mov     ecx, cr3
        KPRINTF `CR0=%08X  CR2=%08X  CR3=%08X\n`, eax, ebx, ecx

        ; Сегментные регистры (MOVZX из сегментного регистра нет — через AX)
        xor     eax, eax
        xor     ebx, ebx
        xor     ecx, ecx
        xor     edx, edx
        mov     ax, cs
        mov     bx, ds
        mov     cx, es
        mov     dx, ss
        KPRINTF `CS=%04X  DS=%04X  ES=%04X  SS=%04X\n`, eax, ebx, ecx, edx

        mov     al, PANIC_ATTR_BANNER
        call    con_set_attr
        mov     esi, msg_panic_halt
        call    con_puts
.stop:
        cli
        hlt
        jmp     .stop

        section .rodata
msg_panic_banner    db ' *** KERNEL PANIC *** ', 0
msg_panic_halt      db 'System halted.', 0

        section .text
