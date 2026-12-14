; ============================================================================
;  AsmOS
;  kernel/paging.inc.asm — страничная организация (VMM)
;
;  После установки бита CR0.PG каждый адрес, который выдаёт программа
;  (линейный адрес), процессор переводит в физический по таблицам:
;
;     линейный адрес:  | 31..22 каталог | 21..12 таблица | 11..0 смещение |
;
;     CR3 -> каталог страниц (1024 записи PDE, 4 КиБ)
;              PDE -> таблица страниц (1024 записи PTE, 4 КиБ)
;                       PTE -> кадр 4 КиБ + смещение = физический адрес
;
;  Одна таблица покрывает 4 МиБ, каталог — все 4 ГиБ. Таблица заводится,
;  только когда в её 4 МиБ появляется первое отображение.
;
;  Устройство адресного пространства AsmOS:
;
;     0x00000000  страница 0 НЕ отображена: ловушка нулевого указателя
;     0x00001000  ┐ пространство ядра, кольцо 0: вся физическая память
;        ...      │ отображена «один в один» (виртуальный = физический);
;     0x2FFFFFFF  ┘ код и константы ядра — только чтение (на 486+)
;     0x30000000  ┐ куча ядра: страницы отображаются по мере роста
;     0x3FFFFFFF  ┘ (kernel/heap.inc.asm)
;     0x40000000  ┐ пространство программ (кольцо 3) — с шага 14;
;                 │ в нём с шага 23 — библиотека USER по 0xA0000000
;                 │ (kernel/ulib.inc.asm)
;     0xFFFFFFFF  ┘
;
;  Почему «один в один». Ядро собрано для адреса 1 МиБ и продолжает
;  работать там же: включение страниц ничего не сдвигает. И главное —
;  любой физический кадр, который выдал PMM (в том числе новая таблица
;  страниц), доступен ядру по своему же адресу. Поэтому таблицы можно
;  заполнять напрямую, без «рекурсивного» отображения каталога в самого
;  себя и без временных окон. Плата — ядру доступно не больше 768 МиБ
;  физической памяти: для 386 с его 4..64 МиБ это не ограничение.
;
;  TLB. Процессор кэширует переводы адресов в буфере TLB. Изменили
;  существующее отображение — старый перевод нужно выбросить. У 386 нет
;  команды INVLPG (она появилась в 486), сбросить TLB можно только
;  целиком, перезагрузив CR3. Отсутствующие страницы (P = 0) в TLB не
;  попадают, поэтому новое отображение на месте пустого сброса не требует.
;
;  Соглашение: EBX = физический адрес каталога страниц (для ядра —
;  [kernel_page_dir]), адреса страниц кратны 4096, ошибка — CF = 1.
; ============================================================================

KERNEL_SPACE_END    equ 0x40000000      ; ядро: 0 .. 1 ГиБ
USER_SPACE_START    equ KERNEL_SPACE_END ; программы: 1 ГиБ .. 4 ГиБ
KHEAP_START         equ 0x30000000      ; куча ядра: верхние 256 МиБ
KHEAP_END           equ KERNEL_SPACE_END ; пространства ядра
IDENTITY_END        equ KHEAP_START     ; «один в один» — до кучи

        section .text

; ----------------------------------------------------------------------------
;  paging_init — построить каталог ядра и включить страничную организацию
;
;  Вызывается после pmm_init и после драйверов, которые читают область
;  данных BIOS (страница 0): после включения страниц её больше нет.
; ----------------------------------------------------------------------------
paging_init:
        pushad

        ; --- 1. Память выше IDENTITY_END (768 МиБ) в отображение «один
        ;        в один» не попадает. Ядро не сможет до неё дотянуться —
        ;        PMM не должен её выдавать. ---
..@paging_init.above768:
        mov     eax, IDENTITY_END >> PAGE_SHIFT
        mov     edx, [pmm_total_frames]
        cmp     edx, eax
        jbe     .fits
