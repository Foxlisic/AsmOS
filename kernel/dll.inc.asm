; ============================================================================
;  AsmOS
;  kernel/dll.inc.asm — библиотеки DLL (шаг 31)
;
;  Программа (и DLL) может импортировать функции из DLL: таблица импорта
;  PE называет библиотеку («USER.DLL») и функции (по имени или номеру),
;  загрузчик кладёт их адреса в IAT программы. Вызов — call [ячейка IAT].
;
;  Загрузка — в proc_spawn, в две фазы:
;
;    1. dll_collect (можно спать — читается диск): начиная с программы,
;       для каждого модуля перебрать его импорт; ещё не загруженную DLL
;       найти (корень диска — там системные, «/USER.DLL»; затем каталог
;       программы; затем текущий каталог того, кто запускает), прочитать
;       целиком в кучу ядра, проверить
;       (pe_check_dll), добавить в список. Так собираются и DLL, нужные
;       другим DLL. Процесса ещё нет — таблица процессов не тронута.
;    2. dll_map_all (не спит): процесс создан, программа отображена.
;       Каждой DLL — место: её ImageBase, если он в области DLL и свободен,
;       иначе первое свободное место там же (с шагом 64 КиБ); если место
;       не своё — поправить адреса по таблице релокаций (.reloc, тип
;       HIGHLOW). Затем для каждого модуля заполнить IAT адресами из
;       таблиц экспорта.
;
;  Страницы DLL — свои у каждого процесса (код тоже: после релокаций он у
;  разных процессов может отличаться). Точка входа DLL (DllMain) не
;  вызывается: данные DLL — то, что в файле, и обнулённая .bss.
;  Пересылки экспорта (forwarders) не поддерживаются.
;
;  Таблицы читаются из образа файла в куче ядра (адрес по RVA — через
;  таблицу секций, с проверкой границ: файл может быть каким угодно),
;  пишутся — в память процесса (через его каталог страниц: процесс ещё не
;  текущий).
; ============================================================================

DLL_MAX         equ PMOD_MAX + 8        ; модулей в контексте: программа,
                                        ; уже загруженные и новые
DLL_AREA_START  equ 0x80000000          ; область DLL: выше кучи программы
DLL_AREA_END    equ 0xBF000000          ; (до USER_BASE + 1 ГиБ) и ниже стека
DLL_GRANULE     equ 0x10000             ; шаг поиска свободного места

; Модуль (программа или DLL) на время загрузки
struc dmod
.name           resb DLL_NAME_MAX
.buf            resd 1                  ; образ файла (в куче ядра)
.size           resd 1                  ; байт файла
.owned          resd 1                  ; 1 — buf освободить (kfree)
.base           resd 1                  ; адрес в процессе (после фазы 2)
.opt            resd 1                  ; -> Optional Header в buf
.sects          resd 1                  ; -> таблица секций в buf
.nsect          resd 1
.mapped         resd 1                  ; 1 — уже в процессе (шаг 32): buf —
                                        ; его адрес там, size — SizeOfImage
.slot           resd 1                  ; номер в proc.mods (после регистрации)
endstruc

struc dctx
.count          resd 1                  ; модулей в списке
.dirbase        resd 1                  ; текущий каталог запускающего (0 — корень)
.exedir         resd 1                  ; каталог программы (FILE_ID, 0 — нет)
.static         resd 1                  ; 1 — при запуске: модули PMOD_STATIC
.mods           resb dmod_size * DLL_MAX
endstruc

; Описатель импорта (IMAGE_IMPORT_DESCRIPTOR) и экспорта
IMP_ILT         equ 0                   ; OriginalFirstThunk
IMP_NAME        equ 12
IMP_IAT         equ 16                  ; FirstThunk
IMP_SIZE        equ 20
EXP_BASE        equ 16                  ; номер первой функции
EXP_NFUNCS      equ 20
EXP_NNAMES      equ 24
EXP_FUNCS       equ 28
EXP_NAMES       equ 32
EXP_ORDS        equ 36
EXP_SIZE        equ 40
REL_ABSOLUTE    equ 0
REL_HIGHLOW     equ 3

        section .text

; ----------------------------------------------------------------------------
;  dll_ctx_new — контекст загрузки, в нём модуль 0 — программа
;  Вход: EAX -> образ программы, ECX = размер, EDX = каталог для поиска
;        (основа относительного пути программы), ESI -> имя программы
;  Выход: CF = 0 — EAX -> dctx; CF = 1 — нет памяти
;  Если в имени есть «/», её каталог открывается (exedir): там тоже ищутся
;  DLL. Его закрывает dll_ctx_free. Может спать (диск).
; ----------------------------------------------------------------------------
dll_ctx_new:
        push    ebx
        push    ecx
        push    eax
        push    ecx
        mov     ecx, dctx_size
        call    kzalloc
        pop     ecx
        jc      .fail
        mov     ebx, eax
        mov     [ebx + dctx.dirbase], edx
        mov     dword [ebx + dctx.count], 1
        mov     dword [ebx + dctx.static], 1 ; при запуске — навсегда
        pop     eax
        mov     [ebx + dctx.mods + dmod.buf], eax
        mov     [ebx + dctx.mods + dmod.size], ecx
        lea     eax, [ebx + dctx.mods]
        call    dmod_parse
..@dll_ctx_new.exedir:
        call    dll_open_exedir
        mov     eax, ebx
        pop     ecx
        pop     ebx
        clc
        ret
.fail:
        pop     eax
        pop     ecx
        pop     ebx
        stc
        ret

; dll_open_exedir: EBX -> dctx, ESI -> имя программы. Есть «/» — открыть
; каталог (часть до последнего «/»; «/x.exe» — корень) от dctx.dirbase
dll_open_exedir:
        pushad
        mov     edi, esi                ; EDI -> последний разделитель
        xor     edx, edx
.scan:
        mov     al, [edi]
        test    al, al
        jz      .scanned
        cmp     al, '/'
        je      .sep
        cmp     al, '\'
        jne     .next
.sep:
        mov     edx, edi
.next:
        inc     edi
        jmp     .scan
.scanned:
        test    edx, edx
        jz      .done                   ; без каталога — только имя
        mov     ecx, edx
        sub     ecx, esi                ; длина части до разделителя
        cmp     ecx, EXEC_PATH_MAX - 2
        jae     .done
        sub     esp, EXEC_PATH_MAX
        mov     edi, esp
        rep     movsb
        cmp     edi, esp
        jne     .term
        mov     byte [edi], '/'         ; «/x.exe» — корень
        inc     edi
.term:
        mov     byte [edi], 0
        xor     edi, edi                ; 1 — блокировку взяли мы
        mov     eax, [cur_proc]
        cmp     [fs_lock_owner], eax
        je      .locked
        call    fs_lock_acquire
        inc     edi
.locked:
        mov     esi, esp
        mov     eax, [ebx + dctx.dirbase]
        call    fs_open                 ; EAX = FILE_ID каталога
        jc      .unlock
        mov     [ebx + dctx.exedir], eax
.unlock:
        test    edi, edi
        jz      .keep
        call    fs_lock_release
.keep:
        add     esp, EXEC_PATH_MAX
.done:
        popad
        ret

