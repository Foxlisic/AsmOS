; ============================================================================
;  AsmOS
;  kernel/heap.inc.asm — куча ядра: kmalloc / kfree
;
;  PMM раздаёт память целыми страницами по 4 КиБ. Ядру же нужны блоки
;  в десятки байт: структуры процессов, буферы, имена файлов, — и сколько
;  их понадобится, заранее неизвестно. Куча нарезает страницы на блоки
;  произвольного размера.
;
;  Где. Окно KHEAP_START..KHEAP_END (0x30000000..0x3FFFFFFF) в
;  пространстве ядра. Куча растёт вверх: нужна память — следующая
;  страница окна отображается на свободный кадр от PMM. Виртуально
;  куча непрерывна, физически её кадры могут быть где угодно.
;
;  Блок. Куча — это блоки вплотную друг к другу, от KHEAP_START до
;  heap_end. У каждого блока метки на обоих концах (boundary tags):
;
;      +0  size | USED   полный размер блока (кратен 8), бит 0 — занят
;      +4  magic         'USED' или 'FREE' — ловит чужие указатели
;      +8  ...           данные (kmalloc возвращает этот адрес)
;          ...           у свободного блока: +8 next, +12 prev — ссылки
;                        списка свободных блоков своей корзины
;     -4   size | USED   копия заголовка в последнем слове блока
;
;  Копия размера в конце нужна для слияния: освобождая блок, по слову
;  прямо перед ним узнаём, свободен ли предыдущий блок и где он
;  начинается. Следующий блок — сразу за нашим. Так соседние свободные
;  блоки сливаются за O(1) в обе стороны, и двух свободных блоков
;  подряд в куче не бывает никогда.
;
;  Накладные расходы — 12 байт на блок (заголовок 8 + метка 4), данные
;  выровнены на 8 байт, самый маленький блок — 24 байта.
;
;  Корзины. Свободные блоки лежат в 32 списках по классу размера:
;  в корзине k — блоки размером от 2^k до 2^(k+1)-1 байт. Класс — номер
;  старшего единичного бита размера, его даёт одна команда BSR. Бит k
;  двойного слова heap_bin_mask = 1, если корзина k не пуста.
;
;  Поиск блока размером n (класс c = BSR n):
;    1. корзина c: первый блок не меньше n (там бывают и меньшие);
;    2. иначе — любой блок из первой непустой корзины старше c: все её
;       блоки не меньше 2^(c+1) > n. Её номер — BSF маски корзин,
;       в которой обнулены биты 0..c. Одна команда вместо прохода
;       по всем свободным блокам — тот же приём, что BSF в PMM;
;    3. ничего нет — куча растёт.
;  Найденный блок больше нужного — остаток отрезается и становится
;  свободным блоком своей корзины.
;
;  Все подпрограммы работают при запрещённых прерываниях (PUSHFD/CLI/
;  POPFD), как и PMM. Соглашение обычное: регистры сохраняются, кроме
;  результатов, ошибка — CF = 1.
; ============================================================================

HEAP_HEADER     equ 8                   ; size + magic
HEAP_FOOTER     equ 4                   ; копия size
HEAP_OVERHEAD   equ HEAP_HEADER + HEAP_FOOTER
HEAP_ALIGN      equ 8
HEAP_MIN_BLOCK  equ 24                  ; заголовок, две ссылки, метка — и
                                        ; кратно 8
HEAP_USED       equ 1                   ; бит 0 размера
HEAP_SIZE_MASK  equ ~(HEAP_ALIGN - 1)
HEAP_MAGIC_USED equ 'USED'              ; в дампе памяти читается как текст
HEAP_MAGIC_FREE equ 'FREE'
HEAP_BINS       equ 32
KHEAP_INITIAL   equ 4 * PAGE_SIZE       ; сразу после запуска
KHEAP_GROW_MIN  equ 4 * PAGE_SIZE       ; расти не меньше чем на 16 КиБ
KHEAP_TRIM      equ 64 * 1024           ; свободный хвост больше — отдать
                                        ; страницы обратно PMM
KHEAP_MAX_ALLOC equ KHEAP_END - KHEAP_START

