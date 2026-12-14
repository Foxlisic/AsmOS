; ============================================================================
;  AsmOS
;  kernel/exec.inc.asm — загрузка программ: поиск, проверка PE, отображение
;
;  Программа — файл PE32 (формат — include/pe.inc.asm). Встроенные в ядро
;  программы — такие же файлы PE, только лежат в образе ядра (INCBIN), а не
;  на диске. Загрузка у тех и других одна:
;
;    exec_open   найти образ: встроенный — сразу в памяти ядра; файл —
;                прочитать целиком в кучу ядра;
;    pe_check    проверить заголовки: можно ли загрузить это в AsmOS;
;    pe_map      отобразить заголовки и секции в адресное пространство
;                процесса;
;    exec_close  отдать буфер файла.
;
;  Почему файл читается целиком, а не секция за секцией прямо в кадры
;  процесса: так проверка видит весь файл до того, как что-то создано, а
;  отображение не может уснуть посередине (чтение диска) — proc_spawn
;  работает с таблицей процессов без блокировок. Программы маленькие:
;  предел файла — PE_MAX_FILE (1 МиБ).
;
;  Где ищется программа (exec_open), по порядку:
;    1. имя без «/» — встроенная программа с таким именем;
;    2. путь как есть (относительный — от каталога-основы);
;    3. то же с «.EXE», если в последнем компоненте нет точки;
;    4. имя без «/» — /BIN/имя и /BIN/имя.EXE.
;  Каталог с подходящим именем пропускается (шаг 30): «run tcc» находит
;  /BIN/TCC.EXE, хотя в корне есть каталог /TCC.
;  Так «run hello» — встроенная, «run sections» — /BIN/SECTIONS.EXE,
;  «run /hd0/bin/wrcode.exe» — файл по полному пути.
; ============================================================================

EXEC_PATH_MAX   equ 272                 ; «/BIN/» + 255 + «.EXE» + 0

        section .text

; ----------------------------------------------------------------------------
;  exec_open — найти и прочитать образ программы
;  Вход: ESI -> имя или путь, EAX = каталог-основа (0 — корень)
;  Выход: CF = 0 — EAX -> образ, ECX = размер, EDX = 1 — образ в куче
;         (отдать exec_close), 0 — встроенный; EBX -> имя для таблицы
;         процессов (имя встроенной или последний компонент пути);
;         CF = 1 — EAX = E_NOPROC / E_NOEXEC / E_NOMEM / код fs
;  Файловую систему берёт под fs_lock (если её уже держит этот же
;  процесс — не берёт: блокировка не повторная).
; ----------------------------------------------------------------------------
exec_open:
        push    esi
        push    edi
        push    ebp
        mov     ebp, eax                ; EBP = каталог-основа
        call    exec_has_sep
        je      .file                   ; с разделителем — только файл
..@exec_open.builtin:
        call    prog_find               ; EBX -> описание
..@exec_open.found:
        jc      .file
..@exec_open.image:
        mov     eax, [ebx + prog_desc.start]
        mov     ecx, [ebx + prog_desc.size]
        mov     ebx, [ebx + prog_desc.name]
        xor     edx, edx
        jmp     .ok
.file:
        xor     edi, edi                ; EDI = 1 — блокировку взяли мы
        mov     eax, [cur_proc]
        cmp     [fs_lock_owner], eax
        je      .locked
        call    fs_lock_acquire
        inc     edi
.locked:
        push    edi
        call    exec_find_file          ; EAX = FILE_ID
        jc      .unlock
        call    exec_read_file          ; EAX -> буфер, ECX = размер
.unlock:
        pop     edi
        pushfd
        test    edi, edi
        jz      .keep_lock
        call    fs_lock_release
.keep_lock:
        popfd
        jc      .fail
        ; Имя — последний компонент пути
        mov     ebx, esi
