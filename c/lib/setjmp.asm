; ============================================================================
;  AsmOS — c/lib/setjmp.asm: setjmp / longjmp (шаг 29)
;  jmp_buf: EBX, ESI, EDI, EBP, ESP (после возврата), EIP (адрес возврата).
;  EAX, ECX, EDX по соглашению cdecl сохранять не нужно.
; ============================================================================
        bits    32
        cpu     386

        global  setjmp:function, longjmp:function, _setjmp:function ; функции —
                                        ; для экспорта из LIBC.DLL (шаг 32)

        section .text
; int setjmp(jmp_buf env) — 0 сейчас, val — после longjmp
setjmp:
_setjmp:
        mov     edx, [esp + 4]
        mov     [edx], ebx
        mov     [edx + 4], esi
        mov     [edx + 8], edi
        mov     [edx + 12], ebp
        lea     ecx, [esp + 4]          ; ESP, каким он будет после RET
        mov     [edx + 16], ecx
        mov     ecx, [esp]              ; куда вернуться
        mov     [edx + 20], ecx
        xor     eax, eax
        ret

; void longjmp(jmp_buf env, int val) — setjmp вернёт val (0 — 1)
longjmp:
        mov     edx, [esp + 4]
        mov     eax, [esp + 8]
        test    eax, eax
        jnz     .val
        inc     eax
.val:
        mov     ebx, [edx]
        mov     esi, [edx + 4]
        mov     edi, [edx + 8]
        mov     ebp, [edx + 12]
        mov     esp, [edx + 16]
        jmp     [edx + 20]

        section .note.GNU-stack noalloc noexec nowrite progbits ; стек не исполняемый (для ld)
