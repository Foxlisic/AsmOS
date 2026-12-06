; ============================================================================
;  AsmOS
;  kernel/heaptest.inc.asm — нагрузочная проверка кучи
;
;  Случайная смесь kmalloc и kfree на HEAPTEST_SLOTS «ячейках»:
;    - ячейка пуста — выделить блок случайного размера и заполнить его
;      случайным байтом;
;    - ячейка занята — проверить, что весь блок всё ещё заполнен своим
;      байтом (никто не писал поверх), и освободить.
;  Размеры: обычно 1..512 байт, каждый 16-й раз — до 32 КиБ. Так куча
;  постоянно режет, сливает, растёт и отдаёт страницы обратно.
;  Каждые 256 операций — полная проверка kheap_check. В конце всё
;  освобождается.
;
;  Используют команда монитора heaptest и самопроверка.
; ============================================================================

HEAPTEST_SLOTS      equ 64
HEAPTEST_CHECK_MASK equ 255             ; kheap_check каждые 256 операций

        section .text

; ----------------------------------------------------------------------------
;  heap_stress — прогон
;  Вход: ECX = число операций, EAX = зерно генератора
;  Выход: CF = 0 — всё верно; CF = 1 — ESI -> что не так
;         heaptest_allocs, heaptest_frees, heaptest_nomem — счётчики
; ----------------------------------------------------------------------------
heap_stress:
        pushad
        mov     [heaptest_seed], eax
        mov     eax, [heap_end]
        mov     [heaptest_heap_end], eax ; для heap_pages_balance
        xor     eax, eax
        mov     [heaptest_allocs], eax
        mov     [heaptest_frees], eax
        mov     [heaptest_nomem], eax
        mov     edi, heaptest_ptr       ; все ячейки пусты
        push    ecx
        mov     ecx, HEAPTEST_SLOTS
        rep     stosd
        pop     ecx
        xor     ebp, ebp                ; номер операции

.op:
        call    heaptest_rand
        shr     eax, 4
        and     eax, HEAPTEST_SLOTS - 1
        mov     ebx, eax                ; EBX = ячейка
        cmp     dword [heaptest_ptr + ebx * 4], 0
        je      .alloc
        call    heaptest_release
        jc      .fail
        jmp     .after
.alloc:
        call    heaptest_rand
        mov     edx, eax
        call    heaptest_rand
        test    dl, 15
        jz      .big
        and     eax, 511                ; 1..512
        jmp     .size
.big:
        and     eax, 32767              ; 1..32768
.size:
        inc     eax
        push    ecx
        mov     ecx, eax
        call    kmalloc
        jnc     .got
        pop     ecx
        inc     dword [heaptest_nomem]  ; не ошибка: памяти может не хватить
        jmp     .after
.got:
        mov     [heaptest_ptr + ebx * 4], eax
        mov     [heaptest_size + ebx * 4], ecx
        mov     [heaptest_fill + ebx], dh ; байт-заполнитель
        push    edi
        mov     edi, eax
        mov     al, dh
        rep     stosb
        pop     edi
        pop     ecx
        inc     dword [heaptest_allocs]
.after:
        inc     ebp
        test    ebp, HEAPTEST_CHECK_MASK
        jnz     .no_check
        call    kheap_check
        jc      .fail
.no_check:
        dec     ecx
        jnz     .op

        ; --- Освободить всё ---
        xor     ebx, ebx
.free_all:
        cmp     dword [heaptest_ptr + ebx * 4], 0
        je      .free_next
        call    heaptest_release
        jc      .fail
.free_next:
        inc     ebx
        cmp     ebx, HEAPTEST_SLOTS
        jb      .free_all
        call    kheap_check
        jc      .fail
        popad
        clc
        ret
.fail:
        mov     [esp + 4], esi          ; ESI в кадре PUSHAD
        popad
        stc
        ret

