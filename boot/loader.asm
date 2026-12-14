; ============================================================================
;  AsmOS — шаг 04
;  boot/loader.asm — загрузчик второй стадии (файл LOADER.SYS)
;
;  Процессор : Intel 80386
;  Режим     : 16-битный реальный режим
;  Формат    : плоский двоичный файл, не более 32 КиБ вместе с BSS
;
;  Что делает:
;    1. Определяет процессор: 386 или 486+.
;    2. Включает линию A20.
;    3. Получает у BIOS объём и карту памяти.
;    4. Находит на FAT16 файл KERNEL.SYS и загружает его в буфер
;       0x10000..0x8FFFF (не более 512 КиБ).
;    5. Проверяет заголовок ядра и то, что ядру хватит памяти.
;    6. Заполняет структуру boot_info (0x0500) для ядра.
;    7. Переходит в защищённый режим, переносит ядро на 1 МиБ и запускает
;       его (boot/loader/pmode.inc.asm).
;
;  Состояние на входе (его создаёт VBR):
;    CS:IP = 0000:8000, DS = SS = 0
;    DL    = номер загрузочного диска BIOS
;    DS:SI = BPB раздела в памяти (0000:7C00)
;
;  Карта памяти:
;    0x00500  boot_info                  0x07C00  BPB (от VBR)
;    0x00600  карта памяти (768 Б)       0x08000  загрузчик + BSS
;    0x00900..0x07BFF  стек              0x10000  буфер для KERNEL.SYS
; ============================================================================

        cpu     386
        bits    16
        org     0x8000

%include "x86.inc.asm"
%include "fat16.inc.asm"
%include "boot_proto.inc.asm"
%include "loader/macros.inc.asm"

LOADER_ORG      equ 0x8000
LOADER_LIMIT    equ 0x10000             ; всё должно уместиться ниже
STACK_TOP       equ 0x7C00

; ============================================================================
;  Точка входа
; ============================================================================
start:
        cli
        xor     ax, ax
        mov     ds, ax
        mov     es, ax
        mov     ss, ax
        mov     sp, STACK_TOP
        sti
        cld

        mov     [boot_drive], dl
        mov     [bpb_ptr], si

        ; Обнуляем boot_info и карту памяти
        mov     di, BOOT_INFO_ADDR
        mov     cx, (MEMMAP_ADDR + MEMMAP_MAX * mmap_entry_size - BOOT_INFO_ADDR) / 2
        xor     ax, ax
        rep     stosw

        mov     dword [BOOT_INFO_ADDR + boot_info.magic], BOOT_INFO_MAGIC
        mov     [BOOT_INFO_ADDR + boot_info.boot_drive], dl
        mov     eax, [si + BPB_HIDDEN_SECS]
        mov     [BOOT_INFO_ADDR + boot_info.part_lba], eax

        PRINT   msg_banner

; ----------------------------------------------------------------------------
;  1. Процессор
; ----------------------------------------------------------------------------
        PRINT   msg_cpu
        call    detect_cpu
        mov     [BOOT_INFO_ADDR + boot_info.cpu], al
        mov     si, msg_cpu_386
        cmp     al, CPU_386
        je      .print_cpu
        mov     si, msg_cpu_486
.print_cpu:
        call    print_str
        call    print_nl

; ----------------------------------------------------------------------------
;  2. Линия A20
; ----------------------------------------------------------------------------
        PRINT   msg_a20
        call    enable_a20
..@loader.a20_ok:
        mov     si, msg_a20_failed
        jc      fatal
        mov     [BOOT_INFO_ADDR + boot_info.a20_method], al
        PRINT   msg_a20_on
        movzx   bx, al                  ; строка по номеру способа
        add     bx, bx
        mov     si, [a20_method_names + bx]
        call    print_str
        call    print_nl

; ----------------------------------------------------------------------------
;  3. Память
; ----------------------------------------------------------------------------
        call    detect_memory
..@loader.mem_ok:
        mov     si, msg_mem_failed
        jc      fatal
        call    print_memory_info

