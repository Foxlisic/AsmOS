; ============================================================================
;  AsmOS
;  kernel/ulib.inc.asm — библиотека USER в каждом процессе (шаг 23)
;
;  Библиотека USER — код кольца 3: элементы интерфейса (кнопка, надпись,
;  флажок), фокус клавиатуры в окне. Исходник — ulib/user.asm, собирается
;  в плоский образ build/ulib/user.bin, а ядро несёт его в себе (incbin) и
;  отображает в каждый процесс, как система отображает DLL:
;
;     0xA0000000  ULIB_BASE  код и константы — ОБЩИЕ кадры этого образа,
;                            только чтение; в PTE бит PG_SHARED: при
;                            уничтожении процесса кадры не освобождаются
;     0xA0400000  ULIB_DATA  данные библиотеки — СВОИ кадры у процесса,
;                            обнулены (как .bss у DLL); сколько — в
;                            заголовке образа (ulib_header.data_size)
;
;  Программа вызывает библиотеку через таблицу адресов в заголовке
;  образа (include/ui.inc.asm): call [ui_create]. Потом библиотека
;  станет файлом /BIN/USER.DLL, таблица — таблицей импорта программы, а
;  вызовы в программах останутся прежними.
; ============================================================================

        section .text

; ----------------------------------------------------------------------------
;  ulib_map — отобразить библиотеку в процесс
;  Вход: EBP -> proc (каталог уже есть)
;  Выход: CF = 1 — нет памяти (что успели отобразить, уберёт proc_free)
; ----------------------------------------------------------------------------
ulib_map:
        pushad
        mov     ebx, [ebp + proc.page_dir]
        mov     eax, ULIB_BASE
        mov     edx, ulib_image
..@ulib_map.code:
.code:                                  ; код: кадры самого образа в ядре
        mov     ecx, PG_USER | PG_SHARED
        call    vmm_map_page
        jc      .fail
        add     eax, PAGE_SIZE
        add     edx, PAGE_SIZE
        cmp     edx, ulib_image_end
        jb      .code
..@ulib_map.data:
        mov     ecx, [ulib_image + ulib_header.data_size]
        cmp     ecx, ULIB_DATA_MAX
        jbe     .data_size
        mov     ecx, ULIB_DATA_MAX
.data_size:
        add     ecx, PAGE_SIZE - 1
        shr     ecx, PAGE_SHIFT
        mov     edi, ULIB_DATA
        jecxz   .done
.data:                                  ; данные: свои обнулённые кадры
        call    proc_map_zero
        jc      .fail
        add     edi, PAGE_SIZE
        loop    .data
.done:
        popad
        clc
        ret
.fail:
        popad
        stc
        ret

; ----------------------------------------------------------------------------
;  Образ библиотеки — с границы страницы и до границы страницы: в
;  последней странице кода не должно оказаться данных ядра (её видит
;  каждая программа)
; ----------------------------------------------------------------------------
        section .ulib
ulib_image:
        incbin  "build/ulib/user.bin"
        align   PAGE_SIZE, db 0
ulib_image_end:

; Конец образа ядра: за ним только .bss
image_end:
