; ============================================================================
;  AsmOS
;  kernel/membench.inc.asm — сравнение способов поиска свободной страницы
;
;  Команда монитора membench. Инструмент разработчика, как и сам монитор.
;
;  Каждый способ выполняет одну и ту же работу: K раз подряд выделить
;  первую свободную страницу, начиная с одного и того же состояния
;  битовой карты. Перед каждым прогоном карта, счётчик свободных и
;  подсказка восстанавливаются из снимка. Время меряет timer_get_us.
;
;  Способы (все находят ПЕРВЫЙ свободный кадр, поэтому обязаны вернуть
;  одни и те же адреса — это тоже проверяется):
;    1. BT по одному биту с начала карты       — «в лоб»
;    2. CMP двойного слова с 0FFFFFFFFh в цикле + BSF — 32 кадра
;       (128 КиБ) за сравнение
;    3. REPE SCASD + BSF с начала карты         — тот же поиск по
;       32 кадра, но цикл крутит микрокод процессора
;    4. цикл CMP + BSF + подсказка
;    5. REPE SCASD + BSF + подсказка            — pmm_alloc_page
;
;  Способы 1-3 при каждом выделении заново проходят все уже занятые
;  кадры: K выделений стоят O(K^2). Способы 4-5 начинают с подсказки
;  и почти всегда находят кадр в первом же слове: K выделений — O(K).
;  Пары 2/3 и 4/5 показывают, что даёт выбор команды, а пары 2/4 и
;  3/5 — что даёт алгоритм.
; ============================================================================

BENCH_MAX_ALLOCS    equ 4096            ; не больше стольких выделений

        section .text

; ----------------------------------------------------------------------------
;  Способы выделения. Интерфейс как у pmm_alloc_page:
;  выход CF = 0 — EAX = адрес страницы; CF = 1 — нет памяти.
;  Отличается только поиск; занятие бита, счётчик и PUSHFD/CLI/POPFD —
;  одинаковые, как в pmm_alloc_page: сравниваем только поиск.
; ----------------------------------------------------------------------------

; 1. По одному биту
bench_alloc_bits:
        push    ecx
        push    edx
        pushfd
        cli
        mov     edx, [pmm_bitmap]
        mov     ecx, [pmm_total_frames]
        xor     eax, eax
.next:
        cmp     eax, ecx
        jae     bench_none
        bt      [edx], eax
        jnc     bench_take
        inc     eax
        jmp     .next

; 2. Цикл CMP по двойным словам
bench_alloc_cmp:
        push    ecx
        push    edx
        pushfd
        cli
        mov     edx, [pmm_bitmap]
        mov     ecx, [pmm_bitmap_dwords]
        mov     eax, edx
        jmp     bench_cmp_loop

; 4. Тот же цикл, но с подсказкой (поддерживается так же, как в PMM)
bench_alloc_cmp_hint:
        push    ecx
        push    edx
        pushfd
        cli
        mov     edx, [pmm_bitmap]
        mov     eax, [pmm_hint]
        mov     ecx, [pmm_bitmap_dwords]
        sub     ecx, eax
        jbe     bench_none
        lea     eax, [edx + eax * 4]
        mov     byte [bench_use_hint], 1
        jmp     bench_cmp_next

bench_cmp_loop:
        mov     byte [bench_use_hint], 0
bench_cmp_next:
        cmp     dword [eax], -1         ; 32 кадра = 128 КиБ за сравнение
        jne     .found
        add     eax, 4
        dec     ecx
        jnz     bench_cmp_next
        jmp     bench_none
.found:
        push    ebx
        mov     ebx, [eax]
        not     ebx
        bsf     ebx, ebx                ; бит в слове
        sub     eax, edx
        cmp     byte [bench_use_hint], 0
        je      .no_hint
        shr     eax, 2
        mov     [pmm_hint], eax         ; номер слова
        shl     eax, 2
.no_hint:
        shl     eax, 3                  ; байты -> номер первого бита слова
        add     eax, ebx
        pop     ebx
        jmp     bench_take

; 3. REPE SCASD без подсказки
bench_alloc_scasd:
        push    ecx
        push    edx
        pushfd
        cli
        push    edi
        mov     edx, [pmm_bitmap]
        mov     edi, edx
        mov     ecx, [pmm_bitmap_dwords]
        or      eax, -1
        repe    scasd
        pop     ecx                     ; ECX = сохранённый EDI
        xchg    ecx, edi                ; EDI восстановлен, ECX = позиция
        je      bench_none
        sub     ecx, 4
        mov     eax, [ecx]
        not     eax
        bsf     eax, eax
        sub     ecx, edx
        shl     ecx, 3
        add     eax, ecx
        jmp     bench_take

; Общие окончания: EAX = номер кадра; в стеке сохранены ECX, EDX, EFLAGS
bench_take:
        bts     [edx], eax
        dec     dword [pmm_free_count]
        shl     eax, PAGE_SHIFT
        popfd
        pop     edx
        pop     ecx
        clc
        ret
bench_none:
        popfd
        pop     edx
        pop     ecx
        xor     eax, eax
        stc
        ret

; ----------------------------------------------------------------------------
;  bench_save / bench_restore — снимок состояния PMM
;  Вход: EDI (save) / ESI (restore) -> буфер размером с битовую карту
; ----------------------------------------------------------------------------
bench_save:
        pushad
        mov     esi, [pmm_bitmap]
        mov     ecx, [pmm_bitmap_dwords]
        shl     ecx, 2
        call    kmemcpy
        mov     eax, [pmm_free_count]
        mov     [bench_saved_free], eax
        mov     eax, [pmm_hint]
        mov     [bench_saved_hint], eax
        popad
        ret

bench_restore:
        pushad
        mov     edi, [pmm_bitmap]
        mov     ecx, [pmm_bitmap_dwords]
        shl     ecx, 2
        call    kmemcpy
        mov     eax, [bench_saved_free]
        mov     [pmm_free_count], eax
        mov     eax, [bench_saved_hint]
        mov     [pmm_hint], eax
        popad
        ret

; ----------------------------------------------------------------------------
;  bench_run — один прогон
;  Вход: EBX = способ выделения, ECX = число выделений
;  Выход: EAX = сумма полученных адресов (контроль одинаковости),
;         EDX = время, мкс; CF = 1 — память кончилась раньше
; ----------------------------------------------------------------------------
bench_run:
        push    ecx
        push    esi
        push    edi
        xor     esi, esi                ; сумма адресов
        call    timer_get_us
        mov     edi, eax                ; время начала
.next:
        call    ebx
        jc      .short
        add     esi, eax
        loop    .next
        call    timer_get_us
        sub     eax, edi
        mov     edx, eax
        mov     eax, esi
        pop     edi
        pop     esi
        pop     ecx
        clc
        ret
.short:
        pop     edi
        pop     esi
        pop     ecx
        stc
        ret

; ----------------------------------------------------------------------------
;  cmd_membench — команда монитора
; ----------------------------------------------------------------------------
cmd_membench:
        ; Снимок карты кладём в выделенные для него страницы подряд.
        ; Снимок делается ПОСЛЕ их выделения: в нём они уже заняты,
        ; и ни один способ их не тронет.
        mov     ecx, [pmm_bitmap_dwords]
        add     ecx, PAGE_SIZE / 4 - 1
        shr     ecx, PAGE_SHIFT - 2     ; страниц под снимок
        call    pmm_alloc_pages
        jnc     .have_buffer
        KPRINTF `Not enough memory for the bitmap snapshot\n`
        ret
.have_buffer:
        mov     [bench_buffer], eax
        mov     [bench_buffer_pages], ecx
        mov     edi, eax
        call    bench_save

        mov     ecx, [pmm_free_count]   ; K = min(свободных, предел)
        cmp     ecx, BENCH_MAX_ALLOCS
        jbe     .count
        mov     ecx, BENCH_MAX_ALLOCS
