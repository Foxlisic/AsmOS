; ============================================================================
;  AsmOS
;  kernel/fatw.inc.asm — файловая система FAT16: запись
;
;  Создание и удаление файлов и каталогов, запись в файл, усечение.
;
;  Каждая операция доводится до диска целиком, прежде чем вернуться:
;  изменённые секторы FAT (обе копии), записи каталога и данные. Кэша
;  отложенной записи нет — после возврата из любой подпрограммы диск
;  согласован, и выключение питания между операциями ничего не портит.
;
;  Порядок записи внутри операции выбран так, чтобы сбой посередине
;  оставлял в худшем случае «потерянные» кластеры (заняты в FAT, но
;  ни одному файлу не принадлежат), но никогда — запись каталога,
;  указывающую на чужие или свободные кластеры:
;    создание каталога: кластер и FAT — сначала, запись в родителе — потом;
;    удаление:          запись каталога — сначала, освобождение FAT — потом;
;    запись в файл:     данные и FAT — сначала, размер в записи — потом.
;  Потерянные кластеры находит fs_check (kernel/fsck.inc.asm).
;
;  Несколько дескрипторов одного файла или каталога: после изменения
;  остальные дескрипторы получают новый размер, а у открытых каталогов
;  перестраивается указатель — все видят одно и то же.
; ============================================================================

; Допустимые символы короткого имени, кроме букв и цифр
SHORT_SPECIALS_LEN equ 16

        section .text

; ============================================================================
;  Секторы и таблица FAT
; ============================================================================

; ----------------------------------------------------------------------------
;  fs_write_sectors — записать секторы и сбросить их копии в буферах
;  Вход: EAX = LBA, ECX = секторов, ESI -> данные, EBX -> дескриптор,
;        чей буфер не трогать (или 0)
;  Выход: CF = 1 — ошибка диска (EAX = FS_E_IO)
; ----------------------------------------------------------------------------
fs_write_sectors:
        push    edx
        push    eax
        mov     edx, [fs_disk]
        call    ata_write_sync
        pop     eax
        pop     edx
        jc      .error
        call    fs_invalidate
        clc
        ret
.error:
        mov     eax, FS_E_IO
        stc
        ret

; fs_invalidate: EAX = LBA, ECX = секторов, EBX -> дескриптор-исключение.
; У остальных открытых дескрипторов буфер с сектором из этого диапазона
; становится недействительным: на диске теперь другое
fs_invalidate:
        pushad
        mov     edx, eax
        add     ecx, eax                ; EDX..ECX — диапазон
        xor     esi, esi
.handle:
        mov     edi, [fs_handles + esi * 4]
        test    edi, edi
        jz      .next
        cmp     edi, ebx
        je      .next
        mov     eax, [edi + fsh.buf_lba]
        cmp     eax, edx
        jb      .next
        cmp     eax, ecx
        jae     .next
        mov     dword [edi + fsh.buf_lba], FS_NO_SECTOR
.next:
        inc     esi
        cmp     esi, FS_HANDLES
        jb      .handle
        popad
        ret

; ----------------------------------------------------------------------------
;  fs_buf_flush — записать буфер сектора дескриптора, если он изменён
;  Вход: EBX -> fsh. Выход: CF = 1 — ошибка диска
;  Сохраняет все регистры.
; ----------------------------------------------------------------------------
fs_buf_flush:
        cmp     dword [ebx + fsh.buf_dirty], 0
        je      .clean
        push    eax
        push    ecx
        push    esi
        mov     eax, [ebx + fsh.buf_lba]
        mov     ecx, 1
        lea     esi, [ebx + fsh.buf]
        call    fs_write_sectors
        pop     esi
        pop     ecx
        pop     eax
        jc      .error
        mov     dword [ebx + fsh.buf_dirty], 0
.clean:
        clc
        ret
.error:
        stc
        ret

; ----------------------------------------------------------------------------
;  fat_set — элемент FAT в памяти
;  Вход: EAX = кластер, EDX = значение
;  Сектор FAT с этим элементом отмечается в fs_fat_dirty: его запишет
;  fat_flush (во все копии).
; ----------------------------------------------------------------------------
fat_set:
        push    esi
        push    eax
        mov     esi, [fs_fat]
        mov     [esi + eax * 2], dx
        shr     eax, 8                  ; 256 элементов в секторе
        bts     [fs_fat_dirty], eax
        pop     eax
        pop     esi
        ret

; ----------------------------------------------------------------------------
;  fat_flush — изменённые секторы FAT — на диск, во все копии
;  Выход: CF = 1 — ошибка диска (EAX = FS_E_IO)
;  Подряд идущие изменённые секторы пишутся одним запросом.
; ----------------------------------------------------------------------------
fat_flush:
        pushad
        xor     edi, edi                ; сектор FAT
.scan:
        cmp     edi, [fs_fat_sectors]
        jae     .done
        bt      [fs_fat_dirty], edi
        jc      .run
        inc     edi
        jmp     .scan
.run:
        mov     ebp, edi                ; начало участка
.extend:
        btr     [fs_fat_dirty], edi
        inc     edi
        cmp     edi, [fs_fat_sectors]
        jae     .write
        bt      [fs_fat_dirty], edi
        jc      .extend
.write:
        mov     ecx, edi
        sub     ecx, ebp                ; секторов в участке
        mov     esi, ebp
        shl     esi, 9
        add     esi, [fs_fat]           ; данные — копия FAT в памяти
        mov     eax, [fs_fat_lba]
        add     eax, ebp
        xor     edx, edx                ; номер копии
.copy:
        xor     ebx, ebx
        push    eax
        call    fs_write_sectors
        pop     eax
        jc      .error
        add     eax, [fs_fat_sectors]   ; та же часть следующей копии
        inc     edx
        cmp     edx, [fs_num_fats]
        jb      .copy
        jmp     .scan
.done:
        popad
        clc
        ret
.error:
        popad
        mov     eax, FS_E_IO
        stc
        ret

; ----------------------------------------------------------------------------
;  fat_alloc — занять свободный кластер
;  Выход: CF = 0 — EAX = кластер (в FAT уже «конец цепочки»);
;         CF = 1 — EAX = FS_E_DISKFULL
;  Свободный элемент FAT — слово 0000h. Ищет его REPNE SCASW: процессор
;  сам сравнивает слова с AX = 0 — тот же приём, что REPE SCASD в PMM.
;  Начинает с подсказки fs_alloc_hint (за последним выделенным), затем —
;  с начала таблицы.
; ----------------------------------------------------------------------------
fat_alloc:
        push    ecx
        push    edx
        push    edi
        mov     edx, [fs_clusters]
        add     edx, FAT16_FIRST_DATA   ; EDX = за последним кластером
        mov     eax, [fs_alloc_hint]
        cmp     eax, FAT16_FIRST_DATA
        jb      .from_start
        cmp     eax, edx
        jb      .search
.from_start:
        mov     eax, FAT16_FIRST_DATA
.search:
        mov     ecx, edx
        sub     ecx, eax                ; от подсказки до конца
        call    .scan
