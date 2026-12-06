; ============================================================================
;  AsmOS
;  include/pe.inc.asm — формат исполняемых файлов PE32 (Portable Executable)
;
;  Общий заголовок ядра (загрузчик программ, kernel/exec.inc.asm) и
;  программ (заголовок файла строят макросы user/lib.inc.asm). Кода нет.
;
;  PE — формат исполняемых файлов Windows (и UEFI). AsmOS понимает его
;  минимальное подмножество:
;    - PE32 (32 бита), процессор i386;
;    - фиксированная база 0x40000000 (USER_BASE), релокаций нет
;      (IMAGE_FILE_RELOCS_STRIPPED);
;    - импорта нет: ядро вызывают через INT 80h, библиотек DLL нет;
;    - секции выровнены в памяти на страницу (SectionAlignment = 4096);
;    - подсистема NATIVE: Windows такой файл запускать не станет.
;  Всё остальное (ресурсы, релокации, отладочная информация) — позже.
;
;  Файл:
;    0x0000  заголовок MZ (64 байта) — наследство DOS; важно одно поле:
;            e_lfanew — где начинается заголовок PE
;    0x0040  заглушка DOS: «This is an AsmOS program.» и выход
;    0x0080  «PE\0\0», заголовок COFF (20 байт), Optional Header (224)
;    0x0178  таблица секций (по 40 байт)
;    0x0200  данные секций, каждая — с границы FileAlignment
; ============================================================================

%ifndef PE_INC
%define PE_INC

; --- Заголовок MZ (IMAGE_DOS_HEADER) -----------------------------------------
MZ_MAGIC            equ 'MZ'            ; 5A4Dh — Марк Збиковски
MZ_LFANEW           equ 0x3C            ; смещение поля e_lfanew
MZ_HEADER_SIZE      equ 0x40

; --- Сигнатура и заголовок COFF (IMAGE_FILE_HEADER) --------------------------
PE_SIGNATURE        equ 0x00004550      ; «PE\0\0»

struc coff_header
.machine            resw 1
.sections           resw 1              ; число секций
.timestamp          resd 1
.symtab             resd 1              ; таблица символов COFF (0)
.symbols            resd 1
.opt_size           resw 1              ; размер Optional Header
.flags              resw 1              ; IMAGE_FILE_*
endstruc

PE_MACHINE_I386     equ 0x014C

IMAGE_FILE_RELOCS_STRIPPED      equ 0x0001  ; релокаций нет: только по ImageBase
IMAGE_FILE_EXECUTABLE_IMAGE     equ 0x0002  ; исполняемый (не объектный)
IMAGE_FILE_LINE_NUMS_STRIPPED   equ 0x0004
IMAGE_FILE_LOCAL_SYMS_STRIPPED  equ 0x0008
IMAGE_FILE_32BIT_MACHINE        equ 0x0100
IMAGE_FILE_DEBUG_STRIPPED       equ 0x0200
IMAGE_FILE_DLL                  equ 0x2000

; --- Optional Header PE32 (IMAGE_OPTIONAL_HEADER32) --------------------------
; «Необязательный» — только для объектных файлов; у исполняемых он есть всегда
struc pe_opt
.magic              resw 1              ; 10Bh — PE32
.linker_major       resb 1
.linker_minor       resb 1
.code_size          resd 1              ; сумма секций кода (в файле)
.data_size          resd 1              ; инициализированных данных
.bss_size           resd 1              ; неинициализированных
.entry              resd 1              ; RVA точки входа
.code_base          resd 1              ; RVA начала кода
.data_base          resd 1              ; RVA начала данных (только PE32)
.image_base         resd 1              ; куда загружать
.section_align      resd 1              ; выравнивание секций в памяти
.file_align         resd 1              ; и в файле
.os_major           resw 1
.os_minor           resw 1
.image_major        resw 1
.image_minor        resw 1
.subsys_major       resw 1
.subsys_minor       resw 1
.win32_version      resd 1
.image_size         resd 1              ; размер образа в памяти (кратен SectionAlignment)
.headers_size       resd 1              ; заголовки вместе с таблицей секций
.checksum           resd 1
.subsystem          resw 1
.dll_flags          resw 1
.stack_reserve      resd 1
.stack_commit       resd 1
.heap_reserve       resd 1
.heap_commit        resd 1
.loader_flags       resd 1
.dir_count          resd 1              ; записей в таблице каталогов данных
.dirs               resq PE_DIR_COUNT   ; (RVA, размер) — см. PE_DIR_*
endstruc

PE_DIR_COUNT        equ 16
PE_OPT_MAGIC        equ 0x010B          ; PE32 (PE32+ — 20Bh, 64 бита)
PE_OPT_SIZE         equ 96 + PE_DIR_COUNT * 8   ; 224 байта

; Каталоги данных: номер записи в pe_opt.dirs
PE_DIR_EXPORT       equ 0
PE_DIR_IMPORT       equ 1               ; импорт — AsmOS не поддерживает
PE_DIR_RESOURCE     equ 2               ; ресурсы — позже
PE_DIR_BASERELOC    equ 5               ; релокации — позже
PE_DIR_TLS          equ 9

PE_SUBSYSTEM_NATIVE equ 1               ; не Windows GUI/CUI

; --- Заголовок секции (IMAGE_SECTION_HEADER) ---------------------------------
struc pe_section
.name               resb 8              ; «.text», дополнено нулями
.virtual_size       resd 1              ; размер в памяти
.rva                resd 1              ; адрес в памяти относительно базы
.raw_size           resd 1              ; размер в файле (кратен FileAlignment)
.raw_ptr            resd 1              ; где в файле
.reloc_ptr          resd 1              ; (только в объектных файлах)
.lines_ptr          resd 1
.reloc_count        resw 1
.lines_count        resw 1
.flags              resd 1              ; IMAGE_SCN_*
endstruc

IMAGE_SCN_CNT_CODE                  equ 0x00000020
IMAGE_SCN_CNT_INITIALIZED_DATA      equ 0x00000040
IMAGE_SCN_CNT_UNINITIALIZED_DATA    equ 0x00000080
IMAGE_SCN_MEM_EXECUTE               equ 0x20000000
IMAGE_SCN_MEM_READ                  equ 0x40000000
IMAGE_SCN_MEM_WRITE                 equ 0x80000000

; --- Что принимает AsmOS ------------------------------------------------------
PE_IMAGE_BASE       equ 0x40000000      ; = USER_BASE
PE_SECTION_ALIGN    equ 4096            ; = размер страницы
PE_FILE_ALIGN       equ 512             ; = сектор (то, что строит lib.inc.asm)
PE_HEADERS_OFFSET   equ 0x80            ; e_lfanew у программ AsmOS
PE_MAX_SECTIONS     equ 16
PE_MAX_IMAGE        equ 16 * 1024 * 1024 ; образ в памяти — до 16 МиБ
PE_MAX_FILE         equ 1024 * 1024      ; файл — до 1 МиБ (читается в кучу)

%endif