..@paging_init.reserve:
        call    pmm_mark_range
        sub     edx, eax
        shl     edx, PAGE_SHIFT - 10
        KPRINTF `paging: %u KB of memory above 768 MB will not be used\n`, edx
.fits:

        ; --- 2. Пустой каталог ---
        call    pmm_alloc_page
        jnc     .have_dir
        KPANIC  `paging: no memory for the page directory`
.have_dir:
        mov     [kernel_page_dir], eax
        mov     edi, eax
        xor     eax, eax
        mov     ecx, PG_ENTRIES
        rep     stosd

        ; --- 3. Докуда отображать: вся описанная память, но не меньше
        ;        1 МиБ (видеопамять, ПЗУ) и не больше IDENTITY_END ---
..@paging_init.identity_end:
        mov     eax, [pmm_total_frames]
        cmp     eax, IDENTITY_END >> PAGE_SHIFT
        jbe     .not_above
        mov     eax, IDENTITY_END >> PAGE_SHIFT
.not_above:
        cmp     eax, LOW_MEM_FRAMES
        jae     .not_below
        mov     eax, LOW_MEM_FRAMES
.not_below:
        shl     eax, PAGE_SHIFT
        mov     [paging_identity_end], eax

        ; Код и константы ядра: от 1 МиБ до последней страницы, целиком
        ; лежащей в образе. Неполная страница в конце образа делится с
        ; BSS — она остаётся доступной для записи.
        mov     esi, image_end
        and     esi, PG_ADDR_MASK
        mov     [paging_ro_end], esi

        ; --- 4. Отображение «один в один», начиная со страницы 1 ---
        mov     ebx, [kernel_page_dir]
        mov     eax, PAGE_SIZE
.map:
        mov     edx, eax                ; физический = виртуальный
        mov     ecx, PG_WRITE
..@paging_init.readonly:
        cmp     eax, KERNEL_LOAD_ADDR
        jb      .flags
        cmp     eax, esi
        jae     .flags
        xor     ecx, ecx                ; образ ядра: только чтение
.flags:
        call    vmm_map_page
        jnc     .mapped
        KPANIC  `paging: no memory for page tables`
.mapped:
        add     eax, PAGE_SIZE
        cmp     eax, [paging_identity_end]
        jb      .map

        ; --- 5. Включить ---
..@paging_init.cr3:
        mov     eax, ebx
        mov     cr3, eax                ; каталог

        mov     eax, cr0
        or      eax, CR0_PG
..@paging_init.cpu486:
        mov     ebx, [boot_info_ptr]
        cmp     byte [ebx + boot_info.cpu], CPU_486
        jb      .no_wp
..@paging_init.wp:
        or      eax, CR0_WP_486         ; 486+: защита записи и в кольце 0
        mov     byte [paging_wp], 1
.no_wp:
        mov     cr0, eax
        ; Команды после MOV CR0 уже выбраны в очередь предвыборки 386 по
        ; старым правилам. Переход сбрасывает очередь — так рекомендует
        ; Intel. Работает без сюрпризов, потому что код ядра отображён
        ; «один в один»: следующая команда лежит по тому же адресу.
        jmp     .paging_on
.paging_on:
        mov     byte [paging_enabled], 1
        popad
        ret

; ----------------------------------------------------------------------------
;  vmm_map_page — отобразить страницу
;  Вход: EBX = каталог, EAX = виртуальный адрес, EDX = физический адрес,
;        ECX = флаги: PG_WRITE, PG_USER (PG_PRESENT ставится сам)
;  Выход: CF = 1 — адрес не кратен 4096 или нет памяти под таблицу
;  Если на этом месте уже было отображение, оно заменяется.
; ----------------------------------------------------------------------------
vmm_map_page:
        push    edx
        push    esi
..@vmm_map_page.aligned:
        test    eax, PAGE_SIZE - 1
        jnz     .fail
        test    edx, PAGE_SIZE - 1
        jnz     .fail
        call    vmm_make_pte            ; ESI -> PTE (таблица заведена)
        jc      .fail
