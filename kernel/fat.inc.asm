; ============================================================================
;  AsmOS
;  kernel/fat.inc.asm — файловая система FAT16: чтение
;
;  Загрузчик уже читал FAT16 — через BIOS и только корневой каталог.
;  Здесь полноценное чтение поверх драйвера ATA: путь любой глубины,
;  длинные имена (VFAT), даты, чтение файла с любого места.
;
;  Дескрипторы. Открытый файл или каталог — это структура fsh в куче
;  ядра. Наружу отдаётся не адрес структуры, а номер — FILE_ID:
;
;      FILE_ID = (поколение << 5) | ячейка таблицы fs_handles
;
;  Как у событий: устаревший номер (файл закрыли, ячейку отдали другому)
;  не совпадёт с номером в структуре и будет отвергнут. Программы
;  (шаг 14) будут видеть только номера — адреса ядра им знать незачем.
;
;  Каталог. При открытии каталог один раз читается целиком и строится
;  указатель (index): по записи на каждый видимый элемент — номер его
;  короткой записи и номер первой записи длинного имени. Видимые
;  элементы — файлы и подкаталоги; удалённые записи, метка тома, «.»
;  и сами записи длинных имён в указатель не попадают, а «..» попадает
;  (позиция 0 у подкаталога). После этого курсор ходит по каталогу
;  вперёд, назад и в любую позицию за O(1).
;
;  Запись (создание, удаление, запись в файл) — kernel/fatw.inc.asm.
;
;  Соглашение: EAX = FILE_ID, ошибка — CF = 1 и код FS_E_* в EAX.
;  Подпрограммы читают диск и ждут его событий — вызывать их можно
;  только при разрешённых прерываниях, не из обработчиков.
; ============================================================================

FS_HANDLES      equ 32
FS_SLOT_BITS    equ 5
FS_SLOT_MASK    equ FS_HANDLES - 1
FS_NAME_MAX     equ 260                 ; 20 записей длинного имени по 13

FS_TYPE_FILE    equ 1
FS_TYPE_DIR     equ 2

; Коды ошибок
FS_OK           equ 0
FS_E_BADID      equ 1                   ; нет такого FILE_ID
FS_E_NOVOLUME   equ 2                   ; том не смонтирован
FS_E_NOTFOUND   equ 3                   ; нет такого файла
FS_E_NOTDIR     equ 4                   ; это не каталог
FS_E_ISDIR      equ 5                   ; это каталог, а не файл
FS_E_NOHANDLES  equ 6                   ; все дескрипторы заняты
FS_E_NOMEM      equ 7                   ; нет памяти в куче
FS_E_IO         equ 8                   ; ошибка чтения диска
FS_E_CORRUPT    equ 9                   ; испорченная цепочка кластеров
FS_E_RANGE      equ 10                  ; позиция за концом
FS_E_EMPTY      equ 11                  ; каталог пуст
FS_E_EXISTS     equ 12                  ; запись: уже есть
FS_E_BADNAME    equ 13                  ; запись: недопустимое имя
FS_E_DIRFULL    equ 14                  ; запись: корневой каталог полон
FS_E_DISKFULL   equ 15                  ; запись: нет свободных кластеров
FS_E_NOTEMPTY   equ 16                  ; удаление: каталог не пуст
FS_E_BUSY       equ 17                  ; удаление: файл или каталог открыт
FS_E_DENIED     equ 18                  ; запись: «только чтение», «..», корень
FS_E_NODEV      equ 19                  ; путь: нет такого диска (/hdN/)
FS_E_LAST       equ FS_E_NODEV

; Поля записи каталога сверх include/fat16.inc.asm
DIR_NTRES       equ 12                  ; флаги строчных букв (Windows NT)
DIR_CTIME_TENTH equ 13                  ; создание: десятки мс (0..199)
DIR_CTIME       equ 14                  ; создание: время
DIR_CDATE       equ 16                  ; создание: дата
DIR_ADATE       equ 18                  ; последнее обращение: дата
DIR_MTIME       equ 22                  ; изменение: время
DIR_MDATE       equ 24                  ; изменение: дата
NTRES_LOWER_BASE equ 0x08               ; имя — строчными
NTRES_LOWER_EXT  equ 0x10               ; расширение — строчными
LFN_LAST        equ 0x40                ; в порядковом номере: последняя часть
LFN_ORD_MASK    equ 0x1F
LFN_CHECKSUM    equ 13                  ; контрольная сумма короткого имени

FS_NO_LFN       equ 0xFFFFFFFF
FS_NO_SECTOR    equ 0xFFFFFFFF

; Дескриптор (в куче ядра)
struc fsh
.id             resd 1
.type           resb 1                  ; FS_TYPE_*
.attr           resb 1
.ctenth         resb 1
.spare          resb 1
.ctime          resw 1                  ; даты и время — как в записи FAT
.cdate          resw 1
.adate          resw 1
.mtime          resw 1
.mdate          resw 1
.spare2         resw 1
.first_cluster  resd 1                  ; 0 — корневой каталог
.size           resd 1                  ; байт (у каталогов — 0)
.dir_cluster    resd 1                  ; где лежит запись: каталог-родитель
.dir_index      resd 1                  ;   и номер записи в нём
.pos            resd 1                  ; файл: позиция чтения
.clus           resd 1                  ; кластер под позицией (кэш цепочки)
.clus_index     resd 1                  ;   и его номер в цепочке
.count          resd 1                  ; каталог: видимых элементов
.cursor         resd 1                  ; каталог: курсор
.index          resd 1                  ; каталог: указатель (куча)
.buf_lba        resd 1                  ; какой сектор лежит в .buf
.buf_dirty      resd 1                  ; 1 — .buf изменён, на диск не записан
.short          resb 16                 ; короткое имя «NAME.EXT»
.name           resb FS_NAME_MAX + 4    ; длинное имя или короткое
                alignb 4
.buf            resb 512                ; сектор
endstruc

; Сведения для fs_info / fs_dir_info (буфер вызывающего)
struc fs_stat
.type           resb 1                  ; FS_TYPE_FILE / FS_TYPE_DIR
.attr           resb 1                  ; ATTR_*
.ctenth         resb 1
.spare          resb 1
.ctime          resw 1
.cdate          resw 1
.mtime          resw 1
.mdate          resw 1
.adate          resw 1
.spare2         resw 1
.size           resd 1                  ; байт
.first_cluster  resd 1
.first_sector   resd 1                  ; LBA первого сектора данных
.count          resd 1                  ; каталог: элементов
.position       resd 1                  ; файл: позиция; каталог: курсор
.short          resb 16
.name           resb FS_NAME_MAX + 4
endstruc

        section .text

; ============================================================================
;  Том
; ============================================================================

; ----------------------------------------------------------------------------
;  fs_init — смонтировать загрузочный раздел
;  Диск 0, раздел с boot_info.part_lba. Ошибка — сообщение, том не
;  смонтирован (паники нет: ядро работает и без файловой системы).
; ----------------------------------------------------------------------------
fs_init:
        pushad
        mov     dword [fs_disk], 0
        mov     ebx, [boot_info_ptr]
        mov     eax, [ebx + boot_info.part_lba]
        mov     [fs_part_lba], eax
        mov     ecx, ATA_SECTOR
        call    kmalloc
        jc      .nomem
        mov     edi, eax                ; EDI = загрузочный сектор раздела
        mov     eax, [fs_part_lba]
        xor     edx, edx
        mov     ecx, 1
        call    ata_read_sync
        mov     esi, str_fs_e_read
        jc      .bad

        ; --- Проверка BPB ---
