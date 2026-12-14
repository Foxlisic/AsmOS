; ============================================================================
;  AsmOS
;  kernel/fscmd.inc.asm — команды монитора для файловой системы
;
;    vol              сведения о смонтированном томе
;    ls [путь]        содержимое каталога
;    cd [путь] / pwd  текущий каталог монитора
;    cat <путь>       показать файл (первые 4 КиБ)
;    stat <путь>      все сведения о файле или каталоге
;    walk [путь]      ходить по каталогу клавишами: стрелки — шаг,
;                     Home/End — края, Enter — открыть, Backspace —
;                     наверх, Esc — выход
;    date             дата и время часов RTC
;    write <путь> <текст>   записать строку в файл (создать или заменить)
;    append <путь> <текст>  дописать строку в конец файла
;    mkdir <путь>     создать каталог
;    rm <путь>        удалить файл или пустой каталог
;    cp <откуда> <куда>     скопировать файл
;    fsck [fix]       проверить том; fix — освободить потерянные кластеры
;  Путь в командах с двумя аргументами можно взять в кавычки:
;  cp "A long file name.txt" copy.txt
;  Относительные пути считаются от текущего каталога монитора.
; ============================================================================

CAT_LIMIT       equ 4096

        section .text

; fscmd_error: EAX = код FS_E_* -> строка
fscmd_error:
        push    eax
        push    esi
        mov     esi, str_fs_unknown
        cmp     eax, FS_E_LAST
        ja      .print
        mov     esi, [fs_error_names + eax * 4]
.print:
        KPRINTF `  error: %s\n`, esi
        pop     esi
        pop     eax
        ret

; fscmd_open: ESI -> путь (пустой — текущий каталог) -> EAX = FILE_ID,
; CF = 1 — ошибка уже напечатана
fscmd_open:
        cmp     byte [esi], 0
        jne     .path
        mov     esi, str_dot
.path:
        mov     eax, [mon_cwd]
        call    fs_open
        jnc     .done
        call    fscmd_error
        stc
.done:
        ret

; ----------------------------------------------------------------------------
;  vol
; ----------------------------------------------------------------------------
cmd_vol:
        cmp     byte [fs_mounted], 0
        jne     .mounted
        KPRINTF `  no volume mounted\n`
        ret
.mounted:
        mov     eax, [fs_serial]
        mov     edx, eax
        shr     edx, 16
        and     eax, 0xFFFF
        KPRINTF `  volume   : %s, serial %04X-%04X, FAT16\n`, fs_label, edx, eax
        mov     eax, [fs_cluster_bytes]
        shr     eax, 10
        mov     ecx, [fs_clusters]
        mov     edx, ecx
        imul    edx, eax                ; КиБ
        call    fs_free_clusters
        mov     esi, eax
        imul    esi, [fs_cluster_bytes]
        shr     esi, 10
        push    eax
        mov     eax, [fs_cluster_bytes]
        shr     eax, 10
        KPRINTF `  clusters : %u of %u KB, %u KB total, %u KB free\n`, \
                ecx, eax, edx, esi
        pop     eax
        KPRINTF `  layout   : partition at %u, FAT at %u (%u sectors, in memory)\n`, \
                dword [fs_part_lba], dword [fs_fat_lba], dword [fs_fat_sectors]
        KPRINTF `             root at %u (%u entries), data at %u\n`, \
                dword [fs_root_lba], dword [fs_root_entries], dword [fs_data_lba]
        KPRINTF `  handles  : %u of %u open\n`, dword [fs_open_count], FS_HANDLES
        ret

; ----------------------------------------------------------------------------
;  ls [путь]
; ----------------------------------------------------------------------------
cmd_ls:
        call    fscmd_open
        jc      .done
        mov     ebx, eax                ; EBX = каталог
        call    fs_dir_count
        jnc     .dir
        call    fscmd_error             ; это файл
        jmp     .close
.dir:
        KPRINTF `  %u entries\n`, ecx
        mov     ebp, ecx
        xor     ecx, ecx