struc hblk
.size   resd 1
.magic  resd 1
.next   resd 1                          ; только у свободных блоков
.prev   resd 1
endstruc

        section .text

; ----------------------------------------------------------------------------
;  kheap_init — пустая куча из KHEAP_INITIAL байт
;  Вызывается после paging_init.
; ----------------------------------------------------------------------------
kheap_init:
        push    ecx
        mov     dword [heap_end], KHEAP_START
        mov     dword [heap_peak], KHEAP_START
        mov     ecx, KHEAP_INITIAL
        call    kheap_grow
        jnc     .ok
..@kheap_init.no_memory:
        KPANIC  `kheap_init: no memory for the kernel heap`
.ok:
        pop     ecx
        ret

; ----------------------------------------------------------------------------
;  kmalloc — выделить блок
;  Вход: ECX = размер в байтах (1 .. KHEAP_MAX_ALLOC)
;  Выход: CF = 0 — EAX = адрес (кратен 8); CF = 1 — нет памяти или
;         ECX = 0 (EAX = 0)
;  Содержимое блока не обнуляется (для этого — kzalloc).
; ----------------------------------------------------------------------------
kmalloc:
        push    ecx
        push    edx
        push    edi
        pushfd
        cli
..@kmalloc.range:
        test    ecx, ecx
        jz      .fail
        cmp     ecx, KHEAP_MAX_ALLOC
        ja      .fail
        ; Нужный размер блока: данные + 12, вверх до 8, не меньше 24
..@kmalloc.round:
        add     ecx, HEAP_OVERHEAD + HEAP_ALIGN - 1
        and     ecx, HEAP_SIZE_MASK
        cmp     ecx, HEAP_MIN_BLOCK
        jae     .search
        mov     ecx, HEAP_MIN_BLOCK

.search:                                ; ECX = нужный размер блока
        bsr     edx, ecx                ; класс размера
        mov     edi, [heap_bins + edx * 4]
.scan:                                  ; 1. своя корзина: первый подходящий
        test    edi, edi
        jz      .bigger
        cmp     [edi + hblk.size], ecx
        jae     .found
        mov     edi, [edi + hblk.next]
        jmp     .scan
.bigger:                                ; 2. первая непустая корзина старше
        push    ecx
        mov     cl, dl
        mov     eax, -2
        shl     eax, cl                 ; единицы в битах класс+1 .. 31
        pop     ecx
        and     eax, [heap_bin_mask]
        jz      .grow
        bsf     edx, eax
        mov     edi, [heap_bins + edx * 4]
        jmp     .found
.grow:                                  ; 3. расширить кучу и искать снова
        call    kheap_grow
        jc      .fail
        jmp     .search

.found:                                 ; EDI = свободный блок >= ECX
        call    heap_bin_remove
..@kmalloc.remainder:
        mov     eax, [edi + hblk.size]
        mov     edx, eax
        sub     edx, ecx                ; остаток
        cmp     edx, HEAP_MIN_BLOCK
        jb      .whole                  ; мал для блока — отдаём целиком
..@kmalloc.split:
        mov     eax, ecx
        call    heap_set_used           ; наш блок — нужного размера
        push    edi
        add     edi, ecx                ; остаток — новый свободный блок.
        mov     eax, edx                ; За ним свободного блока быть не
        call    heap_set_free           ; может (слияние это исключает),
        call    heap_bin_insert         ; поэтому сливать нечего
        pop     edi
        jmp     .done
.whole:
        call    heap_set_used           ; EAX = весь размер блока
.done:
        lea     eax, [edi + HEAP_HEADER]
        popfd
        pop     edi
        pop     edx
        pop     ecx
        clc
        ret
.fail:
        popfd
        pop     edi
        pop     edx
        pop     ecx
        xor     eax, eax
        stc
        ret

; ----------------------------------------------------------------------------
;  kzalloc — kmalloc с обнулением
;  Вход/выход: как у kmalloc
; ----------------------------------------------------------------------------
kzalloc:
        call    kmalloc
        jc      .done
        push    eax
        push    ecx
        push    edi
        mov     edi, eax
        xor     eax, eax
        rep     stosb
        pop     edi
        pop     ecx
        pop     eax
        clc
