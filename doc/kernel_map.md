# Карта исходников AsmOS

Автогенерация: `tools/kmap.sh` / `tools/genmap.sh`. Метки с номерами строк и первым содержательным комментарием.

## Размеры файлов

| файл | строк | КБ | меток |
|---|---|---|---|
| boot/loader/a20.inc.asm | 272 | 11 | 21 |
| boot/loader.asm | 447 | 16 | 15 |
| boot/loader/cpu.inc.asm | 43 | 2 | 2 |
| boot/loader/disk.inc.asm | 129 | 4 | 9 |
| boot/loader/fat.inc.asm | 329 | 12 | 25 |
| boot/loader/macros.inc.asm | 15 | 0 | 0 |
| boot/loader/memory.inc.asm | 269 | 12 | 20 |
| boot/loader/pmode.inc.asm | 132 | 7 | 5 |
| boot/loader/print.inc.asm | 112 | 4 | 13 |
| boot/mbr.asm | 305 | 14 | 19 |
| boot/vbr.asm | 366 | 18 | 19 |
| include/boot_proto.inc.asm | 118 | 7 | 0 |
| include/fat16.inc.asm | 68 | 4 | 0 |
| include/keys.inc.asm | 98 | 4 | 0 |
| include/pe.inc.asm | 137 | 7 | 0 |
| include/syscall.inc.asm | 154 | 9 | 0 |
| include/x86.inc.asm | 171 | 11 | 0 |
| kernel/ata.inc.asm | 910 | 36 | 70 |
| kernel/canvas.inc.asm | 367 | 11 | 45 |
| kernel/console.inc.asm | 412 | 16 | 35 |
| kernel/disktest.inc.asm | 502 | 16 | 49 |
| kernel/event.inc.asm | 297 | 12 | 23 |
| kernel/exec.inc.asm | 652 | 24 | 53 |
| kernel/exectest.inc.asm | 258 | 9 | 13 |
| kernel/fat.inc.asm | 1839 | 63 | 175 |
| kernel/fatw.inc.asm | 1774 | 60 | 175 |
| kernel/fsck.inc.asm | 326 | 11 | 29 |
| kernel/fscmd.inc.asm | 905 | 27 | 111 |
| kernel/gdt.inc.asm | 130 | 6 | 4 |
| kernel/heap.inc.asm | 648 | 26 | 52 |
| kernel/heaptest.inc.asm | 232 | 8 | 20 |
| kernel/idt.inc.asm | 383 | 16 | 28 |
| kernel/kernel.asm | 473 | 19 | 23 |
| kernel/keyboard.inc.asm | 725 | 29 | 69 |
| kernel/macros.inc.asm | 89 | 4 | 0 |
| kernel/membench.inc.asm | 342 | 12 | 28 |
| kernel/monitor.inc.asm | 1010 | 36 | 113 |
| kernel/mousecmd.inc.asm | 288 | 8 | 27 |
| kernel/mouse.inc.asm | 838 | 30 | 76 |
| kernel/mousetest.inc.asm | 466 | 15 | 45 |
| kernel/paging.inc.asm | 392 | 17 | 29 |
| kernel/panic.inc.asm | 170 | 7 | 9 |
| kernel/pic.inc.asm | 234 | 9 | 13 |
| kernel/pipe.inc.asm | 218 | 7 | 20 |
| kernel/pmm.inc.asm | 541 | 23 | 49 |
| kernel/printf.inc.asm | 350 | 11 | 39 |
| kernel/proccmd.inc.asm | 197 | 6 | 26 |
| kernel/proctest.inc.asm | 265 | 9 | 12 |
| kernel/progs.inc.asm | 76 | 2 | 6 |
| kernel/rtc.inc.asm | 186 | 6 | 14 |
| kernel/sched.inc.asm | 1000 | 40 | 88 |
| kernel/selftest.inc.asm | 3119 | 108 | 228 |
| kernel/string.inc.asm | 93 | 3 | 8 |
| kernel/syscall.inc.asm | 1207 | 39 | 134 |
| kernel/timer.inc.asm | 318 | 14 | 19 |
| kernel/vgacmd.inc.asm | 258 | 7 | 16 |
| kernel/vga.inc.asm | 899 | 35 | 62 |
| kernel/vgatest.inc.asm | 271 | 9 | 22 |
| kernel/wmcmd.inc.asm | 74 | 2 | 9 |
| kernel/wm.inc.asm | 2299 | 73 | 228 |
| kernel/wmtest.inc.asm | 640 | 23 | 45 |
| user/cli.asm | 13 | 0 | 1 |
| user/clock.asm | 286 | 7 | 14 |
| user/files.asm | 154 | 4 | 3 |
| user/hello.asm | 13 | 0 | 1 |
| user/keys.asm | 34 | 1 | 3 |
| user/kread.asm | 13 | 0 | 1 |
| user/lib.inc.asm | 277 | 11 | 16 |
| user/memhog.asm | 59 | 1 | 9 |
| user/nullptr.asm | 14 | 0 | 1 |
| user/sections.asm | 71 | 2 | 2 |
| user/spin.asm | 14 | 0 | 2 |
| user/stack.asm | 35 | 1 | 4 |
| user/systest.asm | 283 | 9 | 12 |
| user/term.asm | 891 | 22 | 100 |
| user/tick.asm | 29 | 0 | 2 |
| user/welcome.asm | 257 | 8 | 19 |
| user/winhello.asm | 165 | 4 | 9 |
| user/win.inc.asm | 203 | 5 | 20 |
| user/wintest.asm | 85 | 2 | 3 |
| user/wpaint.asm | 155 | 3 | 14 |
| user/wrcode.asm | 14 | 0 | 1 |

## Метки по файлам

### boot/loader/a20.inc.asm (272 строк)

```
    2  -- AsmOS
   54  a20_check                boot/loader/a20.inc.asm — включение адресной линии A20
   88  a20_wait                 a20_wait — ждать, пока A20 включится (контроллер
  106  enable_a20               enable_a20
  165  a20_kbc                  a20_kbc — включение через контроллер клавиат�
  208  kbc_wait_write           kbc_wait_write — ждать, пока входной буфер 8042 осв�
  225  kbc_wait_read            kbc_wait_read — ждать, пока в выходном буфере 8042 �
  242  kbc_flush                kbc_flush — прочитать и выбросить всё, что лежи
  262  a20_fast                 a20_fast — включение через порт 92h
```

### boot/loader.asm (447 строк)

```
    2  -- AsmOS — шаг 04
   35  %include "x86.inc.asm"
   36  %include "fat16.inc.asm"
   37  %include "boot_proto.inc.asm"
   38  %include "loader/macros.inc.asm"
   47  -- start:
  150  -- fatal — сообщение об ошибке и останов
  153  -- fatal:
  158  halt                     2. Линия A20
  166  -- print_memory_info — объём памяти и карта
  168  -- print_memory_info:
  222  -- check_kernel_size — помещается ли файл ядра в буфер
  226  -- check_kernel_size:
  252  -- check_kernel_header — проверка заголовка загруженного ядра
  256  -- check_kernel_header:
  328  -- print_kernel_info — параметры ядра из заголовка
  330  -- print_kernel_info:
  355  -- %include "loader/print.inc.asm"
  356  %include "loader/cpu.inc.asm"
  357  %include "loader/a20.inc.asm"
  358  %include "loader/memory.inc.asm"
  359  %include "loader/disk.inc.asm"
  360  %include "loader/fat.inc.asm"
  361  %include "loader/pmode.inc.asm"         ; последним: содержит 32-битный код
  366  -- kernel_name     db 'KERNEL  SYS'
  432  -- BSS — неинициализированные данные. В файл не попадают, н
  435  -- file_end:
  441  bss_end                  них должно быть ниже 0x10000 (там начинается б�
```

### boot/loader/cpu.inc.asm (43 строк)

```
    2  -- AsmOS
   21  detect_cpu               boot/loader/cpu.inc.asm — определение модели процесс
```

### boot/loader/disk.inc.asm (129 строк)

```
    2  -- AsmOS
   21  disk_init                boot/loader/disk.inc.asm — чтение секторов через BIOS (IN
   49  disk_read                disk_read — прочитать один сектор
```

### boot/loader/fat.inc.asm (329 строк)

```
    2  -- AsmOS
   24  fat_init                 boot/loader/fat.inc.asm — чтение файлов с FAT16
  108  fat_find                 fat_find — найти файл в корневом каталоге
  172  fat_next                 fat_next — следующий кластер цепочки
  222  fat_read_file            fat_read_file — загрузить файл целиком
```

### boot/loader/macros.inc.asm (15 строк)

```
    2  -- AsmOS
```

### boot/loader/memory.inc.asm (269 строк)

