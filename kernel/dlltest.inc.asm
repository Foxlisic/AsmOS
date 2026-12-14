; ============================================================================
;  AsmOS
;  kernel/dlltest.inc.asm — самопроверка шага 31: текущий каталог, DLL,
;  tcc -shared и tcc -run (make test)
;
;  DLL собирает TCC внутри AsmOS из /SRC/mylib.c и /SRC/second.c; обе
;  получают от TCC одну базу (0x90000000), и вторую загрузчик сдвигает по
;  релокациям. USER.DLL проверяют тесты оконной системы (uitest).
;  Подключается после tcctest.inc.asm (ST_RUN_ARGS, ST_FS_OPEN, ST_FSW_RM).
; ============================================================================

selftest_dll:
        KPRINTF `Self-test: current directory, DLL, tcc -shared / -run\n`

        ; --- Текущий каталог: наследуется от монитора ---
        mov     esi, mon_cwd_path
        mov     edi, st_dll_saved_cwd
        mov     ecx, MON_PATH_MAX
        rep     movsb
        mov     dword [mon_cwd_path], '/SRC'
        mov     byte [mon_cwd_path + 4], 0
        mov     esi, st_dll_hello
        xor     ebx, ebx
        xor     eax, eax
        xor     edx, edx                ; родитель — ядро (монитор)
        xor     ecx, ecx
        call    proc_spawn_args
        mov     [st_dll_pid], eax
        call    proc_find
        lea     esi, [ebx + proc.cwd]
        mov     edi, st_dll_src
        call    kstrcmp
        ST_CHECK "new process inherits the monitor's current directory"
        mov     eax, [st_dll_pid]
        call    proc_wait
        mov     esi, st_dll_saved_cwd
        mov     edi, mon_cwd_path
        mov     ecx, MON_PATH_MAX
        rep     movsb

        ; --- tcc -run: в памяти своего процесса ---
        ST_RUN_ARGS "tcc", 7, "-run /SRC/hello.c run"
        ST_RUN_ARGS "tcc", 0, `-run /SRC/ctest.c one "two three" \\"q`

        ; Два одинаковых круга с DLL, память — на втором
        call    st_dll_round
        mov     eax, [pmm_free_count]
        mov     [st_dll_free0], eax
        call    st_dll_round
        mov     eax, [pmm_free_count]
        cmp     eax, [st_dll_free0]
        ST_CHECK "DLL round 2: all pages returned"
        ret

; ST_DLL_GONE "путь" — файла нет; иначе st_dll_left += 1
%macro ST_DLL_GONE 1
        ST_FS_OPEN %1, 0
        jc      %%gone
        call    fs_close
        inc     dword [st_dll_left]
%%gone:
%endmacro

; Круг: собрать две DLL и программы, запустить, сломать и проверить отказы
st_dll_round:
        ST_RUN_ARGS "tcc", 0, "-shared -o /SRC/mylib.dll /SRC/mylib.c"
        ST_FS_OPEN "/SRC/mylib.def", 0
        jc      .def                    ; ZF = 0 после ошибки: EAX ≠ 0
        call    fs_close                ; EAX = FILE_ID (не портить до close)
        cmp     eax, eax