.done:
        ret

; ----------------------------------------------------------------------------
;  kfree — вернуть блок
;  Вход: EAX = адрес от kmalloc / kzalloc, или 0 — тогда ничего не делает
;  Неверный адрес — паника (см. kheap_check_ptr).
; ----------------------------------------------------------------------------
kfree:
..@kfree.null_check:
        test    eax, eax
        jz      .null
        pushad
        pushfd
        cli
        call    kheap_check_ptr
        jnc     .valid
..@kfree.bad_block:
        KPANIC  `kfree(%p): %s`, eax, esi
.valid:
        lea     edi, [eax - HEAP_HEADER] ; EDI = блок
        mov     eax, [edi + hblk.size]
        and     eax, HEAP_SIZE_MASK     ; EAX = размер
        ; Сигнатуру меняем сразу: если блок сейчас вольётся в предыдущий,
        ; его заголовок останется внутри с 'FREE', и повторный kfree по
        ; старому адресу будет пойман как двойное освобождение
..@kfree.mark_free:
        mov     dword [edi + hblk.magic], HEAP_MAGIC_FREE

        ; --- Следующий блок свободен? Влить его в наш ---
..@kfree.next_free:
        lea     edx, [edi + eax]
        cmp     edx, [heap_end]
        jae     .no_next                ; мы последние
        test    dword [edx + hblk.size], HEAP_USED
        jnz     .no_next
..@kfree.merge_next:
        push    edi
        mov     edi, edx
        call    heap_bin_remove
        pop     edi
        add     eax, [edx + hblk.size]
.no_next:
        ; --- Предыдущий свободен? Влиться в него. Где он начинается,
        ;     говорит его метка — слово прямо перед нашим блоком ---
        cmp     edi, KHEAP_START
        je      .no_prev                ; мы первые
        mov     edx, [edi - HEAP_FOOTER]
        test    edx, HEAP_USED
        jnz     .no_prev
..@kfree.merge_prev:
        sub     edi, edx
        call    heap_bin_remove
        add     eax, edx
.no_prev:
        call    heap_trim               ; большой хвост — страницы в PMM
..@kfree.insert:
        call    heap_set_free
        call    heap_bin_insert
        popfd
        popad
.null:
        ret

; ----------------------------------------------------------------------------
;  kheap_check_ptr — похож ли адрес на занятый блок кучи
;  Вход: EAX = адрес данных блока
;  Выход: CF = 0 — да; CF = 1 — нет, ESI -> причина
;  Отдельно от kfree, чтобы самопроверка могла проверить проверки.
; ----------------------------------------------------------------------------
kheap_check_ptr:
        push    eax
        push    edx
        mov     esi, str_heap_not_block
        test    eax, HEAP_ALIGN - 1
        jnz     .bad
        sub     eax, HEAP_HEADER        ; заголовок
        cmp     eax, KHEAP_START
        jb      .bad
        cmp     eax, [heap_end]
        jae     .bad
        mov     esi, str_heap_double_free
        cmp     dword [eax + hblk.magic], HEAP_MAGIC_FREE
        je      .bad
        mov     esi, str_heap_not_block
        cmp     dword [eax + hblk.magic], HEAP_MAGIC_USED
        jne     .bad
        mov     esi, str_heap_corrupted ; сигнатура на месте, но заголовок
        mov     edx, [eax + hblk.size]  ; или метка испорчены — скорее
        test    edx, HEAP_USED          ; всего, кто-то писал за границу
        jz      .bad                    ; соседнего блока
        and     edx, HEAP_SIZE_MASK
        cmp     edx, HEAP_MIN_BLOCK
        jb      .bad
        add     edx, eax
        jc      .bad
        cmp     edx, [heap_end]
        ja      .bad
        mov     edx, [edx - HEAP_FOOTER]
        cmp     edx, [eax + hblk.size]
        jne     .bad
        pop     edx
        pop     eax
        clc
        ret
.bad:
        pop     edx
        pop     eax
        stc
        ret