; dmod_parse: EAX -> dmod (buf проверен pe_check) — заполнить opt, sects
dmod_parse:
        push    ebx
        push    ecx
        mov     ebx, [eax + dmod.buf]
        mov     ecx, [ebx + MZ_LFANEW]
        lea     ebx, [ebx + ecx + 4]    ; -> COFF
        movzx   ecx, word [ebx + coff_header.sections]
        mov     [eax + dmod.nsect], ecx
        add     ebx, coff_header_size
        mov     [eax + dmod.opt], ebx
        add     ebx, PE_OPT_SIZE
        mov     [eax + dmod.sects], ebx
        pop     ecx
        pop     ebx
        ret

; ----------------------------------------------------------------------------
;  dll_ctx_free — отдать образы DLL и сам контекст (EAX -> dctx или 0)
;  Образ программы (модуль 0) — не наш: его отдаёт proc_spawn
; ----------------------------------------------------------------------------
dll_ctx_free:
        test    eax, eax
        jz      .done
        pushad
        mov     ebx, eax
        mov     ecx, 1
.next:
        cmp     ecx, [ebx + dctx.count]
        jae     .ctx
        imul    esi, ecx, dmod_size
        lea     esi, [ebx + dctx.mods + esi]
        cmp     dword [esi + dmod.owned], 0
        je      .skip
        mov     eax, [esi + dmod.buf]
        call    kfree
.skip:
        inc     ecx
        jmp     .next
.ctx:
        mov     eax, [ebx + dctx.exedir]
        test    eax, eax
        jz      .no_dir
        push    edi
        xor     edi, edi
        mov     edx, [cur_proc]
        cmp     [fs_lock_owner], edx
        je      .locked
        call    fs_lock_acquire
        inc     edi
.locked:
        call    fs_close
        test    edi, edi
        jz      .keep
        call    fs_lock_release
.keep:
        pop     edi
.no_dir:
        mov     eax, ebx
        call    kfree
        popad
.done:
        ret

; ----------------------------------------------------------------------------
;  dmod_rva — где в образе файла лежат данные по RVA
;  Вход: ESI -> dmod, EAX = RVA
;  Выход: CF = 0 — EAX -> данные в buf, ECX = сколько байт до конца
;         области (заголовки или данные секции в файле); CF = 1 — RVA
;         вне данных файла
; ----------------------------------------------------------------------------
dmod_rva:
        cmp     dword [esi + dmod.mapped], 0
        jne     .mapped
        push    ebx
        push    edx
        push    edi
        mov     ebx, [esi + dmod.opt]
        mov     ecx, [ebx + pe_opt.headers_size]
        cmp     ecx, [esi + dmod.size]
        jbe     .hdr
        mov     ecx, [esi + dmod.size]
.hdr:
        cmp     eax, ecx                ; в заголовках?
        jae     .sections
        sub     ecx, eax
        add     eax, [esi + dmod.buf]
        jmp     .ok
.sections:
        mov     edi, [esi + dmod.sects]
        mov     edx, [esi + dmod.nsect]
.sect:
        mov     ecx, [edi + pe_section.raw_size]
        push    eax
        call    pe_section_vsize        ; EAX = размер в памяти
        cmp     ecx, eax                ; в файле — не больше, чем в памяти
        jbe     .raw
        mov     ecx, eax
.raw:
        pop     eax
        mov     ebx, eax
        sub     ebx, [edi + pe_section.rva]
        jb      .next                   ; ниже секции
        cmp     ebx, ecx
        jae     .next                   ; за данными секции в файле
        sub     ecx, ebx                ; осталось до конца данных
        mov     eax, [edi + pe_section.raw_ptr] ; pe_check: данные в файле
        add     eax, ebx
        add     eax, [esi + dmod.buf]
        jmp     .ok
.next:
        add     edi, pe_section_size
        dec     edx
        jnz     .sect
        pop     edi
        pop     edx
        pop     ebx
        stc
        ret
.ok:
        pop     edi
        pop     edx
        pop     ebx
        clc
        ret
.mapped:                                ; образ в процессе: RVA — от базы
        cmp     eax, [esi + dmod.size]  ; (все страницы есть: dmod_mapped)
        jae     .mapped_out
        mov     ecx, [esi + dmod.size]
        sub     ecx, eax
        add     eax, [esi + dmod.buf]
        clc
        ret
.mapped_out:
        stc
        ret

; dmod_rva_n: то же, но нужно не меньше ECX байт подряд. EAX -> данные
dmod_rva_n:
        push    edx
        mov     edx, ecx
        call    dmod_rva
        jc      .done
        cmp     ecx, edx
        jb      .short
        clc
        jmp     .done
.short:
        stc
.done:
        pop     edx
        ret

; dmod_str: ESI -> dmod, EAX = RVA строки -> EAX -> строка (нуль найден в
; пределах области, длина < DLL_NAME_MAX * 8); CF = 1 — нет
dmod_str:
        push    ecx
        push    edi
        call    dmod_rva
        jc      .done
        cmp     ecx, DLL_NAME_MAX * 8
        jbe     .scan
        mov     ecx, DLL_NAME_MAX * 8
.scan:
        mov     edi, eax
        push    eax
        xor     eax, eax
        repne   scasb
        pop     eax
        jne     .bad                    ; нуля нет
        clc
        jmp     .done
.bad:
        stc
.done:
        pop     edi
        pop     ecx
        ret

; dmod_dir: ESI -> dmod, EDX = номер каталога данных -> EAX = RVA,
; ECX = размер (0, 0 — каталога нет)
dmod_dir:
        push    ebx
        mov     ebx, [esi + dmod.opt]
        xor     eax, eax
        xor     ecx, ecx
        cmp     [ebx + pe_opt.dir_count], edx
        jbe     .done
        mov     eax, [ebx + pe_opt.dirs + edx * 8]
        mov     ecx, [ebx + pe_opt.dirs + edx * 8 + 4]
.done:
        pop     ebx
        ret

; dll_strcase: ESI, EDI -> строки. ZF = 1 — равны без учёта регистра
; (латиница). Регистры сохраняются
dll_strcase:
        push    eax
        push    esi
        push    edi
.next:
        mov     al, [esi]
        mov     ah, [edi]
        cmp     al, 'a'
        jb      .a
        cmp     al, 'z'
        ja      .a
        sub     al, 32
.a:
        cmp     ah, 'a'
        jb      .b
        cmp     ah, 'z'
        ja      .b
        sub     ah, 32
.b:
        cmp     al, ah
        jne     .done
        inc     esi
        inc     edi
        test    al, al
        jnz     .next
.done:
        pop     edi
        pop     esi
        pop     eax
        ret

; dll_find: EBX -> dctx, ESI -> имя -> CF = 0 — EAX -> dmod; CF = 1 — нет
dll_find:
        push    ecx
        push    edi
        xor     ecx, ecx
.next:
        cmp     ecx, [ebx + dctx.count]
        jae     .none
        imul    edi, ecx, dmod_size
        lea     edi, [ebx + dctx.mods + edi]
        cmp     ecx, 0                  ; модуль 0 — программа, у неё нет
        je      .skip                   ; имени DLL
        call    dll_strcase
        je      .found
.skip:
        inc     ecx
        jmp     .next
.found:
        mov     eax, edi
        pop     edi
        pop     ecx
        clc
        ret