..@fs_init.bpb:
        mov     esi, str_fs_e_bpb
        cmp     word [edi + 510], 0xAA55
        jne     .bad
        cmp     word [edi + BPB_BYTES_PER_SEC], ATA_SECTOR
        jne     .bad
        movzx   eax, byte [edi + BPB_SEC_PER_CLUS]
        test    eax, eax
        jz      .bad
        lea     ecx, [eax - 1]
        test    eax, ecx                ; степень двойки?
        jnz     .bad
        mov     [fs_spc], eax
        shl     eax, 9
        mov     [fs_cluster_bytes], eax
        dec     eax
        mov     [fs_cluster_mask], eax
        movzx   eax, word [edi + BPB_RSVD_SECS]
        test    eax, eax
        jz      .bad
        add     eax, [fs_part_lba]
        mov     [fs_fat_lba], eax
        movzx   ecx, word [edi + BPB_FAT_SIZE]
        test    ecx, ecx
        jz      .bad
        mov     [fs_fat_sectors], ecx
        movzx   edx, byte [edi + BPB_NUM_FATS]
        test    edx, edx
        jz      .bad
        mov     [fs_num_fats], edx
        imul    ecx, edx
        add     eax, ecx
        mov     [fs_root_lba], eax      ; корень — за всеми копиями FAT
        movzx   ecx, word [edi + BPB_ROOT_ENTRIES]
        test    ecx, ecx
        jz      .bad
        mov     [fs_root_entries], ecx
        shl     ecx, 5                  ; * 32 байта
        add     ecx, ATA_SECTOR - 1
        shr     ecx, 9
        add     eax, ecx
        mov     [fs_data_lba], eax      ; данные — за корнем
        ; Кластеров данных
        movzx   ecx, word [edi + BPB_TOTAL_SECS16]
        test    ecx, ecx
        jnz     .total
        mov     ecx, [edi + BPB_TOTAL_SECS32]
.total:
        add     ecx, [fs_part_lba]
        sub     ecx, eax                ; секторов данных
        jbe     .bad
        mov     eax, ecx
        xor     edx, edx
        div     dword [fs_spc]
        mov     [fs_clusters], eax
        ; FAT16 — по числу кластеров, а не по надписи 'FAT16': так
        ; определяет тип и сама Microsoft
..@fs_init.fat16:
        mov     esi, str_fs_e_type
        cmp     eax, 4085
        jb      .bad
        cmp     eax, 65525
        jae     .bad
        ; Метка и серийный номер (если есть расширенный BPB)
        mov     dword [fs_label], 'NO N'
        mov     dword [fs_label + 4], 'AME '
        mov     dword [fs_label + 8], '   '
        mov     dword [fs_serial], 0
        cmp     byte [edi + BPB_BOOT_SIG], 0x29
        jne     .no_label
        mov     eax, [edi + BPB_VOLUME_ID]
        mov     [fs_serial], eax
        push    edi
        lea     esi, [edi + BPB_VOLUME_LABEL]
        mov     edi, fs_label
        mov     ecx, 11
        rep     movsb
        pop     edi
.no_label:
        mov     byte [fs_label + 11], 0
        mov     ecx, 11                 ; убрать хвостовые пробелы метки
.trim_label:
        cmp     byte [fs_label + ecx - 1], ' '
        jne     .label_done
        mov     byte [fs_label + ecx - 1], 0
        loop    .trim_label
.label_done:

        ; --- Таблица FAT целиком — в память (у FAT16 не больше 128 КиБ;
        ;     у нашего тома — 16 КиБ). Цепочки кластеров потом ходят
        ;     без обращений к диску ---
        mov     eax, edi
        call    kfree
        mov     ecx, [fs_fat_sectors]
        shl     ecx, 9
        call    kmalloc
        jc      .nomem
        mov     [fs_fat], eax
        mov     edi, eax
        mov     esi, [fs_fat_lba]
        mov     ebx, [fs_fat_sectors]
.fat_chunk:
        mov     ecx, ebx
        cmp     ecx, ATA_MAX_COUNT
        jbe     .fat_count
        mov     ecx, ATA_MAX_COUNT
.fat_count:
        mov     eax, esi
        xor     edx, edx
        call    ata_read_sync
        jc      .fat_error
        add     esi, ecx
        shl     ecx, 9
        add     edi, ecx
        shr     ecx, 9
        sub     ebx, ecx
        jnz     .fat_chunk
        mov     byte [fs_mounted], 1
        popad
        ret
.fat_error:
        mov     eax, [fs_fat]
        call    kfree
        KPRINTF `fs: cannot read the FAT\n`
        popad
        ret
.bad:
        mov     eax, edi
        call    kfree
        KPRINTF `fs: boot partition not mounted: %s\n`, esi
        popad
        ret
.nomem:
        KPRINTF `fs: out of memory\n`
        popad
        ret

; ----------------------------------------------------------------------------
;  fs_free_clusters — сколько кластеров свободно
;  Выход: EAX
; ----------------------------------------------------------------------------
fs_free_clusters:
        push    ecx
        push    esi
        xor     eax, eax
        cmp     byte [fs_mounted], 0
        je      .done
        mov     esi, [fs_fat]
        mov     ecx, [fs_clusters]
        add     esi, FAT16_FIRST_DATA * 2
.count:
        cmp     word [esi], FAT16_FREE
        jne     .used
        inc     eax
.used:
        add     esi, 2
        loop    .count
.done:
        pop     esi
        pop     ecx
        ret

; ----------------------------------------------------------------------------
;  fat_next — следующий кластер цепочки
;  Вход: EAX = кластер. Выход: EAX = следующий; CF = 1 — цепочка кончилась
;  (EAX = FS_E_CORRUPT, если кластер или ссылка вне тома / помечен
;  повреждённым, иначе обычный конец)
; ----------------------------------------------------------------------------
fat_next:
        call    fat_valid
        jc      .corrupt
        push    esi
        mov     esi, [fs_fat]
        movzx   eax, word [esi + eax * 2]
        pop     esi
        cmp     eax, FAT16_EOC
        jae     .end
        call    fat_valid
        jc      .corrupt
        clc
        ret
.end:
        xor     eax, eax
        stc
        ret
.corrupt:
        mov     eax, FS_E_CORRUPT
        stc
        ret

; fat_valid: EAX = кластер. CF = 1 — не кластер данных этого тома
fat_valid:
        cmp     eax, FAT16_FIRST_DATA
        jb      .bad
        push    eax
        sub     eax, FAT16_FIRST_DATA
        cmp     eax, [fs_clusters]
        pop     eax
        jae     .bad
        clc
        ret
.bad:
        stc
        ret

; cluster_lba: EAX = кластер -> EAX = первый сектор кластера
cluster_lba:
        push    edx
        sub     eax, FAT16_FIRST_DATA
        mul     dword [fs_spc]
        add     eax, [fs_data_lba]
        pop     edx
        ret

; fs_load: EBX -> fsh, EAX = LBA. Прочитать сектор в .buf (если там ещё
; не он; изменённый прежний сектор сначала записывается).
; Выход: ESI -> .buf; CF = 1 — ошибка диска (EAX = FS_E_IO)
fs_load:
        lea     esi, [ebx + fsh.buf]
        cmp     eax, [ebx + fsh.buf_lba]
        je      .done
        call    fs_buf_flush            ; изменённый сектор — сначала на диск
        jc      .error_flush
        push    ecx
        push    edx
        push    edi
        mov     edi, esi
        mov     edx, [fs_disk]
        mov     ecx, 1
        push    eax
        call    ata_read_sync
        pop     eax
        pop     edi
        pop     edx
        pop     ecx
        jc      .error
        mov     [ebx + fsh.buf_lba], eax
.done:
        clc
        ret
.error:
        mov     dword [ebx + fsh.buf_lba], FS_NO_SECTOR