; ----------------------------------------------------------------------------
;  kheap_grow — отобразить новые страницы в конце кучи
;  Вход: ECX = размер блока, который должен появиться
;  Выход: CF = 1 — столько памяти нет (куча не изменилась)
;  Новая область становится свободным блоком; если последний блок кучи
;  свободен, область вливается в него — тогда отображать нужно только
;  недостающее.
;
;  Рост — «всё или ничего»: сначала проверяется, хватит ли свободных
;  кадров и места в окне кучи. Иначе запрос на 100 МиБ при 16 МиБ
;  памяти отобразил бы всю свободную память и только потом отказал —
;  а куча так и осталась бы раздутой.
; ----------------------------------------------------------------------------
kheap_grow:
        pushad
        mov     edi, [heap_end]
        cmp     edi, KHEAP_START
        je      .no_tail
        mov     edx, [edi - HEAP_FOOTER] ; последний блок свободен?
        test    edx, HEAP_USED
        jnz     .no_tail
        sub     ecx, edx                ; его размер уже есть
        jnc     .no_tail
        xor     ecx, ecx
.no_tail:
        cmp     ecx, KHEAP_GROW_MIN
        jae     .size_ok
        mov     ecx, KHEAP_GROW_MIN
.size_ok:
        add     ecx, PAGE_SIZE - 1
        shr     ecx, PAGE_SHIFT         ; страниц
..@kheap_grow.enough:
        cmp     ecx, [pmm_free_count]   ; хватит кадров?
        ja      .fail
        mov     eax, KHEAP_END
        sub     eax, edi
        shr     eax, PAGE_SHIFT         ; хватит места в окне?
        cmp     ecx, eax
        ja      .fail
        mov     ebx, [kernel_page_dir]  ; EDI = старый конец
        mov     esi, edi                ; ESI = новый конец
.page:
        cmp     esi, KHEAP_END
        jae     .mapped
        call    pmm_alloc_page
        jc      .mapped                 ; память кончилась
        mov     edx, eax
        mov     eax, esi
        push    ecx
        mov     ecx, PG_WRITE
        call    vmm_map_page
        pop     ecx
        jc      .map_failed             ; нет памяти под таблицу страниц
        add     esi, PAGE_SIZE
        loop    .page
        jmp     .mapped
.map_failed:
        mov     eax, edx
        call    pmm_free_page
.mapped:
        cmp     esi, edi
        je      .fail                   ; ни одной страницы
        mov     [heap_end], esi
        cmp     esi, [heap_peak]
        jbe     .not_peak
        mov     [heap_peak], esi
.not_peak:
        mov     eax, esi
        sub     eax, edi                ; EAX = размер новой области
        cmp     edi, KHEAP_START
        je      .no_prev
        mov     edx, [edi - HEAP_FOOTER] ; последний блок свободен?
        test    edx, HEAP_USED
        jnz     .no_prev
        sub     edi, edx
        call    heap_bin_remove
        add     eax, edx
.no_prev:
        call    heap_set_free
        call    heap_bin_insert
        popad
        clc
        ret
.fail:
        popad
        stc
        ret

; ----------------------------------------------------------------------------
;  heap_trim — вернуть PMM страницы большого свободного хвоста
;  Вход: EDI = свободный блок (ещё не в корзине), EAX = его размер
;  Выход: EAX = новый размер блока
;  Срабатывает, только если блок — последний в куче и больше KHEAP_TRIM.
;  От блока остаётся не меньше HEAP_MIN_BLOCK, от кучи — не меньше
;  KHEAP_INITIAL: на каждом kfree/kmalloc у границы не отображать и не
;  снимать страницы туда-сюда.
; ----------------------------------------------------------------------------
heap_trim:
        push    ebx
        push    ecx
        push    edx
..@heap_trim.last:
        lea     ecx, [edi + eax]
        cmp     ecx, [heap_end]
        jne     .done                   ; не последний
        cmp     eax, KHEAP_TRIM
        jb      .done
        ; Новый конец: начало блока + минимум, вверх до страницы,
        ; но не ниже KHEAP_START + KHEAP_INITIAL
..@heap_trim.new_end:
        lea     ecx, [edi + HEAP_MIN_BLOCK + PAGE_SIZE - 1]
        and     ecx, PG_ADDR_MASK
        cmp     ecx, KHEAP_START + KHEAP_INITIAL
        jae     .new_end
        mov     ecx, KHEAP_START + KHEAP_INITIAL