.entry:
        cmp     ecx, ebp
        jae     .close
        mov     eax, ebx
        call    fs_dir_seek
        mov     edi, fscmd_stat
        call    fs_dir_info
        jc      .error
        call    fscmd_line              ; строка элемента ECX
        inc     ecx
        jmp     .entry
.error:
        call    fscmd_error
.close:
        mov     eax, ebx
        call    fs_close
.done:
        ret

; fscmd_line: ECX = позиция, [fscmd_stat] — элемент -> строка ls / walk
fscmd_line:
        pushad
        mov     edi, fscmd_stat
        call    fscmd_attr_str          ; ESI -> «d-r--» и т. п.
        mov     ax, [edi + fs_stat.mdate]
        mov     dx, [edi + fs_stat.mtime]
        call    fs_date_decode
        movzx   eax, bh                 ; месяц
        movzx   ebx, bl                 ; день
        movzx   ebp, dh                 ; часы
        movzx   edx, dl                 ; минуты
        mov     [fscmd_year], ecx
        mov     [fscmd_month], eax
        lea     eax, [edi + fs_stat.name]
        mov     ecx, [esp + 24]         ; позиция (ECX в кадре PUSHAD)
        cmp     byte [edi + fs_stat.type], FS_TYPE_DIR
        je      .dir
        KPRINTF `  %4u %s %9u  %04u-%02u-%02u %02u:%02u  %s\n`, \
                ecx, esi, dword [edi + fs_stat.size], dword [fscmd_year], \
                dword [fscmd_month], ebx, ebp, edx, eax
        popad
        ret
.dir:
        KPRINTF `  %4u %s     <DIR>  %04u-%02u-%02u %02u:%02u  %s\n`, \
                ecx, esi, dword [fscmd_year], \
                dword [fscmd_month], ebx, ebp, edx, eax
        popad
        ret

; fscmd_attr_str: EDI -> fs_stat -> ESI -> строка атрибутов «drhsa»
fscmd_attr_str:
        push    eax
        push    ecx
        mov     al, [edi + fs_stat.attr]
        mov     esi, fscmd_attr
        mov     dword [esi], '----'
        mov     word [esi + 4], '-'     ; 5-й символ и 0
        mov     ecx, 4
.bit:
        test    al, [attr_bits + ecx]
        jz      .no
        mov     ah, [attr_chars + ecx]
        mov     [esi + ecx], ah
.no:
        dec     ecx
        jns     .bit
        pop     ecx
        pop     eax
        ret

; ----------------------------------------------------------------------------
;  cd [путь], pwd
; ----------------------------------------------------------------------------
cmd_cd:
        cmp     byte [esi], 0
        jne     .path
        mov     esi, str_root           ; без аргумента — в корень
.path:
        push    esi
        call    fscmd_open
        pop     esi
        jc      .done
        mov     ebx, eax
        call    fs_dir_count            ; каталог?
        jnc     .dir
        call    fscmd_error
        mov     eax, ebx
        call    fs_close
        ret
.dir:
        mov     eax, [mon_cwd]          ; старый текущий — закрыть
        test    eax, eax
        jz      .no_old
        call    fs_close
.no_old:
        mov     [mon_cwd], ebx
        call    cwd_update              ; ESI -> путь, как его ввели
        call    cmd_pwd
.done:
        ret

cmd_pwd:
        KPRINTF `  %s\n`, mon_cwd_path
        ret

; cwd_update: ESI -> путь (абсолютный или относительный) — пересчитать
; строку mon_cwd_path: «.» пропускается, «..» убирает последний
; компонент, остальное дописывается через «/»
; path_update: то же для любой строки пути (EBP -> она, MON_PATH_MAX
; байт) — ею пользуется и SYS_CHDIR для текущего каталога процесса (шаг 31)
cwd_update:
        push    ebp
        mov     ebp, mon_cwd_path
        call    path_update
        pop     ebp
        ret

path_update:
        pushad
        mov     al, [esi]
        cmp     al, '/'
        je      .absolute
        cmp     al, '\'
        jne     .component
.absolute:
        mov     word [ebp], '/'
