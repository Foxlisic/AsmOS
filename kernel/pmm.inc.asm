; ============================================================================
;  AsmOS
;  kernel/pmm.inc.asm — менеджер физической памяти (PMM)
;
;  Физическая память делится на страницы (кадры, frames) по 4 КиБ —
;  такими же порциями с ней будет работать страничная адресация 386.
;  Кадр N занимает адреса N*4096 .. N*4096+4095.
;
;  Учёт ведёт битовая карта: один бит на кадр.
;      бит = 1   кадр занят (или его нет: дыра, ПЗУ, устройство)
;      бит = 0   кадр свободен
;  Кадр N — бит (N mod 32) двойного слова (N div 32). На 16 МиБ это
;  4096 бит = 512 байт; на все 4 ГиБ адресного пространства 386 —
;  128 КиБ. Одно двойное слово описывает 32 кадра = 128 КиБ памяти.
;
;  Где лежит карта. Сразу за ядром: от bss_end, выровненного до
;  страницы. Её размер известен только после чтения карты памяти BIOS,
;  поэтому в BSS её не положить.
;
;      0          1 МиБ          bss_end   карта    первый свободный кадр
;      |--- BIOS --|--- ядро ----|  ...  |#######|----- свободно -------->
;
;  Поиск свободного кадра (pmm_alloc_page) — три приёма:
;    1. REPE SCASD — сравнить пачку двойных слов с 0FFFFFFFFh. Цикл
;       выполняет микрокод процессора: никаких команд перехода и
;       счётчика в нашем коде. Каждое сравнение — сразу 32 кадра.
;    2. BSF — номер младшего единичного бита одной командой. После NOT
;       свободные кадры становятся единицами, и BSF находит первый.
;    3. Подсказка (pmm_hint) — номер двойного слова, раньше которого
;       свободных кадров точно нет. Поиск начинается с неё, а не с
;       начала карты. Без неё каждое выделение заново проходит все
;       занятые слова; с ней — почти всегда находит кадр сразу.
;  Сравнение способов — команда монитора membench (kernel/monitor.inc.asm).
;
;  Соглашение — как во всём ядре: аргументы и результаты в регистрах,
;  остальные регистры сохраняются. Ошибка — флаг CF = 1.
;  Выделение и освобождение идут при запрещённых прерываниях (PUSHFD/
;  CLI/POPFD): когда память начнут просить обработчики прерываний и
;  задачи, карта не испортится от вмешательства посередине.
; ============================================================================

PAGE_SIZE       equ 4096
PAGE_SHIFT      equ 12
PMM_MAX_FRAMES  equ 0x100000            ; 4 ГиБ / 4 КиБ: всё, что видит 386
LOW_MEM_FRAMES  equ 0x100000 >> PAGE_SHIFT ; первый мегабайт — 256 кадров

        section .text

; ----------------------------------------------------------------------------
;  pmm_init — построить битовую карту по карте памяти от загрузчика
;  Вход: EBX -> boot_info
;
;  Порядок важен:
;    1. все биты = 1 (всё занято);
;    2. освободить страницы, целиком лежащие в «usable»-областях;
;    3. занять страницы, хоть немного задетые остальными областями:
;       если BIOS сообщил пересекающиеся области, «reserved» побеждает;
;    4. занять первый мегабайт (там boot_info, карта памяти, BIOS)
;       и само ядро с битовой картой.
;  Счётчик свободных кадров ведут pmm_free_range и pmm_mark_range по
;  флагу CF команд BTR/BTS (прежнее значение бита), поэтому он точен
;  при любых пересечениях областей.
; ----------------------------------------------------------------------------
pmm_init:
        pushad

        ; --- 1. Сколько кадров описывать: до конца самой верхней
        ;        usable-области (дальше свободной памяти нет) ---
        xor     edi, edi                ; EDI = максимальный конец, кадров
        mov     esi, [ebx + boot_info.mmap_addr]
        mov     ecx, [ebx + boot_info.mmap_count]
        jecxz   .no_memory
.size_loop:
        cmp     dword [esi + mmap_entry.type], MMAP_USABLE
        jne     .size_next
        call    mmap_entry_frames       ; EAX..EDX — страницы внутри
        cmp     eax, edx
        jae     .size_next              ; область меньше страницы
        cmp     edx, edi
        jbe     .size_next
        mov     edi, edx