```
    2  -- AsmOS
   29  detect_memory            boot/loader/memory.inc.asm — определение объёма и карт
   79  mem_e820                 mem_e820 — карта памяти через INT 15h EAX=E820h
  124  mem_e801                 mem_e801 — INT 15h AX=E801h
  163  mem_88                   mem_88 — INT 15h AH=88h: AX = КиБ непрерывной памяти в�
  186  mmap_add_low             mmap_add_low — запись для обычной памяти [0, low_mem_k
  197  mmap_add_usable          ; проваливаемся в mmap_add_usable
  226  mem_ext_size             mem_ext_size — сколько непрерывной свободной па
```

### boot/loader/pmode.inc.asm (132 строк)

```
    2  -- AsmOS
   38  gdt                      boot/loader/pmode.inc.asm — переход в защищённый режи�
   42  gdt_end                  
   50  gdt_descriptor           Операнд LGDT: 16-битный предел (размер таблицы
   61  enter_pmode              enter_pmode — перейти в защищённый режим и запу�
   95  pm_entry                 ; NMI запрещается битом 7 порта 70h (индекс CMOS). 
```

### boot/loader/print.inc.asm (112 строк)

```
    2  -- AsmOS
   17  print_char               boot/loader/print.inc.asm — вывод текста через BIOS (INT 10h
   29  print_str                print_str — вывести строку, оканчивающуюся нул
   46  print_nl                 print_nl — перевод строки
   60  print_hex32              print_hex32 / print_hex16 / print_hex8 — шестнадцатеричный 
   65  print_hex16              
   70  print_hex8               
   95  print_dec                print_dec — десятичный вывод беззнакового чис�
```

### boot/mbr.asm (305 строк)

```
    2  -- AsmOS — шаг 01
   54  -- Точка входа. Физически мы ещё по адресу 7C00, а ассемблер 
   57  -- start:
   79  -- relocated:
  129  -- detect_disk_access
  135  -- detect_disk_access:
  171  -- read_sector — читает один сектор диска boot_drive
  177  -- read_sector:
  241  -- error_bad_table:
  244  error_no_active          
  247  error_read               
  250  error_no_os              
  253  fatal                    
  282  dap                      Disk Address Packet для INT 13h AH=42h
```

### boot/vbr.asm (366 строк)

```
    2  -- AsmOS — шаг 02
   49  %include "fat16.inc.asm"
   77  -- Заголовок сектора. Место под BPB заполнено нулями: Makefile �
   80  -- jmp     short start
   87  -- start:
  267  -- read_sector — читает один сектор с загрузочного диска
  274  -- read_sector:
  325  -- error_not_found:
  328  error_fat                
  331  error_too_big            
  334  error_read               
  337  fatal                    
  353  -- loader_name     db 'LOADER  SYS'        ; имя в формате каталога: 8 + 3
```

### include/boot_proto.inc.asm (118 строк)

```
    2  -- AsmOS
```

### include/fat16.inc.asm (68 строк)

```
    2  -- AsmOS
```

### include/keys.inc.asm (98 строк)

```
    2  -- AsmOS
```

### include/pe.inc.asm (137 строк)

```
    2  -- AsmOS
```

### include/syscall.inc.asm (154 строк)

```
    2  -- AsmOS
```

### include/x86.inc.asm (171 строк)

```
    2  -- AsmOS
```

### kernel/ata.inc.asm (910 строк)

```
    2  -- AsmOS
  151  ata_init                 kernel/ata.inc.asm — жёсткий диск: ATA PIO по прерыван�
  219  ata_identify             ata_identify — опросить устройство командой IDENTI
  353  ata_delay400             ata_delay400: ~400 нс после выбора устройства или к
  376  ata_read                 ata_read / ata_write — поставить запрос в очередь
  381  ata_write                
  385  ata_submit               
  465  ata_read_sync            ata_read_sync / ata_write_sync — то же и дождаться
  475  ata_write_sync           
  490  ata_start                ata_start — запустить первый запрос очереди
  563  ata_lba_to_chs           ata_lba_to_chs — номер сектора в цилиндр, головку
  585  ata_write_first          ata_write_first: ждать DRQ первого сектора записи (н
  617  ata_put_sector           ata_put_sector / ata_get_sector: перенести сектор между б
  631  ata_get_sector           
  652  ata_irq_primary          Обработчики IRQ 14 и 15
  655  ata_irq_secondary        
  657  ata_irq                  
  733  ata_device_error         ata_device_error: ESI = база канала -> EDX = ATA_E_DEVICE с рег�
  752  ata_complete             ata_complete — запрос из головы очереди завершё�
  760  ata_dequeue              ata_dequeue: EDX = код — сигналить событие головы �
  780  ata_head                 ata_head: EDI -> первый запрос очереди
  789  ata_renew_deadline       ata_renew_deadline: срок ответа диска — ata_timeout_ticks о�
  806  ata_tick                 ata_tick — сторож, на каждом тике таймера (IRQ 0)
  873  ata_drive_ptr            ata_drive_ptr — описание диска
```

### kernel/canvas.inc.asm (367 строк)

```
    2  -- AsmOS
   34  cv_init                  kernel/canvas.inc.asm — рисование в буфере в памяти (
   46  cv_set_clip              cv_set_clip: EAX = x0, EDX = y0, ECX = x1, ESI = y1 (не включая) —
   81  cv_fill                  cv_fill — прямоугольник
  125  cv_frame                 cv_frame: то же — рамка толщиной 1
  154  cv_pixel                 cv_pixel: EAX = x, EDX = y, BL = цвет
  177  cv_line                  cv_line — отрезок (Брезенхэм, как gfx_line)
  228  cv_char                  cv_char — символ 8×16 шрифтом VGA
  262  cv_text                  cv_text: EAX = x, EDX = y, ESI -> строка, BH = цвет, CL = фон
  283  cv_blit                  cv_blit — скопировать прямоугольник точек
  345  cv_mask                  cv_mask — точки по маскам строк (указатель мыш
```

### kernel/console.inc.asm (412 строк)

```
    2  -- AsmOS
   88  con_init                 kernel/console.inc.asm — драйвер текстовой консоли
  149  con_set_attr             con_set_attr — установить атрибут для последующ
  153  con_get_attr             
  160  con_clear                con_clear — очистить экран текущим атрибутом, �
  178  con_putc                 con_putc — вывести символ
  253  con_write_at             con_write_at — вывести строку в заданное место э
  280  con_newline              con_newline — перейти в начало следующей строки
  302  con_scroll               con_scroll — сдвинуть экран на строку вверх, ни�
  322  con_puts                 con_puts — вывести строку
  341  con_set_cursor           con_set_cursor — установить позицию вывода
  369  con_update_cursor        con_update_cursor — передвинуть мигающий курсор в�
  401  -- section .bss
```

### kernel/disktest.inc.asm (502 строк)

```
    2  -- AsmOS
   23  print_disks              kernel/disktest.inc.asm — команды монитора для диско�
   76  cmd_disks                disks
   88  cmd_disk                 disk <n>
  109  cmd_sector               sector <lba> [256]
  164  dump_256                 dump_256: ESI -> 256 байт, EAX = смещение для подписи с
  200  print_ata_result         print_ata_result: EAX = код ATA_E_* или EVENT_E_* -> строка с о�
  224  cmd_disktest             disktest [w]
  330  dt_report                dt_report: ESI -> подпись; время от [dt_time], [dt_total] сек
  356  dt_write_test            dt_write_test — запись на служебный сектор с вос�
  387  dt_write_test_core       dt_write_test_core: [dt_lba] — первый сектор, [dt_count] — с�
  470  ata_error_names          
```

### kernel/event.inc.asm (297 строк)

```
    2  -- AsmOS
   57  event_alloc              kernel/event.inc.asm — события: «запрос отправлен —
   97  event_find               event_find — ячейка события по ID
  120  event_signal             event_signal — событие произошло
  151  event_test               event_test — проверить, не ожидая
  190  event_wait               event_wait — ждать события
  273  event_free               event_free — отказаться от события (ожидаемого 
```

### kernel/exec.inc.asm (652 строк)

```
    2  -- AsmOS
   45  exec_open                kernel/exec.inc.asm — загрузка программ: поиск, про�
  110  exec_close               exec_close: EAX -> образ, EDX = 1 — он в куче (иначе нич
  118  exec_has_sep             exec_has_sep: ESI -> строка. ZF = 1 — в ней есть «/» или 
  140  exec_find_file           exec_find_file — открыть файл программы, перебир�
  240  exec_has_ext             exec_has_ext: ESI -> путь. ZF = 1 — в последнем компоне
  273  exec_read_file           exec_read_file — прочитать открытый файл целиком
  335  -- Проверка заголовков PE
  360  pe_check                 pe_check — можно ли загрузить этот образ
  514  pe_section_vsize         pe_section_vsize: EDI -> секция -> EAX = размер в памяти (V
  538  pe_map                   pe_map — заголовки и секции в адресное простр
```

### kernel/exectest.inc.asm (258 строк)

```
    2  -- AsmOS
   24  selftest_exec            kernel/exectest.inc.asm — самопроверка загрузки прог
  203  st_pe_mutate             st_pe_mutate: копия образа hello в st_exec_buf, в ней по с�
  231  st_spawn_code            st_spawn_code: ESI -> имя -> EAX = код ошибки proc_spawn (0 — з
```