.base:
        mov     dl, [esi]
        inc     esi
        test    dl, dl
        jz      .base_done
        cmp     dl, '/'
        je      .sep
        cmp     dl, '\'
        jne     .base
.sep:
        mov     ebx, esi
        jmp     .base
.base_done:
        mov     edx, 1
.ok:
        pop     ebp
        pop     edi
        pop     esi
        clc
        ret
.fail:
        pop     ebp
        pop     edi
        pop     esi
        stc
        ret

; exec_close: EAX -> образ, EDX = 1 — он в куче (иначе ничего не делать)
exec_close:
        test    edx, edx
        jz      .done
        call    kfree
.done:
        ret

; exec_has_sep: ESI -> строка. ZF = 1 — в ней есть «/» или «\»
exec_has_sep:
        push    eax
        push    esi
.next:
        lodsb
        cmp     al, '/'
        je      .done
        cmp     al, '\'
        je      .done
        test    al, al
        jnz     .next
        or      al, 1                   ; ZF = 0
.done:
        pop     esi
        pop     eax
        ret

; ----------------------------------------------------------------------------
;  exec_find_file — открыть файл программы, перебирая варианты пути
;  Вход: ESI -> имя, EBP = каталог-основа. Выход: CF = 0 — EAX = FILE_ID;
;  CF = 1 — EAX = E_NOPROC (нигде нет) или код fs (ошибка не «нет файла»)
; ----------------------------------------------------------------------------
exec_find_file:
        push    ecx
        push    edi
        ; 1. Путь как есть
        mov     edi, esi
        call    .try
..@exec_find_file.opened:
        jnc     .done
..@exec_find_file.other_error:
        jnz     .done                   ; не «нет файла» — это и вернуть
        ; Длина имени: «/BIN/» + имя + «.EXE» должно уместиться
..@exec_find_file.add_exe:
        push    esi
        xor     ecx, ecx
.len:
        lodsb
        inc     ecx
        test    al, al
        jnz     .len
        pop     esi
        cmp     ecx, EXEC_PATH_MAX - 10
        ja      .noproc
        ; 2. Путь + «.EXE», если у последнего компонента нет расширения
        call    exec_has_ext
        je      .no_ext
        mov     edi, exec_path
        call    .copy_name
        call    .add_exe
        mov     edi, exec_path
        call    .try
        jnc     .done
        jnz     .done
.no_ext:
        ; 3. /BIN/имя и /BIN/имя.EXE — для имён без разделителей
        call    exec_has_sep
        je      .noproc
        mov     edi, exec_path
        mov     dword [edi], '/BIN'
        mov     byte [edi + 4], '/'
        add     edi, 5
        call    .copy_name
        mov     edi, exec_path
        call    .try
        jnc     .done
        jnz     .done
        call    exec_has_ext
        je      .noproc
        mov     edi, exec_path + 5
        call    .copy_name
        call    .add_exe
        mov     edi, exec_path
        call    .try
..@exec_find_file.last_try:
        jnc     .done
        jnz     .done
.noproc:
        mov     eax, E_NOPROC
        stc
.done:
        pop     edi
        pop     ecx
        ret

; .try: EDI -> путь. CF = 0 — EAX = FILE_ID; CF = 1 и ZF = 1 — нет
; файла (пробовать дальше), CF = 1 и ZF = 0 — другая ошибка (EAX)
.try:
        push    esi
        mov     esi, edi
        mov     eax, ebp
        call    fs_open
        pop     esi
        jnc     .try_ok
        cmp     eax, FS_E_NOTFOUND
        je      .try_missing
        cmp     eax, FS_E_NOTDIR        ; «hello/x» — тоже просто нет
        je      .try_missing
        or      esp, esp                ; ZF = 0 (CF ещё 1? нет — ставим
        stc                             ; заново: OR сбрасывает CF)
        ret
.try_missing:
        stc                             ; ZF = 1 после CMP — сохраняется
        ret