; ----------------------------------------------------------------------------
;  4. Ядро
; ----------------------------------------------------------------------------
        mov     dl, [boot_drive]
        mov     si, [bpb_ptr]
        call    disk_init
        call    fat_init
        jc      fatal

        PRINT   msg_kernel_file
        mov     si, kernel_name
        call    fat_find                ; AX = кластер, ECX = размер
        jc      fatal
        call    check_kernel_size
        jc      fatal
        mov     [BOOT_INFO_ADDR + boot_info.kernel_size], ecx
        mov     dword [BOOT_INFO_ADDR + boot_info.kernel_buf], KERNEL_BUF_ADDR

        push    eax
        mov     eax, ecx
        call    print_dec
        pop     eax
        PRINT   msg_bytes
        mov     dx, KERNEL_BUF_ADDR >> 4
        call    fat_read_file
        jc      fatal
        PRINT   msg_ok

        call    check_kernel_header
        jc      fatal
        call    print_kernel_info

; ----------------------------------------------------------------------------
;  5. Защищённый режим. Обратно управление не вернётся: дальше BIOS
;     недоступен, и на экран пишет уже ядро.
; ----------------------------------------------------------------------------
        PRINT   msg_pmode
        jmp     enter_pmode

; ============================================================================
;  fatal — сообщение об ошибке и останов
;  Вход: DS:SI -> текст
; ============================================================================
fatal:
        call    print_nl
        PRINT   msg_error
        call    print_str
        call    print_nl
halt:
        PRINT   msg_halted
.stop:
        cli
        hlt
        jmp     .stop

; ============================================================================
;  print_memory_info — объём памяти и карта
; ============================================================================
print_memory_info:
        pushad
        PRINT   msg_mem
        mov     eax, [BOOT_INFO_ADDR + boot_info.low_mem_kb]
        call    print_dec
        PRINT   msg_mem_low
        mov     eax, [BOOT_INFO_ADDR + boot_info.ext_mem_kb]
        call    print_dec
        PRINT   msg_mem_ext

        PRINT   msg_mmap
        movzx   bx, byte [BOOT_INFO_ADDR + boot_info.mem_method]
        add     bx, bx
        mov     si, [mem_method_names + bx]
        call    print_str
        PRINT   msg_mmap_count1
        mov     eax, [BOOT_INFO_ADDR + boot_info.mmap_count]
        call    print_dec
        PRINT   msg_mmap_count2
        PRINT   msg_mmap_header

        mov     si, MEMMAP_ADDR
        mov     cx, [BOOT_INFO_ADDR + boot_info.mmap_count]
.entry:
        PRINT   msg_indent
        mov     eax, [si + mmap_entry.base_hi]
        call    print_hex32
        mov     eax, [si + mmap_entry.base_lo]
        call    print_hex32
        PRINT   msg_gap
        mov     eax, [si + mmap_entry.length_hi]
        call    print_hex32
        mov     eax, [si + mmap_entry.length_lo]
        call    print_hex32
        PRINT   msg_gap

        mov     ebx, [si + mmap_entry.type]
        cmp     ebx, MMAP_BAD
        jbe     .known
        xor     ebx, ebx                ; неизвестный тип -> строка 0
.known:
        add     bx, bx
        push    si
        mov     si, [mmap_type_names + bx]
        call    print_str
        pop     si
        call    print_nl
        add     si, mmap_entry_size
        loop    .entry

        popad
        ret

; ============================================================================
;  check_kernel_size — помещается ли файл ядра в буфер
;  Вход : ECX = размер файла
;  Выход: CF = 1 и SI -> сообщение, если нет
; ============================================================================
check_kernel_size:
        push    eax
        mov     si, msg_kernel_small
        cmp     ecx, kernel_header_size
        jb      .fail

        ; Буфер 0x10000..0x8FFFF, но не выше конца обычной памяти:
        ; у некоторых машин EBDA или «теневая» память занимают больше.
..@check_kernel_size.fits:
        mov     si, msg_kernel_big
        cmp     ecx, KERNEL_BUF_END - KERNEL_BUF_ADDR
        ja      .fail
        mov     eax, [BOOT_INFO_ADDR + boot_info.low_mem_kb]
        shl     eax, 10                 ; конец обычной памяти, байт
        sub     eax, KERNEL_BUF_ADDR
        jbe     .fail
        cmp     ecx, eax
        ja      .fail
        pop     eax
        clc
        ret