### kernel/fat.inc.asm (1839 строк)

```
    2  -- AsmOS
  144  fs_init                  kernel/fat.inc.asm — файловая система FAT16: чтение
  301  fs_free_clusters         fs_free_clusters — сколько кластеров свободно
  328  fat_next                 fat_next — следующий кластер цепочки
  351  fat_valid                fat_valid: EAX = кластер. CF = 1 — не кластер данных �
  366  cluster_lba              cluster_lba: EAX = кластер -> EAX = первый сектор клас�
  377  fs_load                  fs_load: EBX -> fsh, EAX = LBA. Прочитать сектор в .buf (ес�
  413  fs_alloc                 fs_alloc: новый дескриптор. Выход: EBX -> fsh (обнул�
  451  fs_get                   fs_get: EAX = FILE_ID -> EBX -> fsh; CF = 1 — EAX = FS_E_BADID
  470  fs_close                 fs_close — закрыть
  495  fs_free_handle           fs_free_handle: EBX -> fsh — закрыть по адресу (внутре�
  513  fs_raw                   fs_raw — сырая 32-байтная запись каталога
  564  fs_seek_cluster          fs_seek_cluster — кластер с номером EAX в цепочке д�
  614  fs_build_index           fs_build_index — прочитать каталог и построить у�
  704  fs_fill                  fs_fill — заполнить дескриптор EDI по элементу 
  781  fs_read_lfn              fs_read_lfn — собрать длинное имя
  854  fs_short_checksum        fs_short_checksum: ESI -> короткая запись -> AL = контрол
  870  fs_format_short          fs_format_short: ESI -> запись, EDI -> «NAME.EXT» (как на дис�
  919  fs_case                  fs_case: ZF = 0 — перевести AL в строчные (только A.
  945  fs_open                  fs_open — открыть файл или каталог по пути
 1062  fs_device_prefix         fs_device_prefix — префикс устройства в абсолютно
 1120  fs_is_separator          fs_is_separator: CL — конец компонента пути? (0, '/', '\'
 1133  fs_open_root             fs_open_root — открыть корневой каталог
 1161  fs_reopen                fs_reopen: EAX = FILE_ID каталога -> EAX = новый дескрипт
 1215  fs_open_at               fs_open_at — открыть элемент каталога под курс�
 1271  fs_info                  fs_info — сведения об открытом файле или ката�
 1289  fs_dir_info              fs_dir_info — сведения об элементе каталога под
 1334  fs_stat_from             fs_stat_from: EBX -> fsh, EDI -> fs_stat — скопировать сведе
 1385  -- Каталог: курсор (WALK)
 1389  fs_dir_get               fs_dir_get: EAX = FILE_ID -> EBX -> fsh каталога; CF = 1 — EAX = к�
 1407  fs_dir_count             fs_dir_count — сколько элементов   Вход: EAX. Выход
 1416  fs_dir_tell              
 1425  fs_dir_seek              
 1442  fs_dir_next              
 1462  fs_dir_prev              
 1488  fs_dir_find              fs_dir_find — курсор на элемент с заданным имен�
 1505  fs_dir_find_h            fs_dir_find_h: EBX -> fsh каталога, ESI -> имя. CF = 1 — нет �
 1537  fs_name_eq               fs_name_eq: ESI -> компонент пути (до 0, '/', '\'), EDI -> им
 1567  fs_upper                 fs_upper: AL -> заглавная (только a..z)
 1589  fs_read                  fs_read — прочитать из файла
 1711  fs_seek                  fs_seek — позиция чтения в файле     Вход: EAX, EDX =
 1733  fs_tell                  
 1750  fs_date_decode           fs_date_decode — дата и время FAT в числа
 1780  fs_error_names           Смещения 13 символов UCS-2 в записи длинного и
```

### kernel/fatw.inc.asm (1774 строк)

```
    2  -- AsmOS
   32  -- Секторы и таблица FAT
   41  fs_write_sectors         kernel/fatw.inc.asm — файловая система FAT16: запись
   60  fs_invalidate            fs_invalidate: EAX = LBA, ECX = секторов, EBX -> дескриптор-
   89  fs_buf_flush             fs_buf_flush — записать буфер сектора дескрипто
  117  fat_set                  fat_set — элемент FAT в памяти
  133  fat_flush                fat_flush — изменённые секторы FAT — на диск, во 
  191  fat_alloc                fat_alloc — занять свободный кластер
  255  fat_free_chain           fat_free_chain — освободить цепочку
  279  fs_zero_cluster          fs_zero_cluster: EAX = кластер — заполнить нулями на
  335  fs_make_names            fs_make_names — короткое и длинное имя для новог�
  398  fs_try_83                fs_try_83: ESI -> имя. CF = 0 — имя годится как 8.3 (fs_new_
  488  fs_short_char            fs_short_char: AL — допустим ли в коротком имени (б
  523  fs_make_basis            fs_make_basis: из fs_new_long — основа (до 6 символов) и 
  584  fs_unique_tail           fs_unique_tail: к основе в fs_new_short приписать «~N» (N =
  634  fs_short_exists          fs_short_exists: есть ли в каталоге EBX короткое имя
  672  fs_find_free             fs_find_free — найти место под ECX записей подряд 
  729  fs_grow_dir              fs_grow_dir: EBX -> подкаталог — добавить к цепочк�
  770  fs_put_entry             fs_put_entry — записать новый элемент в каталог 
  867  fs_short_checksum_new    fs_short_checksum_new: AL = контрольная сумма fs_new_short
  882  fs_refresh_dirs          fs_refresh_dirs: EAX = первый кластер каталога (0 — к�
  920  fs_sync_handles          fs_sync_handles: EBX -> дескриптор файла, который изм
  967  fs_update_entry          fs_update_entry — записать в запись каталога разм
 1009  fs_touch                 fs_touch: EBX -> файл — дата изменения и обращени�
 1032  fs_open_parent           fs_open_parent — открыть каталог, в котором лежит
 1136  fs_new_entry             fs_new_entry: общая часть fs_create и fs_mkdir.
 1170  fs_create                fs_create — создать пустой файл и открыть его
 1213  fs_mkdir                 fs_mkdir — создать каталог
 1311  fs_last_component        fs_last_component: ESI -> путь -> ESI -> последний компоне
 1343  fs_remove                fs_remove — удалить файл или пустой каталог
 1439  fs_is_open               fs_is_open: открыт ли элемент из fs_scratch (его запи�
 1490  fs_write                 fs_write — записать в файл с текущей позиции
 1688  fs_truncate              fs_truncate — обрезать файл по текущей позиции
```

### kernel/fsck.inc.asm (326 строк)

```
    2  -- AsmOS
   32  fs_check                 kernel/fsck.inc.asm — проверка целостности тома FAT16
  147  fsck_dir                 fsck_dir — проверить каталог и всё, что в нём (р
  244  fsck_chain               fsck_chain — пройти цепочку, отметить кластеры
  293  fsck_error               fsck_error: ESI -> описание, EAX = кластер или номер �
```

### kernel/fscmd.inc.asm (905 строк)

```
    2  -- AsmOS
   30  fscmd_error              kernel/fscmd.inc.asm — команды монитора для файлово
   45  fscmd_open               fscmd_open: ESI -> путь (пустой — текущий каталог) -
   61  cmd_vol                  
   97  cmd_ls                   ls [путь]
  129  fscmd_line               fscmd_line: ECX = позиция, [fscmd_stat] — элемент -> стро�
  159  fscmd_attr_str           fscmd_attr_str: EDI -> fs_stat -> ESI -> строка атрибутов «drh
  182  cmd_cd                   cd [путь], pwd
  210  cmd_pwd                  
  217  cwd_update               cwd_update: ESI -> путь (абсолютный или относитель�
  296  kstrlen_edi              kstrlen_edi: EDI -> строка -> ECX = длина
  309  cmd_cat                  cat <путь>
  374  cmd_stat                 stat <путь>
  387  fscmd_print_stat         fscmd_print_stat: [fscmd_stat] -> все сведения
  447  fscmd_datetime           fscmd_datetime: AX = дата, DX = время -> « гггг-мм-дд чч:�
  464  cmd_walk                 walk [путь] — ходить по каталогу
  581  fscmd_token              Разбор аргументов: fscmd_token — слово или "стро
  626  cmd_date                 date
  642  cmd_write                write <путь> <текст>, append <путь> <текст>
  645  cmd_append               
  647  fscmd_write_common       
  716  cmd_mkdir                mkdir <путь>, rm <путь>
  730  cmd_rm                   
  749  cmd_cp                   cp <откуда> <куда> — копировать файл (куда уж�
  842  cmd_fsck                 fsck [fix]
```

### kernel/gdt.inc.asm (130 строк)

```
    2  -- AsmOS
   60  kernel_gdt               kernel/gdt.inc.asm — глобальная таблица дескрипто�
   67  kernel_gdt_end           
   81  gdt_init                 gdt_init — загрузить GDT ядра, перезагрузить се�
```