.none:
        pop     edi
        pop     ecx
        stc
        ret

; ============================================================================
;  Фаза 1: собрать DLL
; ============================================================================

; ----------------------------------------------------------------------------
;  dll_collect — прочитать все нужные DLL (по цепочке импорта)
;  Вход: EBX -> dctx (модуль 0 — программа)
;  Выход: CF = 0 — все на месте; CF = 1 — EAX = E_NOEXEC (pe_check_reason
;         — почему; о ненайденной DLL ядро пишет на консоль)
;  Можно спать (диск): процесс ещё не создан.
; ----------------------------------------------------------------------------
dll_collect:
        pushad
        xor     ebp, ebp                ; EBP = номер модуля
.module:
        cmp     ebp, [ebx + dctx.count]
        jae     .done
        imul    esi, ebp, dmod_size
        lea     esi, [ebx + dctx.mods + esi]
        cmp     dword [esi + dmod.mapped], 0
        jne     .next_module            ; уже в процессе: импорт связан
        mov     edx, PE_DIR_IMPORT
        call    dmod_dir                ; EAX = RVA, ECX = размер
        test    eax, eax
        jz      .next_module
        mov     edi, eax                ; EDI = RVA текущего описателя
.desc:
        mov     eax, edi
        mov     ecx, IMP_SIZE
        call    dmod_rva_n
        jc      .bad_import
..@dll_collect.desc:
        mov     ecx, [eax + IMP_NAME]
        test    ecx, ecx
        jz      .next_module            ; нулевой описатель — конец
        push    eax
        mov     eax, ecx
        call    dmod_str                ; EAX -> имя DLL
        mov     ecx, eax
        pop     eax
        jc      .bad_import
        push    esi
        mov     esi, ecx
        call    dll_find
        jnc     .have                   ; уже в списке
..@dll_collect.load:
        call    dll_load                ; ESI -> имя: прочитать, добавить
.have:
        pop     esi
        jc      .fail_reason
        add     edi, IMP_SIZE
        jmp     .desc
.next_module:
        inc     ebp
        jmp     .module
.done:
        popad
        clc
        ret
.bad_import:
        mov     dword [pe_check_reason], str_dll_bad_import
.fail_reason:
        popad
        mov     eax, E_NOEXEC
        stc
        ret

; dll_load: EBX -> dctx, ESI -> имя DLL (в образе импортёра) или путь
; (SYS_DLL_OPEN, шаг 32). Найти файл: имя — «/имя», каталог программы,
; имя от dctx.dirbase; путь (есть «/») — только он, от dctx.dirbase.
; Прочитать, проверить, добавить в список (имя модуля — без каталога).
; CF = 1 — нет (pe_check_reason; при запуске — сообщение на консоль)
DLD_BUF         equ 0                   ; «/имя»
DLD_NAME        equ DLL_NAME_MAX + 4    ; -> имя модуля (без каталога)
DLD_LOCK        equ DLD_NAME + 4        ; 1 — fs_lock взяли мы
DLD_SIZE        equ DLD_LOCK + 4

dll_load:
        pushad
        cmp     dword [ebx + dctx.count], DLL_MAX
        jae     .too_many
        call    dll_basename            ; EDI -> имя, EAX = 1 — путь
        mov     ebp, eax
        call    kstrlen_edi             ; ECX = длина имени
        cmp     ecx, DLL_NAME_MAX - 1
        jae     .bad_name
        test    ecx, ecx
        jz      .bad_name
        sub     esp, DLD_SIZE
        mov     [esp + DLD_NAME], edi
        ; «/имя» — во временный буфер
        push    esi
        mov     esi, edi
        lea     edi, [esp + 4 + DLD_BUF]
        mov     byte [edi], '/'
        inc     edi
        inc     ecx                     ; с нулём
        rep     movsb
        pop     esi
        ; Файловая система — под fs_lock (если её уже держим — не берём)
        mov     dword [esp + DLD_LOCK], 0
        mov     eax, [cur_proc]
        cmp     [fs_lock_owner], eax
        je      .locked
        call    fs_lock_acquire
        mov     dword [esp + DLD_LOCK], 1
.locked:
        test    ebp, ebp
        jz      .by_name
..@dll_load.path:
        mov     eax, [ebx + dctx.dirbase]
        call    fs_open                 ; путь — только он
        jc      .not_found
        jmp     .read
.by_name:
        push    esi
        lea     esi, [esp + 4 + DLD_BUF] ; «/имя»
        xor     eax, eax
..@dll_load.root:
        call    fs_open                 ; 1. корень
        pop     esi
        jnc     .read
        mov     eax, [ebx + dctx.exedir]
        test    eax, eax
        jz      .cwd
..@dll_load.exedir:
        call    fs_open                 ; 2. каталог программы
        jnc     .read
.cwd:
        mov     eax, [ebx + dctx.dirbase]
..@dll_load.cwd:
        call    fs_open                 ; 3. от каталога того, кто запускает
        jc      .not_found
.read:
        call    exec_read_file          ; EAX -> буфер, ECX = размер
        jc      .not_found
        cmp     dword [esp + DLD_LOCK], 0
        je      .keep1
        call    fs_lock_release
.keep1:
        mov     esi, [esp + DLD_NAME]   ; ESI -> имя модуля
        add     esp, DLD_SIZE
        ; Проверить как DLL
        push    esi
        push    ebx                     ; pe_check портит EBX, EDX, EDI
        mov     esi, eax
        call    pe_check_dll
        pop     ebx
        mov     esi, [esp]
        jc      .bad_dll
        ; Добавить в список
        mov     edx, [ebx + dctx.count]
        imul    edi, edx, dmod_size
        lea     edi, [ebx + dctx.mods + edi]
        mov     [edi + dmod.buf], eax
        mov     [edi + dmod.size], ecx
        mov     dword [edi + dmod.owned], 1
        inc     dword [ebx + dctx.count]
        push    edi
        mov     ecx, DLL_NAME_MAX - 1
.copy:
        lodsb
        stosb
        test    al, al
        loopnz  .copy
        mov     byte [edi], 0
        pop     eax
        call    dmod_parse
        pop     esi
        popad
        clc
        ret
.bad_dll:
        pop     esi
        push    eax
        mov     eax, [pe_check_reason]
        cmp     byte [dll_quiet], 0
        jne     .bad_quiet
        KPRINTF `[spawn] %s: %s\n`, esi, eax
.bad_quiet:
        pop     eax
        call    kfree
        mov     dword [pe_check_reason], str_dll_bad
        popad
        stc
        ret
.not_found:
        cmp     dword [esp + DLD_LOCK], 0
        je      .keep2
        call    fs_lock_release
.keep2:
        add     esp, DLD_SIZE
        cmp     byte [dll_quiet], 0
        jne     .nf_quiet
        KPRINTF `[spawn] DLL not found: %s\n`, esi
.nf_quiet:
        mov     dword [pe_check_reason], str_dll_missing
        popad
        stc
        ret
.too_many:
        mov     dword [pe_check_reason], str_dll_too_many
        popad
        stc
        ret
.bad_name:
        mov     dword [pe_check_reason], str_dll_bad_name
        popad
        stc
        ret

