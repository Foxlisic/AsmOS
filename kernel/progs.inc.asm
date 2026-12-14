; ============================================================================
;  AsmOS
;  kernel/progs.inc.asm — встроенные программы
;
;  Своего формата исполняемых файлов и загрузки с диска пока нет (это
;  шаг 15). Программы кольца 3 собираются из user/*.asm отдельно (make
;  кладёт их в build/user/*.bin) и вклеиваются в ядро директивой INCBIN.
;  proc_spawn копирует образ из ядра в память процесса по адресу
;  USER_BASE — так же, как потом будет копировать прочитанный с диска.
; ============================================================================

struc prog_desc
.name   resd 1                          ; -> имя (ASCIIZ)
.start  resd 1                          ; -> образ
.size   resd 1                          ; байт
endstruc

; Список программ. Чтобы добавить свою: user/имя.asm и имя — сюда
%define PROGRAM_LIST hello, tick, spin, keys, memhog, stack, files, \
                     systest, nullptr, kread, cli, fpu, fpuspin, fpuerr

; Таблица описаний (по 12 байт) и образы — два прохода по одному списку
%macro PROG_TABLE 1-*
  %rep %0
        dd      prog_name_%1, prog_image_%1, prog_end_%1 - prog_image_%1
    %rotate 1
  %endrep
%endmacro

%macro PROG_IMAGES 1-*
  %rep %0
prog_name_%1    db      %str(%1), 0
        align   4
prog_image_%1:  incbin  %str(build/user/%1.exe)
prog_end_%1:
    %rotate 1
  %endrep
%endmacro

        section .rodata
        align   4
prog_table:
        PROG_TABLE PROGRAM_LIST
prog_table_end:
        PROG_IMAGES PROGRAM_LIST

PROG_COUNT equ (prog_table_end - prog_table) / prog_desc_size

        section .text

; ----------------------------------------------------------------------------
;  prog_find — найти программу по имени
;  Вход: ESI -> имя. Выход: CF = 0 — EBX -> prog_desc; CF = 1 — нет
; ----------------------------------------------------------------------------
prog_find:
        push    eax
        push    edi
        mov     ebx, prog_table
.next:
        cmp     ebx, prog_table_end
        jae     .none
        mov     edi, [ebx + prog_desc.name]
        call    kstrcmp                 ; ZF = 1 — равны (EAX портится —
        je      .found                  ; он сохраняется ниже)
        add     ebx, prog_desc_size
        jmp     .next
.found:
        pop     edi
        pop     eax
        clc
        ret
.none:
        pop     edi
        pop     eax
        stc
        ret