.error_flush:
        mov     eax, FS_E_IO
        stc
        ret

; ============================================================================
;  Дескрипторы
; ============================================================================

; fs_alloc: новый дескриптор. Выход: EBX -> fsh (обнулён), EAX = FILE_ID;
; CF = 1 — EAX = FS_E_NOHANDLES / FS_E_NOMEM
fs_alloc:
        push    ecx
        push    edx
        xor     edx, edx
.find:
        cmp     dword [fs_handles + edx * 4], 0
        je      .found
        inc     edx
        cmp     edx, FS_HANDLES
        jb      .find
        mov     eax, FS_E_NOHANDLES
        jmp     .fail
.found:
        mov     ecx, fsh_size
        call    kzalloc
        jc      .nomem
        mov     ebx, eax
        mov     [fs_handles + edx * 4], ebx
        inc     dword [fs_generation]
        mov     eax, [fs_generation]
        shl     eax, FS_SLOT_BITS
        or      eax, edx
        mov     [ebx + fsh.id], eax
        mov     dword [ebx + fsh.buf_lba], FS_NO_SECTOR
        inc     dword [fs_open_count]
        pop     edx
        pop     ecx
        clc
        ret
.nomem:
        mov     eax, FS_E_NOMEM
.fail:
        pop     edx
        pop     ecx
        stc
        ret

; fs_get: EAX = FILE_ID -> EBX -> fsh; CF = 1 — EAX = FS_E_BADID
fs_get:
        mov     ebx, eax
        and     ebx, FS_SLOT_MASK
        mov     ebx, [fs_handles + ebx * 4]
        test    ebx, ebx
        jz      .bad
        cmp     [ebx + fsh.id], eax
        jne     .bad
        clc
        ret
.bad:
        mov     eax, FS_E_BADID
        stc
        ret

; ----------------------------------------------------------------------------
;  fs_close — закрыть
;  Вход: EAX = FILE_ID. Выход: CF = 1 — EAX = FS_E_BADID
; ----------------------------------------------------------------------------
fs_close:
        push    ebx
        push    eax
        call    fs_get
        jc      .bad
        mov     eax, [ebx + fsh.index]
        call    kfree                   ; kfree(0) — ничего
        mov     eax, [ebx + fsh.id]
        and     eax, FS_SLOT_MASK
        mov     dword [fs_handles + eax * 4], 0
        mov     dword [ebx + fsh.id], 0 ; старый номер больше не подойдёт
        mov     eax, ebx
        call    kfree
        dec     dword [fs_open_count]
        pop     eax
        pop     ebx
        clc
        ret
.bad:
        add     esp, 4
        pop     ebx
        stc
        ret

; fs_free_handle: EBX -> fsh — закрыть по адресу (внутреннее)
fs_free_handle:
        push    eax
        mov     eax, [ebx + fsh.id]
        call    fs_close
        pop     eax
        ret

; ============================================================================
;  Каталоги: сырые записи и указатель
; ============================================================================

; ----------------------------------------------------------------------------
;  fs_raw — сырая 32-байтная запись каталога
;  Вход: EBX -> fsh каталога, EAX = номер записи
;  Выход: ESI -> запись (в .buf); CF = 1 — за концом / ошибка (EAX = код)
;  Корень — непрерывная область сразу за FAT; подкаталог — цепочка
;  кластеров, как у файла (кэш кластера — .clus / .clus_index).
; ----------------------------------------------------------------------------
fs_raw:
        push    eax
        push    ecx
        push    edx
        cmp     dword [ebx + fsh.first_cluster], 0
        jne     .chain
        cmp     eax, [fs_root_entries]
        jae     .end
        mov     ecx, eax
        shr     eax, 4                  ; 16 записей в секторе
        add     eax, [fs_root_lba]
        jmp     .load
.chain:
        mov     ecx, eax                ; ECX = номер записи
        xor     edx, edx
        push    ecx
        mov     ecx, [fs_cluster_bytes]
        shr     ecx, 5                  ; записей в кластере
        div     ecx                     ; EAX = номер кластера в цепочке,
        pop     ecx                     ; EDX = запись в кластере
        call    fs_seek_cluster         ; EAX = кластер
        jc      .error
        call    cluster_lba
        shr     edx, 4
        add     eax, edx
.load:
        call    fs_load
        jc      .error
        and     ecx, 15
        shl     ecx, 5
        add     esi, ecx
        pop     edx
        pop     ecx
        pop     eax
        clc
        ret
.end:
        mov     eax, FS_E_RANGE
.error:
        pop     edx
        pop     ecx
        add     esp, 4                  ; EAX — код ошибки
        stc
        ret

; ----------------------------------------------------------------------------
;  fs_seek_cluster — кластер с номером EAX в цепочке дескриптора EBX
;  Выход: EAX = кластер; CF = 1 — цепочка короче (EAX = код)
;  Идёт от запомненного кластера, если он не дальше нужного, иначе от
;  первого: последовательное чтение — один шаг по FAT на кластер.
; ----------------------------------------------------------------------------
fs_seek_cluster:
        push    ecx
        push    edx
        mov     ecx, eax                ; нужный номер
..@fs_seek_cluster.cached:
        cmp     dword [ebx + fsh.clus], 0
        je      .from_first
        cmp     ecx, [ebx + fsh.clus_index]
        jae     .walk
.from_first:
        mov     eax, [ebx + fsh.first_cluster]
        call    fat_valid
        jc      .corrupt
        mov     [ebx + fsh.clus], eax
        mov     dword [ebx + fsh.clus_index], 0
.walk:
        mov     eax, [ebx + fsh.clus]
        mov     edx, [ebx + fsh.clus_index]
.step:
        cmp     edx, ecx
        je      .found
        call    fat_next
..@fs_seek_cluster.chain_end:
        jc      .short
        inc     edx
        mov     [ebx + fsh.clus], eax
        mov     [ebx + fsh.clus_index], edx
        jmp     .step
.found:
        pop     edx
        pop     ecx
        clc
        ret
.short:
        test    eax, eax                ; 0 — обычный конец цепочки
        jnz     .fail
        mov     eax, FS_E_RANGE
        jmp     .fail
.corrupt:
        mov     eax, FS_E_CORRUPT
.fail:
        pop     edx
        pop     ecx
        stc
        ret

; ----------------------------------------------------------------------------
;  fs_build_index — прочитать каталог и построить указатель
;  Вход: EBX -> fsh каталога. Выход: .index, .count; CF = 1 — EAX = код
;  Элемент указателя — 8 байт: номер короткой записи, номер первой
;  записи длинного имени (FS_NO_LFN — нет).
; ----------------------------------------------------------------------------
fs_build_index:
        pushad
        ; Записей не больше, чем помещается: корень — по BPB, подкаталог —
        ; по длине цепочки
        mov     ecx, [fs_root_entries]
        cmp     dword [ebx + fsh.first_cluster], 0
        je      .capacity
        mov     eax, [ebx + fsh.first_cluster]
        call    fat_valid
        jc      .corrupt
        xor     ecx, ecx                ; кластеров
.length:
        inc     ecx
        cmp     ecx, [fs_clusters]
        ja      .corrupt                ; зациклилась
        call    fat_next
        jnc     .length
        test    eax, eax
        jnz     .corrupt
        mov     eax, [fs_cluster_bytes]
        shr     eax, 5
        imul    ecx, eax
.capacity:
        mov     ebp, ecx                ; EBP = записей
        lea     ecx, [ecx * 8]
        call    kmalloc
        jc      .nomem
        mov     [ebx + fsh.index], eax
        mov     edi, eax
        xor     ecx, ecx                ; номер записи
        or      edx, -1                 ; начало длинного имени
        mov     dword [ebx + fsh.count], 0