### kernel/heap.inc.asm (648 строк)

```
    2  -- AsmOS
   84  kheap_init               kernel/heap.inc.asm — куча ядра: kmalloc / kfree
  103  kmalloc                  kmalloc — выделить блок
  185  kzalloc                  kzalloc — kmalloc с обнулением
  206  kfree                    kfree — вернуть блок
  261  kheap_check_ptr          kheap_check_ptr — похож ли адрес на занятый блок к
  315  kheap_grow               kheap_grow — отобразить новые страницы в конце 
  398  heap_trim                heap_trim — вернуть PMM страницы большого свобо�
  444  heap_set_free            heap_set_free: EDI = блок, EAX = размер
  451  heap_set_used            heap_set_used: EDI = блок, EAX = размер
  461  heap_bin_insert          heap_bin_insert: EDI = свободный блок — в начало спи�
  479  heap_bin_remove          heap_bin_remove: EDI = свободный блок — убрать из сп�
  517  kheap_check              kheap_check — проверить всю кучу и посчитать ст�
```

### kernel/heaptest.inc.asm (232 строк)

```
    2  -- AsmOS
   29  heap_stress              kernel/heaptest.inc.asm — нагрузочная проверка кучи
  119  heaptest_release         heaptest_release: EBX = занятая ячейка. Проверить зап
  149  heaptest_rand            heaptest_rand: EAX = следующее псевдослучайное чис�
  162  cmd_heaptest             cmd_heaptest [n] — команда монитора: n операций (по
  207  heap_pages_balance       heap_pages_balance: EBP = pmm_free_count до прогона
```

### kernel/idt.inc.asm (383 строк)

```
    2  -- AsmOS
   55  -- Заглушки входа: isr_stub_0 .. isr_stub_255
   58  -- section .text
   74  isr_common               kernel/idt.inc.asm — прерывания и исключения
  100  isr_return               ; истёк квант или процесс убит — разбирает�
  113  int_dispatch             int_dispatch — выбрать, кто обработает прерыван�
  157  int_set_handler          int_set_handler — назначить обработчик вектору
  161  irq_set_handler          
  168  idt_init                 idt_init — заполнить IDT шлюзами на isr_stub_N и загр
  189  -- int_panic — отчёт о прерывании, для которого нет обработчи�
  195  -- int_panic:
  247  explain_error_code       explain_error_code — расшифровать код ошибки
  305  -- section .rodata
  316  isr_stub_table           Адреса заглушек для idt_init
  323  idt_ptr                  
  331  exception_table          
  376  -- section .bss
```

### kernel/kernel.asm (473 строк)

```
    2  -- AsmOS — шаг 19
   34  %include "x86.inc.asm"
   35  %include "boot_proto.inc.asm"
   36  %include "keys.inc.asm"
   37  %include "fat16.inc.asm"
   38  %include "syscall.inc.asm"
   39  %include "pe.inc.asm"
   50  %include "kernel/macros.inc.asm"
   59  -- kernel_hdr:
   73  -- kernel_entry:
  165  exception_test           ; --- boot_info и карта памяти лежат в странице 0 (0
  191  -- copy_boot_info — скопировать boot_info и карту памяти в BSS ядра
  195  -- copy_boot_info:
  217  -- print_system_info — что ядро знает о машине (из boot_info)
  219  -- print_system_info:
  377  -- %include "kernel/console.inc.asm"
  378  %include "kernel/printf.inc.asm"
  379  %include "kernel/panic.inc.asm"
  380  %include "kernel/string.inc.asm"
  381  %include "kernel/gdt.inc.asm"
  382  %include "kernel/idt.inc.asm"
  383  %include "kernel/pic.inc.asm"
  384  %include "kernel/timer.inc.asm"
  385  %include "kernel/keyboard.inc.asm"
  386  %include "kernel/pmm.inc.asm"
  387  %include "kernel/paging.inc.asm"
  388  %include "kernel/heap.inc.asm"
  389  %include "kernel/event.inc.asm"
  390  %include "kernel/ata.inc.asm"
  391  %include "kernel/rtc.inc.asm"
  392  %include "kernel/fat.inc.asm"
  393  %include "kernel/fatw.inc.asm"
  394  %include "kernel/fsck.inc.asm"
  395  %include "kernel/sched.inc.asm"
  396  %include "kernel/syscall.inc.asm"
  397  %include "kernel/pipe.inc.asm"
  398  %include "kernel/progs.inc.asm"
  399  %include "kernel/exec.inc.asm"
  400  %include "kernel/vga.inc.asm"
  401  %include "kernel/mouse.inc.asm"
  402  %include "kernel/canvas.inc.asm"
  403  %include "kernel/wm.inc.asm"
  404  %include "kernel/monitor.inc.asm"
  405  %include "kernel/membench.inc.asm"
  406  %include "kernel/heaptest.inc.asm"
  407  %include "kernel/disktest.inc.asm"
  408  %include "kernel/fscmd.inc.asm"
  409  %include "kernel/proccmd.inc.asm"
  410  %include "kernel/vgacmd.inc.asm"
  411  %include "kernel/mousecmd.inc.asm"
  412  %include "kernel/wmcmd.inc.asm"
  414    %include "kernel/selftest.inc.asm"
  415    %include "kernel/proctest.inc.asm"
  416    %include "kernel/exectest.inc.asm"
  417    %include "kernel/vgatest.inc.asm"
  418    %include "kernel/mousetest.inc.asm"
  419    %include "kernel/wmtest.inc.asm"
  425  -- section .rodata
  456  image_end                Конец образа: последний байт последней сек
  461  -- section .bss
  471  kernel_stack_top         
  473  bss_end                  
```

### kernel/keyboard.inc.asm (725 строк)

```
    2  -- AsmOS
   74  kbd_init                 kernel/keyboard.inc.asm — драйвер клавиатуры
  119  kbd_irq                  kbd_irq — обработчик IRQ 1
  175  kbd_decode               kbd_decode — обработать скан-код
  290  kbd_modifiers            kbd_modifiers — текущие модификаторы
  322  kbd_translate            kbd_translate — код клавиши -> символ (раскладка US
  414  kbd_push                 kbd_push — положить событие в кольцевой буфер
  452  kbd_poll                 kbd_poll — взять событие, если есть, не дожидая
  476  kbd_wait_event           kbd_wait_event — дождаться события
  506  kbd_getchar              kbd_getchar — дождаться нажатия клавиши с симво
  521  kbd_readline             kbd_readline — прочитать строку с клавиатуры, по
  587  kbd_update_leds          kbd_update_leds — привести светодиоды в соответс�
  622  kbd_send                 kbd_send — отправить байт клавиатуре
  648  system_reboot            system_reboot — перезагрузить машину
  667  -- Раскладка US. Таблицы по скан-кодам 00h..58h.
  670  -- section .rodata
  671  keymap_normal            Enter = 10 (\n), Backspace = 8, Tab = 9, Esc = 27.
  678  keymap_shift             
  686  keymap_numpad            Цифровой блок 47h..53h при включённом Num Lock
  697  null_idt                 
  702  -- section .bss
```

### kernel/macros.inc.asm (89 строк)

```
    2  -- AsmOS
```

### kernel/membench.inc.asm (342 строк)

```
    2  -- AsmOS
   41  bench_alloc_bits         kernel/membench.inc.asm — сравнение способов поиска �
   58  bench_alloc_cmp          2. Цикл CMP по двойным словам
   69  bench_alloc_cmp_hint     4. Тот же цикл, но с подсказкой (поддерживае�
   83  bench_cmp_loop           
   85  bench_cmp_next           
  110  bench_alloc_scasd        3. REPE SCASD без подсказки
  134  bench_take               Общие окончания: EAX = номер кадра; в стеке со
  143  bench_none               
  155  bench_save               bench_save / bench_restore — снимок состояния PMM
  168  bench_restore            
  187  bench_run                bench_run — один прогон
  218  cmd_membench             cmd_membench — команда монитора
  306  bench_cleanup            bench_cleanup: вернуть PMM в состояние до команды и
  317  bench_methods            
```

### kernel/monitor.inc.asm (1010 строк)