..@fat_alloc.found_check:
        jnc     .found
        mov     ecx, eax                ; от начала до подсказки
        sub     ecx, FAT16_FIRST_DATA
        mov     eax, FAT16_FIRST_DATA
        call    .scan
        jnc     .found
        mov     eax, FS_E_DISKFULL
        pop     edi
        pop     edx
        pop     ecx
        stc
        ret
.found:                                 ; EAX = кластер
        lea     ecx, [eax + 1]
        mov     [fs_alloc_hint], ecx
        mov     edx, 0xFFFF             ; конец цепочки
        call    fat_set
        pop     edi
        pop     edx
        pop     ecx
        clc
        ret
; .scan: EAX = с какого кластера, ECX = сколько.
; CF = 0 — EAX = свободный кластер; CF = 1 — нет (EAX не изменён)
.scan:
        jecxz   .none
        push    eax
        mov     edi, [fs_fat]
        lea     edi, [edi + eax * 2]
        xor     eax, eax
        repne   scasw
        pop     eax
        jne     .none
        sub     edi, 2                  ; EDI проскочил найденное слово
        sub     edi, [fs_fat]
        shr     edi, 1
        mov     eax, edi
        clc
        ret
.none:
        stc
        ret

; ----------------------------------------------------------------------------
;  fat_free_chain — освободить цепочку
;  Вход: EAX = первый кластер (не кластер данных — ничего не делает)
; ----------------------------------------------------------------------------
fat_free_chain:
        pushad
        mov     ecx, [fs_clusters]      ; защита от зацикленной цепочки
.next:
        call    fat_valid
        jc      .done
        mov     esi, [fs_fat]
        movzx   ebx, word [esi + eax * 2] ; следующий
        xor     edx, edx
        call    fat_set                 ; свободен
        cmp     eax, [fs_alloc_hint]
        jae     .hint_ok
        mov     [fs_alloc_hint], eax    ; свободное есть раньше
.hint_ok:
        cmp     ebx, FAT16_EOC
        jae     .done
        mov     eax, ebx
        loop    .next
.done:
        popad
        ret

; fs_zero_cluster: EAX = кластер — заполнить нулями на диске.
; CF = 1 — EAX = код
fs_zero_cluster:
        push    ebx
        push    ecx
        push    esi
        push    eax
        mov     ecx, [fs_cluster_bytes]
        call    kzalloc
        jc      .nomem
        mov     esi, eax
        pop     eax
        push    eax
        call    cluster_lba
        mov     ecx, [fs_spc]
        xor     ebx, ebx
        call    fs_write_sectors
        pushfd
        push    eax
        mov     eax, esi
        call    kfree
        pop     eax
        popfd
        jc      .fail
        pop     eax
        pop     esi
        pop     ecx
        pop     ebx
        clc
        ret
.nomem:
        mov     eax, FS_E_NOMEM
.fail:
        add     esp, 4
        pop     esi
        pop     ecx
        pop     ebx
        stc
        ret

; ============================================================================
;  Имена
; ============================================================================

; ----------------------------------------------------------------------------
;  fs_make_names — короткое и длинное имя для нового элемента
;  Вход: ESI -> имя (ASCIIZ), EBX -> fsh каталога-родителя
;  Выход: fs_new_short (11 байт), fs_new_ntres, fs_new_long / fs_new_len,
;         fs_new_lfn — записей длинного имени (0 — не нужно);
;         CF = 1 — EAX = FS_E_BADNAME
;
;  Три случая, как в Windows:
;    HELLO.TXT  — годится как 8.3 заглавными: только короткая запись;
;    readme.md  — 8.3, но строчными: короткая запись заглавными и флаги
;                 строчных букв (байт 12), длинного имени нет;
;    всё прочее — длинное имя и короткое «ОСНОВА~N.РАС», N — первое
;                 свободное в каталоге.
; ----------------------------------------------------------------------------
fs_make_names:
        pushad
        ; --- Проверка и длина ---
        xor     ecx, ecx
.check:
        mov     al, [esi + ecx]
        test    al, al
        jz      .checked
        cmp     al, ' '
        jb      .bad
        push    edi
        push    ecx
        mov     edi, lfn_forbidden
        mov     ecx, lfn_forbidden_len
        repne   scasb                   ; \ / : * ? " < > |
        pop     ecx
        pop     edi
        je      .bad
        inc     ecx
        cmp     ecx, 255
        ja      .bad
        jmp     .check
.checked:
        test    ecx, ecx
        jz      .bad
        mov     [fs_new_len], ecx
        mov     al, [esi + ecx - 1]     ; точка или пробел в конце —
        cmp     al, '.'                 ; Windows такие имена обрезает,
        je      .bad                    ; мы просто не принимаем
        cmp     al, ' '
        je      .bad
        push    esi                     ; длинное имя — как есть
        mov     edi, fs_new_long
        rep     movsb
        mov     byte [edi], 0
        pop     esi

        ; --- Можно ли обойтись коротким именем? ---
..@fs_make_names.try83:
        call    fs_try_83
        jnc     .done                   ; да: fs_new_lfn = 0
        ; --- Нет: длинное имя и ОСНОВА~N ---
..@fs_make_names.lfn_count:
        mov     eax, [fs_new_len]
        add     eax, 12
        mov     ecx, 13
        xor     edx, edx
        div     ecx
        mov     [fs_new_lfn], eax       ; записей по 13 символов
        mov     byte [fs_new_ntres], 0
..@fs_make_names.basis:
        call    fs_make_basis
..@fs_make_names.tail:
        call    fs_unique_tail
        jc      .bad
.done:
        popad
        clc
        ret
.bad:
        popad
        mov     eax, FS_E_BADNAME
        stc
        ret

; fs_try_83: ESI -> имя. CF = 0 — имя годится как 8.3 (fs_new_short,
; fs_new_ntres заполнены, fs_new_lfn = 0); CF = 1 — нужно длинное имя
fs_try_83:
        pushad
        mov     edi, fs_new_short
        mov     ecx, DIR_NAME_LEN
        mov     al, ' '
        rep     stosb
        mov     dword [fs_new_lfn], 0
        mov     byte [fs_new_ntres], 0
        ; «.» и «..» — не имена
        cmp     byte [esi], '.'
        je      .no
        ; Основа: до точки, 1..8 символов
        mov     edi, fs_new_short
        mov     edx, 8                  ; длина поля
        mov     bl, NTRES_LOWER_BASE
        call    .part
        jc      .no
        mov     al, [esi]
        test    al, al
        jz      .yes                    ; расширения нет
        cmp     al, '.'
        jne     .no
        inc     esi
        cmp     byte [esi], 0
        je      .no
        mov     edi, fs_new_short + 8
        mov     edx, 3
        mov     bl, NTRES_LOWER_EXT
        call    .part
        jc      .no
        cmp     byte [esi], 0           ; вторая точка и т. п.
        jne     .no
.yes:
        popad
        clc
        ret
.no:
        popad
        stc
        ret