.size_next:
        add     esi, mmap_entry_size
        loop    .size_loop
..@pmm_init.above_1mb:
        cmp     edi, LOW_MEM_FRAMES     ; хотя бы что-то выше 1 МиБ
        ja      .have_memory
.no_memory:
        KPANIC  `No usable memory above 1 MB in the memory map`
.have_memory:
        mov     [pmm_total_frames], edi
        add     edi, 31
        shr     edi, 5
        mov     [pmm_bitmap_dwords], edi ; размер карты, двойных слов

        ; --- 2. Где карта: сразу за ядром, с границы страницы ---
..@pmm_init.bitmap:
        mov     eax, bss_end + PAGE_SIZE - 1
        and     eax, ~(PAGE_SIZE - 1)
        mov     [pmm_bitmap], eax
        lea     edx, [eax + edi * 4]    ; конец карты
        add     edx, PAGE_SIZE - 1
        and     edx, ~(PAGE_SIZE - 1)
        mov     [pmm_bitmap_end], edx

        ; Карта должна поместиться в память, которая точно есть
..@pmm_init.fits:
        mov     ecx, [ebx + boot_info.ext_mem_kb]
        shl     ecx, 10
        add     ecx, 0x100000           ; конец непрерывной памяти от 1 МиБ
        cmp     edx, ecx
        jbe     .bitmap_fits
..@pmm_init.no_room:
        KPANIC  `Not enough memory for the page bitmap (needs up to %p, memory ends at %p)`, \
                edx, ecx
.bitmap_fits:

        ; --- 3. Всё занято ---
..@pmm_init.fill:
        mov     edi, eax
        mov     ecx, [pmm_bitmap_dwords]
        or      eax, -1
        rep     stosd
        mov     dword [pmm_free_count], 0
        mov     dword [pmm_usable_frames], 0

        ; --- 4. Освободить usable-области (только целые страницы) ---
        mov     esi, [ebx + boot_info.mmap_addr]
        mov     ecx, [ebx + boot_info.mmap_count]
.free_loop:
        cmp     dword [esi + mmap_entry.type], MMAP_USABLE
        jne     .free_next
        call    mmap_entry_frames
        call    pmm_free_range
.free_next:
        add     esi, mmap_entry_size
        loop    .free_loop
        mov     eax, [pmm_free_count]   ; всей usable-памяти — для отчёта
        mov     [pmm_usable_frames], eax

        ; --- 5. Занять всё остальное, что упомянуто в карте памяти ---
        mov     esi, [ebx + boot_info.mmap_addr]
        mov     ecx, [ebx + boot_info.mmap_count]
.mark_loop:
        cmp     dword [esi + mmap_entry.type], MMAP_USABLE
        je      .mark_next
        call    mmap_entry_frames_outer ; все задетые страницы
        call    pmm_mark_range
.mark_next:
        add     esi, mmap_entry_size
        loop    .mark_loop

        ; --- 6. Первый мегабайт, ядро и сама карта ---
..@pmm_init.reserve_low:
        xor     eax, eax
        mov     edx, [pmm_bitmap_end]
        shr     edx, PAGE_SHIFT
        mov     [pmm_first_frame], edx  ; ниже этого кадра — только ядро
        call    pmm_mark_range

        mov     dword [pmm_hint], 0     ; инвариант подсказки верен:
        popad                           ; до слова 0 слов нет
        ret

; ----------------------------------------------------------------------------
;  mmap_entry_frames — страницы, целиком лежащие внутри области
;  mmap_entry_frames_outer — страницы, хоть немного задетые областью
;  Вход: ESI -> mmap_entry
;  Выход: EAX = первый кадр, EDX = кадр за последним (EAX >= EDX —
;         страниц нет). Всё выше 4 ГиБ отбрасывается.
; ----------------------------------------------------------------------------
mmap_entry_frames:
        push    ecx
        mov     cl, 1                   ; начало — вверх, конец — вниз
        jmp     mmap_frames_common
mmap_entry_frames_outer:
        push    ecx
        mov     cl, 0                   ; начало — вниз, конец — вверх