.def:
        ST_CHECK "tcc -shared: mylib.dll and mylib.def"
        ST_RUN_ARGS "tcc", 0, "-shared -o /SRC/second.dll /SRC/second.c"
        ST_RUN_ARGS "tcc", 0, "-o /SRC/usedll.exe /SRC/usedll.c /SRC/mylib.def"
        ST_RUN_ARGS "tcc", 0, "-o /SRC/useboth.exe /SRC/useboth.c /SRC/mylib.def /SRC/second.def"
        ; DLL рядом с программой (корень и текущий каталог — не там)
        ST_RUN_ARGS "/SRC/usedll.exe", 0, ""
        ; Две DLL с одной базой: вторая сдвинута
        mov     eax, [dll_rel_count]
        mov     [st_dll_rel0], eax
        ST_RUN_ARGS "/SRC/useboth.exe", 0, ""
        mov     eax, [dll_rel_count]
        cmp     eax, [st_dll_rel0]
        seta    al
        cmp     al, 1
        ST_CHECK "useboth: the second DLL was relocated"
        ; Шаг 32: загрузка во время работы (dlopen) и DLL в tcc -run
        ST_RUN_ARGS "tcc", 0, "-shared -o /SRC/chain.dll /SRC/chain.c /SRC/second.def"
        ST_RUN_ARGS "tcc", 0, "-o /SRC/dyn.exe /SRC/dyn.c"
        mov     eax, [dll_unloads]
        mov     [st_dll_unl0], eax
        ST_RUN_ARGS "/SRC/dyn.exe", 0, "/SRC/"
        mov     eax, [dll_unloads]
        sub     eax, [st_dll_unl0]
        cmp     eax, 200                ; цикл dlopen/dlclose и chain + second
        setae   al
        cmp     al, 1
        ST_CHECK "dyn.exe: DLLs loaded and unloaded at run time"
        call    st_dll_cwd_src          ; DLL для -run ищется в текущем каталоге
        ST_RUN_ARGS "tcc", 0, "mylib.def -run usedll.c"
        call    st_dll_cwd_restore
        ; Нет функции: на месте mylib.dll — DLL без mylib_add
        ST_RUN_ARGS "tcc", 0, "-shared -o /SRC/mylib.dll /SRC/second.c"
        ST_RUN_ARGS "/SRC/usedll.exe", 0xDEADDEAD, ""     ; не запустилась
        cmp     dword [pe_check_reason], str_dll_no_func
        ST_CHECK "usedll with a wrong mylib.dll: imported function not found"
        ; Нет DLL
        ST_FSW_RM "/SRC/mylib.dll"
        ST_RUN_ARGS "/SRC/usedll.exe", 0xDEADDEAD, ""
        cmp     dword [pe_check_reason], str_dll_missing
        ST_CHECK "usedll without mylib.dll: DLL not found"
        ST_FSW_RM "/SRC/second.dll"
        ST_FSW_RM "/SRC/usedll.exe"
        ST_FSW_RM "/SRC/useboth.exe"
        ST_FSW_RM "/SRC/mylib.def"
        ST_FSW_RM "/SRC/second.def"
        ST_FSW_RM "/SRC/chain.dll"
        ST_FSW_RM "/SRC/chain.def"
        ST_FSW_RM "/SRC/dyn.exe"
        ; Всё собранное удалено (удаление открытого файла — FS_E_BUSY:
        ; так видна и утечка дескриптора)
        ST_DLL_GONE "/SRC/mylib.def"
        ST_DLL_GONE "/SRC/second.def"
        ST_DLL_GONE "/SRC/second.dll"
        ST_DLL_GONE "/SRC/usedll.exe"
        ST_DLL_GONE "/SRC/useboth.exe"
        ST_DLL_GONE "/SRC/chain.dll"
        ST_DLL_GONE "/SRC/dyn.exe"
        xor     eax, eax
        cmp     [st_dll_left], eax
        ST_CHECK "DLL round: all built files removed"
        ret

; st_dll_cwd_src / st_dll_cwd_restore: текущий каталог монитора — «/SRC»
; (его получают запускаемые программы) и обратно
st_dll_cwd_src:
        pushad
        mov     esi, mon_cwd_path
        mov     edi, st_dll_saved_cwd
        mov     ecx, MON_PATH_MAX
        rep     movsb
        mov     dword [mon_cwd_path], '/SRC'
        mov     byte [mon_cwd_path + 4], 0
        popad
        ret

st_dll_cwd_restore:
        pushad
        mov     esi, st_dll_saved_cwd
        mov     edi, mon_cwd_path
        mov     ecx, MON_PATH_MAX
        rep     movsb
        popad
        ret

        section .rodata
st_dll_hello    db 'hello', 0
st_dll_src      db '/SRC', 0

        section .bss
        alignb  4
st_dll_pid      resd 1
st_dll_free0    resd 1
st_dll_left     resd 1                  ; не удалённых файлов (все круги)
st_dll_rel0     resd 1
st_dll_unl0     resd 1
st_dll_saved_cwd resb MON_PATH_MAX

        section .text