; .part: ESI -> часть имени, EDI -> поле, EDX = длина поля, BL = флаг
; строчных. Копирует заглавными до '.' или конца; CF = 1 — не годится
; (длиннее поля, пусто, недопустимый символ или смешанный регистр)
.part:
        xor     ecx, ecx                ; символов
        xor     bh, bh                  ; бит 0 — были строчные, бит 1 — заглавные
.char:
        mov     al, [esi]
        test    al, al
        jz      .part_end
        cmp     al, '.'
        je      .part_end
        cmp     ecx, edx
        jae     .part_bad
        call    fs_short_char           ; допустим в 8.3?
        jc      .part_bad
        cmp     al, 'a'
        jb      .not_lower
        cmp     al, 'z'
        ja      .not_lower
        or      bh, 1
        and     al, ~0x20
        jmp     .store
.not_lower:
        cmp     al, 'A'
        jb      .store
        cmp     al, 'Z'
        ja      .store
        or      bh, 2
.store:
        mov     [edi + ecx], al
        inc     ecx
        inc     esi
        jmp     .char
.part_end:
        jecxz   .part_bad
        cmp     bh, 3
        je      .part_bad               ; ReadMe — смешанный регистр
        test    bh, 1
        jz      .part_ok
        or      [fs_new_ntres], bl      ; строчными
.part_ok:
        clc
        ret
.part_bad:
        stc
        ret

; fs_short_char: AL — допустим ли в коротком имени (без точки и пробела)
; CF = 1 — нет. Буквы, цифры, ! # $ % & ' ( ) - @ ^ _ ` { } ~ и >= 80h
fs_short_char:
        cmp     al, 0x80
        jae     .ok
        cmp     al, '0'
        jb      .special
        cmp     al, '9'
        jbe     .ok
        cmp     al, 'A'
        jb      .special
        cmp     al, 'Z'
        jbe     .ok
        cmp     al, 'a'
        jb      .special
        cmp     al, 'z'
        jbe     .ok
.special:
        push    ecx
        push    edi
        mov     edi, short_specials
        mov     ecx, SHORT_SPECIALS_LEN
        repne   scasb
        pop     edi
        pop     ecx
        jne     .bad
.ok:
        clc
        ret
.bad:
        stc
        ret

; fs_make_basis: из fs_new_long — основа (до 6 символов) и расширение
; (до 3 символов после последней точки) для «ОСНОВА~N.РАС» в
; fs_new_short; длина основы — в fs_basis_len. Заглавными, без пробелов
; и точек, недопустимые символы -> '_'
fs_make_basis:
        pushad
        mov     edi, fs_new_short
        mov     ecx, DIR_NAME_LEN
        mov     al, ' '
        rep     stosb
        ; Последняя точка (не первая буква) — начало расширения
        mov     esi, fs_new_long
        mov     ebx, [fs_new_len]
        lea     edx, [esi + ebx]        ; EDX -> конец основы
.find_dot:
        dec     ebx
        jz      .no_ext
        cmp     byte [esi + ebx], '.'
        jne     .find_dot
        lea     edx, [esi + ebx]
        ; Расширение
        lea     esi, [esi + ebx + 1]
        mov     edi, fs_new_short + 8
        mov     ecx, 3
        call    .copy
.no_ext:
        mov     esi, fs_new_long
        mov     edi, fs_new_short
        mov     ecx, 6
        call    .copy                   ; ESI до EDX
        mov     eax, 6
        sub     eax, ecx
        jnz     .have_basis
        mov     byte [fs_new_short], '_' ; одни пробелы и точки
        inc     eax
.have_basis:
        mov     [fs_basis_len], eax
        popad
        ret
; .copy: ESI -> откуда (до EDX или 0), EDI -> куда, ECX = максимум.
; Выход: ECX = сколько места осталось
.copy:
        mov     al, [esi]
        test    al, al
        jz      .copy_done
        cmp     esi, edx
        je      .copy_done
        inc     esi
        cmp     al, ' '
        je      .copy
        cmp     al, '.'
        je      .copy
        call    fs_upper
        call    fs_short_char
        jnc     .copy_ok
        mov     al, '_'
.copy_ok:
        stosb
        loop    .copy
.copy_done:
        ret

; fs_unique_tail: к основе в fs_new_short приписать «~N» (N = 1, 2, ...)
; так, чтобы такого короткого имени в каталоге EBX ещё не было.
; CF = 1 — не нашлось (N > 999999)
fs_unique_tail:
        pushad
        mov     ebp, 1                  ; N
.try:
        ; «~N» в десятичном виде — в fs_tail, справа налево
        mov     eax, ebp
        mov     edi, fs_tail + 7
        mov     ecx, 10
.digit:
        xor     edx, edx
        div     ecx
        add     dl, '0'
        mov     [edi], dl
        dec     edi
        test    eax, eax
        jnz     .digit
        mov     byte [edi], '~'         ; EDI -> «~N»
        mov     ecx, fs_tail + 8
        sub     ecx, edi                ; длина «~N»
        ; Основа укорачивается, чтобы «~N» поместилось в 8 символов
        mov     eax, 8
        sub     eax, ecx
        cmp     eax, [fs_basis_len]
        jbe     .place
        mov     eax, [fs_basis_len]
.place:
        push    edi
        mov     esi, edi
        lea     edi, [fs_new_short + eax]
        rep     movsb
        mov     ecx, fs_new_short + 8   ; остаток основы — пробелы
        sub     ecx, edi
        mov     al, ' '
        rep     stosb
        pop     edi
        call    fs_short_exists
        jnc     .free
        inc     ebp
        cmp     ebp, 999999
        jbe     .try
        popad
        stc
        ret
.free:
        popad
        clc
        ret

; fs_short_exists: есть ли в каталоге EBX короткое имя fs_new_short?
; CF = 1 — есть
fs_short_exists:
        pushad
        xor     edx, edx
.next:
        cmp     edx, [ebx + fsh.count]
        jae     .no
        mov     esi, [ebx + fsh.index]
        mov     eax, [esi + edx * 8]
        call    fs_raw
        jc      .skip
        mov     edi, fs_new_short
        mov     ecx, DIR_NAME_LEN
        repe    cmpsb
        je      .yes
.skip:
        inc     edx
        jmp     .next
.no:
        popad
        clc
        ret
.yes:
        popad
        stc
        ret

; ============================================================================
;  Записи каталога
; ============================================================================

; ----------------------------------------------------------------------------
;  fs_find_free — найти место под ECX записей подряд в каталоге EBX
;  Выход: CF = 0 — EAX = номер первой; CF = 1 — EAX = код
;  Свободная запись — первый байт 00h (конец каталога: дальше всё
;  свободно) или E5h (удалена). Подкаталогу не хватило места — к его
;  цепочке добавляется обнулённый кластер. Корень — фиксированного
;  размера: FS_E_DIRFULL.
; ----------------------------------------------------------------------------
fs_find_free:
        push    ecx
        push    edx
        push    esi
        push    edi
        mov     edi, ecx                ; EDI = нужно записей
        xor     ecx, ecx                ; номер записи
        xor     edx, edx                ; длина текущего свободного участка
.entry:
        mov     eax, ecx
        call    fs_raw
        jnc     .have
..@fs_find_free.ended:
        cmp     eax, FS_E_RANGE
        jne     .fail