; dll_basename: ESI -> имя или путь -> EDI -> часть после последнего «/»
; (или «\»), EAX = 1 — разделитель был (это путь), иначе 0
dll_basename:
        push    esi
        mov     edi, esi
        xor     eax, eax
.scan:
        cmp     byte [esi], 0
        je      .done
        cmp     byte [esi], '/'
        je      .sep
        cmp     byte [esi], '\'
        jne     .next
.sep:
        lea     edi, [esi + 1]
        mov     eax, 1
.next:
        inc     esi
        jmp     .scan
.done:
        pop     esi
        ret

; ============================================================================
;  Фаза 2: отобразить, сдвинуть, связать
; ============================================================================

; ----------------------------------------------------------------------------
;  dll_map_all — DLL в процесс, релокации, IAT, таблица модулей процесса
;  Вход: EBP -> proc (программа уже отображена), EBX -> dctx
;  Выход: CF = 0 — готово; CF = 1 — EAX = E_NOMEM / E_NOEXEC
;  Модули с dmod.mapped (уже в процессе — SYS_DLL_OPEN, шаг 32) не
;  трогаются: из них только берутся адреса экспорта. Новые DLL заносятся
;  в proc.mods (dll_register). При ошибке новые страницы снимаются.
;  Не спит.
; ----------------------------------------------------------------------------
dll_map_all:
        pushad
        cmp     dword [ebx + dctx.mods + dmod.mapped], 0
        jne     .free_slots
        mov     dword [ebx + dctx.mods + dmod.base], PE_IMAGE_BASE
.free_slots:
        ; Хватит ли мест в proc.mods на новые DLL?
        call    dll_new_count           ; ECX = новых
        call    pmod_free_count         ; EAX = свободных мест
        cmp     ecx, eax
        ja      .too_many
        mov     ecx, 1
.dll:
        cmp     ecx, [ebx + dctx.count]
        jae     .link
        imul    esi, ecx, dmod_size
        lea     esi, [ebx + dctx.mods + esi]
        cmp     dword [esi + dmod.mapped], 0
        jne     .dll_next
        push    ecx
        call    dll_place               ; EAX = база
        jc      .nomem_pop
        mov     [esi + dmod.base], eax
        push    esi
        mov     edx, eax
        mov     esi, [esi + dmod.buf]
..@dll_map_all.map:
        call    pe_map_at               ; секции по базе
        pop     esi
        jc      .nomem_pop
..@dll_map_all.reloc:
        call    dll_relocate            ; база не своя — поправить адреса
        pop     ecx
        jc      .noexec
.dll_next:
        inc     ecx
        jmp     .dll
.link:
        xor     ecx, ecx
.module:
        cmp     ecx, [ebx + dctx.count]
        jae     .register
        imul    esi, ecx, dmod_size
        lea     esi, [ebx + dctx.mods + esi]
        cmp     dword [esi + dmod.mapped], 0
        jne     .module_next
..@dll_map_all.imports:
        call    dll_bind                ; IAT модуля
        jc      .noexec
.module_next:
        inc     ecx
        jmp     .module
.register:
        call    dll_register
        popad
        clc
        ret
.too_many:
        mov     dword [pe_check_reason], str_dll_too_many
        popad
        mov     eax, E_NOMEM
        stc
        ret
.nomem_pop:
        pop     ecx
        call    dll_unmap_new
        popad
        mov     eax, E_NOMEM
        stc
        ret
.noexec:
        call    dll_unmap_new
        popad
        mov     eax, E_NOEXEC
        stc
        ret

; dll_new_count: EBX -> dctx -> ECX = DLL без dmod.mapped (модуль 0 — не DLL)
dll_new_count:
        push    eax
        push    esi
        xor     ecx, ecx
        mov     eax, 1
.next:
        cmp     eax, [ebx + dctx.count]
        jae     .done
        imul    esi, eax, dmod_size
        cmp     dword [ebx + dctx.mods + esi + dmod.mapped], 0
        jne     .skip
        inc     ecx
.skip:
        inc     eax
        jmp     .next
.done:
        pop     esi
        pop     eax
        ret

; pmod_free_count: EBP -> proc -> EAX = свободных мест в proc.mods
pmod_free_count:
        push    ecx
        push    esi
        xor     eax, eax
        xor     ecx, ecx
        lea     esi, [ebp + proc.mods]
.next:
        cmp     dword [esi + pmod.base], 0
        jne     .busy
        inc     eax
.busy:
        add     esi, pmod_size
        inc     ecx
        cmp     ecx, PMOD_MAX
        jb      .next
        pop     esi
        pop     ecx
        ret

; dll_unmap_new: EBP -> proc, EBX -> dctx. Снять страницы новых DLL, уже
; получивших место (dmod.base ≠ 0): загрузка не удалась
dll_unmap_new:
        pushad
        mov     edx, 1
.next:
        cmp     edx, [ebx + dctx.count]
        jae     .done
        imul    esi, edx, dmod_size
        lea     esi, [ebx + dctx.mods + esi]
        cmp     dword [esi + dmod.mapped], 0
        jne     .skip
        mov     eax, [esi + dmod.base]
        test    eax, eax
        jz      .skip
        mov     ecx, [esi + dmod.opt]
        mov     ecx, [ecx + pe_opt.image_size]
        add     ecx, eax
        call    sbrk_unmap              ; [EAX, ECX): снять и отдать кадры
        mov     dword [esi + dmod.base], 0
.skip:
        inc     edx
        jmp     .next
.done:
        popad
        ret

; ----------------------------------------------------------------------------
;  dll_register — новые DLL контекста — в proc.mods (шаг 32)
;  Вход: EBP -> proc, EBX -> dctx (все новые отображены и связаны; мест
;  хватает — проверил dll_map_all). Каждая новая получает место (dmod.slot);
;  затем для каждой — биты deps: из каких модулей она импортирует, и
;  каждому из них — ссылка (refs + 1).
; ----------------------------------------------------------------------------
dll_register:
        pushad
        mov     edx, 1
.place:
        cmp     edx, [ebx + dctx.count]
        jae     .deps
        imul    esi, edx, dmod_size
        lea     esi, [ebx + dctx.mods + esi]
        cmp     dword [esi + dmod.mapped], 0
        jne     .place_next
        ; свободное место
        xor     ecx, ecx
        lea     edi, [ebp + proc.mods]
.find:
        cmp     dword [edi + pmod.base], 0
        je      .found
        add     edi, pmod_size
        inc     ecx
        jmp     .find                   ; место есть (проверено)
.found:
        mov     [esi + dmod.slot], ecx
        mov     eax, [esi + dmod.base]
        mov     [edi + pmod.base], eax
        mov     eax, [esi + dmod.opt]
        mov     eax, [eax + pe_opt.image_size]
        mov     [edi + pmod.size], eax
        mov     dword [edi + pmod.refs], 0
        mov     dword [edi + pmod.deps], 0
        mov     eax, [ebx + dctx.static]
        mov     [edi + pmod.flags], eax ; 1 = PMOD_STATIC
        push    esi
        mov     ecx, DLL_NAME_MAX
        rep     movsb                   ; dmod.name — первое поле
        pop     esi
.place_next:
        inc     edx
        jmp     .place
.deps:
        mov     edx, 1