; heaptest_release: EBX = занятая ячейка. Проверить заполнитель, kfree.
; CF = 1 — блок испорчен, ESI -> описание
heaptest_release:
        push    eax
        push    ecx
        push    edi
        mov     edi, [heaptest_ptr + ebx * 4]
        mov     ecx, [heaptest_size + ebx * 4]
        mov     al, [heaptest_fill + ebx]
        repe    scasb                   ; все байты на месте?
        jne     .corrupt
        mov     eax, [heaptest_ptr + ebx * 4]
        call    kfree
        mov     dword [heaptest_ptr + ebx * 4], 0
        inc     dword [heaptest_frees]
        pop     edi
        pop     ecx
        pop     eax
        clc
        ret
.corrupt:
        mov     esi, str_heaptest_corrupt
        pop     edi
        pop     ecx
        pop     eax
        stc
        ret

; heaptest_rand: EAX = следующее псевдослучайное число
; Линейный конгруэнтный генератор x = x * 1664525 + 1013904223
; (константы из Numerical Recipes). Младшие биты у него слабые,
; поэтому возвращаем верхние 24 бита.
heaptest_rand:
        mov     eax, [heaptest_seed]
        imul    eax, eax, 1664525
        add     eax, 1013904223
        mov     [heaptest_seed], eax
        shr     eax, 8
        ret

; ----------------------------------------------------------------------------
;  cmd_heaptest [n] — команда монитора: n операций (по умолчанию 20000)
; ----------------------------------------------------------------------------
HEAPTEST_DEFAULT    equ 20000

cmd_heaptest:
        call    parse_uint
        jnc     .have_count
        mov     eax, HEAPTEST_DEFAULT
.have_count:
        test    eax, eax
        jnz     .count_ok
        mov     eax, HEAPTEST_DEFAULT
.count_ok:
        mov     ecx, eax
        mov     ebp, [pmm_free_count]
        KPRINTF `Heap stress test: %u random kmalloc/kfree...\n`, ecx
        call    timer_get_us
        mov     edi, eax
        mov     eax, [timer_ticks]      ; зерно — каждый раз другое
        call    heap_stress
        jc      .failed
        call    timer_get_us
        sub     eax, edi
        xor     edx, edx
        mov     ecx, 1000
        div     ecx
        KPRINTF `  %u allocations, %u frees, %u out of memory, %u ms\n`, \
                dword [heaptest_allocs], dword [heaptest_frees], \
                dword [heaptest_nomem], eax
        KPRINTF `  heap check: OK, %u free blocks after freeing everything\n`, \
                dword [heap_stat_free_blocks]
        ; Страниц у кучи должно быть ровно столько, сколько она
        ; отображает сверх исходного: свободный хвост меньше KHEAP_TRIM
        ; куча оставляет себе нарочно
        call    heap_pages_balance      ; EAX = сколько сверх, ZF = сошлось
        jne     .leak
        shl     eax, 2                  ; КиБ
        KPRINTF `  pages balance OK; heap keeps %u KB of free tail for reuse\n`, eax
        ret
.leak:
        KPRINTF `  ERROR: heap pages do not match the PMM (leak?)\n`
        ret
.failed:
        KPRINTF `  FAILED: %s\n`, esi
        ret

; heap_pages_balance: EBP = pmm_free_count до прогона
; Выход: EAX = страниц кучи сверх исходных; ZF = 1 — PMM потерял ровно
; столько кадров, сколько этих страниц
heap_pages_balance:
        push    edx
        mov     eax, [heap_end]
        sub     eax, [heaptest_heap_end]
        sar     eax, PAGE_SHIFT
        mov     edx, ebp
        sub     edx, [pmm_free_count]
        cmp     edx, eax
        pop     edx
        ret

        section .rodata
str_heaptest_corrupt db 'block contents changed (overlap or overrun)', 0

        section .bss
        alignb  4
heaptest_seed   resd 1
heaptest_allocs resd 1
heaptest_frees  resd 1
heaptest_nomem  resd 1
heaptest_heap_end resd 1                ; heap_end до прогона
heaptest_ptr    resd HEAPTEST_SLOTS     ; блок ячейки или 0
heaptest_size   resd HEAPTEST_SLOTS     ; размер
heaptest_fill   resb HEAPTEST_SLOTS     ; байт-заполнитель

        section .text
