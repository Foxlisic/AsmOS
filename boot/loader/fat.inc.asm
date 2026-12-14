; ============================================================================
;  AsmOS
;  boot/loader/fat.inc.asm — чтение файлов с FAT16
;
;  Полноценная версия того, что VBR делал в 448 байтах:
;    - проверяет, что том действительно FAT16 с секторами по 512 байт;
;    - знает число кластеров и не выходит за него;
;    - хранит последний прочитанный сектор FAT (кэш на один сектор):
;      у файла, лежащего подряд, 256 кластеров подряд описаны в одном
;      секторе FAT, и он читается с диска один раз, а не на каждый кластер;
;    - сверяет длину цепочки кластеров с размером файла из каталога.
;
;  Буферы dir_buf и fat_buf — в области BSS загрузчика (см. loader.asm).
;  Соглашение об ошибках: CF = 1, DS:SI -> сообщение.
; ============================================================================

FAT16_MIN_CLUSTERS  equ 4085            ; меньше — это FAT12
FAT16_MAX_CLUSTERS  equ 65524           ; больше — это FAT32

; ----------------------------------------------------------------------------
;  fat_init — разобрать BPB
;  Вход: DS:SI -> BPB
; ----------------------------------------------------------------------------
fat_init:
        pushad
        cmp     word [si + BPB_BYTES_PER_SEC], 512
        jne     .bad_sector

        movzx   eax, byte [si + BPB_SEC_PER_CLUS]
        test    al, al
        jz      .bad_fs
        mov     [fat_spc], ax

..@fat_init.layout:
        mov     eax, [si + BPB_HIDDEN_SECS]
        mov     [fat_part_lba], eax

        ; fat_lba = hidden + reserved
        movzx   ebx, word [si + BPB_RSVD_SECS]
        add     eax, ebx
        mov     [fat_lba], eax

        ; root_lba = fat_lba + num_fats * fat_size
        movzx   ebx, byte [si + BPB_NUM_FATS]
        movzx   ecx, word [si + BPB_FAT_SIZE]
        imul    ebx, ecx
        add     eax, ebx
        mov     [fat_root_lba], eax

        ; секторов в корневом каталоге = root_entries * 32 / 512
        movzx   ecx, word [si + BPB_ROOT_ENTRIES]
        add     cx, 15                  ; округление вверх
        shr     cx, 4
        mov     [fat_root_secs], cx

        ; data_lba = root_lba + секторов каталога
        add     eax, ecx
        mov     [fat_data_lba], eax

        ; Всего секторов тома: 16-битное поле, а если там 0 — 32-битное
        movzx   eax, word [si + BPB_TOTAL_SECS16]
        test    eax, eax
        jnz     .have_total
        mov     eax, [si + BPB_TOTAL_SECS32]
.have_total:
        ; кластеров = (всего - (data_lba - part_lba)) / spc
        mov     ebx, [fat_data_lba]
        sub     ebx, [fat_part_lba]     ; секторов до области данных
        sub     eax, ebx
        jbe     .bad_fs
        xor     edx, edx
        movzx   ebx, word [fat_spc]
        div     ebx                     ; EAX = число кластеров

        ; По спецификации тип FAT определяется ТОЛЬКО числом кластеров,
        ; а не строкой 'FAT16' в BPB.
..@fat_init.fat16:
        cmp     eax, FAT16_MIN_CLUSTERS
        jb      .not_fat16
        cmp     eax, FAT16_MAX_CLUSTERS
        ja      .not_fat16
        inc     ax                      ; кластеры нумеруются с 2:
        mov     [fat_max_cluster], ax   ; последний = число + 1

        mov     dword [fat_cache_lba], 0xFFFFFFFF   ; кэш пуст
        popad
        clc
        ret

.bad_sector:
        mov     word [fat_error], msg_fat_sector
        jmp     .fail
.not_fat16:
        mov     word [fat_error], msg_fat_not16
        jmp     .fail
.bad_fs:
        mov     word [fat_error], msg_fat_bad_bpb
