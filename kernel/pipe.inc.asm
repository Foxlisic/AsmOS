; ============================================================================
;  AsmOS
;  kernel/pipe.inc.asm — каналы (pipe)
;
;  Канал — кольцевой буфер в ядре с двумя концами: в один пишут, из
;  другого читают. Так терминал (шаг 19) получает вывод запущенной им
;  программы: SYS_PIPE даёт терминалу конец для чтения, а SYS_SPAWN с этим
;  дескриптором делает конец для записи стандартным выводом потомка
;  (STDOUT и STDERR). Программа просто пишет в STDOUT — и не знает, что
;  текст уходит не на консоль, а в окно терминала.
;
;  Дескриптор канала в таблице процесса — адрес структуры в куче ядра с
;  меткой конца в младших битах (адрес кратен 16): +1 — чтение, +2 —
;  запись. Файловые FILE_ID — маленькие числа, адреса кучи — от
;  0x30000000, так что они не путаются.
;
;    чтение   не ждёт: отдаёт, сколько есть (0 — пусто). Конец вывода
;             читатель узнаёт по завершению потомка (SYS_WAIT с
;             WAIT_NOHANG), а потом дочитывает остаток;
;    запись   канал полон — писатель спит, пока читатель не освободит
;             место; читателя нет — данные выбрасываются;
;    закрытие у канала счётчики концов; оба 0 — структура освобождается.
; ============================================================================

PIPE_SIZE       equ 4096                ; степень двойки
PIPE_READ       equ 1                   ; метки конца в дескрипторе
PIPE_WRITE      equ 2
PIPE_TAG_MASK   equ 3

struc pipe
.readers    resd 1
.writers    resd 1
.head       resd 1                      ; сюда пишут
.tail       resd 1                      ; отсюда читают
.buf        resb PIPE_SIZE
endstruc

        section .text

; pipe_create: -> EAX -> pipe (один читатель, писателей пока нет);
; CF = 1 — нет памяти
pipe_create:
        push    ecx
        mov     ecx, pipe_size
        call    kzalloc
        jc      .done
        mov     dword [eax + pipe.readers], 1
.done:
        pop     ecx
        ret

; fd_is_pipe: EAX = значение дескриптора. CF = 1 — канал: EBX -> pipe,
; ECX = PIPE_READ / PIPE_WRITE
fd_is_pipe:
        cmp     eax, KHEAP_START
        jb      .no
        cmp     eax, FD_KEYBOARD
        jae     .no
        mov     ecx, eax
        and     ecx, PIPE_TAG_MASK
        jz      .no
        mov     ebx, eax
        and     ebx, ~PIPE_TAG_MASK
        stc
        ret
.no:
        clc
        ret

; pipe_close_end: EBX -> pipe, ECX = PIPE_READ / PIPE_WRITE — закрыть конец
pipe_close_end:
        pushad
        pushfd
        cli
        cmp     ecx, PIPE_READ
        jne     .writer
        dec     dword [ebx + pipe.readers]
        mov     eax, ebx                ; писатели, ждущие места, — пусть
        call    sched_wakeup            ; узнают, что читать некому
        jmp     .check
.writer:
        dec     dword [ebx + pipe.writers]
.check:
        cmp     dword [ebx + pipe.readers], 0
        jne     .done
        cmp     dword [ebx + pipe.writers], 0
        jne     .done
        mov     eax, ebx
        call    kfree
.done:
        popfd
        popad
        ret

; ----------------------------------------------------------------------------
;  pipe_read — забрать, сколько есть, не ожидая
;  Вход: EBX -> pipe, EDI -> куда (проверено), ECX = не больше
;  Выход: EAX = прочитано (0 — пусто)
; ----------------------------------------------------------------------------
pipe_read:
        push    ecx
        push    edx
        push    esi
        push    edi
        pushfd
        cli
        xor     eax, eax
.next:
        test    ecx, ecx
        jz      .done
        mov     edx, [ebx + pipe.tail]
        cmp     edx, [ebx + pipe.head]
        je      .done
        mov     dl, [ebx + pipe.buf + edx]
        mov     [edi], dl
        inc     edi
        mov     edx, [ebx + pipe.tail]
        inc     edx
        and     edx, PIPE_SIZE - 1
        mov     [ebx + pipe.tail], edx
        inc     eax
        dec     ecx
        jmp     .next
.done:
        test    eax, eax
        jz      .no_wake
        push    eax
        mov     eax, ebx                ; место освободилось — писателям
        call    sched_wakeup
        pop     eax
.no_wake:
        popfd
        pop     edi
        pop     esi
        pop     edx
        pop     ecx
        ret

; ----------------------------------------------------------------------------
;  pipe_write — записать всё (ожидая места)
;  Вход: EBX -> pipe, ESI -> данные (проверены), ECX = байт
;  Выход: CF = 0 — EAX = записано (= ECX; читателя нет — выброшено);
;         CF = 1 — EAX = E_INTR (процесс убивают; часть могла уйти)
; ----------------------------------------------------------------------------
pipe_write:
        push    ecx
        push    edx
        push    esi
        pushfd
        mov     eax, ecx                ; результат — всё
.next:
        test    ecx, ecx
        jz      .ok
        cli
..@pipe_write.readers:
        cmp     dword [ebx + pipe.readers], 0
..@pipe_write.discard:
        je      .ok                     ; читать некому — выбросить
..@pipe_write.room:
        mov     edx, [ebx + pipe.head]
        inc     edx
        and     edx, PIPE_SIZE - 1
        cmp     edx, [ebx + pipe.tail]
        jne     .put
        ; Полон: спать, пока читатель не заберёт
..@pipe_write.full:
        push    eax
        mov     eax, [cur_proc]
        cmp     dword [eax + proc.killed], 0
        jne     .intr
        mov     eax, ebx
        xor     edx, edx
        call    sched_sleep
        pop     eax
        jmp     .next
.put:
        push    eax
        mov     al, [esi]
        push    edx
        mov     edx, [ebx + pipe.head]
        mov     [ebx + pipe.buf + edx], al
        pop     edx
        mov     [ebx + pipe.head], edx
        pop     eax
        inc     esi
        dec     ecx
        jmp     .next
.ok:
        popfd
        pop     esi
        pop     edx
        pop     ecx
        clc
        ret
.intr:
        pop     eax
        popfd
        pop     esi
        pop     edx
        pop     ecx
        mov     eax, E_INTR
        stc
        ret

; ----------------------------------------------------------------------------
;  fd_release — закрыть то, на что указывает дескриптор
;  Вход: EAX = значение из таблицы дескрипторов. Файл — fs_close (fs_lock
;  берёт вызывающий), канал — его конец; клавиатура и консоль — ничего.
; ----------------------------------------------------------------------------
fd_release:
        pushad
        call    fd_is_pipe
        jnc     .file
        call    pipe_close_end
        jmp     .done
.file:
        call    fd_is_file
        jnc     .done
        call    fs_close
.done:
        popad
        ret