.component:
        mov     cl, [esi]
        cmp     cl, '/'
        je      .skip
        cmp     cl, '\'
        je      .skip
        test    cl, cl
        jz      .done
        ; Длина компонента
        xor     edx, edx
.len:
        mov     cl, [esi + edx]
        call    fs_is_separator
        je      .have_len
        inc     edx
        jmp     .len
.have_len:
        cmp     edx, 1
        jne     .not_dot
        cmp     byte [esi], '.'
        je      .next                   ; «.»
.not_dot:
        cmp     edx, 2
        jne     .append
        cmp     word [esi], '..'
        jne     .append
        ; «..» — отрезать последний компонент
        mov     edi, ebp
        call    kstrlen_edi             ; ECX = длина
        lea     edi, [ebp + ecx]
.back:
        lea     eax, [ebp + 1]
        cmp     edi, eax
        jbe     .root
        dec     edi
        cmp     byte [edi], '/'
        jne     .back
        mov     byte [edi], 0
        jmp     .next
.root:
        mov     word [ebp], '/'
        jmp     .next
.append:
        mov     edi, ebp
        call    kstrlen_edi
        lea     edi, [ebp + ecx]
        mov     eax, ecx
        add     eax, edx
        cmp     eax, MON_PATH_MAX - 2
        jae     .next                   ; слишком длинно — не пишем
        cmp     ecx, 1
        je      .copy                   ; после «/» корня разделитель есть
        mov     byte [edi], '/'
        inc     edi
.copy:
        push    esi
        mov     ecx, edx
        rep     movsb
        mov     byte [edi], 0
        pop     esi
.next:
        add     esi, edx
        jmp     .component
.skip:
        inc     esi
        jmp     .component
.done:
        popad
        ret

; kstrlen_edi: EDI -> строка -> ECX = длина
kstrlen_edi:
        push    eax
        push    esi
        mov     esi, edi
        call    kstrlen
        mov     ecx, eax
        pop     esi
        pop     eax
        ret

; ----------------------------------------------------------------------------
;  cat <путь>
; ----------------------------------------------------------------------------
cmd_cat:
        cmp     byte [esi], 0
        je      .usage
        call    fscmd_open
        jc      .done
        mov     ebx, eax
        mov     ecx, CAT_LIMIT
        call    kmalloc
        jc      .nomem
        mov     edi, eax
        mov     eax, ebx
        call    fs_read                 ; EAX = прочитано
        jc      .error
        mov     ecx, eax
        mov     esi, edi
        jecxz   .printed
.char:
        movzx   eax, byte [esi]
        cmp     al, 10
        je      .put
        cmp     al, 9
        je      .put
        cmp     al, ' '
        jb      .dot
        cmp     al, 0x7E
        jbe     .put
.dot:
        mov     al, '.'
.put:
        KPRINTF `%c`, eax
        inc     esi
        loop    .char
.printed:
        mov     eax, ebx                ; остаток — только сказать
        mov     esi, fscmd_stat
        push    edi
        mov     edi, esi
        call    fs_info
        pop     edi
        mov     eax, [fscmd_stat + fs_stat.size]
        sub     eax, [fscmd_stat + fs_stat.position]
        jz      .free
        KPRINTF `\n  ... %u more bytes\n`, eax
.free:
        mov     eax, edi
        call    kfree
        mov     eax, ebx
        call    fs_close
.done:
        ret
.error:
        call    fscmd_error
        jmp     .free
.nomem:
        KPRINTF `  out of memory\n`
        mov     eax, ebx
        call    fs_close
        ret
.usage:
        KPRINTF `Usage: cat <path>\n`
        ret

; ----------------------------------------------------------------------------
;  stat <путь>
; ----------------------------------------------------------------------------
cmd_stat:
        call    fscmd_open
        jc      .done
        mov     ebx, eax
        mov     edi, fscmd_stat
        call    fs_info
        mov     eax, ebx
        call    fs_close
        call    fscmd_print_stat
.done:
        ret