.fail:
        popad
        mov     si, [fat_error]
        stc
        ret

; ----------------------------------------------------------------------------
;  fat_find — найти файл в корневом каталоге
;  Вход : DS:SI -> имя в формате каталога (11 байт, 'KERNEL  SYS')
;  Выход: CF = 0 — найден: AX = первый кластер, ECX = размер файла
;         CF = 1 — не найден или ошибка чтения, SI -> сообщение
; ----------------------------------------------------------------------------
fat_find:
        push    es
        push    di
        push    bx
        push    dx
        push    0
        pop     es                      ; буфер каталога — в сегменте 0

        mov     eax, [fat_root_lba]
        mov     dx, [fat_root_secs]
.read_sector:
        mov     bx, dir_buf
        push    si                      ; SI -> искомое имя
        call    disk_read               ; при ошибке SI -> сообщение,
        jc      .read_error             ; а имя ещё лежит в стеке
        pop     si
        mov     di, bx
.check_entry:
        cmp     byte [di + DIR_NAME], DIR_END_MARK
        je      .not_found              ; дальше записей нет
..@fat_find.skip:
        cmp     byte [di + DIR_NAME], DIR_DELETED_MARK
        je      .next_entry
        test    byte [di + DIR_ATTR], ATTR_VOLUME_ID | ATTR_DIRECTORY
        jnz     .next_entry
..@fat_find.compare:
        push    si
        push    di
        mov     cx, DIR_NAME_LEN
        repe    cmpsb
        pop     di
        pop     si
        je      .found
.next_entry:
        add     di, DIR_ENTRY_SIZE
        cmp     di, dir_buf + 512
        jb      .check_entry
        inc     eax
        dec     dx
        jnz     .read_sector

.not_found:
        mov     si, msg_fat_not_found
        stc
        jmp     .exit
.read_error:
        add     sp, 2                   ; выбросить сохранённый SI
        stc
        jmp     .exit
.found:
        mov     ax, [di + DIR_FIRST_CLUSTER]
        mov     ecx, [di + DIR_FILE_SIZE]
        clc
.exit:
        pop     dx
        pop     bx
        pop     di
        pop     es
        ret

; ----------------------------------------------------------------------------
;  fat_next — следующий кластер цепочки
;  Вход : AX = номер кластера
;  Выход: CF = 0 — AX = значение элемента FAT (следующий кластер или EOC)
;         CF = 1 — ошибка чтения, SI -> сообщение
; ----------------------------------------------------------------------------
fat_next:
        push    es
        push    ebx
        push    eax                     ; сохраняем EAX целиком: в AX вернём
                                        ; ответ, старшую половину — исходную
        push    0
        pop     es

        movzx   ebx, al                 ; BX = N mod 256 — номер элемента
        movzx   eax, ah                 ;      в секторе
        add     eax, [fat_lba]          ; EAX = LBA сектора FAT
..@fat_next.cache_hit:
        cmp     eax, [fat_cache_lba]
        je      .cached

..@fat_next.read_fat:
        push    bx
        mov     bx, fat_buf
        call    disk_read
        pop     bx
        jc      .error
        mov     [fat_cache_lba], eax

.cached:
        add     bx, bx                  ; 2 байта на элемент
        pop     eax
        mov     ax, [fat_buf + bx]
        clc
        pop     ebx
        pop     es
        ret

.error:
        mov     dword [fat_cache_lba], 0xFFFFFFFF
        pop     eax
        pop     ebx
        pop     es
        stc                             ; SI уже указывает на сообщение
        ret

; ----------------------------------------------------------------------------
;  fat_read_file — загрузить файл целиком
;  Вход : AX  = первый кластер
;         ECX = размер файла, байт
;         DX  = сегмент, куда грузить (с нулевого смещения)
;  Выход: CF = 0 — успех; CF = 1 — ошибка, SI -> сообщение
;
;  Читаем ровно столько секторов, сколько занимает файл, по одному,
;  сдвигая сегмент на 0x20 после каждого (как в VBR). Конец цепочки
;  обязан совпасть с концом файла — иначе FAT или каталог повреждены.
;  На каждый кластер печатается точка — индикатор хода загрузки.
; ----------------------------------------------------------------------------
fat_read_file:
        pushad
        push    es
        mov     es, dx

        ; Секторов в файле = (размер + 511) / 512
        add     ecx, 511
        shr     ecx, 9
        mov     edi, ecx                ; EDI = осталось прочитать секторов
        test    edi, edi
        jz      .ok                     ; пустой файл — читать нечего

.cluster:
        ; Номер кластера должен быть в пределах 2..fat_max_cluster
        cmp     ax, 2
        jb      .bad_cluster
        cmp     ax, [fat_max_cluster]
        ja      .bad_cluster
        mov     [fat_cur_cluster], ax

        ; EBP = LBA первого сектора кластера = data_lba + (N - 2) * spc
        sub     ax, 2
        mul     word [fat_spc]          ; DX:AX = (N - 2) * spc
        push    dx
        push    ax
        pop     ebp                     ; DX:AX -> EBP
        add     ebp, [fat_data_lba]
        mov     cx, [fat_spc]           ; CX = секторов в кластере

.sector:
        mov     eax, ebp
        xor     bx, bx                  ; буфер ES:0000
        call    disk_read
        jc      .error
        inc     ebp
        mov     dx, es                  ; следующий сектор — на 512 байт
        add     dx, 512 / 16            ; (0x20 параграфов) дальше
        mov     es, dx
        dec     edi
        jz      .last_sector
        loop    .sector

        ; Кластер прочитан, а файл не кончился: нужен следующий кластер
        call    .progress
        mov     ax, [fat_cur_cluster]
        call    fat_next
        jc      .error
..@fat_read_file.chain_end:
        cmp     ax, FAT16_EOC
        jb      .cluster
        mov     si, msg_fat_short       ; цепочка кончилась раньше файла
        jmp     .error

.last_sector:
        ; Файл прочитан. Его последний кластер обязан быть концом цепочки.
        call    .progress
        mov     ax, [fat_cur_cluster]
        call    fat_next
        jc      .error
        cmp     ax, FAT16_EOC
        jae     .ok
        mov     si, msg_fat_long        ; файл кончился, а цепочка — нет
        jmp     .error

.bad_cluster:
        mov     si, msg_fat_cluster
.error:
        mov     [fat_error], si         ; POPAD восстановит SI — сохраним
        pop     es                      ; указатель на сообщение в памяти
        popad
        mov     si, [fat_error]
        stc
        ret
.ok:
        pop     es
        popad
        clc
        ret

; Точка на экране — один кластер загружен
.progress:
        push    ax
        mov     al, '.'
        call    print_char
        pop     ax
        ret

; ----------------------------------------------------------------------------
;  Данные
; ----------------------------------------------------------------------------
msg_fat_sector      db 'FAT: sector size is not 512 bytes', 0
msg_fat_not16       db 'FAT: volume is not FAT16', 0
msg_fat_bad_bpb     db 'FAT: invalid BPB', 0
msg_fat_not_found   db 'file not found', 0
msg_fat_cluster     db 'FAT: invalid cluster number in chain', 0
msg_fat_short       db 'FAT: cluster chain is shorter than file', 0
msg_fat_long        db 'FAT: cluster chain is longer than file', 0

        align   4
fat_part_lba        dd 0                ; LBA начала раздела
fat_lba             dd 0                ; LBA первой копии FAT
fat_root_lba        dd 0                ; LBA корневого каталога
fat_data_lba        dd 0                ; LBA кластера 2
fat_cache_lba       dd 0                ; какой сектор FAT лежит в fat_buf
fat_root_secs       dw 0                ; секторов в корневом каталоге
fat_spc             dw 0                ; секторов в кластере
fat_max_cluster     dw 0                ; номер последнего кластера
fat_cur_cluster     dw 0
fat_error           dw 0                ; сообщение об ошибке (временно)
