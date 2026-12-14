; ============================================================================
;  AsmOS
;  kernel/fsck.inc.asm — проверка целостности тома FAT16
;
;  fs_check обходит всё дерево каталогов от корня и отмечает в битовой
;  карте каждый кластер, который принадлежит какому-нибудь файлу или
;  каталогу. Ошибки:
;    - цепочка указывает за пределы тома, на свободный или повреждённый
;      кластер, зацикливается;
;    - кластер принадлежит двум файлам сразу (cross-link);
;    - длина цепочки не соответствует размеру файла;
;    - «..» подкаталога указывает не на родителя;
;    - копии FAT на диске расходятся с копией в памяти.
;  Отдельно считаются потерянные кластеры: заняты в FAT, но не
;  принадлежат ни одному файлу. Это не порча, а потерянное место —
;  так бывает после сбоя посреди операции (порядок записи в
;  kernel/fatw.inc.asm это допускает, а худшее исключает). fs_check с
;  флагом исправления их освобождает.
; ============================================================================

FSCK_MAX_DEPTH  equ 16

        section .text

; ----------------------------------------------------------------------------
;  fs_check — проверить том
;  Вход: [fsck_verbose] = 1 — печатать каждую ошибку,
;        [fsck_fix] = 1 — освободить потерянные кластеры
;  Выход: fsck_files, fsck_dirs, fsck_used, fsck_lost, fsck_errors;
;         CF = 1 — есть ошибки (потерянные кластеры ошибкой не считаются)
; ----------------------------------------------------------------------------
fs_check:
        pushad
        xor     eax, eax
        mov     [fsck_files], eax
        mov     [fsck_dirs], eax
        mov     [fsck_used], eax
        mov     [fsck_lost], eax
        mov     [fsck_errors], eax
        cmp     byte [fs_mounted], 0
        je      .fail
        ; Битовая карта кластеров: бит N — кластер N кому-то принадлежит
        mov     ecx, [fs_clusters]
        add     ecx, FAT16_FIRST_DATA + 7
        shr     ecx, 3
        call    kzalloc
        jc      .fail
        mov     [fsck_map], eax

        ; --- Дерево ---
        call    fs_open_root
        jc      .free_map
        xor     ecx, ecx                ; глубина
        xor     edx, edx                ; кластер «родителя» корня (не нужен)
        call    fsck_dir
        call    fs_close

        ; --- Потерянные кластеры ---
        mov     ecx, FAT16_FIRST_DATA
        mov     esi, [fs_fat]
.lost:
        mov     eax, ecx
        sub     eax, FAT16_FIRST_DATA
        cmp     eax, [fs_clusters]
        jae     .lost_done
        movzx   eax, word [esi + ecx * 2]
        test    eax, eax
        jz      .lost_next              ; свободен
        cmp     eax, FAT16_BAD
        je      .lost_next              ; помечен повреждённым
        mov     edi, [fsck_map]
        bt      [edi], ecx
        jc      .lost_next
        inc     dword [fsck_lost]
        cmp     byte [fsck_fix], 0
        je      .lost_next
        mov     eax, ecx
        xor     edx, edx
        call    fat_set
.lost_next:
        inc     ecx
        jmp     .lost
.lost_done:
        cmp     byte [fsck_fix], 0
        je      .copies
        call    fat_flush

        ; --- Копии FAT на диске == копия в памяти ---
.copies:
        mov     ecx, ATA_SECTOR
        call    kmalloc
        jc      .free_map
        mov     edi, eax                ; EDI -> сектор
        xor     ebp, ebp                ; копия
.copy:
        xor     ebx, ebx                ; сектор FAT
.copy_sector:
        mov     eax, ebp
        imul    eax, [fs_fat_sectors]
        add     eax, ebx
        add     eax, [fs_fat_lba]
        mov     ecx, 1
        xor     edx, edx
        call    ata_read_sync
        jc      .copy_bad
        mov     esi, ebx
        shl     esi, 9
        add     esi, [fs_fat]
        push    edi
        mov     ecx, ATA_SECTOR / 4
        repe    cmpsd
        pop     edi
        jne     .copy_bad
        inc     ebx
        cmp     ebx, [fs_fat_sectors]
        jb      .copy_sector
        jmp     .copy_next
.copy_bad:
        mov     esi, str_fsck_fat_copy
        mov     eax, ebp
        call    fsck_error
.copy_next:
        inc     ebp
        cmp     ebp, [fs_num_fats]
        jb      .copy
        mov     eax, edi
        call    kfree

.free_map:
        mov     eax, [fsck_map]
        call    kfree
        cmp     dword [fsck_errors], 0
        jne     .fail
        popad
        clc
        ret
.fail:
        popad
        stc
        ret

; ----------------------------------------------------------------------------
;  fsck_dir — проверить каталог и всё, что в нём (рекурсивно)
;  Вход: EAX = FILE_ID каталога, ECX = глубина, EDX = первый кластер
;        родителя (для проверки «..»)
; ----------------------------------------------------------------------------
fsck_dir:
        pushad
        mov     ebx, eax                ; EBX = каталог
        mov     [fsck_depth_tmp], ecx
        mov     edi, fsck_stat
        call    fs_info
        mov     esi, [fsck_stat + fs_stat.first_cluster] ; ESI = свой кластер
        call    fs_dir_count
        mov     ebp, ecx                ; EBP = элементов
        xor     edi, edi                ; EDI = позиция