```
    2  -- AsmOS
   31  monitor                  kernel/monitor.inc.asm — монитор ядра
   88  cmd_help                 help — имена команд в колонки (на экран в 25 ст
  131  cmd_clear                
  137  cmd_info                 
  141  cmd_uptime               
  152  cmd_keys                 keys — показывать события клавиатуры, пока н
  188  cmd_beep                 beep [частота] — звуковой сигнал (по умолчани
  206  cmd_ints                 ints — сколько раз приходил каждый вектор пр
  241  cmd_mem                  mem — состояние физической памяти и карта з�
  326  cmd_memtest              memtest — проверка всей свободной памяти
  383  memtest_pass             memtest_pass: EBX = голова списка страниц, EDX = 0 или 0
  421  memtest_report           memtest_report: EDI = адрес, EAX = ожидаемое значение
  434  cmd_vm                   vm — отображения каталога ядра, сжатые в не�
  497  vm_add_page              vm_add_page: EAX = виртуальный, EDX = физический адре
  528  vm_flush_run             vm_flush_run: напечатать накопленный участок
  557  cmd_virt                 virt адрес — как процессор переводит адрес (�
  609  cmd_heap                 heap — состояние кучи ядра и её проверка
  654  cmd_reboot               
  665  skip_spaces              skip_spaces: ESI -> строка; пропустить пробелы
  676  match_word               match_word: совпадает ли слово в ESI с именем в EDI.
  707  parse_uint               parse_uint: десятичное число из ESI
  734  parse_hex                parse_hex: шестнадцатеричное число из ESI (можно 
  776  print_mods               print_mods: AL = модификаторы -> « shift ctrl alt caps num scroll
  794  format_uptime            format_uptime: uptime_text = "ЧЧ:ММ:СС" (часы — сколько у�
  814  status_update            status_update — строка состояния в правом верхне
  845  -- section .rodata
  848  monitor_commands         
```

### kernel/mousecmd.inc.asm (288 строк)

```
    2  -- AsmOS
   17  cmd_mouse                kernel/mousecmd.inc.asm — команда монитора mouse
   79  paint_handle             paint_handle: обработать paint_event (указатель уже уб
  157  paint_screen             paint_screen: заголовок, холст, палитра
  176  paint_canvas             
  188  paint_palette            paint_palette: 16 клеток, выбранная — в двойной ра�
  220  paint_status             paint_status: координаты и кнопки в правой части 
  252  mouse_print_info         mouse info
```

### kernel/mouse.inc.asm (838 строк)

```
    2  -- AsmOS
  107  mouse_init               kernel/mouse.inc.asm — мышь PS/2
  196  mouse_set_rate           mouse_set_rate: AL = пакетов в секунду
  209  mouse_command            mouse_command — байт мыши (через D4h) и ждать подтв�
  244  mouse_read               mouse_read — дождаться байта от мыши (опросом, п
  277  kbc_wait_input           kbc_command: AL -> порт 64h; kbc_write_data: AL -> порт 60h;
  296  kbc_command              
  303  kbc_write_data           
  310  kbc_read_polled          
  327  kbc_read_config          
  335  kbc_write_config         
  349  mouse_irq                mouse_irq — обработчик IRQ 12
  368  mouse_byte               mouse_byte — очередной байт пакета
  395  mouse_packet_done        mouse_packet_done — разобрать собранный пакет, сдв
  461  mouse_queue_event        mouse_queue_event — событие в очередь
  514  mouse_poll               mouse_poll — взять событие из очереди
  545  mouse_flush              mouse_flush: очистить очередь (координата и кноп
  556  mouse_set_pos            mouse_set_pos: EAX = x, EDX = y — поставить указатель (в 
  610  cursor_show              Кто рисует что-то ещё, сначала убирает указ
  722  cursor_hide              cursor_hide — убрать указатель: вернуть сохранё
  772  cursor_row_addr          cursor_row_addr: EDX = y -> ESI -> байт (x указателя) / 8 это�
  789  cursor_shape             
```

### kernel/mousetest.inc.asm (466 строк)

```
    2  -- AsmOS
   39  selftest_mouse           kernel/mousetest.inc.asm — самопроверка мыши PS/2 (част�
  376  st_mouse_packet          st_mouse_packet: AL, AH, DL, DH = байты 0..3 -> в mouse_byte
  395  st_mouse_get             st_mouse_get: событие -> st_mev; CF = 1 — очередь пуста
  403  st_kbc_aux_byte          st_kbc_aux_byte: AL -> в буфер 8042 «как от мыши» (D3h)
  419  st_snap                  st_snap: EAX = x, EDX = y, EDI -> буфер 24 × 24: точки экрана
  423  st_snap_cmp              
  426  st_snap_walk             
```

### kernel/paging.inc.asm (392 строк)

```
    2  -- AsmOS
   60  paging_init              kernel/paging.inc.asm — страничная организация (VMM)
  158  vmm_map_page             vmm_map_page — отобразить страницу
  194  vmm_unmap_page           vmm_unmap_page — убрать отображение страницы
  221  vmm_translate            vmm_translate — во что отображён виртуальный адр
  263  vmm_find_pte             vmm_find_pte — адрес записи таблицы страниц для 
  295  vmm_make_pte             vmm_make_pte — то же, но таблицу, если её нет, зав�
  340  vmm_free_table           vmm_free_table — освободить таблицу страниц, есл�
  371  vmm_flush_tlb            vmm_flush_tlb — сбросить TLB, если EBX — текущий кат
```

### kernel/panic.inc.asm (170 строк)

```
    2  -- AsmOS
   29  kpanic                   kernel/panic.inc.asm — аварийный останов ядра
   65  panic_begin              ; Строим кадр int_frame — в порядке, обратном по
  106  panic_dump_frame         panic_dump_frame — вывести регистры из кадра и ост
```

### kernel/pic.inc.asm (234 строк)

```
    2  -- AsmOS
   73  pic_init                 kernel/pic.inc.asm — контроллеры прерываний Intel 8259A
  117  pic_unmask               pic_mask / pic_unmask — закрыть / открыть линию
  127  pic_mask                 
  137  pic_port_bit             pic_port_bit: EAX = IRQ -> DX = порт маски, BL = бит линии
  157  pic_eoi                  pic_eoi — сообщить контроллерам, что прерыван
  181  pic_is_spurious          pic_is_spurious — не ложное ли это прерывание
  220  nmi_enable               nmi_enable / nmi_disable — немаскируемое прерывание (
  228  nmi_disable              
```

### kernel/pipe.inc.asm (218 строк)

```
    2  -- AsmOS
   42  pipe_create              kernel/pipe.inc.asm — каналы (pipe)
   54  fd_is_pipe               fd_is_pipe: EAX = значение дескриптора. CF = 1 — кана
   71  pipe_close_end           pipe_close_end: EBX -> pipe, ECX = PIPE_READ / PIPE_WRITE — закрыть �
  100  pipe_read                pipe_read — забрать, сколько есть, не ожидая
  145  pipe_write               pipe_write — записать всё (ожидая места)
  206  fd_release               fd_release — закрыть то, на что указывает дескр�
```

### kernel/pmm.inc.asm (541 строк)

```
    2  -- AsmOS
   64  pmm_init                 kernel/pmm.inc.asm — менеджер физической памяти (PMM
  166  mmap_entry_frames        mmap_entry_frames — страницы, целиком лежащие внут
  170  mmap_entry_frames_outer  
  173  mmap_frames_common       
  194  addr_to_frame            ; Конец области: base + length, 64 бита
  219  pmm_free_range           pmm_free_range — пометить кадры свободными
  242  pmm_mark_range           
  278  pmm_alloc_page           pmm_alloc_page — выделить один кадр
  332  pmm_check_free           pmm_check_free — можно ли освободить эту страниц�
  372  pmm_free_page            pmm_free_page — вернуть кадр
  409  pmm_alloc_pages          pmm_alloc_pages — выделить несколько кадров подр�
  496  pmm_free_pages           pmm_free_pages — вернуть несколько кадров подряд
  513  pmm_frame_used           pmm_frame_used — занят ли кадр
```

### kernel/printf.inc.asm (350 строк)

```
    2  -- AsmOS
   53  kprintf                  kernel/printf.inc.asm — форматированный вывод (анал�
   71  ksprintf                 ksprintf(буфер, формат, ...) — вывод в строку. Сог
   88  sprintf_putc             Функция вывода для ksprintf: AL -> [sprintf_ptr++]
  103  kvprintf                 kvprintf — разбор формата
  343  -- section .rodata
```

### kernel/proccmd.inc.asm (197 строк)

```
    2  -- AsmOS
   20  cmd_progs                kernel/proccmd.inc.asm — команды монитора для процес
   35  cmd_run                  run <программа> [&] — встроенная или файл PE (см
  110  print_exit_code          print_exit_code — «[pid] exited with code N (пояснение)»
  129  cmd_ps                   ps — таблица процессов
  163  cmd_kill                 kill <pid>
```

### kernel/proctest.inc.asm (265 строк)

```
    2  -- AsmOS
   36  selftest_procs           kernel/proctest.inc.asm — самопроверка процессов (ча�
  242  st_run                   st_run: ESI -> имя -> EAX = код возврата (0xDEADDEAD — не з
```

### kernel/progs.inc.asm (76 строк)

```
    2  -- AsmOS
   42  prog_table               kernel/progs.inc.asm — встроенные программы
   44  prog_table_end           
   55  prog_find                prog_find — найти программу по имени
```

### kernel/rtc.inc.asm (186 строк)

```
    2  -- AsmOS
   47  rtc_read                 kernel/rtc.inc.asm — часы реального времени (CMOS RTC, M
  124  rtc_snapshot             rtc_snapshot: дождаться конца обновления, прочит
  141  rtc_get                  rtc_get: AL = номер регистра -> AL = значение
  152  rtc_fat_datetime         rtc_fat_datetime — текущие дата и время в формате F
```