mmap_frames_common:
        push    ebx
        ; Конец области: base + length, 64 бита
        mov     eax, [esi + mmap_entry.base_lo]
        mov     edx, [esi + mmap_entry.base_hi]
        add     eax, [esi + mmap_entry.length_lo]
        adc     edx, [esi + mmap_entry.length_hi]
        xor     cl, 1                   ; для конца округление обратное
        call    addr_to_frame
        mov     ebx, eax                ; EBX = конечный кадр
        xor     cl, 1
        mov     eax, [esi + mmap_entry.base_lo]
        mov     edx, [esi + mmap_entry.base_hi]
        call    addr_to_frame           ; EAX = начальный кадр
        mov     edx, ebx
        pop     ebx
        pop     ecx
        ret

; addr_to_frame: EDX:EAX = 64-битный адрес, CL = 1 — округлить вверх.
; Выход: EAX = номер кадра, не больше PMM_MAX_FRAMES (4 ГиБ).
addr_to_frame:
        test    edx, edx
        jnz     .clamp                  ; адрес >= 4 ГиБ
        test    cl, cl
        jz      .down
        test    eax, PAGE_SIZE - 1
        jz      .down                   ; уже на границе страницы
        shr     eax, PAGE_SHIFT
        inc     eax                     ; максимум 0FFFFFh + 1 — как раз
        ret                             ; PMM_MAX_FRAMES
.down:
        shr     eax, PAGE_SHIFT
        ret
.clamp:
        mov     eax, PMM_MAX_FRAMES
        ret

; ----------------------------------------------------------------------------
;  pmm_free_range — пометить кадры свободными
;  pmm_mark_range — пометить кадры занятыми
;  Вход: EAX = первый кадр, EDX = кадр за последним
;  Кадры за концом карты пропускаются. pmm_free_count меняется только
;  для кадров, чьё состояние действительно изменилось: BTR и BTS
;  возвращают прежнее значение бита во флаге CF.
; ----------------------------------------------------------------------------
pmm_free_range:
        push    eax
        push    ebx
        push    edx
        mov     ebx, [pmm_bitmap]
        cmp     edx, [pmm_total_frames]
        jbe     .loop
        mov     edx, [pmm_total_frames]
        jmp     .loop
.next:
        btr     [ebx], eax              ; CF = прежний бит
        jnc     .skip                   ; уже был свободен
        inc     dword [pmm_free_count]
.skip:
        inc     eax
.loop:
        cmp     eax, edx
        jb      .next
        pop     edx
        pop     ebx
        pop     eax
        ret

pmm_mark_range:
        push    eax
        push    ebx
        push    edx
        mov     ebx, [pmm_bitmap]
        cmp     edx, [pmm_total_frames]
        jbe     .loop
        mov     edx, [pmm_total_frames]
        jmp     .loop
.next:
        bts     [ebx], eax
        jc      .skip                   ; уже был занят
        dec     dword [pmm_free_count]
.skip:
        inc     eax
.loop:
        cmp     eax, edx
        jb      .next
        pop     edx
        pop     ebx
        pop     eax
        ret

; ----------------------------------------------------------------------------
;  pmm_alloc_page — выделить один кадр
;  Выход: CF = 0 — EAX = физический адрес страницы (кратен 4096);
;         CF = 1 — свободной памяти нет (EAX = 0)
;  Содержимое страницы не обнуляется.
;
;  Инвариант подсказки: все двойные слова карты раньше pmm_hint
;  заполнены целиком (0FFFFFFFFh). Его поддерживают:
;    - выделение: найденное слово стало новой подсказкой, а все слова
;      между старой и новой REPE SCASD только что видела полными;
;    - освобождение: подсказка сдвигается назад, на слово с
;      освобождённым кадром, если оно раньше неё.
; ----------------------------------------------------------------------------
pmm_alloc_page:
        push    ecx
        push    edx
        push    edi
        pushfd
        cli

..@pmm_alloc_page.words_left:
        mov     edx, [pmm_bitmap]
        mov     eax, [pmm_hint]
        mov     ecx, [pmm_bitmap_dwords]
        sub     ecx, eax                ; сколько слов осталось проверить
        jbe     .none                   ; ECX = 0: REPE SCASD с нулём не
                                        ; сравнит ничего и не изменит ZF