.try_ok:
        ; Каталог — не программа: искать дальше (шаг 30: «tcc» — это и
        ; каталог /TCC, и /BIN/TCC.EXE; раньше поиск на каталоге кончался)
        push    edx
        push    edi
        push    eax
        sub     esp, fs_stat_size
        mov     edi, esp
        call    fs_info
        mov     dl, [esp + fs_stat.type]
        lea     esp, [esp + fs_stat_size]
        pop     eax
        jc      .try_file               ; сведений нет — пусть решает чтение
..@exec_find_file.dir:
        cmp     dl, FS_TYPE_DIR
        jne     .try_file
        call    fs_close
        pop     edi
        pop     edx
        xor     eax, eax                ; ZF = 1: «нет» — пробовать дальше
        stc
        ret
.try_file:
        pop     edi
        pop     edx
        clc
        ret

; .copy_name: имя (ESI) -> EDI с нулём; EDI -> на нуль
.copy_name:
        push    esi
.copy:
        lodsb
        stosb
        test    al, al
        jnz     .copy
        dec     edi
        pop     esi
        ret

; .add_exe: дописать «.EXE» в EDI
.add_exe:
        mov     dword [edi], '.EXE'
        mov     byte [edi + 4], 0
        ret

; exec_has_ext: ESI -> путь. ZF = 1 — в последнем компоненте есть точка
exec_has_ext:
        push    eax
        push    edx
        push    esi
        xor     edx, edx                ; 1 — точка в текущем компоненте
.next:
        lodsb
        test    al, al
        jz      .end
        cmp     al, '/'
        je      .new
        cmp     al, '\'
        je      .new
        cmp     al, '.'
        jne     .next
        mov     edx, 1
        jmp     .next
.new:
        xor     edx, edx
        jmp     .next
.end:
        cmp     edx, 1
        pop     esi
        pop     edx
        pop     eax
        ret

; ----------------------------------------------------------------------------
;  exec_read_file — прочитать открытый файл целиком в кучу и закрыть его
;  Вход: EAX = FILE_ID. Выход: CF = 0 — EAX -> буфер, ECX = размер;
;  CF = 1 — EAX = E_NOEXEC (каталог, пустой, больше PE_MAX_FILE),
;  E_NOMEM или код fs
; ----------------------------------------------------------------------------
exec_read_file:
        push    ebx
        push    edx
        push    edi
        mov     ebx, eax                ; EBX = FILE_ID
        sub     esp, fs_stat_size
        mov     edi, esp
        call    fs_info
        mov     ecx, [esp + fs_stat.size]
        mov     dl, [esp + fs_stat.type]
        lea     esp, [esp + fs_stat_size]
        jc      .close
..@exec_read_file.kind:
        mov     eax, E_NOEXEC
        mov     dword [pe_check_reason], str_exec_dir
        cmp     dl, FS_TYPE_FILE
        jne     .close_err
        mov     dword [pe_check_reason], str_exec_empty
        test    ecx, ecx
        jz      .close_err
        mov     dword [pe_check_reason], str_exec_big
        cmp     ecx, PE_MAX_FILE
        ja      .close_err
..@exec_read_file.read:
        call    kmalloc                 ; ECX байт -> EAX
        jc      .nomem
        mov     edi, eax                ; буфер ядра: в него можно писать
        mov     eax, ebx                ; из IRQ диска при любом CR3
        call    fs_read
        jc      .read_err
..@exec_read_file.length:
        cmp     eax, ecx
        jne     .short
        mov     eax, ebx
        call    fs_close
        mov     eax, edi
        pop     edi
        pop     edx
        pop     ebx
        clc
        ret
.short:
        mov     eax, FS_E_IO            ; файл короче, чем сказано
.read_err:
        push    eax
        mov     eax, edi
        call    kfree
        pop     eax
        jmp     .close_err
.nomem:
        mov     eax, E_NOMEM
        jmp     .close_err