### kernel/sched.inc.asm (1000 строк)

```
    2  -- AsmOS
   89  sched_init               kernel/sched.inc.asm — процессы и планировщик
  127  schedule                 ; не сохраняет. CR0.EM = 1 — команда FPU даёт искл
  185  sched_switch             sched_switch — переключиться с процесса ESI на пр�
  214  sched_sleep              sched_sleep — уснуть на канале
  242  sched_wakeup             sched_wakeup — разбудить всех, кто спит на канал�
  273  sched_tick               sched_tick — на каждом тике таймера (IRQ 0)
  313  sched_user_return        sched_user_return — процесс возвращается из ядра в
  330  sched_yield              sched_yield — уступить процессор (процесс остаё
  369  proc_spawn               proc_spawn — запустить программу
  511  proc_first_run           proc_first_run — сюда «возвращается» первый sched_sw
  519  proc_map_zero            proc_map_zero: EBP -> proc, EDI = адрес в пространстве пр�
  526  proc_map_page            
  568  proc_free_user           proc_free_user — вернуть всю память программы
  610  proc_free                proc_free — уничтожить процесс полностью
  636  sched_reap               sched_reap: убрать зомби, которых никто не будет
  669  proc_exit                proc_exit — завершить текущий процесс
  731  proc_wait                proc_wait — дождаться завершения потомка и заб
  782  proc_kill                proc_kill — убить процесс
  815  proc_find                proc_find: EAX = pid -> EBX -> proc; CF = 1 — нет
  838  fd_is_file               fd_is_file: EAX = значение из таблицы дескрипторо�
  858  proc_fault               proc_fault — исключение в программе: сообщить и
  885  page_fault               page_fault — обработчик #PF
  921  user_grow_stack          user_grow_stack — отобразить страницу стека прог�
  956  fs_lock_acquire          fs_lock_acquire / fs_lock_release — один владелец; осталь�
  976  fs_lock_release          
```

### kernel/selftest.inc.asm (3119 строк)

```
    2  -- AsmOS
   81  selftest                 kernel/selftest.inc.asm — самопроверка ядра (только с
  106  -- Тесты kprintf
  108  -- selftest_printf:
  158  -- ST_VECTOR_A     equ 0x30                ; свободные векторы для тестов
  161  selftest_interrupts      
  272  -- selftest_timer:
  364  selftest_keyboard        KBD_FEED байт, ... — подать скан-коды декодеру
  478  st_kbd_feed              st_kbd_feed: ESI -> скан-коды, ECX = сколько. Подаются 
  492  st_kbd_expect            st_kbd_expect: EAX = ожидаемое, EDX = маска -> ZF = 1, если 
  507  st_kbd_count             st_kbd_count: EAX = сколько событий осталось в буфе
  514  st_kbd_skip2             
  516  st_kbd_skip1             
  519  st_kbd_drain             
  525  st_handler_set_eax       Обработчики для тестов. Вход: EBX -> кадр
  529  st_handler_empty         
  543  st_handler_skip2         #DE, #UD, #GP — «ошибки» (faults): EIP в кадре указыва�
  553  -- ST_BENCH_ALLOCS     equ 500
  563  selftest_pmm             
  767  -- ST_VIRT         equ USER_SPACE_START + 0x00345000   ; пустой адрес для опытов
  784  selftest_paging          ST_PF_EXPECT "описание", адрес, код ошибки — посл�
  974  -- ST_HEAP_BIG     equ 100000              ; больше начальной кучи
  997  selftest_heap            ST_HEAP_OK "описание" — kheap_check не нашёл ошибок
 1211  -- selftest_events:
 1358  -- Тесты диска ATA (QEMU: диск 0 — наш образ)
 1360  -- ST_ATA_CHS_LBA  equ 5000                ; цилиндр 4, головка 15, сектор 24
 1363  selftest_ata             
 1663  -- Тесты FAT16
 1686  selftest_fs              ST_FS_OPEN "путь", база — открыть, FILE_ID в EAX; CF как 
 2257  -- Тесты записи FAT16 (всё создаётся в /T13 и /T13FILE.TXT и удаляетс
 2259  -- ST_FSW_DIRFILES equ 25                  ; 25 * 3 записи > кластера (64)
 2301  selftest_fsw             ST_FSW_RM "путь" — удалить, ошибки не важны
 2813  st_fsw_cleanup           st_fsw_cleanup: удалить всё, что создают тесты зап
 2838  st_fsw_many_name         st_fsw_many_name: EBX = номер -> ESI -> «/T13/sub/entry number N»
 2862  st_fs_compare            st_fs_compare: EAX = прочитано (CF от fs_read), EDI -> прочит
 2878  st_heap_balance          st_heap_balance: EBP = свободных кадров в начале тес�
 2892  st_heap_ptr_ok           st_heap_ptr_ok: EAX = адрес. ZF = 1 — кратен 8 и внутри к
 2907  st_heap_rejected         st_heap_rejected: EAX = адрес. ZF = 1 — kheap_check_ptr его отве
 2916  st_vmm_identity          st_vmm_identity: EAX = адрес. ZF = 1 — отображён в тот ж�
 2935  st_handler_pf            st_handler_pf: страничная ошибка в тесте — запом�
 2946  st_pmm_page_ok           st_pmm_page_ok: EAX = адрес. ZF = 1 — страница выровнен
 2964  st_pmm_rejected          st_pmm_rejected: EAX = адрес. ZF = 1 — pmm_check_free его отвер
 2973  st_pmm_hint_ok           st_pmm_hint_ok: ZF = 1 — все слова карты до подсказк�
 2996  selftest_result          selftest_result — засчитать проверку
 3015  selftest_check           selftest_check — сравнить selftest_buf с ожидаемой стр�
 3040  selftest_exit            selftest_exit — сообщить итог QEMU и завершить его
 3054  st_hello_end             
 3056  st_longname_end          
 3058  st_cyrillic_end          
 3060  st_end_txt_end           
 3062  st_many_100_end          
```

### kernel/string.inc.asm (93 строк)

```
    2  -- AsmOS
   16  kstrlen                  kernel/string.inc.asm — работа со строками и памятью
   36  kstrcmp                  kstrcmp — сравнить строки
   65  kmemcpy                  kmemcpy — копировать память (области не должн�
   80  kmemset                  kmemset — заполнить память
```

### kernel/syscall.inc.asm (1207 строк)

```
    2  -- AsmOS
   43  syscall_init             kernel/syscall.inc.asm — системные вызовы
   61  syscall_entry            syscall_entry — диспетчер (обработчик вектора 80h)
   97  user_check               user_check — можно ли ядру работать с буфером п�
  145  user_strcpy              user_strcpy — скопировать строку программы в яд
  192  fd_get                   fd_get: EBX = fd -> ESI -> ячейка таблицы, EAX = значение
  217  sys_exit                 fs_error: CF = 1 и EAX = код файловой системы — оста�
  222  sys_getpid               SYS_GETPID
  229  sys_time                 SYS_TIME
  235  sys_sleep                SYS_SLEEP: EBX = мс
  243  sys_yield                SYS_YIELD
  250  sys_kill                 SYS_KILL: EBX = pid
  260  sys_wait                 SYS_WAIT: EBX = pid
  283  sys_spawn                SYS_SPAWN: EBX -> имя встроенной программы или пут
  343  sys_pipe                 SYS_PIPE: -> fd (конец для чтения)
  373  sys_dir_read             SYS_DIR_READ: EBX = fd каталога, ECX = номер элемента, ED
  451  sys_datetime             SYS_DATETIME: EBX -> datetime — дата и время часов CMOS
  482  sys_write                SYS_WRITE: EBX = fd, ECX -> данные, EDX = байт
  574  sys_read                 SYS_READ: EBX = fd, ECX -> буфер, EDX = байт
  704  sys_open                 SYS_OPEN: EBX -> путь, ECX = режим (O_READ / O_WRITE / O_APPEND)
  789  sys_close                SYS_CLOSE: EBX = fd
  805  sys_seek                 SYS_SEEK: EBX = fd, ECX = позиция
  827  sys_mkdir                SYS_MKDIR, SYS_REMOVE: EBX -> путь
  830  sys_remove               
  832  sys_path_op              
  855  sys_sbrk                 SYS_SBRK: EBX = прирост кучи (со знаком)
  915  sbrk_unmap               sbrk_unmap: EBP -> proc; снять и освободить страницы [
  935  -- Окна (шаг 18): тонкая прослойка над kernel/wm.inc.asm — проверит�
  940  sys_win_create           SYS_WIN_CREATE: EBX = x | y << 16, ECX = ширина | высота << 16, ED
  960  sys_win_destroy          SYS_WIN_DESTROY: EBX = id
  975  sys_win_draw             SYS_WIN_DRAW: EBX = id, ECX -> wdraw
 1037  sys_win_event            SYS_WIN_EVENT: EBX = id (0 — любое своё окно), ECX -> wevent,
 1121  sys_win_take             sys_win_take: EAX = id (0 — любое окно текущего проце�
 1173  sys_table                
```