.module:
        cmp     edx, [ebx + dctx.count]
        jae     .done
        imul    esi, edx, dmod_size
        lea     esi, [ebx + dctx.mods + esi]
        cmp     dword [esi + dmod.mapped], 0
        jne     .module_next
        imul    edi, [esi + dmod.slot], pmod_size
        lea     edi, [ebp + proc.mods + edi] ; EDI -> pmod этой DLL
        push    edx
        mov     edx, PE_DIR_IMPORT
        call    dmod_dir                ; EAX = RVA описателей
        pop     edx
        test    eax, eax
        jz      .module_next
        mov     ecx, eax
.desc:
        mov     eax, ecx
        push    ecx
        mov     ecx, IMP_SIZE
        call    dmod_rva_n              ; связывание прошло: таблица цела
        pop     ecx
        jc      .module_next
        mov     eax, [eax + IMP_NAME]
        test    eax, eax
        jz      .module_next
        call    dmod_str
        jc      .module_next
        push    esi
        mov     esi, eax
        call    dll_find                ; EAX -> dmod библиотеки
        pop     esi
        jc      .desc_next
..@dll_register.dep:
        mov     eax, [eax + dmod.slot]
        bts     [edi + pmod.deps], eax
        jc      .desc_next              ; уже учтена (дважды в импорте)
        imul    eax, eax, pmod_size
        inc     dword [ebp + proc.mods + eax + pmod.refs]
.desc_next:
        add     ecx, IMP_SIZE
        jmp     .desc
.module_next:
        inc     edx
        jmp     .module
.done:
        popad
        ret

; ----------------------------------------------------------------------------
;  dll_release — отпустить ссылку на модуль процесса (шаг 32)
;  Вход: EBP -> proc, ECX = номер в proc.mods
;  PMOD_STATIC — ничего. Иначе refs - 1; стало 0 — страницы снять, место
;  освободить и отпустить каждый модуль из deps (рекурсия: глубина не
;  больше PMOD_MAX).
; ----------------------------------------------------------------------------
dll_release:
        pushad
        imul    esi, ecx, pmod_size
        lea     esi, [ebp + proc.mods + esi]
        cmp     dword [esi + pmod.base], 0
        je      .done
        test    dword [esi + pmod.flags], PMOD_STATIC
        jnz     .done
        cmp     dword [esi + pmod.refs], 0
        je      .unload
        dec     dword [esi + pmod.refs]
        jnz     .done
.unload:
..@dll_release.unload:
        mov     eax, [esi + pmod.base]
        mov     ecx, [esi + pmod.size]
        add     ecx, eax
        call    sbrk_unmap              ; страницы — назад
        inc     dword [dll_unloads]
        mov     edx, [esi + pmod.deps]
        mov     dword [esi + pmod.base], 0
        mov     dword [esi + pmod.deps], 0
        xor     ecx, ecx
.dep:
        btr     edx, ecx
        jnc     .dep_next
        call    dll_release
.dep_next:
        inc     ecx
        cmp     ecx, PMOD_MAX
        jb      .dep
.done:
        popad
        ret

; dll_place: EBP -> proc, ESI -> dmod -> EAX = база: ImageBase, если он в
; области DLL и место свободно, иначе первое свободное место области с
; шагом DLL_GRANULE. CF = 1 — места нет
dll_place:
        push    ebx
        push    ecx
        mov     ebx, [esi + dmod.opt]
        mov     ecx, [ebx + pe_opt.image_size]
        mov     eax, [ebx + pe_opt.image_base]
..@dll_place.preferred:
        call    dll_region_free
        jnc     .ok
        mov     eax, DLL_AREA_START
.scan:
        call    dll_region_free
        jnc     .ok
        add     eax, DLL_GRANULE
        cmp     eax, DLL_AREA_END
        jb      .scan
        stc
        jmp     .done
.ok:
        clc
.done:
        pop     ecx
        pop     ebx
        ret

; dll_region_free: EBP -> proc, EAX = начало, ECX = размер. CF = 0 —
; [EAX, EAX + ECX) внутри области DLL и ни одна страница не отображена
dll_region_free:
        pushad
        cmp     eax, DLL_AREA_START
        jb      .busy
        mov     edx, DLL_AREA_END
        sub     edx, eax
        jbe     .busy
        cmp     ecx, edx
        ja      .busy
        mov     esi, eax
        lea     edi, [eax + ecx]        ; конец
        mov     ebx, [ebp + proc.page_dir]
.page:
        cmp     esi, edi
        jae     .free
        mov     eax, esi
        call    vmm_translate           ; CF = 1 — не отображена
        jnc     .busy
        add     esi, PAGE_SIZE
        jmp     .page
.free:
        popad
        clc
        ret
.busy:
        popad
        stc
        ret

; ----------------------------------------------------------------------------
;  Память процесса из ядра: процесс ещё не текущий, адрес переводится
;  через его каталог (физическая память видна ядру «один в один»).
;  Двойное слово может лежать на границе страниц — побайтно.
; ----------------------------------------------------------------------------
; proc_byte: EBP -> proc, EAX = адрес -> EDX -> этот байт в ядре; CF = 1 —
; не отображён. Портит только EDX
proc_byte:
        push    ebx
        push    ecx
        mov     ebx, [ebp + proc.page_dir]
        call    vmm_translate           ; EDX = физический (ECX — флаги)
        pop     ecx
        pop     ebx
        ret

; proc_peek32: EBP -> proc, EAX = адрес -> EDX = значение; CF = 1 — нет
proc_peek32:
        push    eax
        push    ecx
        push    esi
        mov     esi, eax
        mov     ecx, 3                  ; со старшего байта
        xor     eax, eax
.byte:
        push    eax
        lea     eax, [esi + ecx]
        call    proc_byte
        pop     eax
        jc      .done
        shl     eax, 8
        mov     al, [edx]
        dec     ecx
        jns     .byte
        mov     edx, eax
        clc
.done:
        pop     esi
        pop     ecx
        pop     eax
        ret

; proc_poke32: EBP -> proc, EAX = адрес, EDX = значение; CF = 1 — нет
proc_poke32:
        pushad
        mov     esi, eax
        mov     edi, edx
        xor     ecx, ecx
.byte:
        lea     eax, [esi + ecx]
        call    proc_byte               ; EDX -> байт
        jc      .bad
        mov     eax, edi
        mov     [edx], al
        shr     edi, 8
        inc     ecx
        cmp     ecx, 4
        jb      .byte
        popad
        clc
        ret
.bad:
        popad
        stc
        ret

; ----------------------------------------------------------------------------
;  dll_relocate — поправить адреса, если DLL не по своему ImageBase
;  Вход: EBP -> proc, ESI -> dmod (base известна). CF = 1 — нельзя
;  Таблица .reloc: блоки «RVA страницы, размер блока» и за ними слова
;  «тип << 12 | смещение». Тип 3 (HIGHLOW): к двойному слову по адресу
;  прибавить сдвиг базы; тип 0 — заполнитель. Других у i386 нет.
; ----------------------------------------------------------------------------
dll_relocate:
        pushad
        mov     ebx, [esi + dmod.opt]
        mov     edi, [esi + dmod.base]
        sub     edi, [ebx + pe_opt.image_base] ; EDI = сдвиг
        jz      .done
        mov     edx, PE_DIR_BASERELOC
        call    dmod_dir                ; EAX = RVA, ECX = размер
