; ============================================================================
;  AsmOS
;  boot/loader/memory.inc.asm — определение объёма и карты памяти
;
;  Память ПК не сплошная: в первом мегабайте есть видеопамять и ПЗУ,
;  выше могут встречаться «дыры» (ISA-окно на 15 МиБ, устройства PCI,
;  таблицы ACPI). Ядру нужна карта: какие диапазоны адресов — свободная
;  ОЗУ. Получить её можно только у BIOS, пока мы в реальном режиме.
;
;  Функции BIOS по старшинству (пробуем от новой к старой):
;    INT 15h EAX=E820h  — полная карта, по записи за вызов (с ~1995 г.)
;    INT 15h AX=E801h   — память 1..16 МиБ и выше 16 МиБ (с ~1994 г.)
;    INT 15h AH=88h     — память выше 1 МиБ, до 64 МиБ (IBM AT, 1984 г.)
;  На настоящем 386 почти наверняка сработает только последняя.
;
;  Результат всегда приводится к одному виду — массиву записей mmap_entry
;  по адресу MEMMAP_ADDR (формат E820). Для E801/88h записи составляем сами.
;  Ядру не придётся знать, каким способом получена карта.
; ============================================================================

SMAP_SIGNATURE  equ 0x534D4150          ; 'SMAP'
ONE_MB          equ 0x00100000
SIXTEEN_MB      equ 0x01000000

; ----------------------------------------------------------------------------
;  detect_memory — заполняет карту памяти и поля boot_info
;  Выход: CF = 0 — успех, CF = 1 — BIOS не сообщил ничего
; ----------------------------------------------------------------------------
detect_memory:
        pushad

        ; Обычная память (до 640 КиБ) — INT 12h, есть в любом BIOS
        int     0x12                    ; AX = КиБ
        movzx   eax, ax
        mov     [BOOT_INFO_ADDR + boot_info.low_mem_kb], eax

        mov     dword [BOOT_INFO_ADDR + boot_info.mmap_addr], MEMMAP_ADDR
        mov     dword [BOOT_INFO_ADDR + boot_info.mmap_count], 0

%ifndef MEM_TEST
  %define MEM_TEST 0                    ; ОТЛАДКА: make LOADERFLAGS=-DMEM_TEST=n
%endif                                  ; пропускает способы с номером < n
%if MEM_TEST <= 1
        call    mem_e820
        mov     bl, MEM_E820
..@detect_memory.e820_ok:
        jnc     .found
%endif
..@detect_memory.fallback:
%if MEM_TEST <= 2
        call    mem_e801
        mov     bl, MEM_E801
        jnc     .found
%endif
        call    mem_88
        mov     bl, MEM_88
        jnc     .found
        popad
        stc
        ret

.found:
        mov     [BOOT_INFO_ADDR + boot_info.mem_method], bl
        call    mem_ext_size
        mov     [BOOT_INFO_ADDR + boot_info.ext_mem_kb], eax
        popad
        clc
        ret

; ----------------------------------------------------------------------------
;  mem_e820 — карта памяти через INT 15h EAX=E820h
;
;  Вызов возвращает одну запись в ES:DI и «продолжение» в EBX. Первый вызов
;  с EBX = 0, последний возвращает EBX = 0 (или CF = 1 — тоже конец).
;  Подводные камни реальных BIOS:
;    - EAX, ECX, EDX надо заново заполнять перед КАЖДЫМ вызовом;
;    - запись бывает 20 байт (без поля attr) — тогда attr ставим 1 сами;
;    - встречаются записи нулевой длины — пропускаем;
;    - в ACPI 3.0 запись с attr.бит0 = 0 надо игнорировать.
; ----------------------------------------------------------------------------
mem_e820:
        mov     di, MEMMAP_ADDR         ; ES = 0
        xor     ebx, ebx                ; продолжение = 0: первый вызов
        xor     bp, bp                  ; BP = число принятых записей
.next:
        mov     dword [di + mmap_entry.attr], 1
        mov     eax, 0xE820
        mov     edx, SMAP_SIGNATURE
        mov     ecx, mmap_entry_size    ; 24 байта
        int     0x15
        jc      .end                    ; CF после первого вызова — функции
                                        ; нет; после остальных — конец списка
..@mem_e820.smap:
        cmp     eax, SMAP_SIGNATURE
        jne     .end                    ; BIOS не знает E820

        ; Фильтр записей
..@mem_e820.filter:
        test    byte [di + mmap_entry.attr], 1
        jz      .skip                   ; запись помечена недействительной
        mov     eax, [di + mmap_entry.length_lo]
        or      eax, [di + mmap_entry.length_hi]
        jz      .skip                   ; нулевая длина

        add     di, mmap_entry_size     ; запись принята
        inc     bp
        cmp     bp, MEMMAP_MAX
        jae     .end                    ; больше не поместится

.skip:
        test    ebx, ebx
        jnz     .next

.end:
        movzx   eax, bp
        mov     [BOOT_INFO_ADDR + boot_info.mmap_count], eax
        cmp     bp, 1                   ; CF = 1, если записей 0
        ret