.fail:
        pop     eax
        stc
        ret

; ============================================================================
;  check_kernel_header — проверка заголовка загруженного ядра
;  Заголовок лежит в начале буфера; адресуем его через FS.
;  Выход: CF = 1 и SI -> сообщение при ошибке
; ============================================================================
check_kernel_header:
        pushad
        push    fs
        push    KERNEL_BUF_ADDR >> 4
        pop     fs
        mov     ecx, [BOOT_INFO_ADDR + boot_info.kernel_size]

        mov     si, msg_hdr_magic
        cmp     dword [fs:kernel_header.magic], KERNEL_MAGIC
        jne     .fail
        mov     si, msg_hdr_version
        cmp     word [fs:kernel_header.version], KERNEL_HDR_VERSION
        jne     .fail

        ; Размер заголовка: не меньше нашего описания и не больше файла
        mov     si, msg_hdr_invalid
        movzx   edx, word [fs:kernel_header.header_size]
        cmp     edx, kernel_header_size
        jb      .fail
        cmp     edx, ecx
        ja      .fail

        ; Ядро собрано под адрес 1 МиБ — и только под него
..@check_kernel_header.load_addr:
        mov     si, msg_hdr_address
        mov     ebx, [fs:kernel_header.load_addr]
        cmp     ebx, KERNEL_LOAD_ADDR
        jne     .fail

        ; Образ в памяти = файл целиком: image_end - load_addr = размер
..@check_kernel_header.image_size:
        mov     si, msg_hdr_size
        mov     eax, [fs:kernel_header.image_end]
        sub     eax, ebx
        cmp     eax, ecx
        jne     .fail

        ; Точка входа — внутри образа, после заголовка
..@check_kernel_header.entry:
        mov     si, msg_hdr_entry
        mov     eax, [fs:kernel_header.entry]
        sub     eax, ebx
        cmp     eax, edx
        jb      .fail
        cmp     eax, ecx
        jae     .fail

        ; BSS не может кончаться раньше образа
        mov     si, msg_hdr_invalid
        mov     eax, [fs:kernel_header.bss_end]
        cmp     eax, [fs:kernel_header.image_end]
        jb      .fail

        ; Хватит ли памяти: [1 МиБ, bss_end) должно быть внутри
        ; непрерывной свободной области, начинающейся с 1 МиБ
..@check_kernel_header.memory:
        mov     si, msg_hdr_memory
        sub     eax, KERNEL_LOAD_ADDR   ; байт нужно ядру
        add     eax, 1023
        shr     eax, 10                 ; КиБ, с округлением вверх
        cmp     eax, [BOOT_INFO_ADDR + boot_info.ext_mem_kb]
        ja      .fail

        pop     fs
        popad
        clc
        ret
.fail:
        mov     [error_ptr], si
        pop     fs
        popad
        mov     si, [error_ptr]
        stc
        ret

; ============================================================================
;  print_kernel_info — параметры ядра из заголовка
; ============================================================================
print_kernel_info:
        pushad
        push    fs
        push    KERNEL_BUF_ADDR >> 4
        pop     fs
        PRINT   msg_kinfo_load
        mov     eax, [fs:kernel_header.load_addr]
        call    print_hex32
        PRINT   msg_kinfo_entry
        mov     eax, [fs:kernel_header.entry]
        call    print_hex32
        PRINT   msg_kinfo_end
        mov     eax, [fs:kernel_header.image_end]
        call    print_hex32
        PRINT   msg_kinfo_bss
        mov     eax, [fs:kernel_header.bss_end]
        call    print_hex32
        call    print_nl
        pop     fs
        popad
        ret

; ============================================================================
;  Модули
; ============================================================================
%include "loader/print.inc.asm"
%include "loader/cpu.inc.asm"
%include "loader/a20.inc.asm"
%include "loader/memory.inc.asm"
%include "loader/disk.inc.asm"
%include "loader/fat.inc.asm"
%include "loader/pmode.inc.asm"         ; последним: содержит 32-битный код

; ============================================================================
;  Данные
; ============================================================================
kernel_name     db 'KERNEL  SYS'