.close:                                 ; EAX = код fs_info
.close_err:
        push    eax
        mov     eax, ebx
        call    fs_close
        pop     eax
        pop     edi
        pop     edx
        pop     ebx
        stc
        ret

; ============================================================================
;  Проверка заголовков PE
; ============================================================================

; ----------------------------------------------------------------------------
;  pe_check — можно ли загрузить этот образ как программу
;  pe_check_dll — как DLL (шаг 31): флаг DLL обязателен, ImageBase —
;  любой (кратный странице: если место занято, DLL сдвигается по
;  релокациям), точки входа может не быть
;  Вход: ESI -> образ, ECX = размер
;  Выход: CF = 0 — EBX -> Optional Header, EDI -> таблица секций,
;         EDX = число секций; CF = 1 — нельзя (pe_check_reason -> строка
;         с причиной, для сообщений и тестов; её ставит и exec_read_file,
;         когда возвращает E_NOEXEC)
;  Каждое поле, по которому загрузчик будет считать адреса, проверяется
;  на выход за файл и за образ, с учётом переполнения 32-битных сумм:
;  файл может быть каким угодно, и ядро не должно ни читать, ни писать
;  за его пределами.
; ----------------------------------------------------------------------------
%macro PE_FAIL_IF 2                     ; условие перехода, «причина»
        [section .rodata]
  %%reason: db %2, 0
        __?SECT?__
        j%-1    %%ok
        mov     dword [pe_check_reason], %%reason
        jmp     .fail
  %%ok:
%endmacro

pe_check:
        mov     byte [pe_check_dll_mode], 0
        jmp     pe_check_common
pe_check_dll:
        mov     byte [pe_check_dll_mode], 1
pe_check_common:
        push    eax
        push    ecx
        push    ebp
        mov     [pe_check_esp], esp     ; для выхода по ошибке из любой глубины
        mov     ebp, ecx                ; EBP = размер файла
        ; --- MZ ---
        cmp     ebp, MZ_HEADER_SIZE
        PE_FAIL_IF b, "file too small"
        cmp     word [esi], MZ_MAGIC
        PE_FAIL_IF ne, "no MZ signature"
..@pe_check.pe_sig:
        mov     ebx, [esi + MZ_LFANEW]  ; EBX = смещение PE
        mov     eax, ebp
        sub     eax, 4 + coff_header_size + PE_OPT_SIZE
        cmp     ebx, eax
        PE_FAIL_IF a, "e_lfanew out of file"
        cmp     dword [esi + ebx], PE_SIGNATURE
        PE_FAIL_IF ne, "no PE signature"
        lea     ebx, [esi + ebx + 4]    ; EBX -> COFF
        ; --- COFF ---
..@pe_check.coff:
        cmp     word [ebx + coff_header.machine], PE_MACHINE_I386
        PE_FAIL_IF ne, "not an i386 image"
        movzx   eax, word [ebx + coff_header.flags]
        test    eax, IMAGE_FILE_EXECUTABLE_IMAGE
        PE_FAIL_IF z, "not an executable image"
        test    eax, IMAGE_FILE_DLL
        setnz   cl                      ; CL = 1 — это DLL
..@pe_check.dll:
        cmp     cl, [pe_check_dll_mode]
        jne     .kind_bad
        cmp     word [ebx + coff_header.opt_size], PE_OPT_SIZE
        PE_FAIL_IF ne, "Optional Header is not PE32"
        movzx   edx, word [ebx + coff_header.sections]
        test    edx, edx
        PE_FAIL_IF z, "no sections"
        cmp     edx, PE_MAX_SECTIONS
        PE_FAIL_IF a, "too many sections"
        lea     edi, [ebx + coff_header_size + PE_OPT_SIZE] ; таблица секций
        add     ebx, coff_header_size   ; EBX -> Optional Header
        ; Таблица секций — в файле и в заголовках