..@fs_find_free.root:
        cmp     dword [ebx + fsh.first_cluster], 0
        je      .dirfull
        call    fs_grow_dir             ; ещё кластер в цепочку
        jc      .fail
        jmp     .entry
.have:
        mov     al, [esi]
        cmp     al, DIR_END_MARK
        je      .free
        cmp     al, DIR_DELETED_MARK
        je      .free
        xor     edx, edx                ; занята — участок прервался
        jmp     .next
.free:
        inc     edx
        cmp     edx, edi
        jae     .found
.next:
        inc     ecx
        jmp     .entry
.found:
        mov     eax, ecx
        sub     eax, edx
        inc     eax                     ; начало участка
        pop     edi
        pop     esi
        pop     edx
        pop     ecx
        clc
        ret
.dirfull:
        mov     eax, FS_E_DIRFULL
.fail:
        pop     edi
        pop     esi
        pop     edx
        pop     ecx
        stc
        ret

; fs_grow_dir: EBX -> подкаталог — добавить к цепочке обнулённый кластер.
; Сначала кластер обнуляется на диске, потом связывается в FAT.
; CF = 1 — EAX = код
fs_grow_dir:
        push    edx
        push    esi
        call    fat_alloc
        jc      .fail
        mov     esi, eax                ; новый
..@fs_grow_dir.zero:
        call    fs_zero_cluster
        jc      .undo
        ; Последний кластер цепочки
        mov     eax, [ebx + fsh.first_cluster]
.walk:
        mov     edx, eax
        call    fat_next
        jnc     .walk
        mov     eax, edx
        mov     edx, esi
        call    fat_set                 ; последний -> новый
        call    fat_flush
        pop     esi
        pop     edx
        ret
.undo:
        push    eax
        mov     eax, esi
        xor     edx, edx
        call    fat_set
        pop     eax
.fail:
        pop     esi
        pop     edx
        stc
        ret

; ----------------------------------------------------------------------------
;  fs_put_entry — записать новый элемент в каталог EBX
;  Вход: EAX = номер первой свободной записи (fs_find_free),
;        fs_new_* — имена, fs_new_attr, fs_new_cluster, fs_new_size
;  Выход: EAX = номер короткой записи; CF = 1 — EAX = код
;  Записи длинного имени — в обратном порядке, потом короткая. Даты
;  создания, изменения и обращения — текущие (RTC).
; ----------------------------------------------------------------------------
fs_put_entry:
        pushad
        mov     ebp, eax                ; EBP = номер записи
        call    fs_short_checksum_new   ; AL = сумма
        mov     [fs_new_sum], al
        ; --- Записи длинного имени: j = 0..n-1, номер части n - j ---
        xor     edi, edi                ; j
.lfn:
        cmp     edi, [fs_new_lfn]
        jae     .short
        lea     eax, [ebp + edi]
        call    fs_raw
        jc      .fail
        mov     edx, [fs_new_lfn]
        sub     edx, edi                ; номер части
        mov     al, dl
        test    edi, edi
        jnz     .ord
        or      al, LFN_LAST            ; первая физически — последняя часть
.ord:
        mov     [esi], al
        mov     byte [esi + DIR_ATTR], ATTR_LFN
        mov     byte [esi + 12], 0      ; тип
        mov     al, [fs_new_sum]
        mov     [esi + LFN_CHECKSUM], al
        mov     word [esi + DIR_FIRST_CLUSTER], 0
        dec     edx
        imul    edx, edx, 13            ; первый символ части
        xor     ecx, ecx
.char:
        push    edi
        movzx   edi, byte [lfn_offsets + ecx] ; смещение символа в записи
        mov     eax, 0xFFFF             ; после конца — заполнитель
        cmp     edx, [fs_new_len]
        ja      .put
        mov     eax, 0                  ; ровно на конце — 0000h
        je      .put
        movzx   eax, byte [fs_new_long + edx] ; символ: байт -> UCS-2
.put:
        mov     [esi + edi], ax
        pop     edi
.char_next:
        inc     edx
        inc     ecx
        cmp     ecx, 13
        jb      .char
        mov     dword [ebx + fsh.buf_dirty], 1
        inc     edi
        jmp     .lfn
.short:
        ; --- Короткая запись ---
        lea     eax, [ebp + edi]
        mov     [esp + 28], eax         ; результат: номер короткой записи
        call    fs_raw
        jc      .fail
        push    esi
        mov     edi, esi
        mov     esi, fs_new_short
        mov     ecx, DIR_NAME_LEN
        rep     movsb
        pop     esi
        mov     al, [fs_new_attr]
        mov     [esi + DIR_ATTR], al
        mov     al, [fs_new_ntres]
        mov     [esi + DIR_NTRES], al
        call    rtc_fat_datetime        ; AX = дата, DX = время
        mov     [esi + DIR_CDATE], ax
        mov     [esi + DIR_CTIME], dx
        mov     [esi + DIR_MDATE], ax
        mov     [esi + DIR_MTIME], dx
        mov     [esi + DIR_ADATE], ax
        ; Секунды в FAT — по 2; нечётную секунду хранит ctenth (+100)
        mov     al, [rtc_now_second]
        and     al, 1
        mov     ah, 100
        mul     ah
        mov     [esi + DIR_CTIME_TENTH], al
        mov     word [esi + 20], 0      ; старшие биты кластера (FAT32)
        mov     eax, [fs_new_cluster]
        mov     [esi + DIR_FIRST_CLUSTER], ax
        mov     eax, [fs_new_size]
        mov     [esi + DIR_FILE_SIZE], eax
        mov     dword [ebx + fsh.buf_dirty], 1
..@fs_put_entry.flush:
        call    fs_buf_flush
        jc      .io
        popad
        clc
        ret
.io:
        mov     eax, FS_E_IO
.fail:
        mov     [esp + 28], eax
        popad
        stc
        ret

; fs_short_checksum_new: AL = контрольная сумма fs_new_short
fs_short_checksum_new:
        push    esi
        mov     esi, fs_new_short
        call    fs_short_checksum
        pop     esi
        ret

; ============================================================================
;  Согласование открытых дескрипторов
; ============================================================================

; fs_refresh_dirs: EAX = первый кластер каталога (0 — корень).
; У всех открытых дескрипторов этого каталога перестроить указатель:
; элементы добавились или исчезли. Курсор остаётся на той же позиции
; (или на последней, если элементов стало меньше).
fs_refresh_dirs:
        pushad
        mov     edx, eax
        xor     esi, esi
.handle:
        mov     ebx, [fs_handles + esi * 4]
        test    ebx, ebx
        jz      .next
        cmp     byte [ebx + fsh.type], FS_TYPE_DIR
        jne     .next
        cmp     [ebx + fsh.first_cluster], edx
        jne     .next
        mov     edi, [ebx + fsh.cursor]
        mov     eax, [ebx + fsh.index]
        call    kfree
        mov     dword [ebx + fsh.index], 0
        mov     dword [ebx + fsh.clus], 0
        call    fs_build_index          ; курсор = 0
        jc      .next
        mov     eax, [ebx + fsh.count]
        test    eax, eax
        jz      .next
        dec     eax
        cmp     edi, eax
        jbe     .cursor
        mov     edi, eax