; fscmd_print_stat: [fscmd_stat] -> все сведения
fscmd_print_stat:
        pushad
        mov     edi, fscmd_stat
        lea     eax, [edi + fs_stat.name]
        lea     edx, [edi + fs_stat.short]
        KPRINTF `  name     : %s\n  short    : %s\n`, eax, edx
        call    fscmd_attr_str
        movzx   eax, byte [edi + fs_stat.attr]
        mov     edx, str_file
        cmp     byte [edi + fs_stat.type], FS_TYPE_DIR
        jne     .type
        mov     edx, str_directory
.type:
        KPRINTF `  type     : %s, attributes %02X (%s)\n`, edx, eax, esi
        cmp     byte [edi + fs_stat.type], FS_TYPE_DIR
        je      .dir
        KPRINTF `  size     : %u bytes\n`, dword [edi + fs_stat.size]
        jmp     .place
.dir:
        KPRINTF `  entries  : %u (with ..)\n`, dword [edi + fs_stat.count]
.place:
        KPRINTF `  cluster  : %u, first sector %u\n`, \
                dword [edi + fs_stat.first_cluster], dword [edi + fs_stat.first_sector]
        ; Создан: дата, время и десятки мс (0..199 — добавка 0..1,99 с)
        mov     ax, [edi + fs_stat.cdate]
        mov     dx, [edi + fs_stat.ctime]
        call    fs_date_decode
        movzx   esi, ah                 ; секунды
        push    eax
        movzx   eax, byte [edi + fs_stat.ctenth]
        push    edx
        xor     edx, edx
        mov     ebp, 100
        div     ebp                     ; EAX = целые секунды, EDX = сотые
        add     esi, eax
        mov     ebp, edx
        pop     edx
        pop     eax
        movzx   eax, bh
        movzx   ebx, bl
        movzx   edi, dh
        movzx   edx, dl
        KPRINTF `  created  : %04u-%02u-%02u %02u:%02u:%02u.%02u\n`, \
                ecx, eax, ebx, edi, edx, esi, ebp
        mov     edi, fscmd_stat
        mov     ax, [edi + fs_stat.mdate]
        mov     dx, [edi + fs_stat.mtime]
        KPRINTF `  modified :`
        call    fscmd_datetime
        KPRINTF `\n`
        mov     ax, [edi + fs_stat.adate]
        xor     edx, edx
        call    fs_date_decode
        movzx   eax, bh
        movzx   ebx, bl
        KPRINTF `  accessed : %04u-%02u-%02u (FAT keeps only the date)\n`, ecx, eax, ebx
        popad
        ret

; fscmd_datetime: AX = дата, DX = время -> « гггг-мм-дд чч:мм:сс»
fscmd_datetime:
        pushad
        call    fs_date_decode
        movzx   eax, ah                 ; секунды
        push    eax
        movzx   eax, bh
        movzx   ebx, bl
        movzx   esi, dh
        movzx   edx, dl
        pop     edi
        KPRINTF ` %04u-%02u-%02u %02u:%02u:%02u`, ecx, eax, ebx, esi, edx, edi
        popad
        ret

; ----------------------------------------------------------------------------
;  walk [путь] — ходить по каталогу
; ----------------------------------------------------------------------------
cmd_walk:
        call    fscmd_open
        jc      .done
        mov     ebx, eax                ; EBX = каталог
        call    fs_dir_count
        jnc     .start
        call    fscmd_error
        jmp     .close
.start:
        KPRINTF `  Up/Down: step, Home/End: edges, Enter: open, Backspace: up, Esc: quit\n`
.show:
        mov     eax, ebx
        call    fs_dir_count
        test    ecx, ecx
        jz      .empty
        call    fs_dir_tell             ; ECX = позиция
        mov     edi, fscmd_stat
        mov     eax, ebx
        call    fs_dir_info
        jc      .error
        call    fscmd_line
        jmp     .key
.empty:
        KPRINTF `  (empty)\n`