..@dll_relocate.table:
        test    ecx, ecx
        jz      .no_relocs
        push    ecx
        call    dmod_rva_n              ; EAX -> таблица (вся в данных)
        pop     ecx
        jc      .bad
        mov     ebx, eax                ; EBX -> блок
        mov     [dll_rel_left], ecx
.block:
        cmp     dword [dll_rel_left], 8
        jb      .done
        mov     ecx, [ebx + 4]          ; размер блока
        cmp     ecx, 8
        jb      .bad
        cmp     ecx, [dll_rel_left]
        ja      .bad
        sub     [dll_rel_left], ecx
        mov     edx, [ebx]              ; RVA страницы
        sub     ecx, 8
        shr     ecx, 1                  ; слов
        lea     eax, [ebx + 8]
        mov     [dll_rel_ptr], eax
        add     ebx, [ebx + 4]
        push    ebx
.entry:
        jecxz   .block_done
        mov     eax, [dll_rel_ptr]
        movzx   eax, word [eax]
        add     dword [dll_rel_ptr], 2
        dec     ecx
        push    eax
        shr     eax, 12
        cmp     eax, REL_ABSOLUTE
        pop     eax
        je      .entry
        push    eax
        shr     eax, 12
        cmp     eax, REL_HIGHLOW
        pop     eax
        jne     .bad_type
        and     eax, 0xFFF
        add     eax, edx                ; RVA двойного слова
        push    edx
        mov     edx, [esi + dmod.opt]
        mov     edx, [edx + pe_opt.image_size]
        sub     edx, 4
        cmp     eax, edx
        pop     edx
        ja      .bad_type               ; за образом
        add     eax, [esi + dmod.base]
        push    edx
        call    proc_peek32
        jc      .bad_pop2
        add     edx, edi
        call    proc_poke32
        pop     edx
        jc      .bad_pop
        inc     dword [dll_rel_count]
        jmp     .entry
.block_done:
        pop     ebx
        jmp     .block
.done:
        popad
        clc
        ret
.bad_pop2:
        pop     edx
.bad_type:
.bad_pop:
        pop     ebx
.bad:
        mov     dword [pe_check_reason], str_dll_bad_reloc
        popad
        stc
        ret
.no_relocs:
        KPRINTF `[spawn] %s: base is taken and there is no .reloc\n`, esi
        mov     dword [pe_check_reason], str_dll_no_reloc
        popad
        stc
        ret

; ----------------------------------------------------------------------------
;  dll_bind — заполнить IAT модуля
;  Вход: EBP -> proc, EBX -> dctx, ESI -> dmod. CF = 1 — не вышло
;  Для каждого описателя импорта: DLL (по имени — она уже в списке);
;  список функций — OriginalFirstThunk (если 0 — сама IAT в файле);
;  элемент: старший бит — номер, иначе RVA «подсказка (2 байта), имя».
;  Адрес = база DLL + RVA функции из её экспорта -> в IAT процесса.
; ----------------------------------------------------------------------------
dll_bind:
        pushad
        mov     edx, PE_DIR_IMPORT
        call    dmod_dir
        test    eax, eax
        jz      .done
        mov     [dll_desc], eax
.desc:
        mov     eax, [dll_desc]
        mov     ecx, IMP_SIZE
        call    dmod_rva_n
        jc      .bad
        mov     ecx, [eax + IMP_NAME]
        test    ecx, ecx
        jz      .done
        mov     edx, [eax + IMP_IAT]
        mov     [dll_iat], edx
        mov     edx, [eax + IMP_ILT]
        test    edx, edx
        jnz     .ilt
        mov     edx, [dll_iat]
.ilt:
        mov     [dll_ilt], edx
        mov     eax, ecx
        call    dmod_str                ; EAX -> имя DLL
        jc      .bad
        push    esi
        mov     esi, eax
        call    dll_find                ; EAX -> dmod библиотеки
        pop     esi
        jc      .bad
        mov     [dll_lib], eax
.thunk:
        mov     eax, [dll_ilt]
        mov     ecx, 4
        call    dmod_rva_n
        jc      .bad
        mov     eax, [eax]              ; элемент списка
        test    eax, eax
        jz      .next_desc
..@dll_bind.lookup:
        call    dll_export              ; EAX = адрес функции в процессе
        jc      .fail
        mov     edx, eax
        mov     eax, [dll_iat]
        add     eax, [esi + dmod.base]
        call    proc_poke32             ; -> IAT
        jc      .bad
        inc     dword [dll_bound]
        add     dword [dll_ilt], 4
        add     dword [dll_iat], 4
        jmp     .thunk
.next_desc:
        add     dword [dll_desc], IMP_SIZE
        jmp     .desc
.done:
        popad
        clc
        ret
.bad:
        mov     dword [pe_check_reason], str_dll_bad_import
.fail:
        popad
        stc
        ret

; dll_export: ESI -> импортёр, [dll_lib] -> dmod библиотеки, EAX = элемент
; списка импорта -> EAX = адрес функции в процессе; CF = 1 — нет (на
; консоль — что не нашлось)
dll_export:
        push    edi
        mov     edi, eax                ; EDI = элемент
        test    edi, edi
        js      .by_ordinal             ; старший бит — номер
        add     eax, 2                  ; имя — за подсказкой
        call    dmod_str
        jc      .bad
        mov     edi, eax                ; EDI -> имя функции
.by_ordinal:
        call    dll_export_sym
        pop     edi
        ret
.bad:
        mov     dword [pe_check_reason], str_dll_bad_import
        pop     edi
        stc
        ret

; dll_export_sym: [dll_lib] -> dmod библиотеки, EDI -> имя функции или
; 80000000h | номер -> EAX = адрес в процессе; CF = 1 — нет (не тихо —
; сообщение на консоль). Регистры, кроме EAX, сохраняются
dll_export_sym:
        push    ebx
        push    ecx
        push    edx
        push    edi
        push    ebp
        mov     ebp, esi                ; EBP — сохранить ESI
        mov     esi, [dll_lib]
        mov     edx, PE_DIR_EXPORT
        call    dmod_dir                ; EAX = RVA, ECX = размер
        mov     [dll_exp_rva], eax
        mov     [dll_exp_size], ecx
        test    eax, eax
        jz      .missing
        mov     ecx, EXP_SIZE
        call    dmod_rva_n
        jc      .bad
        mov     ebx, eax                ; EBX -> каталог экспорта
        test    edi, edi
        js      .ordinal
        ; --- по имени: перебрать таблицу имён ---
        xor     ecx, ecx
.name:
        cmp     ecx, [ebx + EXP_NNAMES]
        jae     .missing
        mov     eax, [ebx + EXP_NAMES]
        lea     eax, [eax + ecx * 4]
        push    ecx
        mov     ecx, 4
        call    dmod_rva_n
        pop     ecx
        jc      .bad
        mov     eax, [eax]              ; RVA имени
        call    dmod_str
        jc      .bad
        push    esi
        mov     esi, eax
        call    kstrcmp                 ; ESI, EDI: ZF = 1 — равны
        pop     esi
        je      .name_found
        inc     ecx
        jmp     .name