.cursor:
        mov     [ebx + fsh.cursor], edi
.next:
        inc     esi
        cmp     esi, FS_HANDLES
        jb      .handle
        popad
        ret

; fs_sync_handles: EBX -> дескриптор файла, который изменили. Остальные
; дескрипторы того же файла (та же запись каталога) получают размер,
; первый кластер, даты и атрибуты; их кэш цепочки сбрасывается
fs_sync_handles:
        pushad
        xor     esi, esi
.handle:
        mov     edi, [fs_handles + esi * 4]
        test    edi, edi
        jz      .next
        cmp     edi, ebx
        je      .next
        cmp     byte [edi + fsh.type], FS_TYPE_FILE
        jne     .next
        mov     eax, [ebx + fsh.dir_cluster]
        cmp     [edi + fsh.dir_cluster], eax
        jne     .next
        mov     eax, [ebx + fsh.dir_index]
        cmp     [edi + fsh.dir_index], eax
        jne     .next
        mov     eax, [ebx + fsh.size]
        mov     [edi + fsh.size], eax
        mov     eax, [ebx + fsh.first_cluster]
        mov     [edi + fsh.first_cluster], eax
        mov     al, [ebx + fsh.attr]
        mov     [edi + fsh.attr], al
        mov     ax, [ebx + fsh.mdate]
        mov     [edi + fsh.mdate], ax
        mov     ax, [ebx + fsh.mtime]
        mov     [edi + fsh.mtime], ax
        mov     ax, [ebx + fsh.adate]
        mov     [edi + fsh.adate], ax
        mov     dword [edi + fsh.clus], 0
        mov     eax, [edi + fsh.size]   ; позиция не дальше нового конца
        cmp     [edi + fsh.pos], eax
        jbe     .next
        mov     [edi + fsh.pos], eax
.next:
        inc     esi
        cmp     esi, FS_HANDLES
        jb      .handle
        popad
        ret

; ----------------------------------------------------------------------------
;  fs_update_entry — записать в запись каталога размер, первый кластер,
;  атрибуты и даты из дескриптора файла EBX
;  Выход: CF = 1 — EAX = код
;  Запись читается через временный дескриптор каталога fs_dirh.
; ----------------------------------------------------------------------------
fs_update_entry:
        pushad
        mov     edi, fs_dirh
        mov     eax, [ebx + fsh.dir_cluster]
        mov     [edi + fsh.first_cluster], eax
        mov     dword [edi + fsh.clus], 0
        mov     dword [edi + fsh.buf_lba], FS_NO_SECTOR
        mov     dword [edi + fsh.buf_dirty], 0
        mov     ecx, ebx                ; ECX -> файл
        mov     ebx, edi
        mov     eax, [ecx + fsh.dir_index]
        call    fs_raw
        jc      .fail
        mov     al, [ecx + fsh.attr]
        mov     [esi + DIR_ATTR], al
        mov     eax, [ecx + fsh.first_cluster]
        mov     [esi + DIR_FIRST_CLUSTER], ax
        mov     eax, [ecx + fsh.size]
        mov     [esi + DIR_FILE_SIZE], eax
        mov     ax, [ecx + fsh.mdate]
        mov     [esi + DIR_MDATE], ax
        mov     ax, [ecx + fsh.mtime]
        mov     [esi + DIR_MTIME], ax
        mov     ax, [ecx + fsh.adate]
        mov     [esi + DIR_ADATE], ax
        mov     dword [ebx + fsh.buf_dirty], 1
        call    fs_buf_flush
        jc      .io
        popad
        clc
        ret
.io:
        mov     eax, FS_E_IO
.fail:
        mov     [esp + 28], eax
        popad
        stc
        ret

; fs_touch: EBX -> файл — дата изменения и обращения = сейчас, бит «архив»
; (файл изменён после последнего архивирования — так его понимают
; программы резервного копирования)
fs_touch:
        push    eax
        push    edx
        call    rtc_fat_datetime
        mov     [ebx + fsh.mdate], ax
        mov     [ebx + fsh.mtime], dx
        mov     [ebx + fsh.adate], ax
        or      byte [ebx + fsh.attr], ATTR_ARCHIVE
        pop     edx
        pop     eax
        ret

; ============================================================================
;  Создание
; ============================================================================

; ----------------------------------------------------------------------------
;  fs_open_parent — открыть каталог, в котором лежит последний компонент
;  Вход: ESI -> путь, EAX = каталог-основа (0 — корень)
;  Выход: CF = 0 — EAX = FILE_ID каталога, ESI -> последний компонент
;         (в исходной строке); CF = 1 — EAX = код
;  «/a/b/c» -> каталог «/a/b» и «c»; «c» -> основа и «c».
; ----------------------------------------------------------------------------
fs_open_parent:
        push    ecx
        push    edx
        push    edi
        mov     edx, eax                ; основа
        ; «/hd0» целиком — корень диска, а не имя «hd0» в корне: ни создать,
        ; ни удалить. «/hdN» — нет диска. Префикс в остальных путях
        ; отбросит fs_open, открывая родителя
        push    esi
        call    fs_device_prefix
        mov     edi, esi
        pop     esi
        jc      .fail
        cmp     edi, fs_root_path
        jne     .no_device
        mov     eax, FS_E_DENIED
        jmp     .fail
.no_device:
        ; Длина и последний разделитель
        xor     ecx, ecx
        or      edi, -1                 ; позиция последнего разделителя
.scan:
        mov     al, [esi + ecx]
        test    al, al
        jz      .scanned
        cmp     al, '/'
        je      .sep
        cmp     al, ''
        jne     .char
.sep:
        mov     edi, ecx
.char:
        inc     ecx
        cmp     ecx, FS_PATH_MAX
        jae     .badname
        jmp     .scan
.scanned:
..@fs_open_parent.nonempty:
        test    ecx, ecx
        jz      .badname
        lea     eax, [ecx - 1]
        cmp     edi, eax
        je      .badname                ; путь кончается разделителем
        cmp     edi, -1
        jne     .prefix
        ; Разделителей нет: родитель — основа
        mov     eax, edx
        test    eax, eax
        jz      .root
        call    fs_reopen
        jmp     .opened
.root:
        call    fs_open_root
        jmp     .opened
.prefix:
        ; Путь до последнего разделителя — в fs_path_buf («/x» -> «/»)
        push    esi
        mov     ecx, edi
        test    ecx, ecx
        jnz     .copy
        inc     ecx                     ; оставить ведущий «/»
.copy:
        push    edi
        mov     edi, fs_path_buf
        rep     movsb
        mov     byte [edi], 0
        pop     edi
        pop     esi
        push    esi
        mov     esi, fs_path_buf
        mov     eax, edx
        call    fs_open
        pop     esi
        lea     esi, [esi + edi + 1]    ; последний компонент
.opened:
        jc      .fail
        ; Это должен быть каталог
        push    ebx
        push    eax
        call    fs_get
        cmp     byte [ebx + fsh.type], FS_TYPE_DIR
        pop     eax
        pop     ebx
        je      .done
        call    fs_close
        mov     eax, FS_E_NOTDIR
        jmp     .fail