.key:
        call    kbd_wait_event
        test    eax, KEV_RELEASED
        jnz     .key
        shr     eax, KEV_KEY_SHIFT
        and     eax, 0xFF               ; код клавиши
        mov     edx, eax
        mov     eax, ebx
        cmp     edx, KEY_DOWN
        je      .next
        cmp     edx, KEY_RIGHT
        je      .next
        cmp     edx, KEY_UP
        je      .prev
        cmp     edx, KEY_LEFT
        je      .prev
        cmp     edx, KEY_HOME
        je      .home
        cmp     edx, KEY_END
        je      .end
        cmp     edx, KEY_ENTER
        je      .enter
        cmp     edx, KEY_BACKSPACE
        je      .up
        cmp     edx, KEY_ESC
        je      .close
        jmp     .key
.next:
        call    fs_dir_next
        jc      .edge
        jmp     .show
.prev:
        call    fs_dir_prev
        jc      .edge
        jmp     .show
.home:
        xor     ecx, ecx
        call    fs_dir_seek
        jmp     .show
.end:
        call    fs_dir_count
        test    ecx, ecx
        jz      .show
        dec     ecx
        call    fs_dir_seek
        jmp     .show
.edge:                                  ; дальше некуда — короткий писк
        push    edx
        mov     eax, 220
        mov     edx, 30
        call    speaker_beep
        pop     edx
        jmp     .key
.up:
        mov     esi, str_dotdot
        call    fs_dir_find
        jc      .edge                   ; корень: «..» нет
.enter:
        mov     eax, ebx
        call    fs_open_at              ; EAX = элемент
        jc      .error_key
        mov     esi, eax
        mov     edi, fscmd_stat
        call    fs_info
        cmp     byte [fscmd_stat + fs_stat.type], FS_TYPE_DIR
        je      .descend
        call    fscmd_print_stat        ; файл — показать сведения
        mov     eax, esi
        call    fs_close
        jmp     .key
.descend:
        mov     eax, ebx                ; войти: старый каталог закрыть
        call    fs_close
        mov     ebx, esi
        lea     eax, [fscmd_stat + fs_stat.name]
        KPRINTF `  -> %s\n`, eax
        jmp     .show
.error_key:
        call    fscmd_error
        jmp     .key
.error:
        call    fscmd_error
.close:
        mov     eax, ebx
        call    fs_close
.done:
        ret

; ----------------------------------------------------------------------------
;  Разбор аргументов: fscmd_token — слово или "строка в кавычках"
;  Вход: ESI -> аргументы, EDI -> буфер (FS_PATH_MAX)
;  Выход: ESI -> за словом и пробелами; CF = 1 — слова нет
; ----------------------------------------------------------------------------
fscmd_token:
        push    eax
        push    ecx
        push    edi
        call    skip_spaces
        xor     ecx, ecx
        mov     ah, ' '                 ; конец слова
        cmp     byte [esi], '"'
        jne     .copy
        mov     ah, '"'
        inc     esi
.copy:
        mov     al, [esi]
        test    al, al
        jz      .end
        cmp     al, ah
        je      .close
        cmp     ecx, FS_PATH_MAX - 1
        jae     .skip
        stosb
        inc     ecx
.skip:
        inc     esi
        jmp     .copy
.close:
        inc     esi                     ; закрывающая кавычка или пробел
.end:
        mov     byte [edi], 0
        call    skip_spaces
        pop     edi
        test    ecx, ecx
        jz      .empty
        pop     ecx
        pop     eax
        clc
        ret
.empty:
        pop     ecx
        pop     eax
        stc
        ret

; ----------------------------------------------------------------------------
;  date
; ----------------------------------------------------------------------------
cmd_date:
        call    rtc_read
        movzx   eax, byte [rtc_now_month]
        movzx   edx, byte [rtc_now_day]
        movzx   ebx, byte [rtc_now_hour]
        movzx   esi, byte [rtc_now_minute]
        movzx   edi, byte [rtc_now_second]
        KPRINTF `  %04u-%02u-%02u %02u:%02u:%02u (CMOS RTC)\n`, \
                dword [rtc_now_year], eax, edx, ebx, esi, edi
        ret