.count:
        mov     [bench_count], ecx
        test    ecx, ecx
        jz      .no_pages
        KPRINTF `Allocating %u pages from the same bitmap by each method:\n`, ecx
        KPRINTF `  %-28s %10s %14s    %s\n`, "method", "time, us", "per page, ns", "speed"

        mov     ebp, bench_methods
        mov     dword [bench_same], 1
.method:
        mov     ebx, [ebp]
        test    ebx, ebx
        jz      .finish
        mov     esi, [bench_buffer]
        call    bench_restore
        mov     ecx, [bench_count]
        call    bench_run
        jc      .finish                 ; не должно случиться: K <= свободных
..@cmd_membench.compare:
        cmp     ebp, bench_methods
        jne     .compare
        mov     [bench_sum], eax        ; первый способ — эталон
        mov     [bench_base_us], edx
        jmp     .report
.compare:
        cmp     eax, [bench_sum]
        je      .report
        mov     dword [bench_same], 0
.report:
        ; наносекунд на страницу: время * 1000 / K
        push    edx
        mov     eax, edx
        mov     ecx, 1000
        mul     ecx                     ; EDX:EAX — 64 бита
        div     dword [bench_count]     ; частное < 2^32, пока время
        mov     esi, eax                ; меньше ~70 минут
        pop     edx
        ; во сколько раз быстрее первого способа
        mov     ecx, edx
        test    ecx, ecx
        jnz     .ratio
        inc     ecx                     ; меньше микросекунды
.ratio:
        push    edx
        mov     eax, [bench_base_us]
        xor     edx, edx
        div     ecx
        mov     ecx, eax
        pop     edx
        KPRINTF `  %-28s %10u %14u    x%u\n`, \
                dword [ebp + 4], edx, esi, ecx
        add     ebp, 8
        jmp     .method

.finish:
        call    bench_cleanup
        cmp     dword [bench_same], 1
        jne     .differ
        KPRINTF `  all methods returned the same pages\n`
        ret
.differ:
        KPRINTF `  ERROR: methods returned different pages\n`
        ret
.no_pages:
        KPRINTF `No free pages\n`
        jmp     bench_cleanup

; bench_cleanup: вернуть PMM в состояние до команды и освободить снимок
bench_cleanup:
        mov     esi, [bench_buffer]
        call    bench_restore
        mov     eax, [bench_buffer]
        mov     ecx, [bench_buffer_pages]
        call    pmm_free_pages
        ret

        section .rodata
        align   4
; Способы: подпрограмма, название (по 8 байт)
bench_methods:
        dd      bench_alloc_bits,  str_bench_bits
        dd      bench_alloc_cmp,   str_bench_cmp
        dd      bench_alloc_scasd, str_bench_scasd
        dd      bench_alloc_cmp_hint, str_bench_cmp_hint
        dd      pmm_alloc_page,    str_bench_hint
        dd      0
str_bench_bits  db 'bit by bit (BT)', 0
str_bench_cmp   db 'dword CMP loop + BSF', 0
str_bench_scasd db 'REPE SCASD + BSF', 0
str_bench_cmp_hint db 'dword CMP loop + BSF + hint', 0
str_bench_hint  db 'REPE SCASD + BSF + hint', 0

        section .bss
        alignb  4
bench_buffer        resd 1              ; снимок битовой карты
bench_buffer_pages  resd 1
bench_saved_free    resd 1
bench_saved_hint    resd 1
bench_count         resd 1              ; K
bench_sum           resd 1              ; эталонная сумма адресов
bench_base_us       resd 1              ; время первого способа
bench_same          resd 1              ; 1 — все способы совпали
bench_use_hint      resb 1              ; 1 — цикл CMP ведёт подсказку

        section .text
