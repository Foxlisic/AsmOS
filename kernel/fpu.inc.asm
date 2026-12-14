; ============================================================================
;  AsmOS
;  kernel/fpu.inc.asm — сопроцессор (FPU 387) для программ (шаг 27)
;
;  У каждого процесса своё состояние FPU: 108 байт в proc.fpu — формат
;  команд FNSAVE/FRSTOR (среда 28 байт и восемь регистров по 10 байт).
;  Переключение ленивое:
;
;    - в FPU лежит состояние одного процесса — fpu_owner (0 — ничьё);
;    - sched_switch ставит CR0.TS, если следующий процесс — не владелец,
;      и снимает, если владелец (fpu_switch_to);
;    - первая команда FPU у не-владельца даёт #NM (fpu_nm): прежний
;      владелец сохраняется (FNSAVE), состояние нового загружается
;      (FRSTOR) — или, если он ещё ни разу не считал, FNINIT. Команда
;      выполняется заново, уже с CR0.TS = 0.
;
;  Процесс, который FPU не трогает, ничего не платит: ни сохранения, ни
;  загрузки. Два процесса, которые считают по очереди, платят FNSAVE и
;  FRSTOR на каждое переключение между ними.
;
;  Ошибки сопроцессора (неотмаскированные исключения: деление на ноль,
;  переполнение…). FNINIT маскирует все, и программа, которая сама маски
;  не трогала, получает бесконечности и NaN, а не ошибку. Если программа
;  исключение размаскировала — ошибка приходит, как на 386 с 387: по
;  линии FERR# на IRQ 13 (на 486 ядро для этого сбрасывает CR0.NE).
;  fpu_irq снимает защёлку (порт F0h) и завершает владельца FPU кодом
;  EXIT_FAULT + EXC_MF (0x90), а сопроцессор очищает (FNINIT): пока в нём
;  висит признак ошибки, запись в F0h держит IGNNE#, и новые ошибки — ни
;  этой программы, ни чужих — не приходят.
;
;  Сопроцессора нет (386 без 387) — всё как до шага 27: CR0.EM = 1,
;  команда FPU — #NM, программа завершается кодом 0x87 (EXIT_FAULT + EXC_NM).
;  Обработчик #NM ставится и в этом случае — он сам завершает программу.
;
;  Ядро само FPU не использует: #NM в кольце 0 — паника.
; ============================================================================

FPU_CW_DEFAULT      equ 0x037F          ; управляющее слово после FNINIT
IRQ_FPU             equ 13              ; FERR# сопроцессора
FPU_CLEAR_PORT      equ 0xF0            ; запись — снять защёлку FERR#

        section .text

; ----------------------------------------------------------------------------
;  fpu_init — найти сопроцессор и настроить CR0
;  Вызывается из sched_init (таблица процессов уже есть, прерывания
;  запрещены). Есть FPU: EM = 0, MP = 1 (WAIT тоже ловит TS), TS = 1
;  (владельца пока нет), на 486 — NE = 0; обработчик IRQ 13.
;  Нет: EM = 1, MP = 0, TS = 0 — как раньше. Обработчик #NM — в обоих случаях.
; ----------------------------------------------------------------------------
fpu_init:
        pushad
        mov     dword [fpu_owner], 0
        mov     byte [fpu_present], 0
        mov     eax, EXC_NM             ; #NM — fpu_nm (и без сопроцессора:
        mov     edx, fpu_nm             ; тогда он завершает программу)
        call    int_set_handler
        ; Проба: с EM = 0 и TS = 0 команды FPU выполняются, а если
        ; сопроцессора нет — шина возвращает «мусор» (обычно FFFFh)
        mov     eax, cr0
        and     eax, ~(CR0_EM | CR0_TS)
        mov     cr0, eax