..@vmm_map_page.pte:
        push    ecx
        and     ecx, PG_WRITE | PG_USER | PG_SHARED
        or      edx, ecx
        or      edx, PG_PRESENT
        pop     ecx
        xchg    [esi], edx              ; новая запись; EDX = старая
..@vmm_map_page.was_present:
        test    edx, PG_PRESENT
        jz      .done                   ; было пусто — TLB этого не помнит
        call    vmm_flush_tlb           ; было отображение — сбросить TLB
.done:
        pop     esi
        pop     edx
        clc
        ret
.fail:
        pop     esi
        pop     edx
        stc
        ret

; ----------------------------------------------------------------------------
;  vmm_unmap_page — убрать отображение страницы
;  Вход: EBX = каталог, EAX = виртуальный адрес
;  Выход: CF = 0 — EDX = физический адрес бывшего кадра;
;         CF = 1 — страница и не была отображена
;  Кадр не освобождается: им владеет тот, кто его отображал.
; ----------------------------------------------------------------------------
vmm_unmap_page:
        push    esi
        call    vmm_find_pte
        jc      .out
        xor     edx, edx
        xchg    [esi], edx
        test    edx, PG_PRESENT
        jz      .not_mapped
        and     edx, PG_ADDR_MASK
        call    vmm_flush_tlb
        clc
.out:
        pop     esi
        ret
.not_mapped:
        stc
        pop     esi
        ret

; ----------------------------------------------------------------------------
;  vmm_translate — во что отображён виртуальный адрес
;  Вход: EBX = каталог, EAX = виртуальный адрес (любой, не только кратный)
;  Выход: CF = 0 — EDX = физический адрес, ECX = действующие флаги:
;         PG_PRESENT, PG_WRITE и PG_USER — только если они есть и в PDE,
;         и в PTE (процессор требует разрешения на обоих уровнях);
;         CF = 1 — не отображён
; ----------------------------------------------------------------------------
vmm_translate:
        push    eax
        push    esi
        mov     esi, eax
        shr     esi, PG_DIR_SHIFT
        mov     ecx, [ebx + esi * 4]    ; PDE
        test    ecx, PG_PRESENT
        jz      .none
        mov     esi, ecx
        and     esi, PG_ADDR_MASK       ; таблица
        mov     edx, eax
        shr     edx, PAGE_SHIFT
        and     edx, PG_ENTRIES - 1
        mov     edx, [esi + edx * 4]    ; PTE
        test    edx, PG_PRESENT
        jz      .none
        or      ecx, ~(PG_WRITE | PG_USER) ; от PDE берём только W и U
        and     ecx, edx
        and     ecx, PG_FLAGS_MASK
        and     edx, PG_ADDR_MASK
        and     eax, PAGE_SIZE - 1
        or      edx, eax                ; + смещение
        pop     esi
        pop     eax
        clc
        ret
.none:
        pop     esi
        pop     eax
        stc
        ret

; ----------------------------------------------------------------------------
;  vmm_find_pte — адрес записи таблицы страниц для виртуального адреса
;  Вход: EBX = каталог, EAX = виртуальный адрес
;  Выход: CF = 0 — ESI -> PTE; CF = 1 — таблицы для этих 4 МиБ нет
;
;  Записи таблицы ядро читает и пишет по физическому адресу таблицы —
;  это работает, потому что вся физическая память отображена «один в
;  один». В ОС без такого отображения здесь понадобилось бы временно
;  отобразить таблицу в свободное окно.
; ----------------------------------------------------------------------------
vmm_find_pte:
        push    eax
        push    edx
        mov     edx, eax
        shr     edx, PG_DIR_SHIFT
        mov     esi, [ebx + edx * 4]    ; PDE
..@vmm_find_pte.present:
        test    esi, PG_PRESENT
        jz      .none
        and     esi, PG_ADDR_MASK
        shr     eax, PAGE_SHIFT
        and     eax, PG_ENTRIES - 1
        lea     esi, [esi + eax * 4]
        pop     edx
        pop     eax
        clc
        ret
.none:
        pop     edx
        pop     eax
        stc
        ret