.entry:
        cmp     ecx, ebp
        jae     .done
        mov     eax, ecx
        call    fs_raw
        jc      .error
        mov     al, [esi]
..@fs_build_index.end_mark:
        cmp     al, DIR_END_MARK
        je      .done                   ; дальше записей нет
..@fs_build_index.kind:
        cmp     al, DIR_DELETED_MARK
        je      .forget
        mov     ah, [esi + DIR_ATTR]
        cmp     ah, ATTR_LFN
        jne     .short
        test    al, LFN_LAST            ; первая (физически) запись имени
        jz      .next
        mov     edx, ecx
        jmp     .next
.short:
        test    ah, ATTR_VOLUME_ID
        jnz     .forget                 ; метка тома
        cmp     al, '.'
        jne     .visible
        cmp     byte [esi + 1], ' '
        je      .forget                 ; «.» — сам каталог
.visible:
        mov     [edi], ecx
        mov     [edi + 4], edx
        add     edi, 8
        inc     dword [ebx + fsh.count]
.forget:
        or      edx, -1
.next:
        inc     ecx
        jmp     .entry
.done:
        mov     dword [ebx + fsh.cursor], 0
        popad
        clc
        ret
.corrupt:
        mov     eax, FS_E_CORRUPT
        jmp     .fail
.nomem:
        mov     eax, FS_E_NOMEM
        jmp     .fail
.error:
.fail:
        mov     [esp + 28], eax         ; EAX в кадре PUSHAD
        popad
        stc
        ret

; ----------------------------------------------------------------------------
;  fs_fill — заполнить дескриптор EDI по элементу ECX каталога EBX
;  Тип, атрибуты, даты, кластер, размер, имена, место записи.
;  Выход: CF = 1 — EAX = код
; ----------------------------------------------------------------------------
fs_fill:
        pushad
        mov     esi, [ebx + fsh.index]
        mov     eax, [esi + ecx * 8 + 4]
        mov     [fs_fill_lfn], eax      ; первая запись длинного имени
        mov     eax, [esi + ecx * 8]    ; короткая запись
        mov     [edi + fsh.dir_index], eax
        mov     edx, [ebx + fsh.first_cluster]
        mov     [edi + fsh.dir_cluster], edx
        call    fs_raw
        jc      .fail
        ; --- Поля короткой записи ---
        mov     al, [esi + DIR_ATTR]
        mov     [edi + fsh.attr], al
        mov     byte [edi + fsh.type], FS_TYPE_FILE
        test    al, ATTR_DIRECTORY
        jz      .file
        mov     byte [edi + fsh.type], FS_TYPE_DIR
.file:
        mov     al, [esi + DIR_CTIME_TENTH]
        mov     [edi + fsh.ctenth], al
        mov     ax, [esi + DIR_CTIME]
        mov     [edi + fsh.ctime], ax
        mov     ax, [esi + DIR_CDATE]
        mov     [edi + fsh.cdate], ax
        mov     ax, [esi + DIR_ADATE]
        mov     [edi + fsh.adate], ax
        mov     ax, [esi + DIR_MTIME]
        mov     [edi + fsh.mtime], ax
        mov     ax, [esi + DIR_MDATE]
        mov     [edi + fsh.mdate], ax
        movzx   eax, word [esi + DIR_FIRST_CLUSTER]
        mov     [edi + fsh.first_cluster], eax
        mov     eax, [esi + DIR_FILE_SIZE]
        cmp     byte [edi + fsh.type], FS_TYPE_DIR
        jne     .size
        xor     eax, eax                ; у каталогов размер всегда 0
.size:
        mov     [edi + fsh.size], eax

        ; --- Короткое имя: «NAME.EXT» и — для показа — с учётом флагов
        ;     строчных букв ---
        push    edi
        lea     edx, [edi + fsh.name]
        lea     edi, [edi + fsh.short]
        call    fs_format_short         ; ESI -> запись
        pop     edi
        ; Контрольная сумма короткого имени — для проверки длинного
..@fs_fill.checksum:
        call    fs_short_checksum       ; ESI -> запись -> AL
        mov     [fs_fill_sum], al

        ; --- Длинное имя (если есть и цело) ---
        mov     eax, [fs_fill_lfn]
        cmp     eax, FS_NO_LFN
        je      .done
        call    fs_read_lfn
.done:
        popad
        clc
        ret
.fail:
        mov     [esp + 28], eax
        popad
        stc
        ret

; ----------------------------------------------------------------------------
;  fs_read_lfn — собрать длинное имя
;  Вход: EBX -> каталог, EDI -> дескриптор, EAX = первая запись имени,
;        [edi + fsh.dir_index] — короткая запись, [fs_fill_sum] — её сумма
;  Записи длинного имени лежат перед короткой в обратном порядке: первой
;  физически идёт последняя часть (порядковый номер с флагом 40h). В
;  каждой — 13 символов UCS-2 по смещениям 1, 3, 5, 7, 9, 14, ..., 30.
;  Символы старше FFh (кириллица и т. п.) показываются как '?' —
;  консоль у нас однобайтная.
;  Имя испорчено (порядок, сумма, длина) — остаётся короткое.
; ----------------------------------------------------------------------------
fs_read_lfn:
        pushad
        mov     ecx, [edi + fsh.dir_index]
        sub     ecx, eax                ; ECX = записей имени
        jbe     .bad
        cmp     ecx, FS_NAME_MAX / 13
        ja      .bad
        mov     ebp, ecx                ; EBP = n
        mov     [fs_lfn_first], eax
        lea     edx, [edi + fsh.name]
        mov     [fs_lfn_dest], edx
        ; Сначала — в отдельный буфер: если имя испорчено, короткое имя
        ; в дескрипторе не пострадает
        push    edi
        mov     edi, fs_lfn_buf
        xor     eax, eax
        mov     ecx, (FS_NAME_MAX + 4) / 4
        rep     stosd
        pop     edi
        xor     ecx, ecx                ; j — запись по порядку
.part:
        mov     eax, [fs_lfn_first]
        add     eax, ecx
        call    fs_raw
        jc      .bad
..@fs_read_lfn.match:
        cmp     byte [esi + DIR_ATTR], ATTR_LFN
        jne     .bad
        mov     al, [esi + LFN_CHECKSUM]
        cmp     al, [fs_fill_sum]
        jne     .bad
        movzx   eax, byte [esi]
        and     eax, LFN_ORD_MASK       ; порядковый номер части
        mov     edx, ebp
        sub     edx, ecx                ; ожидается n - j
        cmp     eax, edx
        jne     .bad
        dec     eax
        imul    eax, eax, 13
        lea     edx, [fs_lfn_buf + eax] ; сюда — 13 символов части
        push    ecx
        xor     ecx, ecx
.char:
        movzx   eax, byte [lfn_offsets + ecx]
        movzx   eax, word [esi + eax]
        test    eax, eax
        jz      .stop                   ; конец имени
        cmp     eax, 0xFFFF
        je      .stop                   ; заполнитель
        cmp     eax, 0xFF
        jbe     .put
        mov     al, '?'
.put:
        mov     [edx + ecx], al
        inc     ecx
        cmp     ecx, 13
        jb      .char
.stop:
        pop     ecx
        inc     ecx
        cmp     ecx, ebp
        jb      .part
..@fs_read_lfn.store:
        cmp     byte [fs_lfn_buf], 0
        je      .bad                    ; пустое имя
        mov     esi, fs_lfn_buf         ; имя цело — в дескриптор
        mov     edi, [fs_lfn_dest]
        mov     ecx, (FS_NAME_MAX + 4) / 4
        rep     movsd