..@pe_check.table:
        imul    eax, edx, pe_section_size
        add     eax, edi
        sub     eax, esi                ; конец таблицы — смещение в файле
        cmp     eax, ebp
        PE_FAIL_IF a, "section table out of file"
        cmp     eax, [ebx + pe_opt.headers_size]
        PE_FAIL_IF a, "section table out of headers"
        ; --- Optional Header ---
..@pe_check.opt:
        cmp     word [ebx + pe_opt.magic], PE_OPT_MAGIC
        PE_FAIL_IF ne, "not PE32"
        cmp     byte [pe_check_dll_mode], 0
        jne     .dll_base
        cmp     dword [ebx + pe_opt.image_base], PE_IMAGE_BASE
        PE_FAIL_IF ne, "ImageBase is not 0x40000000"
        jmp     .base_ok
.dll_base:
        test    dword [ebx + pe_opt.image_base], PE_SECTION_ALIGN - 1
        PE_FAIL_IF nz, "ImageBase not page aligned"
.base_ok:
        cmp     dword [ebx + pe_opt.section_align], PE_SECTION_ALIGN
        PE_FAIL_IF ne, "SectionAlignment is not 4096"
        mov     eax, [ebx + pe_opt.file_align]
        cmp     eax, 512
        PE_FAIL_IF b, "bad FileAlignment"
        cmp     eax, PE_SECTION_ALIGN
        PE_FAIL_IF a, "bad FileAlignment"
        lea     ecx, [eax - 1]
        test    eax, ecx
        PE_FAIL_IF nz, "bad FileAlignment"
        cmp     word [ebx + pe_opt.subsystem], PE_SUBSYSTEM_NATIVE
        PE_FAIL_IF ne, "subsystem is not NATIVE"
..@pe_check.sizes:
        mov     eax, [ebx + pe_opt.headers_size]
        cmp     eax, PE_SECTION_ALIGN
        PE_FAIL_IF a, "headers larger than a page"
        cmp     eax, ebp
        PE_FAIL_IF a, "headers out of file"
        mov     eax, [ebx + pe_opt.image_size]
        test    eax, PE_SECTION_ALIGN - 1
        PE_FAIL_IF nz, "SizeOfImage not page aligned"
        cmp     eax, PE_SECTION_ALIGN
        PE_FAIL_IF be, "SizeOfImage too small"
        cmp     eax, PE_MAX_IMAGE
        PE_FAIL_IF a, "image too large"
        ; Импорт и релокации (шаг 31) разбирает kernel/dll.inc.asm — с
        ; проверкой каждого RVA; здесь их не смотрим
        ; --- Секции: по возрастанию адресов, внутри образа и файла ---
        push    edx
        push    edi
        mov     ecx, PE_SECTION_ALIGN   ; ECX = конец предыдущей (RVA)
.section:
        mov     eax, [edi + pe_section.rva]
        test    eax, PE_SECTION_ALIGN - 1
        PE_FAIL_IF nz, "section not page aligned"
        cmp     eax, ecx
        PE_FAIL_IF b, "sections overlap or out of order"
        call    pe_section_vsize        ; EAX = размер в памяти
        cmp     eax, PE_MAX_IMAGE
        PE_FAIL_IF a, "section too large"
        add     eax, PE_SECTION_ALIGN - 1
        and     eax, ~(PE_SECTION_ALIGN - 1)
        add     eax, [edi + pe_section.rva] ; не переполнится: оба < 16 МиБ
        cmp     eax, [ebx + pe_opt.image_size]
        PE_FAIL_IF a, "section beyond SizeOfImage"
        mov     ecx, eax
        mov     eax, [edi + pe_section.raw_size]
        test    eax, eax
        jz      .no_raw
        cmp     eax, ebp
        PE_FAIL_IF a, "section data out of file"
        add     eax, [edi + pe_section.raw_ptr]
        PE_FAIL_IF c, "section data out of file"
        cmp     eax, ebp
        PE_FAIL_IF a, "section data out of file"