; ----------------------------------------------------------------------------
;  vmm_make_pte — то же, но таблицу, если её нет, завести
;  Вход/выход: как у vmm_find_pte; CF = 1 — нет памяти под таблицу
;
;  Новая таблица обнуляется: мусор в ней выглядел бы как отображения.
;  Права в PDE: запись разрешена всегда, U/S — для пространства программ.
;  Процессор проверяет права на обоих уровнях, так что окончательно их
;  задаёт PTE, а PDE ядра (без U/S) гарантирует: кольцо 3 сюда не
;  попадёт, даже если в какой-то PTE ядра по ошибке окажется PG_USER.
; ----------------------------------------------------------------------------
vmm_make_pte:
        call    vmm_find_pte
..@vmm_make_pte.found:
        jnc     .done
        push    eax
        push    ecx
        push    edx
        push    edi
        mov     edx, eax                ; виртуальный адрес
..@vmm_make_pte.new_table:
        call    pmm_alloc_page
        jc      .fail
        mov     edi, eax                ; обнулить таблицу
        push    eax
        xor     eax, eax
        mov     ecx, PG_ENTRIES
        rep     stosd
        pop     eax
        or      eax, PG_PRESENT | PG_WRITE
        cmp     edx, USER_SPACE_START
        jb      .kernel_space
        or      eax, PG_USER
.kernel_space:
        shr     edx, PG_DIR_SHIFT
        mov     [ebx + edx * 4], eax    ; PDE была пустой — TLB не трогаем
        pop     edi
        pop     edx
        pop     ecx
        pop     eax
        jmp     vmm_find_pte            ; теперь найдётся
.fail:
        pop     edi
        pop     edx
        pop     ecx
        pop     eax
        stc
.done:
        ret

; ----------------------------------------------------------------------------
;  vmm_free_table — освободить таблицу страниц, если она пуста
;  Вход: EBX = каталог, EAX = любой адрес из 4 МиБ этой таблицы
;  Выход: CF = 0 — таблица освобождена; CF = 1 — её нет или она не пуста
;  vmm_unmap_page таблицы не освобождает (проверять 1024 записи на
;  каждое снятие отображения дорого) — это делается отдельно, когда
;  известно, что область освобождена целиком.
; ----------------------------------------------------------------------------
vmm_free_table:
        pushad
        mov     edx, eax
        shr     edx, PG_DIR_SHIFT
        mov     esi, [ebx + edx * 4]
        test    esi, PG_PRESENT
        jz      .fail
        and     esi, PG_ADDR_MASK
        mov     edi, esi
        xor     eax, eax
        mov     ecx, PG_ENTRIES
        repe    scasd                   ; все записи нулевые?
        jne     .fail
        mov     dword [ebx + edx * 4], 0
        call    vmm_flush_tlb
        mov     eax, esi
        call    pmm_free_page
        popad
        clc
        ret
.fail:
        popad
        stc
        ret

; ----------------------------------------------------------------------------
;  vmm_flush_tlb — сбросить TLB, если EBX — текущий каталог
;  На 386 сбросить один перевод нельзя: перезагрузка CR3 выбрасывает
;  весь TLB. Для чужого каталога (другого процесса) сбрасывать нечего —
;  его переводов в TLB нет.
; ----------------------------------------------------------------------------
vmm_flush_tlb:
..@vmm_flush_tlb.current:
        cmp     byte [paging_enabled], 0
        je      .done
        push    eax
        mov     eax, cr3
        cmp     eax, ebx
        jne     .other
..@vmm_flush_tlb.reload:
        mov     cr3, eax                ; та же запись — TLB пуст
.other:
        pop     eax
.done:
        ret

        section .bss
        alignb  4
kernel_page_dir     resd 1              ; каталог ядра (физический адрес)
paging_identity_end resd 1              ; конец отображения «один в один»
paging_ro_end       resd 1              ; конец страниц «только чтение»
paging_enabled      resb 1              ; 1 — CR0.PG включён
paging_wp           resb 1              ; 1 — CR0.WP включён (486+)

        section .text