.bad:
        popad
        ret

; fs_short_checksum: ESI -> короткая запись -> AL = контрольная сумма
; сумма = ((сумма & 1) << 7) + (сумма >> 1) + байт — по всем 11 байтам
fs_short_checksum:
        push    ecx
        push    esi
        xor     eax, eax
        mov     ecx, DIR_NAME_LEN
.byte:
        ror     al, 1                   ; ((s & 1) << 7) | (s >> 1)
        add     al, [esi]
        inc     esi
        loop    .byte
        pop     esi
        pop     ecx
        ret

; fs_format_short: ESI -> запись, EDI -> «NAME.EXT» (как на диске),
; EDX -> имя для показа (с флагами строчных букв Windows NT)
fs_format_short:
        pushad
        mov     bl, [esi + DIR_NTRES]
        xor     ecx, ecx                ; 8 символов имени
.base:
        mov     al, [esi + ecx]
        cmp     al, ' '
        je      .base_end
        test    ecx, ecx
        jnz     .base_char
        cmp     al, 0x05                ; 05h в первом байте означает E5h
        jne     .base_char              ; (E5h занят под «удалено»)
        mov     al, 0xE5
.base_char:
        stosb
        test    bl, NTRES_LOWER_BASE
        call    fs_case
        mov     [edx], al
        inc     edx
        inc     ecx
        cmp     ecx, 8
        jb      .base
.base_end:
        cmp     byte [esi + 8], ' '
        je      .done                   ; расширения нет
        mov     al, '.'
        stosb
        mov     [edx], al
        inc     edx
        mov     ecx, 8
.ext:
        mov     al, [esi + ecx]
        cmp     al, ' '
        je      .done
        stosb
        test    bl, NTRES_LOWER_EXT
        call    fs_case
        mov     [edx], al
        inc     edx
        inc     ecx
        cmp     ecx, 11
        jb      .ext
.done:
        mov     byte [edi], 0
        mov     byte [edx], 0
        popad
        ret

; fs_case: ZF = 0 — перевести AL в строчные (только A..Z)
fs_case:
        jz      .done
        cmp     al, 'A'
        jb      .done
        cmp     al, 'Z'
        ja      .done
        or      al, 0x20
.done:
        ret

; ============================================================================
;  Открытие
; ============================================================================

; ----------------------------------------------------------------------------
;  fs_open — открыть файл или каталог по пути
;  Вход: ESI -> путь (ASCIIZ), EAX = FILE_ID каталога, от которого
;        считать относительный путь (0 — от корня)
;  Выход: CF = 0 — EAX = FILE_ID; CF = 1 — EAX = код
;  Путь: «/» или «\» — разделители, ведущий разделитель — от корня;
;  «.» — этот каталог, «..» — родитель. Имена сравниваются без учёта
;  регистра — и с длинным именем, и с коротким: «/DOCS/ALONGF~1.TXT»
;  и «/docs/a long file name.txt» — один и тот же файл.
;  Префикс устройства: «/hd0/...» — то же, что «/...» (диск 0, с которого
;  загрузилась система); «/hdN/...» с другим N — FS_E_NODEV.
; ----------------------------------------------------------------------------
fs_open:
        push    ebx
        push    ecx
        push    edx
        push    esi
        push    edi
        cmp     byte [fs_mounted], 0
        je      .novolume
        call    fs_device_prefix        ; «/hd0» — отбросить
        jc      .fail
..@fs_open.absolute:
        mov     cl, [esi]
        cmp     cl, '/'
        je      .from_root
        cmp     cl, '\'
        je      .from_root
        test    eax, eax
        jz      .from_root
        call    fs_reopen               ; копия каталога-основы
        jc      .fail
        jmp     .walk
.from_root:
        call    fs_open_root
        jc      .fail
.walk:                                  ; EAX = текущий каталог (свой)
        mov     edx, eax
.component:
        mov     cl, [esi]               ; пропустить разделители
        cmp     cl, '/'
        je      .skip
        cmp     cl, '\'
        je      .skip
        test    cl, cl
        jz      .done                   ; путь кончился
        ; «.» — остаёмся
        cmp     cl, '.'
        jne     .lookup
        mov     cl, [esi + 1]
        call    fs_is_separator
        je      .dot
        ; «..» в корне — тоже остаёмся (у корня нет записи «..»)
        cmp     cl, '.'
        jne     .lookup
        mov     cl, [esi + 2]
        call    fs_is_separator
        jne     .lookup
        mov     eax, edx
        call    fs_get
        cmp     dword [ebx + fsh.first_cluster], 0
        jne     .lookup
        add     esi, 2
        jmp     .component
.dot:
        inc     esi
        jmp     .component
.skip:
        inc     esi
        jmp     .component
.lookup:
        mov     eax, edx
        call    fs_get
        cmp     byte [ebx + fsh.type], FS_TYPE_DIR
        jne     .notdir
        call    fs_dir_find_h           ; ESI -> имя -> курсор
..@fs_open.found:
        jc      .notfound
        mov     eax, edx
        call    fs_open_at              ; EAX = новый
        jc      .close_fail
        xchg    eax, edx
        call    fs_close                ; родитель больше не нужен
.name_end:                              ; к следующему компоненту
        mov     cl, [esi]
        call    fs_is_separator
        je      .component
        inc     esi
        jmp     .name_end
.done:
        mov     eax, edx
        pop     edi
        pop     esi
        pop     edx
        pop     ecx
        pop     ebx
        clc
        ret
.notdir:
        mov     ecx, FS_E_NOTDIR
        jmp     .close
.notfound:
        mov     ecx, FS_E_NOTFOUND
        jmp     .close
.close_fail:
        mov     ecx, eax
.close:
        mov     eax, edx
        call    fs_close
        mov     eax, ecx
        jmp     .fail
.novolume:
        mov     eax, FS_E_NOVOLUME
.fail:
        pop     edi
        pop     esi
        pop     edx
        pop     ecx
        pop     ebx
        stc
        ret

; ----------------------------------------------------------------------------
;  fs_device_prefix — префикс устройства в абсолютном пути
;  Вход: ESI -> путь
;  Выход: CF = 0 — ESI -> путь без префикса (не было префикса — тот же);
;         CF = 1 — EAX = FS_E_NODEV
;  «/hd0», «/HD0/docs» — диск 0: префикс отбрасывается («/hd0» -> «/»).
;  Пока том один, и это всегда загрузочный раздел диска 0; когда томов
;  станет больше, здесь будет выбор тома. «/hdd», «/hd0x» — обычные имена.
; ----------------------------------------------------------------------------
fs_device_prefix:
        push    ecx
        push    edx
        push    edi
        mov     cl, [esi]
        call    fs_is_separator
        jne     .none                   ; относительный путь
        test    cl, cl
        jz      .none
        mov     al, [esi + 1]
        or      al, 0x20                ; без учёта регистра
        cmp     al, 'h'
        jne     .none
        mov     al, [esi + 2]
        or      al, 0x20
        cmp     al, 'd'
        jne     .none
        lea     edi, [esi + 3]
        xor     edx, edx                ; номер диска
        mov     cl, [edi]
        sub     cl, '0'
        cmp     cl, 9
        ja      .none                   ; «/hd» без цифр — обычное имя
.digit:
        movzx   ecx, byte [edi]
        sub     ecx, '0'
        cmp     ecx, 9
        ja      .digits_end
        imul    edx, 10
        add     edx, ecx
        and     edx, 0xFFFF             ; длинное число — всё равно не 0
        inc     edi
        jmp     .digit
.digits_end:
        mov     cl, [edi]
        call    fs_is_separator
        jne     .none                   ; «/hd0x» — обычное имя
        test    edx, edx
        jnz     .nodev