; ----------------------------------------------------------------------------
;  mem_e801 — INT 15h AX=E801h
;  Возвращает (у разных BIOS то в AX/BX, то в CX/DX — берём ненулевые):
;    AX/CX = КиБ между 1 и 16 МиБ (не больше 15360)
;    BX/DX = блоков по 64 КиБ выше 16 МиБ
;  Если AX < 15360, память ниже 16 МиБ кончается раньше, и непрерывности
;  нет: выше 16 МиБ — отдельная область. Составляем до трёх записей.
; ----------------------------------------------------------------------------
mem_e801:
        xor     cx, cx
        xor     dx, dx
        mov     ax, 0xE801
        int     0x15
        jc      .fail
        cmp     ah, 0x86                ; «функция не поддерживается»
        je      .fail
        cmp     ah, 0x80
        je      .fail
        jcxz    .use_ax_bx              ; CX = 0 — значит, ответ в AX/BX
        mov     ax, cx
        mov     bx, dx
.use_ax_bx:
        push    bx
        push    ax
        call    mmap_add_low            ; 0 .. обычная память

        pop     ax                      ; [1 МиБ, 1 МиБ + AX КиБ)
        movzx   edx, ax
        shl     edx, 10                 ; КиБ -> байты
        mov     eax, ONE_MB
        call    mmap_add_usable

        pop     bx                      ; [16 МиБ, 16 МиБ + BX * 64 КиБ)
        movzx   edx, bx
        shl     edx, 16                 ; блоки по 64 КиБ -> байты
        mov     eax, SIXTEEN_MB
        call    mmap_add_usable
        clc
        ret
.fail:
        stc
        ret

; ----------------------------------------------------------------------------
;  mem_88 — INT 15h AH=88h: AX = КиБ непрерывной памяти выше 1 МиБ
;  Функция есть с IBM AT. Значение берётся из CMOS и ограничено 64 МиБ.
; ----------------------------------------------------------------------------
mem_88:
        clc                             ; некоторые BIOS не трогают CF
        mov     ah, 0x88
        int     0x15
        jc      .fail
        test    ax, ax
        jz      .fail                   ; 0 КиБ — так не бывает на 386
        push    ax
        call    mmap_add_low
        pop     ax
        movzx   edx, ax
        shl     edx, 10
        mov     eax, ONE_MB
        call    mmap_add_usable
        clc
        ret
.fail:
        stc
        ret

; ----------------------------------------------------------------------------
;  mmap_add_low — запись для обычной памяти [0, low_mem_kb * 1024)
; ----------------------------------------------------------------------------
mmap_add_low:
        mov     edx, [BOOT_INFO_ADDR + boot_info.low_mem_kb]
        shl     edx, 10
        xor     eax, eax
        ; проваливаемся в mmap_add_usable

; ----------------------------------------------------------------------------
;  mmap_add_usable — добавить в карту свободную область
;  Вход: EAX = начало, EDX = длина (если 0 — ничего не добавляется)
;  Регистры сохраняются.
; ----------------------------------------------------------------------------
mmap_add_usable:
        pushad
        test    edx, edx
        jz      .done
        mov     ecx, [BOOT_INFO_ADDR + boot_info.mmap_count]
        cmp     ecx, MEMMAP_MAX
        jae     .done
        imul    di, cx, mmap_entry_size ; DI = смещение записи в карте
        add     di, MEMMAP_ADDR
        mov     [di + mmap_entry.base_lo], eax
        mov     dword [di + mmap_entry.base_hi], 0
        mov     [di + mmap_entry.length_lo], edx
        mov     dword [di + mmap_entry.length_hi], 0
        mov     dword [di + mmap_entry.type], MMAP_USABLE
        mov     dword [di + mmap_entry.attr], 1
        inc     dword [BOOT_INFO_ADDR + boot_info.mmap_count]
.done:
        popad
        ret

; ----------------------------------------------------------------------------
;  mem_ext_size — сколько непрерывной свободной памяти начинается с 1 МиБ
;  Выход: EAX = размер в КиБ (0 — если по адресу 1 МиБ памяти нет)
;
;  Ищем свободную область, содержащую адрес 1 МиБ, и запоминаем её конец.
;  Затем ищем свободную область, начинающуюся ровно там, где кончилась
;  предыдущая (E820 часто дробит одну память на соседние записи), и так
;  далее, пока находятся. Учитываем только первые 4 ГиБ.
; ----------------------------------------------------------------------------
mem_ext_size:
        push    ebx
        push    ecx
        push    edx
        push    si
        mov     ebx, ONE_MB             ; EBX = конец непрерывной области

.search:
        mov     si, MEMMAP_ADDR
        mov     ecx, [BOOT_INFO_ADDR + boot_info.mmap_count]
        jecxz   .finish
.entry:
        cmp     dword [si + mmap_entry.type], MMAP_USABLE
        jne     .next
        cmp     dword [si + mmap_entry.base_hi], 0
        jne     .next                   ; область выше 4 ГиБ
        mov     eax, [si + mmap_entry.base_lo]
        cmp     eax, ebx
        ja      .next                   ; начинается дальше нашего конца
        cmp     dword [si + mmap_entry.length_hi], 0
        jne     .to_4gb                 ; длина больше 4 ГиБ
        add     eax, [si + mmap_entry.length_lo]
        jc      .to_4gb                 ; доходит до 4 ГиБ и выше
        cmp     eax, ebx
        jbe     .next                   ; кончается раньше — не продлевает
        mov     ebx, eax                ; продлили — ищем заново
        jmp     .search
.next:
        add     si, mmap_entry_size
        loop    .entry                  ; записей не больше 32 — хватит CX
        jmp     .finish
.to_4gb:
        xor     ebx, ebx
        dec     ebx                     ; 0xFFFFFFFF

.finish:
        mov     eax, ebx
        sub     eax, ONE_MB
        shr     eax, 10                 ; байты -> КиБ
        pop     si
        pop     edx
        pop     ecx
        pop     ebx
        ret