.name_found:
        mov     eax, [ebx + EXP_ORDS]
        lea     eax, [eax + ecx * 2]
        push    ecx
        mov     ecx, 2
        call    dmod_rva_n
        pop     ecx
        jc      .bad
        movzx   eax, word [eax]         ; номер без Base
        jmp     .func
.ordinal:
        movzx   eax, di
        sub     eax, [ebx + EXP_BASE]
        jb      .missing
.func:
        cmp     eax, [ebx + EXP_NFUNCS]
        jae     .missing
        shl     eax, 2
        add     eax, [ebx + EXP_FUNCS]
        mov     ecx, 4
        call    dmod_rva_n
        jc      .bad
        mov     eax, [eax]              ; RVA функции
        test    eax, eax
        jz      .missing
        mov     ecx, eax                ; пересылка: RVA внутри каталога
        sub     ecx, [dll_exp_rva]
        cmp     ecx, [dll_exp_size]
        jb      .forward
        add     eax, [esi + dmod.base]
        mov     esi, ebp
        clc
        jmp     .done
.forward:
        mov     dword [pe_check_reason], str_dll_forward
        jmp     .fail
.missing:
        mov     esi, [dll_lib]
        cmp     byte [dll_quiet], 0
        jne     .missing_r
        test    edi, edi
        js      .missing_ord
        KPRINTF `[spawn] %s: no function %s\n`, esi, edi
        jmp     .missing_r
.missing_ord:
        and     edi, 0xFFFF
        KPRINTF `[spawn] %s: no function #%u\n`, esi, edi
.missing_r:
        mov     dword [pe_check_reason], str_dll_no_func
        jmp     .fail
.bad:
        mov     dword [pe_check_reason], str_dll_bad_import
.fail:
        mov     esi, ebp
        stc
.done:
        pop     ebp
        pop     edi
        pop     edx
        pop     ecx
        pop     ebx
        ret

; ============================================================================
;  Загрузка во время работы (шаг 32): SYS_DLL_OPEN, SYS_DLL_SYM,
;  SYS_DLL_CLOSE. Процесс — текущий: его память ядру видна прямо, а
;  таблицы экспорта загруженных модулей читаются из их образов в процессе
;  (dmod.mapped).
; ============================================================================

; dmod_mapped: ESI -> dmod, EAX = база, ECX = SizeOfImage, EBP -> proc
; (текущий). Описать модуль, уже отображённый в процессе. CF = 1 — не
; все его страницы на месте (тогда его таблицы читать нельзя)
dmod_mapped:
        pushad
        mov     [esi + dmod.buf], eax
        mov     [esi + dmod.base], eax
        mov     [esi + dmod.size], ecx
        mov     dword [esi + dmod.mapped], 1
        mov     dword [esi + dmod.owned], 0
        mov     edi, eax
        add     ecx, eax                ; конец
        mov     ebx, [ebp + proc.page_dir]
.page:
        cmp     edi, ecx
        jae     .ok
        push    ecx
        mov     eax, edi
        call    vmm_translate
        pop     ecx
        jc      .fail
        add     edi, PAGE_SIZE
        jmp     .page
.ok:
        mov     eax, esi
        call    dmod_parse              ; заголовки — первая страница образа
        popad
        clc
        ret
.fail:
        popad
        stc
        ret

; ----------------------------------------------------------------------------
;  dll_ctx_runtime — контекст для SYS_DLL_OPEN
;  Вход: EBP -> proc (текущий), EDX = каталог-основа (0 — корень)
;  Выход: CF = 0 — EAX -> dctx; CF = 1 — EAX = E_NOMEM / E_NOEXEC
;  Модуль 0 — заглушка программы (mapped: её импорт уже связан), за ним —
;  все DLL из proc.mods (mapped, со своими номерами). Новые DLL dll_load
;  добавит за ними.
; ----------------------------------------------------------------------------
dll_ctx_runtime:
        push    ebx
        push    ecx
        push    esi
        push    edi
        mov     ecx, dctx_size
        call    kzalloc
        jc      .nomem
        mov     ebx, eax
        mov     [ebx + dctx.dirbase], edx
        mov     dword [ebx + dctx.count], 1
        mov     dword [ebx + dctx.mods + dmod.mapped], 1
        xor     edi, edi                ; номер в proc.mods
.mod:
        imul    esi, edi, pmod_size
        lea     esi, [ebp + proc.mods + esi]
        cmp     dword [esi + pmod.base], 0
        je      .next
        mov     eax, [ebx + dctx.count]
        imul    eax, eax, dmod_size
        lea     eax, [ebx + dctx.mods + eax]
        push    edi
        push    esi
        xchg    esi, eax                ; ESI -> dmod, EAX -> pmod
        mov     edi, esi
        push    esi
        mov     esi, eax
        mov     ecx, DLL_NAME_MAX
        rep     movsb                   ; имя
        pop     esi
        mov     ecx, [eax + pmod.size]
        mov     eax, [eax + pmod.base]
        call    dmod_mapped
        pop     esi
        pop     edi
        jc      .bad
        mov     eax, [ebx + dctx.count]
        imul    eax, eax, dmod_size
        mov     [ebx + dctx.mods + eax + dmod.slot], edi
        inc     dword [ebx + dctx.count]
.next:
        inc     edi
        cmp     edi, PMOD_MAX
        jb      .mod
        mov     eax, ebx
        clc
        jmp     .done
.bad:
        mov     eax, ebx
        call    kfree
        mov     eax, E_NOEXEC
        stc
        jmp     .done
.nomem:
        mov     eax, E_NOMEM
.done:
        pop     edi
        pop     esi
        pop     ecx
        pop     ebx
        ret

; pmod_by_name: EBP -> proc, ESI -> имя -> CF = 0 — ECX = номер; CF = 1 — нет
pmod_by_name:
        push    edi
        xor     ecx, ecx
.next:
        imul    edi, ecx, pmod_size
        lea     edi, [ebp + proc.mods + edi]
        cmp     dword [edi + pmod.base], 0
        je      .skip
        call    dll_strcase             ; pmod.name — первое поле
        je      .found
.skip:
        inc     ecx
        cmp     ecx, PMOD_MAX
        jb      .next
        pop     edi
        stc
        ret
.found:
        pop     edi
        clc
        ret

; pmod_by_base: EBP -> proc, EBX = база -> CF = 0 — ECX = номер, ESI -> pmod
pmod_by_base:
        xor     ecx, ecx
        test    ebx, ebx
        jz      .none
.next:
        imul    esi, ecx, pmod_size
        lea     esi, [ebp + proc.mods + esi]
        cmp     [esi + pmod.base], ebx
        je      .found
        inc     ecx
        cmp     ecx, PMOD_MAX
        jb      .next
.none:
        stc
        ret
.found:
        clc
        ret

; dll_reason_code: pe_check_reason -> EAX = код ошибки для программы
dll_reason_code:
        mov     eax, [pe_check_reason]
        cmp     eax, str_dll_missing
        je      .missing
        cmp     eax, str_dll_no_func
        je      .nosym
        cmp     eax, str_dll_too_many
        je      .nomem
        mov     eax, E_NOEXEC
        ret
.missing:
        mov     eax, FS_E_NOTFOUND
        ret
.nosym:
        mov     eax, E_NOSYM
        ret
.nomem:
        mov     eax, E_NOMEM
        ret