msg_banner      db 'AsmOS loader', 13, 10, 0
msg_cpu         db 'CPU         : ', 0
msg_cpu_386     db 'Intel 80386 (or compatible)', 0
msg_cpu_486     db '486 or newer', 0
msg_a20         db 'A20 line    : ', 0
msg_a20_on      db 'enabled, ', 0
msg_mem         db 'Memory      : ', 0
msg_mem_low     db ' KB conventional, ', 0
msg_mem_ext     db ' KB extended (contiguous from 1 MB)', 13, 10, 0
msg_mmap        db 'Memory map  : ', 0
msg_mmap_count1 db ', ', 0
msg_mmap_count2 db ' entries', 13, 10, 0
msg_mmap_header db '    base              length            type', 13, 10, 0
msg_indent      db '    ', 0
msg_gap         db '  ', 0
msg_kernel_file db 'KERNEL.SYS  : ', 0
msg_bytes       db ' bytes ', 0
msg_ok          db ' OK', 13, 10, 0
msg_kinfo_load  db 'Kernel      : load ', 0
msg_kinfo_entry db ', entry ', 0
msg_kinfo_end   db ', end ', 0
msg_kinfo_bss   db ', bss end ', 0
msg_pmode       db 'Switching to protected mode...', 13, 10, 0
msg_error       db 'ERROR: ', 0
msg_halted      db 'System halted.', 0

msg_a20_failed  db 'cannot enable A20 line', 0
msg_mem_failed  db 'BIOS reports no memory information', 0
msg_kernel_small db 'KERNEL.SYS is too small', 0
msg_kernel_big  db 'KERNEL.SYS does not fit into 0x10000..0x8FFFF', 0
msg_hdr_magic   db 'KERNEL.SYS: bad signature', 0
msg_hdr_version db 'KERNEL.SYS: unsupported header version', 0
msg_hdr_invalid db 'KERNEL.SYS: invalid header', 0
msg_hdr_address db 'KERNEL.SYS: not linked at 1 MB', 0
msg_hdr_size    db 'KERNEL.SYS: image size in header does not match file size', 0
msg_hdr_entry   db 'KERNEL.SYS: entry point outside of image', 0
msg_hdr_memory  db 'KERNEL.SYS: not enough memory above 1 MB', 0

; Таблицы строк по номеру. Нулевой элемент — на случай неизвестного кода.
str_unknown     db 'unknown', 0
str_a20_already db 'already on', 0
str_a20_bios    db 'BIOS INT 15h AX=2401h', 0
str_a20_kbc     db 'keyboard controller 8042', 0
str_a20_fast    db 'port 92h (fast A20)', 0
str_mem_e820    db 'BIOS E820h', 0
str_mem_e801    db 'BIOS E801h (synthesized)', 0
str_mem_88      db 'BIOS 88h (synthesized)', 0
str_type_usable db 'usable', 0
str_type_rsvd   db 'reserved', 0
str_type_acpi   db 'ACPI reclaimable', 0
str_type_nvs    db 'ACPI NVS', 0
str_type_bad    db 'bad memory', 0

a20_method_names  dw str_unknown, str_a20_already, str_a20_bios
                  dw str_a20_kbc, str_a20_fast
mem_method_names  dw str_unknown, str_mem_e820, str_mem_e801, str_mem_88
mmap_type_names   dw str_unknown, str_type_usable, str_type_rsvd
                  dw str_type_acpi, str_type_nvs, str_type_bad

boot_drive      db 0
bpb_ptr         dw 0
error_ptr       dw 0

; ============================================================================
;  BSS — неинициализированные данные. В файл не попадают, но место под
;  них должно быть ниже 0x10000 (там начинается буфер ядра).
; ============================================================================
file_end:

absolute file_end
        alignb  16
dir_buf         resb 512                ; сектор корневого каталога
fat_buf         resb 512                ; кэш: один сектор FAT
bss_end:

; Метки в absolute-блоке NASM не даёт сравнивать с числом напрямую,
; но разности меток внутри одного блока — обычные числа.
%if (file_end - start) + (bss_end - file_end) > LOADER_LIMIT - LOADER_ORG
    %error "LOADER.SYS вместе с BSS выходит за 0x10000"
%endif