..@fpu_init.probe:
        fninit
        mov     word [fpu_probe], 0x5A5A
        fnstsw  [fpu_probe]             ; после FNINIT слово состояния = 0
        cmp     word [fpu_probe], 0
        jne     .absent
        fnstcw  [fpu_probe]             ; управляющее: младшие биты 103Fh
        mov     ax, [fpu_probe]         ; дают 003Fh
        and     ax, 0x103F
        cmp     ax, 0x003F
        jne     .absent
..@fpu_init.present:
        mov     byte [fpu_present], 1
        mov     eax, cr0
        or      eax, CR0_MP | CR0_TS    ; TS: первая команда — #NM
        mov     ebx, [boot_info_ptr]
        cmp     byte [ebx + boot_info.cpu], CPU_486
        jb      .cr0
..@fpu_init.ne:
        and     eax, ~CR0_NE_486        ; 486: ошибки — через IRQ 13, как на 386
.cr0:
        mov     cr0, eax
        mov     eax, IRQ_FPU
        mov     edx, fpu_irq
        call    irq_set_handler
        mov     eax, IRQ_FPU
        call    pic_unmask
        popad
        ret
.absent:
..@fpu_init.absent:
        mov     eax, cr0
        and     eax, ~CR0_MP
        or      eax, CR0_EM             ; команда FPU — #NM, программа
        mov     cr0, eax                ; завершается (fpu_nm)
        popad
        ret

; ----------------------------------------------------------------------------
;  fpu_switch_to — CR0.TS для процесса, который сейчас получит процессор
;  Вход: EDI -> proc. Портит EAX. Вызывается из sched_switch (CLI).
;  Владелец FPU — TS = 0 (его регистры и так в FPU), иначе TS = 1.
;  Без сопроцессора не делает ничего: там всё решает EM.
; ----------------------------------------------------------------------------
fpu_switch_to:
        cmp     byte [fpu_present], 0
        je      .done
        mov     eax, cr0
        or      eax, CR0_TS
..@fpu_switch_to.owner:
        cmp     edi, [fpu_owner]
        jne     .set
        and     eax, ~CR0_TS
.set:
        mov     cr0, eax
.done:
        ret

; ----------------------------------------------------------------------------
;  fpu_nm — обработчик #NM (вектор 7)
;  Вход: EBX -> кадр. Прерывания запрещены (шлюз прерывания).
;  Процесс выполнил команду FPU, а FPU сейчас не его (TS = 1): отдать FPU
;  ему. После IRETD та же команда выполнится снова — уже по-настоящему.
; ----------------------------------------------------------------------------
fpu_nm:
..@fpu_nm.ring:
        test    byte [ebx + int_frame.cs], 3
        jz      .kernel
..@fpu_nm.present:
        cmp     byte [fpu_present], 0   ; сопроцессора нет (EM = 1): программа
        je      proc_fault              ; завершается, как до шага 27 (0x87)
        inc     dword [fpu_traps]
        clts                            ; дальше команды FPU — свои
        mov     esi, [cur_proc]
        mov     edi, [fpu_owner]
..@fpu_nm.owner:
        cmp     edi, esi
        je      .done                   ; уже его (TS был лишним) — ничего
        test    edi, edi
        jz      .load
..@fpu_nm.save:
        fnsave  [edi + proc.fpu]        ; прежний владелец — в его proc
        inc     dword [fpu_saves]       ; (FNSAVE ещё и делает FNINIT)
.load:
..@fpu_nm.used:
        cmp     dword [esi + proc.fpu_used], 0
        je      .first
..@fpu_nm.restore:
        frstor  [esi + proc.fpu]
        inc     dword [fpu_restores]
        jmp     .own
.first:
..@fpu_nm.first:
        fninit                          ; первая команда FPU в жизни процесса:
        mov     dword [esi + proc.fpu_used], 1 ; чистое состояние
        inc     dword [fpu_inits]
.own:
        mov     [fpu_owner], esi
.done:
        ret
.kernel:
..@fpu_nm.kernel:
        jmp     int_panic               ; ядро FPU не использует