; ----------------------------------------------------------------------------
;  write <путь> <текст>, append <путь> <текст>
;  write заменяет содержимое (fs_truncate с позиции 0), append дописывает
;  (fs_seek в конец). Файла нет — создаётся. К тексту добавляется \n.
; ----------------------------------------------------------------------------
cmd_write:
        mov     byte [fscmd_append], 0
        jmp     fscmd_write_common
cmd_append:
        mov     byte [fscmd_append], 1
fscmd_write_common:
        mov     edi, fscmd_path
        call    fscmd_token
        jc      .usage
        mov     [fscmd_text], esi       ; остаток строки — текст
        ; Открыть, а если нет — создать
        mov     esi, fscmd_path
        mov     eax, [mon_cwd]
        call    fs_open
        jnc     .opened
        cmp     eax, FS_E_NOTFOUND
        jne     .error
        mov     esi, fscmd_path
        mov     eax, [mon_cwd]
        call    fs_create
        jc      .error
.opened:
        mov     ebx, eax
        mov     edi, fscmd_stat
        call    fs_info
        jc      .error_close
        cmp     byte [fscmd_append], 0
        je      .replace
        mov     edx, [fscmd_stat + fs_stat.size]
        mov     eax, ebx
        call    fs_seek                 ; в конец
        jc      .error_close
        jmp     .write
.replace:
        mov     eax, ebx                ; позиция 0: обрезать всё
        call    fs_truncate
        jc      .error_close
.write:
        mov     esi, [fscmd_text]
        call    kstrlen                 ; EAX = длина текста
        mov     ecx, eax
        mov     eax, ebx
        call    fs_write
        jc      .error_close
        mov     edx, eax
        mov     esi, str_newline
        mov     ecx, 1
        mov     eax, ebx
        call    fs_write
        jc      .error_close
        inc     edx
        mov     edi, fscmd_stat
        mov     eax, ebx
        call    fs_info
        KPRINTF `  %u bytes written, file size %u\n`, edx, \
                dword [fscmd_stat + fs_stat.size]
        mov     eax, ebx
        call    fs_close
        ret
.error_close:
        call    fscmd_error
        mov     eax, ebx
        call    fs_close
        ret
.error:
        call    fscmd_error
        ret
.usage:
        KPRINTF `Usage: write|append <path> <text>\n`
        ret

; ----------------------------------------------------------------------------
;  mkdir <путь>, rm <путь>
; ----------------------------------------------------------------------------
cmd_mkdir:
        cmp     byte [esi], 0
        je      .usage
        mov     eax, [mon_cwd]
        call    fs_mkdir
        jc      .error
        ret
.error:
        call    fscmd_error
        ret
.usage:
        KPRINTF `Usage: mkdir <path>\n`
        ret

cmd_rm:
        cmp     byte [esi], 0
        je      .usage
        mov     eax, [mon_cwd]
        call    fs_remove
        jc      .error
        ret
.error:
        call    fscmd_error
        ret
.usage:
        KPRINTF `Usage: rm <path>\n`
        ret

; ----------------------------------------------------------------------------
;  cp <откуда> <куда> — копировать файл (куда уже есть — заменить)
; ----------------------------------------------------------------------------
CP_CHUNK        equ 8192

cmd_cp:
        mov     edi, fscmd_path
        call    fscmd_token
        jc      .usage
        mov     edi, fscmd_path2
        call    fscmd_token
        jc      .usage
        mov     esi, fscmd_path
        mov     eax, [mon_cwd]
        call    fs_open
        jc      .error
        mov     ebx, eax                ; EBX = откуда
        mov     esi, fscmd_path2
        mov     eax, [mon_cwd]
        call    fs_open
        jnc     .dst_open
        cmp     eax, FS_E_NOTFOUND
        jne     .error_src
        mov     esi, fscmd_path2
        mov     eax, [mon_cwd]
        call    fs_create
        jc      .error_src
.dst_open:
        mov     ebp, eax                ; EBP = куда
        call    fs_truncate
        jc      .error_both
        mov     ecx, CP_CHUNK
        call    kmalloc
        jc      .nomem
        mov     edi, eax                ; EDI = буфер
        call    timer_get_us
        mov     [fscmd_time], eax
        xor     edx, edx                ; скопировано