.entry:
        cmp     edi, ebp
        jae     .done
        mov     eax, ebx
        mov     ecx, edi
        call    fs_dir_seek
        push    edi
        mov     edi, fsck_stat
        call    fs_dir_info
        pop     edi
        jc      .next
        ; «..» — должна указывать на родителя
        cmp     word [fsck_stat + fs_stat.name], '..'
        jne     .not_parent
        cmp     byte [fsck_stat + fs_stat.name + 2], 0
        jne     .not_parent
        mov     eax, [fsck_stat + fs_stat.first_cluster]
        cmp     eax, [esp + 20]         ; EDX (кластер родителя) в кадре
        je      .next
        push    esi
        mov     esi, str_fsck_dotdot
        call    fsck_error
        pop     esi
        jmp     .next
.not_parent:
        cmp     byte [fsck_stat + fs_stat.type], FS_TYPE_DIR
        je      .dir
        ; --- Файл: длина цепочки = ceil(размер / кластер) ---
        inc     dword [fsck_files]
..@fsck_dir.file_chain:
        mov     eax, [fsck_stat + fs_stat.first_cluster]
        call    fsck_chain              ; ECX = кластеров
        mov     eax, [fsck_stat + fs_stat.size]
        add     eax, [fs_cluster_mask]
        xor     edx, edx
        div     dword [fs_cluster_bytes]
        cmp     eax, ecx
        je      .next
        push    esi
        mov     esi, str_fsck_length
        mov     eax, [fsck_stat + fs_stat.first_cluster]
        call    fsck_error
        pop     esi
        jmp     .next
.dir:
        ; --- Подкаталог: цепочка не пуста, и внутрь ---
        inc     dword [fsck_dirs]
        mov     eax, [fsck_stat + fs_stat.first_cluster]
        call    fsck_chain
        test    ecx, ecx
        jnz     .descend
        push    esi
        mov     esi, str_fsck_empty_dir
        call    fsck_error
        pop     esi
        jmp     .next
.descend:
        mov     ecx, [fsck_depth_tmp]
        inc     ecx
        cmp     ecx, FSCK_MAX_DEPTH
        ja      .too_deep
        mov     eax, ebx
        call    fs_open_at
        jc      .next
        push    eax
        mov     edx, esi                ; родитель для подкаталога — мы
        call    fsck_dir
        pop     eax
        call    fs_close
        mov     eax, [esp + 24]         ; глубина (ECX в кадре) —
        mov     [fsck_depth_tmp], eax   ; рекурсия её перезаписала
        jmp     .next
.too_deep:
        push    esi
        mov     esi, str_fsck_deep
        call    fsck_error
        pop     esi
.next:
        inc     edi
        jmp     .entry
.done:
        popad
        ret

; ----------------------------------------------------------------------------
;  fsck_chain — пройти цепочку, отметить кластеры
;  Вход: EAX = первый кластер (0 — цепочки нет). Выход: ECX = длина
; ----------------------------------------------------------------------------
fsck_chain:
        push    eax
        push    edx
        push    esi
        push    edi
        xor     ecx, ecx
        test    eax, eax
        jz      .done
        mov     edi, [fsck_map]
.cluster:
        call    fat_valid
        jc      .invalid
        bts     [edi], eax              ; CF = уже был отмечен
        jc      .cross
        inc     ecx
        inc     dword [fsck_used]
        cmp     ecx, [fs_clusters]
        ja      .loop
        mov     esi, [fs_fat]
        movzx   edx, word [esi + eax * 2]
        cmp     edx, FAT16_EOC
        jae     .done
        test    edx, edx
        jz      .to_free
        cmp     edx, FAT16_BAD
        je      .to_free
        mov     eax, edx
        jmp     .cluster
.invalid:
        mov     esi, str_fsck_invalid
        jmp     .error
.cross:
        mov     esi, str_fsck_cross
        jmp     .error
.loop:
        mov     esi, str_fsck_loop
        jmp     .error
.to_free:
        mov     esi, str_fsck_to_free
.error:
        call    fsck_error
.done:
        pop     edi
        pop     esi
        pop     edx
        pop     eax
        ret

; fsck_error: ESI -> описание, EAX = кластер или номер — счёт и вывод
fsck_error:
        inc     dword [fsck_errors]
        cmp     byte [fsck_verbose], 0
        je      .quiet
        KPRINTF `  fsck: %s (%u)\n`, esi, eax
.quiet:
        ret

        section .rodata
str_fsck_invalid    db 'chain points outside the volume', 0
str_fsck_cross      db 'cluster belongs to two files (cross-link)', 0
str_fsck_loop       db 'chain loops', 0
str_fsck_to_free    db 'chain runs into a free or bad cluster', 0
str_fsck_length     db 'chain length does not match the file size', 0
str_fsck_empty_dir  db 'directory without clusters', 0
str_fsck_dotdot     db '.. does not point to the parent', 0
str_fsck_deep       db 'directories nested too deep', 0
str_fsck_fat_copy   db 'FAT copy on disk differs from memory, copy', 0

        section .bss
        alignb  4
fsck_files      resd 1
fsck_dirs       resd 1
fsck_used       resd 1                  ; кластеров занято файлами
fsck_lost       resd 1
fsck_errors     resd 1
fsck_map        resd 1
fsck_depth_tmp  resd 1
fsck_verbose    resb 1
fsck_fix        resb 1
        alignb  4
fsck_stat       resb fs_stat_size

        section .text