.done:
        pop     edi
        pop     edx
        pop     ecx
        clc
        ret
.badname:
        mov     eax, FS_E_BADNAME
.fail:
        pop     edi
        pop     edx
        pop     ecx
        stc
        ret

; fs_new_entry: общая часть fs_create и fs_mkdir.
; Вход: EBX -> родитель, ESI -> имя, fs_new_attr / cluster / size
; Выход: CF = 1 — EAX = код. Имя не должно существовать.
fs_new_entry:
        push    ecx
..@fs_new_entry.unique:
        call    fs_dir_find_h
        jnc     .exists
        call    fs_make_names
        jc      .fail
        mov     ecx, [fs_new_lfn]
        inc     ecx                     ; + короткая запись
        call    fs_find_free
        jc      .fail
        call    fat_flush               ; если каталог вырос
        jc      .fail
        call    fs_put_entry
        jc      .fail
..@fs_new_entry.refresh:
        push    eax
        mov     eax, [ebx + fsh.first_cluster]
        call    fs_refresh_dirs         ; родитель (и его копии) видят новое
        pop     eax
        pop     ecx
        clc
        ret
.exists:
        mov     eax, FS_E_EXISTS
.fail:
        pop     ecx
        stc
        ret

; ----------------------------------------------------------------------------
;  fs_create — создать пустой файл и открыть его
;  Вход: ESI -> путь, EAX = каталог-основа (0 — корень)
;  Выход: CF = 0 — EAX = FILE_ID; CF = 1 — EAX = код
;  Файл уже есть — FS_E_EXISTS (перезаписать: fs_open + fs_truncate).
; ----------------------------------------------------------------------------
fs_create:
        push    ebx
        push    edx
        push    esi
        call    fs_open_parent          ; EAX = родитель, ESI -> имя
        jc      .fail
        mov     edx, eax
        call    fs_get
        mov     byte [fs_new_attr], ATTR_ARCHIVE
        mov     dword [fs_new_cluster], 0 ; пустой файл — без кластеров
        mov     dword [fs_new_size], 0
        call    fs_new_entry
        jc      .close
        call    fs_dir_find_h           ; курсор на новый файл
        mov     eax, edx
        call    fs_open_at
        jc      .close
        xchg    eax, edx
        call    fs_close                ; родитель
        mov     eax, edx
        pop     esi
        pop     edx
        pop     ebx
        clc
        ret
.close:
        xchg    eax, edx
        call    fs_close
        mov     eax, edx
.fail:
        pop     esi
        pop     edx
        pop     ebx
        stc
        ret

; ----------------------------------------------------------------------------
;  fs_mkdir — создать каталог
;  Вход: ESI -> путь, EAX = каталог-основа. Выход: CF = 1 — EAX = код
;  Новый каталог — один обнулённый кластер с записями «.» (он сам) и
;  «..» (родитель; 0 — если родитель корень). Сначала кластер и FAT,
;  потом запись в родителе.
; ----------------------------------------------------------------------------
fs_mkdir:
        pushad
        call    fs_open_parent
        jc      .fail
        mov     ebp, eax                ; EBP = родитель
        call    fs_get
        call    fs_dir_find_h
        jnc     .exists
        call    fs_make_names           ; имя проверить до выделения места
        jc      .close
        ; --- Кластер нового каталога ---
        call    fat_alloc
        jc      .close
        mov     [fs_new_cluster], eax
        mov     ecx, [fs_cluster_bytes]
        call    kzalloc
        jc      .nomem
        mov     edi, eax                ; EDI -> содержимое кластера
        call    rtc_fat_datetime
        push    eax
        mov     ecx, 2
        mov     esi, edi
.dots:
        mov     dword [esi], '.   '     ; «.» и «..» с пробелами до 11
        mov     dword [esi + 4], '    '
        mov     dword [esi + 7], '    '
        mov     byte [esi + DIR_ATTR], ATTR_DIRECTORY
        mov     eax, [esp]
        mov     [esi + DIR_CDATE], ax
        mov     [esi + DIR_MDATE], ax
        mov     [esi + DIR_ADATE], ax
        mov     [esi + DIR_CTIME], dx
        mov     [esi + DIR_MTIME], dx
        add     esi, DIR_ENTRY_SIZE
        loop    .dots
        pop     eax
        mov     byte [edi + DIR_ENTRY_SIZE + 1], '.' ; «..»
        mov     eax, [fs_new_cluster]
        mov     [edi + DIR_FIRST_CLUSTER], ax ; «.» — сам
        mov     eax, [ebx + fsh.first_cluster]
        mov     [edi + DIR_ENTRY_SIZE + DIR_FIRST_CLUSTER], ax ; «..»
        mov     eax, [fs_new_cluster]
        call    cluster_lba
        mov     ecx, [fs_spc]
        mov     esi, edi
        push    ebx
        xor     ebx, ebx
        call    fs_write_sectors
        pop     ebx
        pushfd
        push    eax
        mov     eax, edi
        call    kfree
        pop     eax
        popfd
        jc      .undo
        call    fat_flush               ; кластер занят — на диске
        jc      .undo
        ; --- Запись в родителе ---
        mov     byte [fs_new_attr], ATTR_DIRECTORY
        mov     dword [fs_new_size], 0
        mov     esi, [esp + 4]          ; путь (ESI в кадре PUSHAD)
        call    fs_last_component       ; -> имя
        call    fs_new_entry
        jc      .undo
        mov     eax, ebp
        call    fs_close
        popad
        clc
        ret
.undo:                                  ; запись не сделана — кластер вернуть
        push    eax
        mov     eax, [fs_new_cluster]
        call    fat_free_chain
        call    fat_flush
        pop     eax
        jmp     .close
.nomem:
        push    eax
        mov     eax, [fs_new_cluster]
        call    fat_free_chain
        pop     eax
        mov     eax, FS_E_NOMEM
        jmp     .close
.exists:
        mov     eax, FS_E_EXISTS
.close:
        push    eax
        mov     eax, ebp
        call    fs_close
        pop     eax
.fail:
        mov     [esp + 28], eax
        popad
        stc
        ret

; fs_last_component: ESI -> путь -> ESI -> последний компонент
fs_last_component:
        push    eax
        push    edx
        mov     edx, esi
.scan:
        lodsb
        test    al, al
        jz      .done
        cmp     al, '/'
        je      .sep
        cmp     al, ''
        jne     .scan
.sep:
        mov     edx, esi                ; за разделителем
        jmp     .scan
.done:
        mov     esi, edx
        pop     edx
        pop     eax
        ret

; ============================================================================
;  Удаление
; ============================================================================

; ----------------------------------------------------------------------------
;  fs_remove — удалить файл или пустой каталог
;  Вход: ESI -> путь, EAX = каталог-основа. Выход: CF = 1 — EAX = код
;  Нельзя: «..», «только чтение», непустой каталог, открытый файл или
;  каталог (FS_E_BUSY — в том числе текущий каталог монитора).
;  Сначала записи каталога помечаются E5h, потом освобождается цепочка.
; ----------------------------------------------------------------------------
fs_remove:
        pushad
        call    fs_open_parent
        jc      .fail
        mov     ebp, eax                ; EBP = родитель
        call    fs_get                  ; EBX -> родитель
