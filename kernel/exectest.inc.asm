; ============================================================================
;  AsmOS
;  kernel/exectest.inc.asm — самопроверка загрузки программ (make test)
;
;  Подключается после selftest.inc.asm и proctest.inc.asm и пользуется их
;  макросами (ST_CHECK, ST_RUN, ST_FS_OPEN) и подпрограммами.
; ============================================================================

; Смещения полей в программах AsmOS (заголовок PE — с 0x80, lib.inc.asm)
ST_PE_COFF      equ PE_HEADERS_OFFSET + 4
ST_PE_OPT       equ ST_PE_COFF + coff_header_size
ST_PE_SECT      equ ST_PE_OPT + PE_OPT_SIZE

; ST_PE_BAD смещение, размер (2/4), значение, "что испорчено" —
; испортить копию hello.exe и убедиться, что pe_check её отвергает
%macro ST_PE_BAD 4
        mov     edi, %1
        mov     eax, %3
        mov     cl, %2
        call    st_pe_mutate
        ST_CHECK %strcat("pe_check rejects: ", %4)
%endmacro

selftest_exec:
        KPRINTF `Self-test: program loading (PE)\n`
        call    kheap_check
        mov     eax, [heap_stat_used_blocks]
        mov     [st_exec_blocks0], eax
        mov     eax, [heap_end]
        mov     [st_heap_end0], eax
        mov     eax, [pmm_free_count]
        mov     [st_proc_free0], eax

        ; --- Префикс устройства /hd0 ---
        ST_FS_OPEN "/hd0/HELLO.TXT", 0
        jc      .hd0_bad_f
        call    fs_close
        ST_FS_OPEN "/HD0/docs/../HELLO.TXT", 0
        jc      .hd0_bad_f
        call    fs_close
        ST_FS_OPEN "/hd0", 0
        jc      .hd0_bad_f
        mov     edi, st_fs_stat
        call    fs_info
        call    fs_close
        cmp     byte [st_fs_stat + fs_stat.type], FS_TYPE_DIR
        jne     .hd0_bad
        cmp     dword [st_fs_stat + fs_stat.first_cluster], 0 ; корень
        jmp     .hd0_bad
.hd0_bad_f:
        or      esp, esp                ; ZF = 0: провал
.hd0_bad:
        ST_CHECK "/hd0/... is the boot volume, /hd0 is its root"
        ST_FS_OPEN "/hd1/HELLO.TXT", 0
        cmp     eax, FS_E_NODEV
        ST_CHECK "/hd1/...: FS_E_NODEV"
        ST_FS_OPEN "/hd0x/HELLO.TXT", 0
        cmp     eax, FS_E_NOTFOUND
        ST_CHECK "/hd0x is an ordinary name"
        mov     esi, st_exec_hd0
        xor     eax, eax
        call    fs_mkdir
        cmp     eax, FS_E_DENIED
        ST_CHECK "mkdir /hd0: FS_E_DENIED"

        ; --- Встроенные образы — правильные PE ---
        mov     ebx, prog_table
.builtin:
        cmp     ebx, prog_table_end
        jae     .builtin_ok
        push    ebx
        mov     esi, [ebx + prog_desc.start]
        mov     ecx, [ebx + prog_desc.size]
        call    pe_check
        pop     ebx
        jc      .builtin_bad_f
        add     ebx, prog_desc_size
        jmp     .builtin
.builtin_ok:
        cmp     eax, eax
        jmp     .builtin_bad
.builtin_bad_f:
        or      esp, esp                ; ZF = 0: провал