.chunk:
        mov     eax, ebx
        mov     ecx, CP_CHUNK
        call    fs_read
        jc      .error_buf
        test    eax, eax
        jz      .copied
        mov     ecx, eax
        mov     esi, edi
        mov     eax, ebp
        call    fs_write
        jc      .error_buf
        add     edx, eax
        cmp     eax, ecx
        je      .chunk
        mov     eax, FS_E_DISKFULL      ; записалось не всё
        jmp     .error_buf
.copied:
        call    timer_get_us
        sub     eax, [fscmd_time]
        mov     ecx, eax
        shr     ecx, 10                 ; ~мс (делитель 1024 — достаточно)
        KPRINTF `  %u bytes copied in about %u ms\n`, edx, ecx
        mov     eax, edi
        call    kfree
        mov     eax, ebp
        call    fs_close
        mov     eax, ebx
        call    fs_close
        ret
.error_buf:
        call    fscmd_error
        mov     eax, edi
        call    kfree
        jmp     .close_both
.nomem:
        mov     eax, FS_E_NOMEM
.error_both:
        call    fscmd_error
.close_both:
        mov     eax, ebp
        call    fs_close
        mov     eax, ebx
        call    fs_close
        ret
.error_src:
        call    fscmd_error
        mov     eax, ebx
        call    fs_close
        ret
.error:
        call    fscmd_error
        ret
.usage:
        KPRINTF `Usage: cp <from> <to>  (paths with spaces in "quotes")\n`
        ret

; ----------------------------------------------------------------------------
;  fsck [fix]
; ----------------------------------------------------------------------------
cmd_fsck:
        mov     byte [fsck_verbose], 1
        mov     byte [fsck_fix], 0
        cmp     dword [esi], 'fix'      ; «fix» и 0 — ровно 4 байта
        jne     .run
        mov     byte [fsck_fix], 1
.run:
        call    timer_get_us
        mov     ebx, eax
        call    fs_check
        pushfd
        call    timer_get_us
        sub     eax, ebx
        shr     eax, 10
        KPRINTF `  %u files, %u directories, %u clusters in use, %u lost\n`, \
                dword [fsck_files], dword [fsck_dirs], dword [fsck_used], \
                dword [fsck_lost]
        popfd
        jc      .errors
        KPRINTF `  no errors (about %u ms)\n`, eax
        jmp     .lost
.errors:
        KPRINTF `  %u ERRORS\n`, dword [fsck_errors]
.lost:
        cmp     dword [fsck_lost], 0
        je      .done
        cmp     byte [fsck_fix], 0
        jne     .fixed
        KPRINTF `  lost clusters can be freed with: fsck fix\n`
        ret
.fixed:
        KPRINTF `  lost clusters freed\n`
.done:
        ret

        section .rodata
str_newline     db 10, 0
str_dot         db '.', 0
str_dotdot      db '..', 0
str_root        db '/', 0
str_file        db 'file', 0
str_directory   db 'directory', 0
str_fs_unknown  db 'unknown error', 0
; Атрибуты для «drhsa»: бит и буква по позиции
attr_bits       db ATTR_DIRECTORY, ATTR_READ_ONLY, ATTR_HIDDEN, ATTR_SYSTEM, ATTR_ARCHIVE
attr_chars      db 'd', 'r', 'h', 's', 'a'

        section .bss
        alignb  4
MON_PATH_MAX    equ 256
mon_cwd         resd 1                  ; текущий каталог монитора (0 — корень)
mon_cwd_path    resb MON_PATH_MAX
fscmd_year      resd 1
fscmd_month     resd 1
fscmd_attr      resb 8
fscmd_text      resd 1
fscmd_time      resd 1
fscmd_append    resb 1
fscmd_path      resb FS_PATH_MAX
fscmd_path2     resb FS_PATH_MAX
        alignb  4
fscmd_stat      resb fs_stat_size

        section .text