; ----------------------------------------------------------------------------
;  SYS_DLL_OPEN: EBX -> имя DLL («LIBC.DLL») или путь («/SRC/mylib.dll»,
;  «sub/x.dll» — от текущего каталога)
;  Выход: база DLL в процессе (она же — описатель); ошибки: FS_E_NOTFOUND
;  (нет файла), E_NOEXEC (не DLL, испорчена), E_NOSYM (в её импорте —
;  функция, которой нет), E_NOMEM (нет памяти, мест или адресов)
;  Уже загруженная (по имени без каталога, без учёта регистра) — та же
;  база, ссылок + 1. Новая ищется так: путь — только по нему; имя —
;  корень, затем текущий каталог. Нужные ей DLL — как при запуске: корень,
;  каталог этой DLL (если дан путь), текущий каталог; уже загруженные
;  берутся как есть.
; ----------------------------------------------------------------------------
DOP_PATH        equ 0
DOP_BASE        equ SYS_PATH_MAX        ; каталог-основа (FILE_ID, 0 — корень)
DOP_CTX         equ DOP_BASE + 4
DOP_SIZE        equ DOP_CTX + 4

sys_dll_open:
        sub     esp, DOP_SIZE
        mov     dword [esp + DOP_BASE], 0
        mov     dword [esp + DOP_CTX], 0
        mov     esi, ebx
        mov     edi, esp
        call    user_strcpy             ; путь -> ядро
        jc      .out
        mov     ebp, [cur_proc]
        mov     esi, esp
        call    dll_basename            ; EDI -> имя
        mov     esi, edi
..@sys_dll_open.loaded:
        call    pmod_by_name            ; уже загружена?
        jc      .new
        imul    esi, ecx, pmod_size
        lea     esi, [ebp + proc.mods + esi]
        inc     dword [esi + pmod.refs] ; (у PMOD_STATIC refs не важны)
        mov     eax, [esi + pmod.base]
        clc
        jmp     .out
.new:
        call    fs_lock_acquire
        mov     esi, esp
        call    cwd_base_open           ; EAX = основа (0 — корень)
        call    fs_lock_release
        jc      .out
        mov     [esp + DOP_BASE], eax
        mov     edx, eax
        call    dll_ctx_runtime         ; EAX -> dctx
        jc      .close
        mov     [esp + DOP_CTX], eax
        mov     ebx, eax
        mov     esi, esp
..@sys_dll_open.dir:
        call    dll_open_exedir         ; путь — нужные ей DLL ищутся и рядом
        mov     byte [dll_quiet], 1     ; ошибку узнает программа
        mov     edx, [ebx + dctx.count] ; номер будущей DLL
        call    dll_load
        jc      .reason
        call    dll_collect             ; и всё, что ей нужно (может спать)
        jc      .reason
..@sys_dll_open.map:
        call    dll_map_all             ; не спит
        jc      .reason
        imul    esi, edx, dmod_size
        lea     esi, [ebx + dctx.mods + esi]
        imul    ecx, [esi + dmod.slot], pmod_size
        inc     dword [ebp + proc.mods + ecx + pmod.refs] ; ссылка программы
        mov     eax, [esi + dmod.base]
        clc
        jmp     .close
.reason:
        call    dll_reason_code
        stc
.close:
        mov     byte [dll_quiet], 0
        pushfd
        push    eax
        mov     eax, [esp + 8 + DOP_CTX]
        call    dll_ctx_free            ; и образы файлов
        mov     eax, [esp + 8 + DOP_BASE]
        test    eax, eax
        jz      .no_base
        call    fs_lock_acquire
        call    fs_close
        call    fs_lock_release
.no_base:
        pop     eax
        popfd
.out:
        lea     esp, [esp + DOP_SIZE]
        ret

; ----------------------------------------------------------------------------
;  SYS_DLL_SYM: EBX = база DLL (от SYS_DLL_OPEN или любой DLL процесса),
;  ECX -> имя функции или номер (< 10000h)
;  Выход: адрес; ошибки: E_INVAL (нет такой DLL), E_NOSYM (нет функции)
; ----------------------------------------------------------------------------
sys_dll_sym:
        sub     esp, SYS_PATH_MAX
        mov     ebp, [cur_proc]
        mov     edx, ecx                ; EDX -> имя или номер
        call    pmod_by_base            ; ESI -> pmod
        jc      .inval
        cmp     edx, 0x10000
        jae     .name
        mov     edi, edx
        or      edi, 0x80000000         ; номер — как в таблице импорта
        jmp     .find
.name:
        push    esi
        mov     esi, edx
        lea     edi, [esp + 4]
        call    user_strcpy             ; имя -> ядро
        pop     esi
        jc      .out
        mov     edi, esp
.find:
        mov     eax, [esi + pmod.base]
        mov     ecx, [esi + pmod.size]
        mov     esi, dll_tmp
        call    dmod_mapped
        jc      .noexec
        mov     [dll_lib], esi
        mov     byte [dll_quiet], 1
..@sys_dll_sym.lookup:
        call    dll_export_sym          ; EAX = адрес
        mov     byte [dll_quiet], 0
        jnc     .out
        call    dll_reason_code
        stc
        jmp     .out
.noexec:
        mov     eax, E_NOEXEC
        stc
        jmp     .out
.inval:
        mov     eax, E_INVAL
        stc
.out:
        lea     esp, [esp + SYS_PATH_MAX]
        ret

; ----------------------------------------------------------------------------
;  SYS_DLL_CLOSE: EBX = база DLL. Выход: 0; E_INVAL — нет такой DLL
;  Ссылок - 1; не осталось — DLL выгружается (и то, что держала только
;  она). DLL, загруженные при запуске программы, остаются всегда.
; ----------------------------------------------------------------------------
sys_dll_close:
        mov     ebp, [cur_proc]
        call    pmod_by_base            ; ECX = номер
        jc      .inval
..@sys_dll_close.release:
        call    dll_release
        xor     eax, eax                ; CF = 0
        ret
.inval:
        mov     eax, E_INVAL
        stc
        ret

        section .rodata
str_dll_bad_import db 'bad import table', 0
str_dll_bad_name   db 'bad DLL name', 0
str_dll_missing    db 'DLL not found', 0
str_dll_bad        db 'bad DLL', 0
str_dll_too_many   db 'too many DLLs', 0
str_dll_bad_reloc  db 'bad relocation table', 0
str_dll_no_reloc   db 'DLL cannot be moved (no relocations)', 0
str_dll_no_func    db 'imported function not found', 0
str_dll_forward    db 'forwarded exports are not supported', 0

        section .bss
        alignb  4
dll_desc        resd 1                  ; рабочие переменные фазы 2 (не
dll_ilt         resd 1                  ; спит — общие переменные безопасны)
dll_iat         resd 1
dll_lib         resd 1
dll_exp_rva     resd 1
dll_exp_size    resd 1
dll_rel_left    resd 1
dll_rel_ptr     resd 1
dll_rel_count   resd 1                  ; счётчики — для самопроверки
dll_bound       resd 1
dll_unloads     resd 1                  ; сколько DLL выгружено (шаг 32)
dll_quiet       resb 1                  ; 1 — без сообщений на консоль
        alignb  4
dll_tmp         resb dmod_size          ; модуль для SYS_DLL_SYM

        section .text
