; ============================================================================
;  AsmOS
;  kernel/panic.inc.asm — аварийный останов ядра
;
;  kpanic(формат, ...) вызывается, когда ядро обнаружило, что дальше
;  работать нельзя. Вызывать через макрос:
;
;        KPANIC `free page list is corrupted at %p`, eax
;
;  Отчёт об исключении процессора (idt.inc.asm) печатается теми же
;  подпрограммами. Для этого kpanic строит в стеке точно такой же кадр
;  (struc int_frame), какой оставляет прерывание: регистры, сегменты,
;  «номер вектора» VECTOR_PANIC, EIP, CS, EFLAGS. Дальше обоим случаям
;  нужна одна подпрограмма — panic_dump_frame.
;
;  Регистры в отчёте — те, что были в момент вызова: KPANIC кладёт
;  в стек только аргументы, регистры общего назначения не меняются.
; ============================================================================

PANIC_ATTR_BANNER   equ ATTR(COLOR_WHITE, COLOR_RED)
PANIC_ATTR_TEXT     equ ATTR(COLOR_WHITE, COLOR_BLACK)
CALL_REL32_SIZE     equ 5               ; длина команды CALL rel32

        section .text

; ----------------------------------------------------------------------------
;  kpanic(формат, ...) — соглашение cdecl, не возвращается
; ----------------------------------------------------------------------------
kpanic:
        ; Строим кадр int_frame — в порядке, обратном полям структуры.
        ; Стек на входе: [ESP] = адрес возврата, [ESP+4] = формат, ...
        pushfd                          ; .eflags (до CLI — настоящий IF)
        cli
        push    cs                      ; .cs
        push    dword [esp + 8]         ; .eip = адрес возврата
        push    0                       ; .error
        push    VECTOR_PANIC            ; .vector
        push    ds
        push    es
        push    fs
        push    gs
        pushad
        mov     ebp, esp                ; EBP -> кадр
        sub     dword [ebp + int_frame.eip], CALL_REL32_SIZE ; адрес CALL

        call    panic_begin

        ; Сообщение. Над кадром (над EFLAGS) лежат: адрес возврата,
        ; формат, аргументы — ровно то место, где у прерывания из кольца 3
        ; лежали бы user_esp и user_ss.
..@kpanic.message:
        mov     esi, [ebp + int_frame.user_esp + 4]     ; формат
        lea     ebx, [ebp + int_frame.user_esp + 8]     ; аргументы
        mov     edi, con_putc
        call    kvprintf
        mov     al, 10
        call    con_putc

        mov     ebx, ebp
        jmp     panic_dump_frame

; ----------------------------------------------------------------------------
;  panic_begin — запретить прерывания и вывести красную полосу
;  Регистры сохраняются.
; ----------------------------------------------------------------------------
panic_begin:
        cli
        pushad

        ; Паника до инициализации консоли — инициализируем
        cmp     dword [con_vram], 0
        jne     .console_ready
        call    con_init
.console_ready:
        call    vga_panic_text          ; в графике — вернуть текст

        cmp     dword [con_col], 0      ; с новой строки
        je      .banner
        mov     al, 10
        call    con_putc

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

        mov     al, PANIC_ATTR_TEXT
        call    con_set_attr
        popad
        ret

; ----------------------------------------------------------------------------
;  panic_dump_frame — вывести регистры из кадра и остановить машину
;  Вход: EBX -> кадр (struc int_frame). Не возвращается.
; ----------------------------------------------------------------------------
panic_dump_frame:
        mov     al, ATTR_DEFAULT
        call    con_set_attr

        KPRINTF `\nEAX=%08X  EBX=%08X  ECX=%08X  EDX=%08X\n`, \
                dword [ebx + int_frame.eax], dword [ebx + int_frame.ebx], \
                dword [ebx + int_frame.ecx], dword [ebx + int_frame.edx]

        ; ESP и SS прерванного кода. Если прерывание пришло из кольца 3,
        ; процессор сменил стек и сохранил старые ESP и SS в кадре. Если из
        ; кольца 0 — стек тот же: прерванный код видел ESP сразу над EFLAGS,
        ; а SS у него был тот же, что сейчас.
        lea     eax, [ebx + int_frame.user_esp]
        xor     edx, edx
        mov     dx, ss
        test    dword [ebx + int_frame.cs], 3
        jz      .kernel_stack
        mov     eax, [ebx + int_frame.user_esp]
        mov     edx, [ebx + int_frame.user_ss]
.kernel_stack:
        mov     [panic_esp], eax
        mov     [panic_ss], edx

        KPRINTF `ESI=%08X  EDI=%08X  EBP=%08X  ESP=%08X\n`, \
                dword [ebx + int_frame.esi], dword [ebx + int_frame.edi], \
                dword [ebx + int_frame.ebp], dword [panic_esp]

        KPRINTF `EIP=%08X  EFLAGS=%08X\n`, \
                dword [ebx + int_frame.eip], dword [ebx + int_frame.eflags]

        ; CR2 — адрес последней страничной ошибки, CR3 — каталог страниц.
        ; Пока страничной организации нет, оба ничего не значат.
        mov     eax, cr0
        mov     ecx, cr2
        mov     edx, cr3
        KPRINTF `CR0=%08X  CR2=%08X  CR3=%08X\n`, eax, ecx, edx

        ; Сегментные регистры: значимы младшие 16 бит
        movzx   eax, word [ebx + int_frame.cs]
        movzx   ecx, word [ebx + int_frame.ds]
        movzx   edx, word [ebx + int_frame.es]
        movzx   esi, word [ebx + int_frame.fs]
        movzx   edi, word [ebx + int_frame.gs]
        KPRINTF `CS=%04X  DS=%04X  ES=%04X  FS=%04X  GS=%04X  SS=%04X\n`, \
                eax, ecx, edx, esi, edi, dword [panic_ss]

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

        section .bss
        alignb  4
panic_esp           resd 1
panic_ss            resd 1

        section .text