..@fs_remove.dots:
        cmp     byte [esi], '.'         ; «.» и «..» не удаляются
        jne     .find
        cmp     byte [esi + 1], 0
        je      .denied
        cmp     word [esi + 1], '.'
        je      .denied
.find:
        call    fs_dir_find_h
..@fs_remove.checks:
        jc      .notfound
        ; Сведения об элементе — во временный дескриптор
        mov     ecx, [ebx + fsh.cursor]
        mov     edi, fs_scratch
        call    fs_fill
        jc      .close
        test    byte [fs_scratch + fsh.attr], ATTR_READ_ONLY
        jnz     .denied
        call    fs_is_open              ; CF = 1 — открыт
        jc      .busy
..@fs_remove.empty_dir:
        cmp     byte [fs_scratch + fsh.type], FS_TYPE_DIR
        jne     .remove
        ; Каталог: только пустой (один элемент — «..»)
        mov     eax, ebp
        call    fs_open_at
        jc      .close
        push    eax
        call    fs_dir_count
        pop     eax
        call    fs_close
        cmp     ecx, 1
        ja      .notempty
.remove:
        ; --- Записи: короткая и длинного имени — E5h ---
        mov     ecx, [ebx + fsh.cursor]
        mov     esi, [ebx + fsh.index]
        mov     edx, [esi + ecx * 8 + 4] ; первая запись длинного имени
        mov     edi, [esi + ecx * 8]    ; короткая
        cmp     edx, FS_NO_LFN
        jne     .mark
        mov     edx, edi
.mark:
        mov     eax, edx
        call    fs_raw
        jc      .close
        mov     byte [esi], DIR_DELETED_MARK
        mov     dword [ebx + fsh.buf_dirty], 1
        inc     edx
        cmp     edx, edi
        jbe     .mark
        call    fs_buf_flush
        jc      .io
        ; --- Только теперь — кластеры ---
        mov     eax, [fs_scratch + fsh.first_cluster]
        call    fat_free_chain
        call    fat_flush
        jc      .io
        mov     eax, [ebx + fsh.first_cluster]
        call    fs_refresh_dirs
        mov     eax, ebp
        call    fs_close
        popad
        clc
        ret
.notfound:
        mov     eax, FS_E_NOTFOUND
        jmp     .close
.denied:
        mov     eax, FS_E_DENIED
        jmp     .close
.busy:
        mov     eax, FS_E_BUSY
        jmp     .close
.notempty:
        mov     eax, FS_E_NOTEMPTY
        jmp     .close
.io:
        mov     eax, FS_E_IO
.close:
        push    eax
        mov     eax, ebp
        call    fs_close
        pop     eax
.fail:
        mov     [esp + 28], eax
        popad
        stc
        ret

; fs_is_open: открыт ли элемент из fs_scratch (его запись — в каталоге
; EBX)? Файл — по записи каталога; каталог — по первому кластеру.
; Сам родитель EBX (дескриптор EBP операции) не считается. CF = 1 — открыт
fs_is_open:
        pushad
        mov     edx, [ebx + fsh.first_cluster] ; где лежит запись
        mov     ecx, [fs_scratch + fsh.dir_index]
        xor     esi, esi
.handle:
        mov     edi, [fs_handles + esi * 4]
        test    edi, edi
        jz      .next
        cmp     edi, ebx
        je      .next
        cmp     byte [fs_scratch + fsh.type], FS_TYPE_DIR
        je      .dir
        cmp     [edi + fsh.dir_cluster], edx
        jne     .next
        cmp     [edi + fsh.dir_index], ecx
        je      .open
        jmp     .next
.dir:
        cmp     byte [edi + fsh.type], FS_TYPE_DIR
        jne     .next
        mov     eax, [fs_scratch + fsh.first_cluster]
        cmp     [edi + fsh.first_cluster], eax
        je      .open
.next:
        inc     esi
        cmp     esi, FS_HANDLES
        jb      .handle
        popad
        clc
        ret
.open:
        popad
        stc
        ret

; ============================================================================
;  Запись в файл
; ============================================================================

; ----------------------------------------------------------------------------
;  fs_write — записать в файл с текущей позиции
;  Вход: EAX = FILE_ID, ESI -> данные, ECX = байт
;  Выход: CF = 0 — EAX = записано (меньше ECX — диск заполнился);
;         CF = 1 — EAX = код (ничего не записано)
;  Позиция сдвигается; дошли до конца — файл растёт, кластеры
;  добавляются. Целые секторы пишутся на диск прямо из буфера
;  вызывающего; неполные — через буфер дескриптора (прочитать, изменить,
;  записать). В конце: FAT, затем запись каталога (размер, кластер,
;  дата изменения).
; ----------------------------------------------------------------------------
fs_write:
        push    ebx
        push    ecx
        push    edx
        push    esi
        push    edi
        push    ebp
        call    fs_get
        jc      .fail
..@fs_write.writable:
        cmp     byte [ebx + fsh.type], FS_TYPE_FILE
        jne     .isdir
        test    byte [ebx + fsh.attr], ATTR_READ_ONLY
        jnz     .denied
        xor     ebp, ebp                ; записано
        test    ecx, ecx                ; ноль байт — ничего не менять,
        jz      .nothing                ; даже дату
.chunk:
        test    ecx, ecx
        jz      .finish
        ; --- Кластер под позицией (нет — добавить) ---
        mov     eax, [ebx + fsh.pos]
        xor     edx, edx
        div     dword [fs_cluster_bytes]
..@fs_write.has_cluster:
        cmp     dword [ebx + fsh.first_cluster], 0
        je      .first_cluster
        push    eax
        call    fs_seek_cluster
        jnc     .have_cluster_pop
        cmp     eax, FS_E_RANGE         ; цепочка кончилась — растим
        pop     eax
        jne     .corrupt
        push    eax
        call    fat_alloc               ; EAX = новый
        jc      .full_pop
        mov     edi, eax
        mov     eax, [ebx + fsh.clus]   ; fs_seek_cluster оставил там
        mov     edx, edi                ; последний кластер цепочки
        call    fat_set
        pop     eax
        jmp     .chunk
.have_cluster_pop:
        add     esp, 4
        jmp     .have_cluster
.first_cluster:
        call    fat_alloc
        jc      .full
        mov     [ebx + fsh.first_cluster], eax
        mov     dword [ebx + fsh.clus], 0
        jmp     .chunk
.have_cluster:                          ; EAX = кластер, EDX = смещение
        call    cluster_lba
        mov     edi, edx
        shr     edi, 9
        add     eax, edi                ; EAX = LBA сектора под позицией
        and     edx, ATA_SECTOR - 1
        jnz     .partial
        cmp     ecx, ATA_SECTOR
        jb      .partial
        ; --- Целые секторы — прямо с данных вызывающего ---