.new_end:
        mov     ebx, [kernel_page_dir]
        push    eax
        mov     eax, [heap_end]
.unmap:                                 ; снимаем с конца
        cmp     eax, ecx
        jbe     .unmapped
        sub     eax, PAGE_SIZE
        call    vmm_unmap_page          ; EDX = кадр
        push    eax
        mov     eax, edx
        call    pmm_free_page
        pop     eax
        jmp     .unmap
.unmapped:
        pop     eax
        mov     [heap_end], ecx
        mov     eax, ecx
        sub     eax, edi                ; блок до нового конца
.done:
        pop     edx
        pop     ecx
        pop     ebx
        ret

; ----------------------------------------------------------------------------
;  Блоки и корзины
; ----------------------------------------------------------------------------

; heap_set_free: EDI = блок, EAX = размер
heap_set_free:
        mov     [edi + hblk.size], eax
        mov     [edi + eax - HEAP_FOOTER], eax
        mov     dword [edi + hblk.magic], HEAP_MAGIC_FREE
        ret

; heap_set_used: EDI = блок, EAX = размер
heap_set_used:
        push    edx
        lea     edx, [eax + HEAP_USED]
        mov     [edi + hblk.size], edx
        mov     [edi + eax - HEAP_FOOTER], edx
        mov     dword [edi + hblk.magic], HEAP_MAGIC_USED
        pop     edx
        ret

; heap_bin_insert: EDI = свободный блок — в начало списка своей корзины
heap_bin_insert:
        push    eax
        push    ecx
        bsr     ecx, [edi + hblk.size]  ; класс
        mov     eax, [heap_bins + ecx * 4]
        mov     [edi + hblk.next], eax
        mov     dword [edi + hblk.prev], 0
        test    eax, eax
        jz      .first
        mov     [eax + hblk.prev], edi
.first:
        mov     [heap_bins + ecx * 4], edi
        bts     [heap_bin_mask], ecx    ; корзина не пуста
        pop     ecx
        pop     eax
        ret

; heap_bin_remove: EDI = свободный блок — убрать из списка корзины
heap_bin_remove:
        push    eax
        push    ecx
        push    edx
        mov     eax, [edi + hblk.next]
        mov     edx, [edi + hblk.prev]
        test    edx, edx
        jz      .head
        mov     [edx + hblk.next], eax
        jmp     .fix_next
.head:                                  ; блок был первым в корзине
        bsr     ecx, [edi + hblk.size]
        mov     [heap_bins + ecx * 4], eax
        test    eax, eax
        jnz     .fix_next
        btr     [heap_bin_mask], ecx    ; корзина опустела
.fix_next:
        test    eax, eax
        jz      .done
        mov     [eax + hblk.prev], edx
.done:
        pop     edx
        pop     ecx
        pop     eax
        ret

; ----------------------------------------------------------------------------
;  kheap_check — проверить всю кучу и посчитать статистику
;  Выход: CF = 0 — куча цела; CF = 1 — ESI -> что не так
;         heap_stat_* — блоки и байты
;  Проверяется:
;    - блоки идут вплотную от KHEAP_START до heap_end;
;    - размер разумен, метка в конце совпадает с заголовком,
;      сигнатура соответствует биту «занят»;
;    - двух свободных блоков подряд нет;
;    - каждый свободный блок есть ровно в одной корзине — своей;
;      ссылки prev согласованы, маска корзин совпадает с их содержимым.
; ----------------------------------------------------------------------------
kheap_check:
        pushad
        pushfd
        cli
        xor     eax, eax
        mov     [heap_stat_used_blocks], eax
        mov     [heap_stat_used_bytes], eax
        mov     [heap_stat_free_blocks], eax
        mov     [heap_stat_free_bytes], eax
        mov     [heap_stat_largest], eax

        mov     edi, KHEAP_START
        xor     ebp, ebp                ; 1 — предыдущий блок свободен