.no_raw:
        add     edi, pe_section_size
        dec     edx
        jnz     .section
        pop     edi
        pop     edx
        ; --- Точка входа — в исполняемой секции (у DLL её может не быть) ---
        push    edx
        push    edi
        mov     ecx, [ebx + pe_opt.entry]
        test    ecx, ecx
        jnz     .entry
        cmp     byte [pe_check_dll_mode], 0
        jne     .entry_ok
.entry:
        test    dword [edi + pe_section.flags], IMAGE_SCN_MEM_EXECUTE
        jz      .entry_next
        mov     eax, ecx
        sub     eax, [edi + pe_section.rva]
        jb      .entry_next
        push    eax
        call    pe_section_vsize
        cmp     [esp], eax
        pop     eax
        jb      .entry_ok
.entry_next:
        add     edi, pe_section_size
        dec     edx
        jnz     .entry
..@pe_check.no_entry:
        mov     dword [pe_check_reason], str_pe_entry
        jmp     .fail
.entry_ok:
        pop     edi
        pop     edx
        mov     dword [pe_check_reason], str_pe_ok
        pop     ebp
        pop     ecx
        pop     eax
        clc
        ret
.kind_bad:
        mov     dword [pe_check_reason], str_pe_dll
        cmp     byte [pe_check_dll_mode], 0
        je      .fail
        mov     dword [pe_check_reason], str_pe_not_dll
.fail:
        mov     esp, [pe_check_esp]     ; в цикле на стеке лишние слова
        pop     ebp
        pop     ecx
        pop     eax
        stc
        ret

; pe_section_vsize: EDI -> секция -> EAX = размер в памяти (VirtualSize,
; а если он 0 — SizeOfRawData, как считает и Windows)
pe_section_vsize:
        mov     eax, [edi + pe_section.virtual_size]
        test    eax, eax
        jnz     .done
        mov     eax, [edi + pe_section.raw_size]
.done:
        ret

; ============================================================================
;  Отображение образа
; ============================================================================

; ----------------------------------------------------------------------------
;  pe_map — заголовки и секции программы в адресное пространство процесса
;  Вход: EBP -> proc (каталог уже есть), ESI -> образ (проверен pe_check)
;  Выход: CF = 0 — EAX = адрес точки входа; proc.brk_start = proc.brk =
;         конец образа; CF = 1 — нет памяти (отображённое освободит
;         proc_free вместе с процессом)
;  pe_map_at — то же по любой базе (DLL, шаг 31): EDX = база; brk не
;  трогает; EAX = база + точка входа
;  Как у Windows: по ImageBase — заголовки (только чтение), секции — по
;  своим RVA. Права страниц — по флагам секции: MEM_WRITE — запись, иначе
;  только чтение. Исполнение запретить на 386 нельзя (бита NX нет).
;  Хвост секции за данными из файла (и вся .bss) — нули: кадры обнуляет
;  proc_map_page.
; ----------------------------------------------------------------------------
pe_map:
        push    edx
        mov     edx, PE_IMAGE_BASE
        call    pe_map_at
        pop     edx
        jc      .fail
        ; Куча — сразу за образом
        push    ecx
        mov     ecx, [esi + MZ_LFANEW]
        mov     ecx, [esi + ecx + 4 + coff_header_size + pe_opt.image_size]
        add     ecx, PE_IMAGE_BASE
        mov     [ebp + proc.brk_start], ecx
        mov     [ebp + proc.brk], ecx
        pop     ecx
        clc
.fail:
        ret