..@fs_write.whole:
        call    fs_buf_flush
        jc      .io
        push    ecx
        shr     ecx, 9
        mov     edi, [ebx + fsh.pos]
        and     edi, [fs_cluster_mask]
        shr     edi, 9
        neg     edi
        add     edi, [fs_spc]           ; секторов до конца кластера
        cmp     ecx, edi
        jbe     .direct
        mov     ecx, edi
.direct:
        push    ebx
        xor     ebx, ebx
        call    fs_write_sectors        ; чужие буферы — недействительны
        pop     ebx
        jc      .io_pop
        cmp     eax, [ebx + fsh.buf_lba] ; свой — тоже, если он в диапазоне
        ja      .own_ok
        push    eax
        add     eax, ecx
        cmp     eax, [ebx + fsh.buf_lba]
        pop     eax
        jbe     .own_ok
        mov     dword [ebx + fsh.buf_lba], FS_NO_SECTOR
.own_ok:
        mov     edx, ecx
        shl     edx, 9                  ; байт
        pop     ecx
        add     esi, edx
        jmp     .advance
.partial:
        ; --- Часть сектора: прочитать, изменить, отметить изменённым ---
        push    edx
        push    esi
        call    fs_load                 ; ESI -> .buf
        mov     edi, esi
        pop     esi
        pop     edx
        jc      .io
        add     edi, edx
        neg     edx
        add     edx, ATA_SECTOR         ; до конца сектора
        cmp     edx, ecx
        jbe     .copy
        mov     edx, ecx
.copy:
        push    ecx
        mov     ecx, edx
        rep     movsb                   ; ESI сдвигается сам
        pop     ecx
        mov     dword [ebx + fsh.buf_dirty], 1
.advance:                               ; EDX = байт
        add     [ebx + fsh.pos], edx
        add     ebp, edx
        sub     ecx, edx
        mov     eax, [ebx + fsh.pos]
        cmp     eax, [ebx + fsh.size]
        jbe     .chunk
        mov     [ebx + fsh.size], eax   ; файл вырос
        jmp     .chunk

.full_pop:
        add     esp, 4
.full:
        test    ebp, ebp                ; что-то уже записали — вернуть
        jnz     .finish                 ; сколько (короткая запись)
        call    .commit                 ; кластеры могли добавиться
        mov     eax, FS_E_DISKFULL
        jmp     .fail
.finish:
        call    .commit
        jc      .fail
        mov     eax, ebp
        pop     ebp
        pop     edi
        pop     esi
        pop     edx
        pop     ecx
        pop     ebx
        clc
        ret
.nothing:
        xor     eax, eax
        pop     ebp
        pop     edi
        pop     esi
        pop     edx
        pop     ecx
        pop     ebx
        clc
        ret
.io_pop:
        pop     ecx
.io:
        mov     eax, FS_E_IO
        jmp     .fail
.corrupt:
        mov     eax, FS_E_CORRUPT
        jmp     .fail
.denied:
        mov     eax, FS_E_DENIED
        jmp     .fail
.isdir:
        mov     eax, FS_E_ISDIR
.fail:
        pop     ebp
        pop     edi
        pop     esi
        pop     edx
        pop     ecx
        pop     ebx
        stc
        ret
; .commit: буфер, FAT, запись каталога, остальные дескрипторы
.commit:
        call    fs_buf_flush
        jc      .commit_io
        call    fat_flush
        jc      .commit_io
        call    fs_touch
        call    fs_update_entry
        jc      .commit_fail
        call    fs_sync_handles
        clc
        ret
.commit_io:
        mov     eax, FS_E_IO
.commit_fail:
        stc
        ret

; ----------------------------------------------------------------------------
;  fs_truncate — обрезать файл по текущей позиции
;  Вход: EAX = FILE_ID. Выход: CF = 1 — EAX = код
;  Кластеры за новым концом освобождаются. Позиция 0 — файл пуст и
;  без кластеров. Так перезаписывают файл: fs_open, fs_truncate, fs_write.
; ----------------------------------------------------------------------------
fs_truncate:
        pushad
        call    fs_get
        jc      .fail
        cmp     byte [ebx + fsh.type], FS_TYPE_FILE
        jne     .isdir
        test    byte [ebx + fsh.attr], ATTR_READ_ONLY
        jnz     .denied
        call    fs_buf_flush
        jc      .io
        mov     eax, [ebx + fsh.pos]
        mov     [ebx + fsh.size], eax
        ; Сколько кластеров оставить: ceil(pos / размер кластера)
        add     eax, [fs_cluster_mask]
        xor     edx, edx
        div     dword [fs_cluster_bytes]
        test    eax, eax
        jnz     .keep
        mov     eax, [ebx + fsh.first_cluster] ; ничего не оставить
        mov     dword [ebx + fsh.first_cluster], 0
        call    fat_free_chain
        jmp     .commit
.keep:
        cmp     dword [ebx + fsh.first_cluster], 0
        je      .commit
        dec     eax
        call    fs_seek_cluster         ; последний оставляемый
        jc      .commit                 ; цепочка и так короче
        mov     esi, [fs_fat]
        movzx   ecx, word [esi + eax * 2]
        mov     edx, 0xFFFF
        call    fat_set                 ; он — конец цепочки
        cmp     ecx, FAT16_EOC
        jae     .commit
        mov     eax, ecx
        call    fat_free_chain          ; хвост — свободен
.commit:
        mov     dword [ebx + fsh.clus], 0
        call    fat_flush
        jc      .io
        call    fs_touch
        call    fs_update_entry
        jc      .fail
        call    fs_sync_handles
        popad
        clc
        ret
.io:
        mov     eax, FS_E_IO
        jmp     .fail
.denied:
        mov     eax, FS_E_DENIED
        jmp     .fail
.isdir:
        mov     eax, FS_E_ISDIR
.fail:
        mov     [esp + 28], eax
        popad
        stc
        ret

        section .rodata
lfn_forbidden       db '\/:*?"<>|'
lfn_forbidden_len   equ $ - lfn_forbidden
short_specials      db "!#$%&'()-@^_`{}~"

        section .bss
        alignb  4
FS_PATH_MAX     equ 256
fs_fat_dirty    resd 8                  ; бит N — сектор FAT N изменён
fs_alloc_hint   resd 1                  ; откуда искать свободный кластер
fs_new_len      resd 1                  ; новый элемент: длина длинного имени
fs_new_lfn      resd 1                  ;   записей длинного имени
fs_new_cluster  resd 1                  ;   первый кластер
fs_new_size     resd 1                  ;   размер
fs_basis_len    resd 1                  ;   длина основы для ~N
fs_new_short    resb 12                 ;   короткое имя (11 байт)
fs_new_ntres    resb 1                  ;   флаги строчных
fs_new_attr     resb 1                  ;   атрибуты
fs_new_sum      resb 1                  ;   контрольная сумма
fs_tail         resb 8                  ; «~N»
fs_new_long     resb 256                ; длинное имя
fs_path_buf     resb FS_PATH_MAX        ; путь к родителю
        alignb  4
fs_dirh         resb fsh_size           ; временный дескриптор каталога

        section .text