.walk:
        cmp     edi, [heap_end]
        jae     .walked
        mov     eax, [edi + hblk.size]
        mov     edx, eax
        and     edx, HEAP_SIZE_MASK
        mov     esi, str_heap_bad_size
        cmp     edx, HEAP_MIN_BLOCK
        jb      .bad
        lea     ecx, [edi + edx]        ; следующий блок
        cmp     ecx, [heap_end]
        ja      .bad
        mov     esi, str_heap_bad_footer
        cmp     [ecx - HEAP_FOOTER], eax
        jne     .bad
        mov     esi, str_heap_bad_magic
        test    eax, HEAP_USED
        jz      .free
        cmp     dword [edi + hblk.magic], HEAP_MAGIC_USED
        jne     .bad
        inc     dword [heap_stat_used_blocks]
        add     [heap_stat_used_bytes], edx
        xor     ebp, ebp
        jmp     .next
.free:
        cmp     dword [edi + hblk.magic], HEAP_MAGIC_FREE
        jne     .bad
        mov     esi, str_heap_two_free
        test    ebp, ebp
        jnz     .bad
        inc     dword [heap_stat_free_blocks]
        add     [heap_stat_free_bytes], edx
        cmp     edx, [heap_stat_largest]
        jbe     .not_largest
        mov     [heap_stat_largest], edx
.not_largest:
        mov     ebp, 1
.next:
        mov     edi, ecx
        jmp     .walk

.walked:                                ; теперь корзины
        xor     ecx, ecx                ; номер корзины
        xor     ebx, ebx                ; свободных блоков в корзинах
.bin:
        mov     edi, [heap_bins + ecx * 4]
        mov     esi, str_heap_bad_mask
        bt      [heap_bin_mask], ecx
        setc    al
        test    edi, edi
        setnz   ah
        cmp     al, ah
        jne     .bad
        xor     edx, edx                ; ожидаемый prev
.bin_block:
        test    edi, edi
        jz      .bin_next
        mov     esi, str_heap_bad_bin
        cmp     edi, KHEAP_START
        jb      .bad
        cmp     edi, [heap_end]
        jae     .bad
        cmp     dword [edi + hblk.magic], HEAP_MAGIC_FREE
        jne     .bad
        cmp     [edi + hblk.prev], edx
        jne     .bad
        bsr     eax, [edi + hblk.size]
        cmp     eax, ecx                ; блок в своей корзине?
        jne     .bad
        inc     ebx
        mov     esi, str_heap_bin_count ; больше, чем свободных блоков:
        cmp     ebx, [heap_stat_free_blocks] ; список зациклился
        ja      .bad
        mov     edx, edi
        mov     edi, [edi + hblk.next]
        jmp     .bin_block
.bin_next:
        inc     ecx
        cmp     ecx, HEAP_BINS
        jb      .bin
        mov     esi, str_heap_bin_count
        cmp     ebx, [heap_stat_free_blocks]
        jne     .bad
        popfd
        popad
        clc
        ret
.bad:
        popfd
        mov     [esp + 4], esi          ; ESI в кадре PUSHAD
        popad
        stc
        ret

        section .rodata
str_heap_not_block   db 'not a heap block', 0
str_heap_double_free db 'block is already free (double free)', 0
str_heap_corrupted   db 'block header or footer is damaged (buffer overrun?)', 0
str_heap_bad_size    db 'block with impossible size', 0
str_heap_bad_footer  db 'block footer does not match its header', 0
str_heap_bad_magic   db 'block signature does not match its state', 0
str_heap_two_free    db 'two free blocks in a row (not merged)', 0
str_heap_bad_mask    db 'bin mask does not match the bins', 0
str_heap_bad_bin     db 'wrong block in a free list', 0
str_heap_bin_count   db 'free lists do not match free blocks', 0

        section .bss
        alignb  4
heap_end              resd 1            ; конец отображённой кучи
heap_peak             resd 1            ; самый дальний heap_end
heap_bin_mask         resd 1            ; бит k — корзина k не пуста
heap_bins             resd HEAP_BINS    ; первые блоки корзин
heap_stat_used_blocks resd 1            ; заполняет kheap_check
heap_stat_used_bytes  resd 1
heap_stat_free_blocks resd 1
heap_stat_free_bytes  resd 1
heap_stat_largest     resd 1

        section .text