pe_map_at:
        pushad
        mov     [pe_map_base], edx
        mov     ecx, [esi + MZ_LFANEW]
        lea     ebx, [esi + ecx + 4 + coff_header_size] ; EBX -> Optional Header
        movzx   edx, word [ebx - coff_header_size + coff_header.sections]
        lea     edi, [ebx + PE_OPT_SIZE] ; EDI -> секции
        mov     [pe_map_opt], ebx
        ; --- Заголовки: страница по базе, только чтение ---
        push    edi
        mov     edi, [pe_map_base]
        mov     ecx, PG_USER
        call    proc_map_page           ; EAX = кадр
        pop     edi
        jc      .fail
        push    esi
        push    edi
        mov     edi, eax
        mov     ecx, [ebx + pe_opt.headers_size]
        rep     movsb
        pop     edi
        pop     esi
        ; --- Секции ---
.section:
        call    pe_section_vsize        ; EAX = размер в памяти
        test    eax, eax
        jz      .next                   ; пустая
        add     eax, PAGE_SIZE - 1
        shr     eax, PAGE_SHIFT
        mov     [pe_map_pages], eax
        ; Сколько байт брать из файла: min(в файле, в памяти)
        mov     eax, [edi + pe_section.raw_size]
        push    eax
        call    pe_section_vsize
        pop     ecx
        cmp     ecx, eax
        jbe     .raw
        mov     ecx, eax
.raw:
        mov     [pe_map_copy], ecx
        mov     eax, [edi + pe_section.raw_ptr]
        add     eax, esi
        mov     [pe_map_src], eax
        mov     eax, [edi + pe_section.rva]
        add     eax, [pe_map_base]
        mov     [pe_map_addr], eax
..@pe_map.rights:
        mov     ecx, PG_USER
        test    dword [edi + pe_section.flags], IMAGE_SCN_MEM_WRITE
        jz      .page
        or      ecx, PG_WRITE
.page:
        push    edi
        mov     edi, [pe_map_addr]
        call    proc_map_page           ; EAX = кадр (обнулён)
        pop     edi
        jc      .fail
        ; Скопировать часть данных секции, попадающую на эту страницу
        push    ecx
        push    esi
        push    edi
..@pe_map.tail:
        mov     ecx, [pe_map_copy]
        cmp     ecx, PAGE_SIZE
        jbe     .copy
        mov     ecx, PAGE_SIZE
.copy:
        sub     [pe_map_copy], ecx
        mov     esi, [pe_map_src]
        add     [pe_map_src], ecx
        mov     edi, eax
        rep     movsb
        pop     edi
        pop     esi
        pop     ecx
        add     dword [pe_map_addr], PAGE_SIZE
        dec     dword [pe_map_pages]
        jnz     .page
.next:
        add     edi, pe_section_size
        dec     edx
        jnz     .section
        ; --- Точка входа ---
        mov     ebx, [pe_map_opt]
        mov     eax, [ebx + pe_opt.entry]
        add     eax, [pe_map_base]
        mov     [esp + 28], eax         ; EAX в кадре PUSHAD
        popad
        clc
        ret
.fail:
        popad
        stc
        ret

        section .rodata
str_pe_ok       db 'ok', 0
str_pe_entry    db 'entry point not in an executable section', 0
str_pe_dll      db 'DLL', 0
str_pe_not_dll  db 'not a DLL', 0
str_exec_dir    db 'is a directory', 0
str_exec_empty  db 'empty file', 0
str_exec_big    db 'file larger than 1 MiB', 0

        section .bss
        alignb  4
pe_check_reason resd 1                  ; -> строка: почему pe_check отказал
pe_check_esp    resd 1
pe_map_opt      resd 1                  ; рабочие переменные pe_map
pe_map_pages    resd 1                  ; (не спит — общие переменные
pe_map_copy     resd 1                  ; безопасны)
pe_map_src      resd 1
pe_map_addr     resd 1
pe_map_base     resd 1                  ; база образа (шаг 31: и DLL)
pe_check_dll_mode resb 1                ; 1 — pe_check_dll
exec_path       resb EXEC_PATH_MAX      ; варианты пути (под fs_lock)

        section .text