### kernel/timer.inc.asm (318 строк)

```
    2  -- AsmOS
   56  timer_init               kernel/timer.inc.asm — системный таймер 8254 и динами�
   82  timer_irq                timer_irq — обработчик IRQ 0, вызывается 100 раз в �
  118  timer_add_hook           timer_add_hook — вызывать подпрограмму на каждом
  144  timer_uptime_ms          timer_uptime_ms — время с запуска таймера
  170  timer_get_us             timer_get_us — время с запуска таймера в микросе
  221  timer_sleep              timer_sleep — подождать
  260  speaker_on               speaker_on — включить динамик
  283  speaker_off              speaker_off — выключить динамик
  297  speaker_beep             speaker_beep — короткий сигнал, не дожидаясь его
```

### kernel/vgacmd.inc.asm (258 строк)

```
    2  -- AsmOS
   12  cmd_gfx                  kernel/vgacmd.inc.asm — команды монитора для видеоа�
   35  gfx_demo                 gfx_demo — тестовая картинка
  156  cmd_vga                  vga — регистры
  182  vga_print_regs           vga_print_regs: ESI -> регистры в формате таблицы ре�
  220  vga_regs_diff            vga_regs_diff — сколько регистров отличается
```

### kernel/vga.inc.asm (899 строк)

```
    2  -- AsmOS
  119  vga_init                 kernel/vga.inc.asm — видеоадаптер VGA: режимы без BIOS 
  147  vga_set_mode             vga_set_mode — включить режим
  207  vga_panic_text           vga_panic_text: паника в графике — вернуть текст, 
  221  vga_write_regs           vga_write_regs — записать все регистры из таблиц�
  303  vga_read_regs            vga_read_regs — прочитать все регистры (в формат�
  363  vga_plane2_open          vga_plane2_open / vga_plane2_close — доступ к плоскости 2 (�
  395  vga_plane2_close         
  413  vga_set_palette          vga_set_palette — 16 цветов в DAC
  450  gfx_begin                адресу A0000h + y·80 + x/8 (бит 7 − x mod 8). Процессор �
  456  gfx_end                  gfx_end: Set/Reset выключить, маска — все пиксели (�
  477  gfx_pixel                GFX_MASK: AH = маска пикселей (портит AL, DX)
  506  gfx_get_pixel            gfx_get_pixel — цвет точки
  550  gfx_fill                 gfx_fill — закрасить прямоугольник
  637  gfx_clear                gfx_clear: AL = цвет — весь экран
  652  gfx_frame                gfx_frame — рамка толщиной 1
  686  gfx_line                 gfx_line — отрезок (алгоритм Брезенхэма)
  740  gfx_char                 gfx_char — символ 8×16 шрифтом из плоскости 2 (со
  808  gfx_text                 gfx_text — строка символами 8×16
  828  vga_mode_text            Таблицы режимов: MISC, SEQ 0..4, CRTC 0..24, GC 0..8, AC 0..20.
  843  vga_mode_gfx             ; (GC 7, Color Don't Care, важен только в режиме чтени�
  860  vga_ega_colors           16 цветов EGA: R, G, B по 6 бит (0..63)
```

### kernel/vgatest.inc.asm (271 строк)

```
    2  -- AsmOS
   20  selftest_vga             kernel/vgatest.inc.asm — самопроверка VGA (часть make test)
```

### kernel/wmcmd.inc.asm (74 строк)

```
    2  -- AsmOS
   16  cmd_wm                   kernel/wmcmd.inc.asm — команда монитора wm
```

### kernel/wm.inc.asm (2299 строк)

```
    2  -- AsmOS
  128  wm_start                 kernel/wm.inc.asm — оконная система
  178  wm_stop                  wm_stop — закрыть все окна (их программы завер
  220  wm_create                wm_create — создать окно
  316  wm_get                   wm_get — окно по id
  350  wm_destroy               wm_destroy — убрать окно
  390  wm_proc_exit             wm_proc_exit: EBX -> proc — убрать все его окна (проце�
  411  wm_raise                 wm_raise: ESI -> win — наверх и в фокус
  438  wm_set_focus             wm_set_focus: ESI -> win — фокус (заголовки старого и 
  467  wm_resize                wm_resize — новый размер рабочей области
  541  wm_draw                  wm_draw — команда рисования в окне
  642  wm_post                  wm_post — событие в очередь окна, разбудить вл
  685  wm_take                  wm_take: ESI -> win, EDI -> куда (wevent). CF = 1 — очередь пу�
  719  wm_outer                 wm_outer: ESI -> win -> EAX = x, EDX = y, ECX = ширина, EBX = высот
  734  wm_hit                   wm_hit — что под точкой экрана
  865  wm_dirty                 wm_dirty — пометить прямоугольник экрана
  965  wm_dirty_all             
  976  wm_dirty_window          wm_dirty_window: ESI -> win — весь внешний прямоугольн
  986  wm_dirty_client          wm_dirty_client: EDI -> win; EAX, EDX, ECX, ESI — прямоугольник
 1022  wm_flush                 wm_flush — собрать и вывести все грязные прямо
 1055  wm_compose               wm_compose — собрать прямоугольник экрана в бу�
 1121  wm_draw_window           wm_draw_window: ESI -> win — рамка, заголовок, рабочая 
 1270  wm_blit                  wm_blit — прямоугольник буфера экрана -> в 4 пл�
 1346  wm_mouse                 wm_mouse — событие мыши
 1553  wm_minimize              wm_minimize: ESI -> win — свернуть: на экране только �
 1567  wm_restore               wm_restore: ESI -> win — развернуть из свёрнутого, н�
 1576  wm_toggle_max            wm_toggle_max — развернуть на весь рабочий стол �
 1612  wm_focus_top             wm_focus_top: фокус — верхнему несвёрнутому окн�
 1640  wm_dirty_taskbar         
 1651  wm_tb_layout             wm_tb_layout: -> ECX = число окон, EBX = ширина кнопки о
 1682  wm_draw_taskbar          wm_draw_taskbar — панель задач (в холст экрана)
 1765  wm_tb_button             wm_tb_button: EAX = x, EDX = y, ECX = ширина (высота — 18), BL =
 1781  wm_tb_label              wm_tb_label: ESI -> заголовок, ECX = не больше символо
 1803  wm_taskbar_click         wm_taskbar_click — нажатие на панели задач (EAX = x, EDX
 1849  wm_clock_tick            wm_clock_tick: раз в секунду — часы CMOS; минута сме
 1878  wm_menu_load             Пункты — из файла /MENU.TXT, строки «Подпись=пр
 1924  wm_menu_parse            wm_menu_parse: ESI -> текст «Подпись=программа» по с
 1992  wm_menu_rect             wm_menu_rect: -> EAX = x, EDX = y, ECX = ширина, ESI = высота ме
 2003  wm_dirty_menu            
 2011  wm_draw_menu             wm_draw_menu: меню над кнопкой «Пуск»
 2060  wm_menu_item             wm_menu_item: EAX = x, EDX = y -> ECX = номер пункта (-1 — мим
 2097  wm_menu_hover            wm_menu_hover: EAX = x, EDX = y — подсветить пункт под у�
 2113  wm_menu_click            wm_menu_click — нажатие при открытом меню (EAX = x, ED
 2140  wm_post_mouse            wm_post_mouse: ESI -> win, EAX = тип — координаты указат�
 2154  wm_dirty_cursor          wm_dirty_cursor: EAX = x, EDX = y — место указателя
 2163  wm_dirty_outline         wm_dirty_outline: контур изменения размера
 2177  wm_key                   wm_key — событие клавиатуры. Выход: CF = 1 — F12: в
 2208  wm_run                   wm_run — цикл оконной системы (процесс 0, кома�
 2246  str_wm_menu_default      
```

### kernel/wmtest.inc.asm (640 строк)

```
    2  -- AsmOS
   41  selftest_wm              kernel/wmtest.inc.asm — самопроверка оконной систем
  580  st_wm_type               st_wm_type: ESI -> строка — символами в wm_key (окну в 
  594  st_wm_take               st_wm_take: ESI -> win -> событие в st_wev; CF = 1 — пусто
  602  st_wm_count              st_wm_count: EAX = число окон
```

### user/cli.asm (13 строк)

```
    2  -- AsmOS — user/cli.asm
    6  -- %include "lib.inc.asm"
    8  start                    Привилегированная команда CLI в кольце 3 (IOPL 
```

### user/clock.asm (286 строк)

```
    2  -- AsmOS — user/clock.asm
    7  -- %include "lib.inc.asm"
    8  %include "win.inc.asm"
   10  start                    Часы в окне: циферблат, стрелки и цифры. Пок
   52  now_seconds              now_seconds: -> EAX = часы · 3600 + минуты · 60 + секунды (
   71  redraw                   redraw: циферблат и стрелки для времени [shown] (с
  183  hand                     ; Часовая: (часы mod 12) · 5 + минуты / 12, половина
  197  point                    point: деление EDI (0..59), радиус EBP -> EAX = x, EDX = y
  211  table                    
```