..@pmm_alloc_page.skip_full:
        lea     edi, [edx + eax * 4]
        or      eax, -1                 ; образец: слово «всё занято»
        repe    scasd                   ; пропустить полные слова
..@pmm_alloc_page.found:
        je      .none                   ; последнее сравнение — тоже полное

        ; EDI — уже за словом, где есть свободный кадр
..@pmm_alloc_page.bit:
        sub     edi, 4
        mov     eax, [edi]
        not     eax                     ; свободные кадры -> единицы
        bsf     eax, eax                ; EAX = номер бита
..@pmm_alloc_page.take:
        sub     edi, edx
        shr     edi, 2                  ; EDI = номер слова
        mov     [pmm_hint], edi
        shl     edi, 5
        add     eax, edi                ; EAX = номер кадра
        bts     [edx], eax              ; занять
        dec     dword [pmm_free_count]
        shl     eax, PAGE_SHIFT         ; адрес

        popfd
        pop     edi
        pop     edx
        pop     ecx
        clc
        ret
.none:
        popfd
        pop     edi
        pop     edx
        pop     ecx
        xor     eax, eax
        stc
        ret

; ----------------------------------------------------------------------------
;  pmm_check_free — можно ли освободить эту страницу
;  Вход: EAX = физический адрес
;  Выход: CF = 0 — можно; CF = 1 — нельзя, ESI -> причина
;  Отдельная подпрограмма, чтобы самопроверка могла проверить проверки,
;  не вызывая панику.
; ----------------------------------------------------------------------------
pmm_check_free:
        push    eax
        push    edx
..@pmm_check_free.aligned:
        test    eax, PAGE_SIZE - 1
        jnz     .misaligned
..@pmm_check_free.range:
        shr     eax, PAGE_SHIFT
        cmp     eax, [pmm_total_frames]
        jae     .out_of_range
..@pmm_check_free.kernel:
        cmp     eax, [pmm_first_frame]
        jb      .kernel
..@pmm_check_free.used:
        mov     edx, [pmm_bitmap]
        bt      [edx], eax
        jnc     .double_free
        pop     edx
        pop     eax
        clc
        ret
.misaligned:
        mov     esi, str_pmm_misaligned
        jmp     .bad
.out_of_range:
        mov     esi, str_pmm_out_of_range
        jmp     .bad
.kernel:
        mov     esi, str_pmm_kernel
        jmp     .bad
.double_free:
        mov     esi, str_pmm_double_free
.bad:
        pop     edx
        pop     eax
        stc
        ret

; ----------------------------------------------------------------------------
;  pmm_free_page — вернуть кадр
;  Вход: EAX = физический адрес, полученный от pmm_alloc_page(s)
;  Неверный адрес — ошибка в ядре, поэтому паника: молча испорченная
;  карта памяти потом выстрелит в совсем другом месте.
; ----------------------------------------------------------------------------
pmm_free_page:
        push    eax
        push    edx
        push    esi
        pushfd
        cli
        call    pmm_check_free
        jnc     .ok
..@pmm_free_page.bad:
        KPANIC  `pmm_free_page(%p): %s`, eax, esi
.ok:
..@pmm_free_page.release:
        shr     eax, PAGE_SHIFT
        mov     edx, [pmm_bitmap]
        btr     [edx], eax
        inc     dword [pmm_free_count]
..@pmm_free_page.hint_check:
        shr     eax, 5                  ; слово с этим кадром
        cmp     eax, [pmm_hint]
        jae     .done
..@pmm_free_page.hint:
        mov     [pmm_hint], eax         ; теперь свободное есть раньше
.done:
        popfd
        pop     esi
        pop     edx
        pop     eax
        ret

; ----------------------------------------------------------------------------
;  pmm_alloc_pages — выделить несколько кадров подряд
;  Вход: ECX = число кадров (>= 1)
;  Выход: CF = 0 — EAX = адрес первого; CF = 1 — нет такого участка
;
;  Понадобится для буферов устройств (DMA, видеопамять в будущем),
;  которым нужна непрерывная физическая память. Первый подходящий
;  участок (first fit), начиная с подсказки.
;    ESI — начало участка-кандидата, EDI — следующий проверяемый кадр.
;  Ускорения: при поиске начала полное слово пропускается целиком;
;  при наращивании участка целиком свободное слово (0) — тоже.
; ----------------------------------------------------------------------------
pmm_alloc_pages:
        push    ebx
        push    edx
        push    esi
        push    edi
        pushfd
        cli