; ----------------------------------------------------------------------------
;  fpu_irq — IRQ 13: ошибка сопроцессора (FERR#)
;  Вход: EBX -> кадр. EOI посылает диспетчер.
;  Виноват владелец FPU: только его команды сейчас выполняет сопроцессор
;  (или выполнял, пока его не вытеснили). Завершить его здесь нельзя —
;  диспетчеру ещё посылать EOI; процесс помечается и завершается сам на
;  пути в кольцо 3 (sched_user_return) кодом EXIT_FAULT + EXC_MF.
;  Сам FPU очищается (FNINIT): иначе следующая ошибка не придёт (IGNNE#).
; ----------------------------------------------------------------------------
fpu_irq:
        xor     eax, eax
        out     FPU_CLEAR_PORT, al      ; снять защёлку FERR# (и BUSY)
        inc     dword [fpu_errors]
        mov     esi, [fpu_owner]
..@fpu_irq.owner:
        test    esi, esi
        jz      .clear                  ; ничьё — ложная тревога
        ; Где ошибка: адрес команды FPU — в среде (FNSTENV, смещение 12).
        ; Состояние в FPU — владельца, даже если сейчас работает другой
        ; (тогда TS = 1, и команду FPU в ядре надо предварять CLTS)
        clts
        fnstenv [fpu_env]
        mov     edx, [fpu_env + 12]
        lea     ecx, [esi + proc.name]
        KPRINTF `\n[%u %s] killed: #MF (FPU error) at EIP %p\n`, \
                dword [esi + proc.pid], ecx, edx
..@fpu_irq.kill:
        mov     dword [esi + proc.kill_code], EXIT_FAULT + EXC_MF
        mov     dword [esi + proc.killed], 1
        mov     byte [need_resched], 1  ; (если вытеснен — пусть выберут
                                        ; и он сразу завершится)
        ; Ошибку надо снять и в самом FPU. Запись в F0h не только снимает
        ; защёлку, но и включает IGNNE#: пока признак ошибки в слове
        ; состояния FPU не сброшен, сопроцессор следующих ошибок не
        ; сообщает — ни этой программы, ни чужих. Состояние владельца
        ; больше не нужно (он завершается): FNINIT, владельца нет
..@fpu_irq.clear:
.clear:
        clts
        fninit                          ; ES = 0: FERR# снят, IGNNE# тоже
        ; QEMU снимает IGNNE# только при загрузке слова состояния
        ; (FLDENV, FRSTOR), а не при FNINIT/FNCLEX. Загрузить чистую среду
        ; заново: на настоящем железе это ничего не меняет
        fnstenv [fpu_env]
        fldenv  [fpu_env]
        mov     dword [fpu_owner], 0
        mov     eax, cr0                ; FPU ничей — TS = 1 у любого
        or      eax, CR0_TS
        mov     cr0, eax
        ret

; ----------------------------------------------------------------------------
;  fpu_forget — процесс больше не владеет FPU
;  Вход: EBX -> proc. Вызывают proc_exit и proc_free: состояние
;  завершённого процесса сохранять незачем, а после proc_free его proc
;  уже в свободной куче — FNSAVE туда испортил бы чужие данные.
; ----------------------------------------------------------------------------
fpu_forget:
        cmp     [fpu_owner], ebx
        jne     .done
..@fpu_forget.clear:
        mov     dword [fpu_owner], 0
.done:
        ret

        section .bss
        align   4
fpu_owner       resd 1                  ; -> proc, чьё состояние в FPU; 0 — ничьё
fpu_traps       resd 1                  ; счётчики: #NM из кольца 3,
fpu_saves       resd 1                  ;   FNSAVE,
fpu_restores    resd 1                  ;   FRSTOR,
fpu_inits       resd 1                  ;   FNINIT (первая команда процесса),
fpu_errors      resd 1                  ;   IRQ 13
fpu_env         resb 28                 ; среда FNSTENV (для отчёта об ошибке)
fpu_probe       resw 1
fpu_present     resb 1                  ; 1 — сопроцессор есть