..@fs_device_prefix.strip:
        mov     esi, edi                ; «/hd0/a» -> «/a»
        cmp     byte [esi], 0
        jne     .none
        mov     esi, fs_root_path       ; «/hd0» -> «/»
.none:
        pop     edi
        pop     edx
        pop     ecx
        clc
        ret
.nodev:
        mov     eax, FS_E_NODEV
        pop     edi
        pop     edx
        pop     ecx
        stc
        ret

; fs_is_separator: CL — конец компонента пути? (0, '/', '\') — ZF = 1
fs_is_separator:
        test    cl, cl
        jz      .yes
        cmp     cl, '/'
        je      .yes
        cmp     cl, '\'
.yes:
        ret

; ----------------------------------------------------------------------------
;  fs_open_root — открыть корневой каталог
;  Выход: EAX = FILE_ID; CF = 1 — EAX = код
; ----------------------------------------------------------------------------
fs_open_root:
        push    ebx
        cmp     byte [fs_mounted], 0
        je      .novolume
        call    fs_alloc
        jc      .fail
        mov     byte [ebx + fsh.type], FS_TYPE_DIR
        mov     byte [ebx + fsh.attr], ATTR_DIRECTORY
        mov     word [ebx + fsh.short], '/'
        mov     word [ebx + fsh.name], '/'
        call    fs_build_index
        jc      .free
        mov     eax, [ebx + fsh.id]
        pop     ebx
        clc
        ret
.free:
        call    fs_free_handle
        jmp     .fail
.novolume:
        mov     eax, FS_E_NOVOLUME
.fail:
        pop     ebx
        stc
        ret

; fs_reopen: EAX = FILE_ID каталога -> EAX = новый дескриптор того же
; каталога (свой курсор); CF = 1 — EAX = код
fs_reopen:
        push    ebx
        push    ecx
        push    esi
        push    edi
        call    fs_get
        jc      .fail
        cmp     byte [ebx + fsh.type], FS_TYPE_DIR
        jne     .notdir
        mov     esi, ebx
        call    fs_alloc
        jc      .fail
        push    eax
        ; Скопировать всё, кроме номера, указателя и буфера
        lea     edi, [ebx + fsh.type]
        push    esi
        add     esi, fsh.type
        mov     ecx, fsh.index - fsh.type
        rep     movsb
        pop     esi
        lea     edi, [ebx + fsh.short]
        add     esi, fsh.short
        mov     ecx, fsh.buf - fsh.short
        rep     movsb
        mov     dword [ebx + fsh.clus], 0
        pop     eax
        call    fs_build_index
        jc      .free
        mov     eax, [ebx + fsh.id]
        pop     edi
        pop     esi
        pop     ecx
        pop     ebx
        clc
        ret
.free:
        call    fs_free_handle
        jmp     .fail
.notdir:
        mov     eax, FS_E_NOTDIR
.fail:
        pop     edi
        pop     esi
        pop     ecx
        pop     ebx
        stc
        ret

; ----------------------------------------------------------------------------
;  fs_open_at — открыть элемент каталога под курсором
;  Вход: EAX = FILE_ID каталога
;  Выход: CF = 0 — EAX = FILE_ID элемента; CF = 1 — EAX = код
;  «..» с кластером 0 — это корень.
; ----------------------------------------------------------------------------
fs_open_at:
        push    ebx
        push    ecx
        push    esi
        push    edi
        call    fs_get
        jc      .fail
        cmp     byte [ebx + fsh.type], FS_TYPE_DIR
        jne     .notdir
..@fs_open_at.cursor:
        mov     ecx, [ebx + fsh.cursor]
        cmp     ecx, [ebx + fsh.count]
        jae     .empty
        mov     esi, ebx                ; ESI -> каталог
        call    fs_alloc                ; EBX -> новый
        jc      .fail
        mov     edi, ebx
        mov     ebx, esi
        call    fs_fill
        mov     ebx, edi
        jc      .free
..@fs_open_at.is_dir:
        cmp     byte [ebx + fsh.type], FS_TYPE_DIR
        jne     .opened
        call    fs_build_index
        jc      .free
.opened:
        mov     eax, [ebx + fsh.id]
        pop     edi
        pop     esi
        pop     ecx
        pop     ebx
        clc
        ret
.free:
        call    fs_free_handle
        jmp     .fail
.empty:
        mov     eax, FS_E_EMPTY
        jmp     .fail
.notdir:
        mov     eax, FS_E_NOTDIR
.fail:
        pop     edi
        pop     esi
        pop     ecx
        pop     ebx
        stc
        ret

; ============================================================================
;  Сведения
; ============================================================================

; ----------------------------------------------------------------------------
;  fs_info — сведения об открытом файле или каталоге
;  Вход: EAX = FILE_ID, EDI -> fs_stat. Выход: CF = 1 — EAX = код
; ----------------------------------------------------------------------------
fs_info:
        push    ebx
        call    fs_get
        jc      .fail
        call    fs_stat_from
        pop     ebx
        clc
        ret
.fail:
        pop     ebx
        stc
        ret

; ----------------------------------------------------------------------------
;  fs_dir_info — сведения об элементе каталога под курсором, не открывая
;  Вход: EAX = FILE_ID каталога, EDI -> fs_stat
;  Выход: CF = 1 — EAX = код
; ----------------------------------------------------------------------------
fs_dir_info:
        push    ebx
        push    ecx
        push    edi
        call    fs_get
        jc      .fail
        cmp     byte [ebx + fsh.type], FS_TYPE_DIR
        jne     .notdir
        mov     ecx, [ebx + fsh.cursor]
        cmp     ecx, [ebx + fsh.count]
        jae     .empty
        push    edi
        mov     edi, fs_scratch         ; во временный дескриптор
        push    edi
        push    ecx
        xor     eax, eax
        mov     ecx, fsh_size / 4
        rep     stosd
        pop     ecx
        pop     edi
        call    fs_fill
        pop     edi
        jc      .fail
        push    ebx
        mov     ebx, fs_scratch
        call    fs_stat_from
        pop     ebx
        pop     edi
        pop     ecx
        pop     ebx
        clc
        ret
.empty:
        mov     eax, FS_E_EMPTY
        jmp     .fail
.notdir:
        mov     eax, FS_E_NOTDIR
.fail:
        pop     edi
        pop     ecx
        pop     ebx
        stc
        ret

; fs_stat_from: EBX -> fsh, EDI -> fs_stat — скопировать сведения
fs_stat_from:
        pushad
        mov     al, [ebx + fsh.type]
        mov     [edi + fs_stat.type], al
        mov     al, [ebx + fsh.attr]
        mov     [edi + fs_stat.attr], al
        mov     al, [ebx + fsh.ctenth]
        mov     [edi + fs_stat.ctenth], al
        mov     ax, [ebx + fsh.ctime]
        mov     [edi + fs_stat.ctime], ax
        mov     ax, [ebx + fsh.cdate]
        mov     [edi + fs_stat.cdate], ax
        mov     ax, [ebx + fsh.mtime]
        mov     [edi + fs_stat.mtime], ax
        mov     ax, [ebx + fsh.mdate]
        mov     [edi + fs_stat.mdate], ax
        mov     ax, [ebx + fsh.adate]
        mov     [edi + fs_stat.adate], ax
        mov     eax, [ebx + fsh.size]
        mov     [edi + fs_stat.size], eax
        mov     eax, [ebx + fsh.first_cluster]
        mov     [edi + fs_stat.first_cluster], eax
        ; Первый сектор: кластер данных -> его LBA; корень -> его область
        mov     edx, [fs_root_lba]
        test    eax, eax
        jz      .sector
        xor     edx, edx
        call    fat_valid
        jc      .sector                 ; пустой файл: кластера нет
        call    cluster_lba
        mov     edx, eax
.sector:
        mov     [edi + fs_stat.first_sector], edx
        mov     eax, [ebx + fsh.count]
        mov     [edi + fs_stat.count], eax
        mov     eax, [ebx + fsh.pos]
        cmp     byte [ebx + fsh.type], FS_TYPE_DIR
        jne     .position
        mov     eax, [ebx + fsh.cursor]
.position:
        mov     [edi + fs_stat.position], eax
        lea     esi, [ebx + fsh.short]
        push    edi
        add     edi, fs_stat.short
        mov     ecx, 16 + FS_NAME_MAX + 4
        rep     movsb                   ; .short и .name подряд в обеих
        pop     edi                     ; структурах
        popad
        ret

; ============================================================================
;  Каталог: курсор (WALK)
; ============================================================================

; fs_dir_get: EAX = FILE_ID -> EBX -> fsh каталога; CF = 1 — EAX = код
fs_dir_get:
        call    fs_get
        jc      .done
        cmp     byte [ebx + fsh.type], FS_TYPE_DIR
        je      .done                   ; CF = 0 после CMP с равенством
        mov     eax, FS_E_NOTDIR
        stc
.done:
        ret

; ----------------------------------------------------------------------------
;  fs_dir_count — сколько элементов   Вход: EAX. Выход: ECX
;  fs_dir_tell  — позиция курсора     Вход: EAX. Выход: ECX
;  fs_dir_seek  — курсор на элемент   Вход: EAX, ECX (0..count-1)
;  fs_dir_next  — шаг вперёд          Вход: EAX. CF = 1 — уже последний
;  fs_dir_prev  — шаг назад           Вход: EAX. CF = 1 — уже первый
;  Ошибка — CF = 1, EAX = код (FS_E_RANGE — за краем, курсор не сдвинут)
; ----------------------------------------------------------------------------
fs_dir_count:
        push    ebx
        call    fs_dir_get
        jc      .done
        mov     ecx, [ebx + fsh.count]
.done:
        pop     ebx
        ret

fs_dir_tell:
        push    ebx
        call    fs_dir_get
        jc      .done
        mov     ecx, [ebx + fsh.cursor]
.done:
        pop     ebx
        ret

fs_dir_seek:
        push    ebx
        call    fs_dir_get
        jc      .done
        cmp     ecx, [ebx + fsh.count]
        jae     .range
        mov     [ebx + fsh.cursor], ecx
        clc
.done:
        pop     ebx
        ret
.range:
        mov     eax, FS_E_RANGE
        stc
        pop     ebx
        ret

fs_dir_next:
        push    ebx
        push    ecx
        call    fs_dir_get
        jc      .done
        mov     ecx, [ebx + fsh.cursor]
        inc     ecx
        cmp     ecx, [ebx + fsh.count]
        jae     .range
        mov     [ebx + fsh.cursor], ecx
        clc
.done:
        pop     ecx
        pop     ebx
        ret
.range:
        mov     eax, FS_E_RANGE
        stc
        jmp     .done

fs_dir_prev:
        push    ebx
        push    ecx
        call    fs_dir_get
        jc      .done
        mov     ecx, [ebx + fsh.cursor]
        test    ecx, ecx
        jz      .range
        dec     ecx
        mov     [ebx + fsh.cursor], ecx
        clc
.done:
        pop     ecx
        pop     ebx
        ret
.range:
        mov     eax, FS_E_RANGE
        stc
        jmp     .done

; ----------------------------------------------------------------------------
;  fs_dir_find — курсор на элемент с заданным именем
;  Вход: EAX = FILE_ID каталога, ESI -> имя (кончается 0, '/' или '\')
;  Выход: CF = 0 — ECX = позиция (курсор уже там); CF = 1 — EAX = код
;  Сравнение без учёта регистра — с длинным и с коротким именем.
; ----------------------------------------------------------------------------
fs_dir_find:
        push    ebx
        call    fs_dir_get
        jc      .done
        call    fs_dir_find_h
        jnc     .found
        mov     eax, FS_E_NOTFOUND
        stc
        jmp     .done
.found:
        mov     ecx, [ebx + fsh.cursor]
.done:
        pop     ebx
        ret

; fs_dir_find_h: EBX -> fsh каталога, ESI -> имя. CF = 1 — нет такого;
; иначе курсор на найденном элементе
fs_dir_find_h:
        pushad
        xor     ecx, ecx
.next:
        cmp     ecx, [ebx + fsh.count]
        jae     .none
        push    esi
        mov     edi, fs_scratch
        call    fs_fill                 ; имена элемента ECX
        pop     esi
        jc      .skip
..@fs_dir_find_h.name_eq:
        lea     edi, [fs_scratch + fsh.name]
        call    fs_name_eq
        je      .found
        lea     edi, [fs_scratch + fsh.short]
        call    fs_name_eq
        je      .found
.skip:
        inc     ecx
        jmp     .next
.found:
        mov     [ebx + fsh.cursor], ecx
        popad
        clc
        ret
.none:
        popad
        stc
        ret

; fs_name_eq: ESI -> компонент пути (до 0, '/', '\'), EDI -> имя (ASCIIZ)
; ZF = 1 — совпадают без учёта регистра (латиница)
fs_name_eq:
        push    eax
        push    ecx
        push    esi
        push    edi
.char:
        mov     cl, [esi]
        call    fs_is_separator
        jne     .compare
        cmp     byte [edi], 0           ; оба кончились?
        jmp     .done
.compare:
        mov     al, [esi]
        call    fs_upper
        mov     ah, al
        mov     al, [edi]
        call    fs_upper
        cmp     al, ah
        jne     .done
        inc     esi
        inc     edi
        jmp     .char
.done:
        pop     edi
        pop     esi
        pop     ecx
        pop     eax
        ret

; fs_upper: AL -> заглавная (только a..z)
fs_upper:
        cmp     al, 'a'
        jb      .done
        cmp     al, 'z'
        ja      .done
        and     al, ~0x20
.done:
        ret

; ============================================================================
;  Файл: чтение и позиция
; ============================================================================

; ----------------------------------------------------------------------------
;  fs_read — прочитать из файла
;  Вход: EAX = FILE_ID, EDI -> буфер, ECX = сколько байт
;  Выход: CF = 0 — EAX = прочитано (меньше ECX — дошли до конца файла,
;         0 — уже в конце); CF = 1 — EAX = код
;  Позиция сдвигается на прочитанное. Целые секторы читаются с диска
;  прямо в буфер вызывающего (до конца кластера одним запросом);
;  неполные — через сектор в дескрипторе.
; ----------------------------------------------------------------------------
fs_read:
        push    ebx
        push    ecx
        push    edx
        push    esi
        push    edi
        push    ebp
        call    fs_get
        jc      .fail
..@fs_read.is_file:
        cmp     byte [ebx + fsh.type], FS_TYPE_FILE
        jne     .isdir
        mov     eax, [ebx + fsh.size]   ; не дальше конца файла
        sub     eax, [ebx + fsh.pos]
        cmp     ecx, eax
        jbe     .count
        mov     ecx, eax
.count:
        xor     ebp, ebp                ; EBP = прочитано
.chunk:
        test    ecx, ecx
        jz      .done
        ; Кластер под позицией
        mov     eax, [ebx + fsh.pos]
        xor     edx, edx
        div     dword [fs_cluster_bytes] ; EAX = номер, EDX = смещение
        call    fs_seek_cluster
        jc      .fail_chain
        call    cluster_lba
        mov     esi, edx
        shr     esi, 9
        add     eax, esi                ; EAX = LBA сектора под позицией
..@fs_read.aligned:
        and     edx, ATA_SECTOR - 1     ; EDX = смещение в секторе
        jnz     .partial
        cmp     ecx, ATA_SECTOR
        jb      .partial
        ; --- Целые секторы — прямо в буфер. Изменённый буфер дескриптора
        ;     сначала на диск: прямое чтение его бы не увидело ---
..@fs_read.whole:
        push    eax
        call    fs_buf_flush
        pop     eax
        jc      .io
        push    ecx
        shr     ecx, 9                  ; сколько целых секторов нужно
        mov     esi, [ebx + fsh.pos]
        and     esi, [fs_cluster_mask]
        shr     esi, 9
        neg     esi
        add     esi, [fs_spc]           ; сколько осталось в кластере
        cmp     ecx, esi
        jbe     .direct
        mov     ecx, esi
.direct:
        mov     edx, [fs_disk]
        push    eax
        call    ata_read_sync
        mov     esi, eax
        pop     eax
        mov     edx, ecx
        shl     edx, 9                  ; байт
        pop     ecx
        test    esi, esi
        jnz     .io
        jmp     .advance
.partial:
        ; --- Часть сектора — через буфер дескриптора ---
        push    edx
        call    fs_load                 ; ESI -> .buf
        pop     edx
        jc      .fail
        add     esi, edx
        neg     edx
        add     edx, ATA_SECTOR         ; до конца сектора
        cmp     edx, ecx
        jbe     .copy
        mov     edx, ecx
.copy:
        push    ecx
        mov     ecx, edx
        rep     movsb                   ; EDI сдвигается сам
        pop     ecx
        sub     edi, edx                ; .advance сдвинет ещё раз
.advance:                               ; EDX = байт перенесено
        add     edi, edx
        add     [ebx + fsh.pos], edx
        add     ebp, edx
        sub     ecx, edx
        jmp     .chunk
.done:
        mov     eax, ebp
        pop     ebp
        pop     edi
        pop     esi
        pop     edx
        pop     ecx
        pop     ebx
        clc
        ret
.fail_chain:
        cmp     eax, FS_E_RANGE         ; цепочка короче размера файла —
        jne     .fail                   ; файловая система испорчена
        mov     eax, FS_E_CORRUPT
        jmp     .fail
.io:
        mov     eax, FS_E_IO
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

; ----------------------------------------------------------------------------
;  fs_seek — позиция чтения в файле     Вход: EAX, EDX = позиция (0..size)
;  fs_tell — текущая позиция            Вход: EAX. Выход: EDX
;  Ошибка — CF = 1, EAX = код
; ----------------------------------------------------------------------------
fs_seek:
        push    ebx
        call    fs_get
        jc      .done
        cmp     byte [ebx + fsh.type], FS_TYPE_FILE
        jne     .isdir
        cmp     edx, [ebx + fsh.size]
        ja      .range
        mov     [ebx + fsh.pos], edx
        clc
.done:
        pop     ebx
        ret
.isdir:
        mov     eax, FS_E_ISDIR
        stc
        jmp     .done
.range:
        mov     eax, FS_E_RANGE
        stc
        jmp     .done

fs_tell:
        push    ebx
        call    fs_get
        jc      .done
        mov     edx, [ebx + fsh.pos]
.done:
        pop     ebx
        ret

; ----------------------------------------------------------------------------
;  fs_date_decode — дата и время FAT в числа
;  Вход: AX = дата, DX = время
;  Выход: ECX = год, BH = месяц, BL = день, DH = часы, DL = минуты,
;         AH = секунды
;  Дата: биты 15..9 — год от 1980, 8..5 — месяц, 4..0 — день.
;  Время: 15..11 — часы, 10..5 — минуты, 4..0 — секунды / 2.
; ----------------------------------------------------------------------------
fs_date_decode:
        movzx   ecx, ax
        shr     ecx, 9
        add     ecx, 1980               ; год
        mov     bl, al
        and     bl, 0x1F                ; день
        push    eax
        shr     ax, 5
        and     al, 0x0F
        mov     bh, al                  ; месяц
        pop     eax
        mov     ah, dl
        and     ah, 0x1F
        shl     ah, 1                   ; секунды (хранятся по 2)
        push    eax
        mov     ax, dx
        shr     ax, 5
        and     al, 0x3F                ; минуты
        shr     dh, 3                   ; часы — старшие 5 бит
        mov     dl, al
        pop     eax                     ; AH = секунды
        ret

        section .rodata
; Смещения 13 символов UCS-2 в записи длинного имени
lfn_offsets     db 1, 3, 5, 7, 9, 14, 16, 18, 20, 22, 24, 28, 30
str_fs_e_read   db 'cannot read the boot sector', 0
str_fs_e_bpb    db 'bad BPB', 0
str_fs_e_type   db 'not FAT16 (wrong number of clusters)', 0
        align   4
fs_error_names:
        dd      str_fs_ok, str_fs_badid, str_fs_novolume, str_fs_notfound
        dd      str_fs_notdir, str_fs_isdir, str_fs_nohandles, str_fs_nomem
        dd      str_fs_io, str_fs_corrupt, str_fs_range, str_fs_empty
        dd      str_fs_exists, str_fs_badname, str_fs_dirfull, str_fs_diskfull
        dd      str_fs_notempty, str_fs_busy, str_fs_denied, str_fs_nodev
str_fs_ok       db 'no error', 0
str_fs_badid    db 'bad file ID', 0
str_fs_novolume db 'no volume mounted', 0
str_fs_notfound db 'not found', 0
str_fs_notdir   db 'not a directory', 0
str_fs_isdir    db 'is a directory', 0
str_fs_nohandles db 'too many open files', 0
str_fs_nomem    db 'out of memory', 0
str_fs_io       db 'disk I/O error', 0
str_fs_corrupt  db 'broken cluster chain', 0
str_fs_range    db 'position out of range', 0
str_fs_empty    db 'directory is empty', 0
str_fs_exists   db 'already exists', 0
str_fs_badname  db 'invalid name', 0
str_fs_dirfull  db 'root directory is full', 0
str_fs_diskfull db 'disk is full', 0
str_fs_notempty db 'directory is not empty', 0
str_fs_busy     db 'file or directory is open', 0
str_fs_denied   db 'access denied', 0
str_fs_nodev    db 'no such disk', 0
fs_root_path    db '/', 0

        section .bss
        alignb  4
fs_mounted      resb 1
        alignb  4
fs_disk         resd 1                  ; номер диска ATA
fs_part_lba     resd 1                  ; начало раздела
fs_spc          resd 1                  ; секторов в кластере
fs_cluster_bytes resd 1
fs_cluster_mask resd 1                  ; байт в кластере - 1
fs_fat_lba      resd 1                  ; первая копия FAT
fs_fat_sectors  resd 1
fs_num_fats     resd 1                  ; копий FAT (обычно 2)
fs_root_lba     resd 1                  ; корневой каталог
fs_root_entries resd 1
fs_data_lba     resd 1                  ; кластер 2
fs_clusters     resd 1                  ; кластеров данных
fs_fat          resd 1                  ; копия FAT в куче
fs_serial       resd 1
fs_label        resb 12
fs_handles      resd FS_HANDLES         ; адреса дескрипторов (0 — свободно)
fs_generation   resd 1
fs_open_count   resd 1                  ; открыто дескрипторов
fs_fill_lfn     resd 1                  ; рабочие переменные fs_fill
fs_fill_sum     resb 1
        alignb  4
fs_lfn_first    resd 1
fs_lfn_dest     resd 1
fs_lfn_buf      resb FS_NAME_MAX + 4
        alignb  4
fs_scratch      resb fsh_size           ; временный дескриптор

        section .text