### user/files.asm (154 строк)

```
    2  -- AsmOS — user/files.asm
    7  -- %include "lib.inc.asm"
   23  start                    STEP n — если EAX < 0, выйти с кодом n
  145  fail                     
```

### user/hello.asm (13 строк)

```
    2  -- AsmOS — user/hello.asm
    5  -- %include "lib.inc.asm"
    7  start                    
```

### user/keys.asm (34 строк)

```
    2  -- AsmOS — user/keys.asm
    6  -- %include "lib.inc.asm"
    8  start                    Эхо клавиатуры через SYS_READ (STDIN). q — выход. К�
```

### user/kread.asm (13 строк)

```
    2  -- AsmOS — user/kread.asm
    6  -- %include "lib.inc.asm"
    8  start                    но без бита U/S: из кольца 3 — #PF (нарушение пр
```

### user/lib.inc.asm (277 строк)

```
    2  -- AsmOS
   36  %include "syscall.inc.asm"
   37  %include "pe.inc.asm"
   50  pe_text_begin            user/lib.inc.asm — начало каждой программы и мале�
   52  pe_data_begin            
   54  pe_bss_begin             
   87  pe_mz                    Размеры и адреса. NASM вычитает метки только 
  112  pe_dos_msg               ; IMAGE_DOS_HEADER: значимы MZ и e_lfanew; остальное — чт
  169  pe_text_end              ; «PE\0\0» и IMAGE_FILE_HEADER
  171  pe_text_fend             
  173  pe_data_end              
  175  pe_data_fend             
  177  pe_bss_end               
  209  print                    SYSCALL номер — системный вызов (аргументы уж�
  227  print_char               print_char — вывести символ AL. Регистры сохраня
  242  print_uint               print_uint — вывести EAX десятичным числом без з�
  265  print_int                print_int — вывести EAX десятичным числом со зна
```

### user/memhog.asm (59 строк)

```
    2  -- AsmOS — user/memhog.asm
    7  -- %include "lib.inc.asm"
   12  start                    Куча программы: SYS_SBRK. Берёт 4 раза по 256 КиБ, 
```

### user/nullptr.asm (14 строк)

```
    2  -- AsmOS — user/nullptr.asm
    6  -- %include "lib.inc.asm"
    8  start                    Запись по нулевому указателю. Страница 0 не
```

### user/sections.asm (71 строк)

```
    2  -- AsmOS — user/sections.asm
   11  -- %include "lib.inc.asm"
   15  start                    Секции PE: только на диске (/BIN/SECTIONS.EXE), не вст
   57  fail                     ; 2. .data
```

### user/spin.asm (14 строк)

```
    2  -- AsmOS — user/spin.asm
    7  -- %include "lib.inc.asm"
    9  start                    Завершить: Ctrl+C (на переднем плане) или kill <pid
```

### user/stack.asm (35 строк)

```
    2  -- AsmOS — user/stack.asm
    8  -- %include "lib.inc.asm"
   12  start                    отображаются по требованию в обработчике #
   23  sum                      sum: ECX = n -> EAX = 1 + ... + n; 1 КиБ локальных данных н
```

### user/systest.asm (283 строк)

```
    2  -- AsmOS — user/systest.asm
    8  -- %include "lib.inc.asm"
   21  start                    неудавшейся (её и ищите ниже по CHECK n).
  264  fail                     ; 32. запуск с чужим «каналом» (STDOUT) — -E_BADFD
```

### user/term.asm (891 строк)

```
    2  -- AsmOS — user/term.asm
   15  -- %include "lib.inc.asm"
   16  %include "win.inc.asm"
   27  start                    Терминал: окно с командной строкой. Только 
   55  handle_event             handle_event: событие в wev (в основном цикле)
  118  prompt                   
  130  execute                  execute: строка в line
  174  cmd_help                 
  178  cmd_cls                  
  182  cmd_exit                 
  185  cmd_echo                 
  191  cmd_uptime               
  202  cmd_date                 
  230  cmd_mkdir                
  235  cmd_rm                   
  241  cmd_ls                   ls [путь]: элементы каталога (каталоги — с «/�
  291  cmd_cat                  cat файл
  318  cmd_run                  cmd_run — запустить программу cmd (аргументы: «&
  407  drain                    drain: всё, что есть в канале, — на экран
  423  report                   report: EAX < 0 — сообщение об ошибке
  456  set_size                 set_size: ECX = ширина, EDX = высота окна -> cols, rows (ку�
  486  clear_screen             
  503  redraw                   redraw: всё окно — строками; потом курсор
  524  draw_row                 draw_row: EDX = строка — отрезками одного цвета
  563  draw_cell                draw_cell: клетка (cur_x, cur_y); BH = фон (BG — обычная, 7 
  585  cursor_on                
  592  cursor_off               
  600  tputc_cursor             tputc_cursor: символ AL с курсором (ввод с клавиат�
  607  tputc                    tputc / tputs / tputs_n — вывод (курсор убирается и с�
  612  tputs                    
  628  tputs_n                  tputs_n: ESI -> байты, ECX = сколько
  642  tputn_signed             tputn: EAX — десятичное число без знака; tputn2 — �
  650  tputn                    
  658  tputn2                   
  668  putc_raw                 putc_raw: символ AL в массив и на экран (без курс�
  724  scroll                   scroll: всё на строку вверх, последняя — пуста
  764  skip_spaces              
  773  streq                    streq: ESI, EDI -> строки. ZF = 1 — равны
  804  str_help                 
  816  commands                 
  840  errors                   
```

### user/tick.asm (29 строк)

```
    2  -- AsmOS — user/tick.asm
    7  -- %include "lib.inc.asm"
   11  start                    Фоновый счётчик: 10 раз через полсекунды вы�
```

### user/welcome.asm (257 строк)

```
    2  -- AsmOS — user/welcome.asm
    8  -- %include "lib.inc.asm"
    9  %include "win.inc.asm"
   28  start                    Надпись «HELLO» собственными глифами: таблиц
   71  resize_from_event        resize_from_event: новый размер окна из WE_RESIZE -> width/he
   79  redraw                   redraw: фон, рамка, надпись и подпись. Размер —
  142  build_banner             build_banner: собрать баннер из масок глифов (GLYPH_
  200  glyphs_H                 
  209  glyphs_E                 
  218  glyphs_L1                
  227  glyphs_L2                
  236  glyphs_O                 
```

### user/winhello.asm (165 строк)

```
    2  -- AsmOS — user/winhello.asm
    7  -- %include "lib.inc.asm"
    8  %include "win.inc.asm"
   10  start                    закрывает. Только на диске (/BIN/WINHELLO.EXE).
   65  redraw                   redraw: всё окно
  113  redraw_status            redraw_status: строка внизу — клавиша и щелчок (с 
```

### user/win.inc.asm (203 строк)

```
    2  -- AsmOS
   24  win_create               user/win.inc.asm — окна для программ кольца 3
   48  win_destroy              win_destroy: окно win_id
   56  wd_fill                  wd_fill / wd_frame: EAX = x, EDX = y, ECX = ширина, ESI = высота, 
   59  wd_frame                 
   63  wd_line                  wd_line: EAX = x0, EDX = y0, ECX = x1, ESI = y1, BL = цвет
   65  wd_rect                  
   73  wd_pixel                 wd_pixel: EAX = x, EDX = y, BL = цвет
   80  wd_blit                  wd_blit: EAX = x, EDX = y, ECX = ширина, ESI = высота, EDI -> ка
   91  wd_text                  wd_text: EAX = x, EDX = y, ESI -> строка, BL = цвет, BH = фон
  100  wd_send                  
  115  win_wait                 win_wait: EDX = ожидание в мс (0 — не ждать, -1 — ско
  126  utoa                     utoa: EAX = число -> строка в EDI (ASCIIZ), EDI — на нуль 
  157  str_begin                Сборка строки в sbuf: str_begin; str_add (ESI -> строка); s
  161  str_add                  
  177  str_num2                 
  184  str_num                  
```

### user/wintest.asm (85 строк)

```
    2  -- AsmOS — user/wintest.asm
    8  -- %include "lib.inc.asm"
    9  %include "win.inc.asm"
   18  start                    затем программа ждёт WE_CLOSE (до 5 с). Код возвр
```

### user/wpaint.asm (155 строк)

```
    2  -- AsmOS — user/wpaint.asm
    7  -- %include "lib.inc.asm"
    8  %include "win.inc.asm"
   13  start                    клавиша C — очистить, × — закрыть. Изменени
  102  clear                    clear: белый холст и палитра
  115  palette                  palette: 16 клеток, выбранная — в рамке
```

### user/wrcode.asm (14 строк)

```
    2  -- AsmOS — user/wrcode.asm
    6  -- %include "lib.inc.asm"
    8  start                    Запись в собственный код. Секция .text отобра
```