.builtin_bad:
        ST_CHECK "all built-in programs pass pe_check"

        ; --- Испорченные копии hello.exe ---
        mov     esi, st_exec_hello
        call    prog_find
        mov     eax, [ebx + prog_desc.start]
        mov     [st_exec_img], eax
        mov     ecx, [ebx + prog_desc.size]
        mov     [st_exec_size], ecx
        call    kmalloc
        mov     [st_exec_buf], eax
        xor     edi, edi                ; без порчи — проходит
        mov     cl, 0
        call    st_pe_mutate
        setnz   al                      ; st_pe_mutate: ZF = 1 — отвергнут
        cmp     al, 1
        ST_CHECK "pe_check accepts an intact copy"
        ST_PE_BAD 0, 2, 'ZM', "MZ signature"
        ST_PE_BAD MZ_LFANEW, 4, 0xFFFFFF00, "e_lfanew far out of file"
        ST_PE_BAD PE_HEADERS_OFFSET, 4, 'PE00', "PE signature"
        ST_PE_BAD ST_PE_COFF + coff_header.machine, 2, 0x8664, "machine x86-64"
        ST_PE_BAD ST_PE_COFF + coff_header.flags, 2, IMAGE_FILE_32BIT_MACHINE, "not executable"
        ST_PE_BAD ST_PE_COFF + coff_header.sections, 2, 0, "zero sections"
        ST_PE_BAD ST_PE_COFF + coff_header.sections, 2, 100, "100 sections"
        ST_PE_BAD ST_PE_OPT + pe_opt.magic, 2, 0x20B, "PE32+"
        ST_PE_BAD ST_PE_OPT + pe_opt.image_base, 4, 0x00400000, "ImageBase 0x400000"
        ST_PE_BAD ST_PE_OPT + pe_opt.section_align, 4, 512, "SectionAlignment 512"
        ST_PE_BAD ST_PE_OPT + pe_opt.subsystem, 2, 3, "Windows console subsystem"
        ST_PE_BAD ST_PE_OPT + pe_opt.image_size, 4, 0x7FFFF000, "SizeOfImage 2 GiB"
        ST_PE_BAD ST_PE_COFF + coff_header.flags, 2, IMAGE_FILE_EXECUTABLE_IMAGE | IMAGE_FILE_DLL, "DLL flag in a program"
        ST_PE_BAD ST_PE_OPT + pe_opt.entry, 4, 0x10, "entry point in headers"
        ST_PE_BAD ST_PE_SECT + pe_section.rva, 4, 0x1100, "section not page aligned"
        ST_PE_BAD ST_PE_SECT + pe_section.raw_ptr, 4, 0xFFFFFF00, "section data pointer overflows"
        ST_PE_BAD ST_PE_SECT + pe_section.virtual_size, 4, 0x01000000, "section beyond SizeOfImage"
        ; Обрезанный файл
        mov     esi, [st_exec_buf]
        mov     edi, esi
        push    esi
        mov     esi, [st_exec_img]
        mov     ecx, [st_exec_size]
        rep     movsb
        pop     esi
        mov     ecx, 0x100
        call    pe_check
        setc    al
        cmp     al, 1
        ST_CHECK "pe_check rejects: file cut to 256 bytes"
        ; Испорченный файл на диске: spawn — E_NOEXEC
        mov     edi, [st_exec_buf]
        mov     word [edi + ST_PE_COFF + coff_header.machine], 0x8664
        ST_FSW_CREATE "/BAD.EXE"
        mov     ebx, eax
        mov     esi, [st_exec_buf]
        mov     ecx, [st_exec_size]
        call    fs_write
        mov     eax, ebx
        call    fs_close
        mov     esi, st_exec_bad
        call    st_spawn_code
        cmp     eax, E_NOEXEC
        ST_CHECK "spawn of a corrupted file on disk: E_NOEXEC"
        mov     esi, st_exec_bad
        xor     eax, eax
        call    fs_remove
        mov     eax, [st_exec_buf]
        call    kfree

        ; --- Загрузка с диска ---
        ST_RUN  "/BIN/SECTIONS.EXE", 0
        ST_RUN  "sections", 0                   ; поиск в /BIN, с .EXE
        ST_RUN  "/hd0/bin/wrcode.exe", EXIT_FAULT + EXC_PF
        ST_RUN  "/BIN/HELLO", 0                 ; .EXE дописывается
        mov     esi, st_exec_txt
        call    st_spawn_code
        cmp     eax, E_NOEXEC
        ST_CHECK "spawn of a text file: E_NOEXEC"
        mov     esi, st_exec_dir
        call    st_spawn_code
        cmp     eax, E_NOPROC           ; шаг 30: каталог пропускается при
        ST_CHECK "spawn of a directory: E_NOPROC (directories are skipped)" ; поиске
        mov     esi, st_exec_hd1
        call    st_spawn_code
        cmp     eax, FS_E_NODEV
        ST_CHECK "spawn from /hd1: FS_E_NODEV"
        mov     esi, st_noprog
        call    st_spawn_code
        cmp     eax, E_NOPROC
        ST_CHECK "spawn of an unknown name: E_NOPROC"
        ; Относительный путь — от каталога-основы
        ST_FS_OPEN "/BIN", 0
        mov     [st_fs_id], eax
        mov     esi, st_exec_rel
        xor     edx, edx
        xor     ecx, ecx
        call    proc_spawn              ; EAX = основа
        jc      .rel_bad
        call    proc_wait
        test    eax, eax
.rel_bad:
        pushfd
        mov     eax, [st_fs_id]
        call    fs_close
        popfd
        ST_CHECK "relative path from a base directory (hello.exe in /BIN)"

        ; --- Ничего не утекло ---
        call    kheap_check
        mov     eax, [heap_stat_used_blocks]
        cmp     eax, [st_exec_blocks0]
        ST_CHECK "no heap blocks leaked (file images freed)"
        mov     ebp, [st_proc_free0]
        call    st_heap_balance
        ST_CHECK "all memory returned to the PMM"
        ret

; st_pe_mutate: копия образа hello в st_exec_buf, в ней по смещению EDI
; записать EAX (CL = 2 или 4 байта; 0 — ничего), pe_check.
; ZF = 1 — образ отвергнут (CF от pe_check = 1)
st_pe_mutate:
        pushad
        mov     ebx, edi
        mov     edi, [st_exec_buf]
        mov     esi, [st_exec_img]
        mov     edx, ecx
        mov     ecx, [st_exec_size]
        rep     movsb
        mov     edi, [st_exec_buf]
        cmp     dl, 2
        jne     .dword
        mov     [edi + ebx], ax
        jmp     .check
.dword:
        cmp     dl, 4
        jne     .check
        mov     [edi + ebx], eax
.check:
        mov     esi, edi
        mov     ecx, [st_exec_size]
        call    pe_check
        setc    al
        cmp     al, 1
        popad
        ret

; st_spawn_code: ESI -> имя -> EAX = код ошибки proc_spawn (0 — запустилась:
; тогда процесс дожидаемся)
st_spawn_code:
        xor     eax, eax
        xor     edx, edx
        xor     ecx, ecx
        call    proc_spawn
        jc      .done
        call    proc_wait
        xor     eax, eax
.done:
        ret

        section .rodata
st_exec_hd0     db '/hd0', 0
st_exec_hello   db 'hello', 0
st_exec_bad     db '/BAD.EXE', 0
st_exec_txt     db '/HELLO.TXT', 0
st_exec_dir     db '/BIN', 0
st_exec_hd1     db '/hd1/BIN/HELLO.EXE', 0
st_exec_rel     db 'hello.exe', 0

        section .bss
        alignb  4
st_exec_blocks0 resd 1
st_exec_img     resd 1
st_exec_size    resd 1
st_exec_buf     resd 1

        section .text
