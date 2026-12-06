; ============================================================================
;  AsmOS
;  kernel/wmcmd.inc.asm — команда монитора wm
;
;    wm [программа ...]   рабочий стол: оконная система, панель задач, меню
;                         «Пуск»; программы запускаются в фоне (без списка —
;                         терминал term).
;                         F12 — выход: окна закрываются, их программы
;                         завершаются, монитор снова в тексте.
; ============================================================================

WM_ARG_MAX      equ 64

        section .text

cmd_wm:
        push    esi
        call    wm_start
        pop     esi
        jnc     .started
        KPRINTF `The window system needs VGA and 300 KB of memory\n`
        ret
.started:
        cmp     byte [esi], 0
        jne     .args
        mov     esi, str_wm_default
.args:
        ; Слова через пробел — имена программ
.word:
        call    skip_spaces
        cmp     byte [esi], 0
        je      .run
        mov     edi, wm_arg
        mov     ecx, WM_ARG_MAX - 1
.copy:
        lodsb
        cmp     al, ' '
        je      .word_end
        test    al, al
        jz      .last
        stosb
        loop    .copy
.last:
        dec     esi
.word_end:
        mov     byte [edi], 0
        push    esi
        mov     esi, wm_arg
        mov     eax, [mon_cwd]
        xor     edx, edx                ; родитель — ядро
        mov     ecx, 1                  ; ждать не будем
        call    proc_spawn
        jnc     .spawned
        KPRINTF `wm: cannot start %s (error %u)\n`, wm_arg, eax
.spawned:
        pop     esi
        jmp     .word
.run:
        call    wm_run
        mov     ebx, [wm_frames]
        call    wm_stop
        mov     eax, 100                ; дать программам завершиться
        call    timer_sleep
        KPRINTF `Window system stopped: %u frames composed, %u events lost\n`, \
                ebx, dword [wm_lost_events]
        ret

        section .rodata
str_wm_default  db 'term', 0

        section .bss
wm_arg          resb WM_ARG_MAX

        section .text