..@pmm_alloc_pages.count:
        test    ecx, ecx
        jz      .none
        mov     ebx, [pmm_bitmap]
        mov     edx, [pmm_total_frames]
        mov     esi, [pmm_hint]
        shl     esi, 5                  ; раньше подсказки свободных нет

.find_start:                            ; ищем свободный кадр
        cmp     esi, edx
        jae     .none
        test    esi, 31
        jnz     .start_bit
        mov     eax, esi
        shr     eax, 5
        cmp     dword [ebx + eax * 4], -1
        jne     .start_bit
        add     esi, 32                 ; 32 занятых кадра разом
        jmp     .find_start
.start_bit:
        bt      [ebx], esi
        jnc     .have_start
        inc     esi
        jmp     .find_start

.have_start:
        mov     edi, esi
.extend:                                ; растим участок от ESI
        mov     eax, edi
        sub     eax, esi                ; длина участка
        cmp     eax, ecx
        jae     .found
        cmp     edi, edx
        jae     .none                   ; карта кончилась
        test    edi, 31
        jnz     .extend_bit
        neg     eax
        add     eax, ecx                ; сколько ещё нужно
        cmp     eax, 32
        jb      .extend_bit
        mov     eax, edi
        shr     eax, 5
        cmp     dword [ebx + eax * 4], 0
        jne     .extend_bit
        add     edi, 32                 ; 32 свободных кадра разом
        jmp     .extend
.extend_bit:
..@pmm_alloc_pages.free_bit:
        bt      [ebx], edi
        jc      .busy
        inc     edi
        jmp     .extend
.busy:                                  ; участок прервался — следующий
        lea     esi, [edi + 1]          ; кандидат начинается за занятым
        jmp     .find_start

.found:
        mov     eax, esi
        lea     edx, [esi + ecx]
        call    pmm_mark_range          ; ровно ECX кадров
        shl     eax, PAGE_SHIFT
        popfd
        pop     edi
        pop     esi
        pop     edx
        pop     ebx
        clc
        ret
.none:
        popfd
        pop     edi
        pop     esi
        pop     edx
        pop     ebx
        xor     eax, eax
        stc
        ret

; ----------------------------------------------------------------------------
;  pmm_free_pages — вернуть несколько кадров подряд
;  Вход: EAX = адрес первого, ECX = число кадров
; ----------------------------------------------------------------------------
pmm_free_pages:
        push    eax
        push    ecx
        jecxz   .done
.next:
        call    pmm_free_page
        add     eax, PAGE_SIZE
        loop    .next
.done:
        pop     ecx
        pop     eax
        ret

; ----------------------------------------------------------------------------
;  pmm_frame_used — занят ли кадр
;  Вход: EAX = номер кадра. Выход: CF = 1 — занят (или за концом карты)
; ----------------------------------------------------------------------------
pmm_frame_used:
        cmp     eax, [pmm_total_frames]
        cmc                             ; за концом: CF = 1
        jc      .done
        push    edx
        mov     edx, [pmm_bitmap]
        bt      [edx], eax
        pop     edx
.done:
        ret

        section .rodata
str_pmm_misaligned   db 'address is not page-aligned', 0
str_pmm_out_of_range db 'address is beyond the end of memory', 0
str_pmm_kernel       db 'page belongs to low memory or the kernel', 0
str_pmm_double_free  db 'page is already free (double free)', 0

        section .bss
        alignb  4
pmm_bitmap          resd 1              ; адрес битовой карты
pmm_bitmap_end      resd 1              ; конец карты (граница страницы)
pmm_bitmap_dwords   resd 1              ; размер карты, двойных слов
pmm_total_frames    resd 1              ; кадров описано картой
pmm_usable_frames   resd 1              ; из них usable по карте BIOS
pmm_first_frame     resd 1              ; первый кадр за ядром и картой
pmm_free_count      resd 1              ; свободных кадров сейчас
pmm_hint            resd 1              ; номер слова, с которого искать

        section .text
