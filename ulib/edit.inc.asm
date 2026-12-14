; ============================================================================
;  AsmOS
;  ulib/edit.inc.asm — библиотека USER: поле ввода (шаг 24)
;
;  Однострочное поле: текст в uie.text (до 63 байт UTF-8), длина —
;  uie.count, курсор — uie.caret (байт от начала, всегда на границе
;  символа), сдвиг текста влево — uie.scroll (точек: длинный текст едет
;  так, чтобы курсор был виден).
;
;     ┌──────────────────────┐  WB_SUNKEN, внутри белое
;     │ Привет, ми|р         │  курсор — черта во всю высоту строки
;     └──────────────────────┘
;
;  Клавиши: символы 20h..7Eh — вставить; Backspace, Delete — удалить
;  символ; ←, →, Home, End — курсор. Каждая правка — WE_CHANGED (data =
;  длина). Enter полю не нужен: его получает кнопка по умолчанию.
; ============================================================================

; edit_key — WE_KEY полю в фокусе (из ev_key: EDI -> поле, ECX = клавиша,
; EBP -> событие); выход — ev_pass / ev_take
edit_key:
        mov     eax, ecx
..@edit_key.keys:
        cmp     ah, KEY_BACKSPACE
        je      .cmd
        cmp     ah, KEY_DELETE
        je      .cmd
        cmp     ah, KEY_LEFT
        je      .cmd
        cmp     ah, KEY_RIGHT
        je      .cmd
        cmp     ah, KEY_HOME
        je      .cmd
        cmp     ah, KEY_END
        je      .cmd
        cmp     al, 0x20                ; печатный символ ASCII?
        jb      ev_pass
        cmp     al, 0x7E
        ja      ev_pass
        test    ecx, KEV_RELEASED
        jnz     ev_take
..@edit_key.insert:
        call    edit_insert             ; CF = 1 — места нет
        jc      ev_take
        jmp     .changed
.cmd:
        test    ecx, KEV_RELEASED
        jnz     ev_take
        mov     eax, [edi + uie.caret]
        cmp     ch, KEY_LEFT
        je      .left
        cmp     ch, KEY_RIGHT
        je      .right
        cmp     ch, KEY_HOME
        je      .home
        cmp     ch, KEY_END
        je      .end
        cmp     ch, KEY_DELETE
        je      .delete
..@edit_key.backspace:
        test    eax, eax                ; Backspace: символ перед курсором
        jz      ev_take
        mov     edx, eax
        call    prev_pos
        call    edit_delete             ; [EAX, EDX)
        jmp     .changed
.delete:                                ; Delete: символ за курсором
        cmp     eax, [edi + uie.count]
        jae     ev_take
        call    next_pos
        mov     edx, eax
        mov     eax, [edi + uie.caret]
        call    edit_delete
        jmp     .changed
.left:
        call    prev_pos
        jmp     .moved
.right:
        call    next_pos
        jmp     .moved
.home:
        xor     eax, eax
        jmp     .moved
.end:
        mov     eax, [edi + uie.count]
.moved:
        mov     [edi + uie.caret], eax
        call    caret_reset             ; курсор двинули — виден
        call    draw_elem
        jmp     ev_take
.changed:
        call    caret_reset
        call    draw_elem
        mov     eax, WE_CHANGED
        mov     ecx, UI_BY_KEY
        mov     edx, [edi + uie.count]
        call    rewrite
        jmp     ev_pass

; edit_insert: EDI -> поле, AL = символ — вставить у курсора, курсор
; дальше. CF = 1 — поле полно (UI_TEXT_MAX − 1 байт)
edit_insert:
        pushad
        mov     ebx, edi
        mov     edx, [ebx + uie.count]
        cmp     edx, UI_TEXT_MAX - 1
        jae     .full
        lea     esi, [ebx + uie.text + edx] ; хвост с нулём — на байт вправо,
        lea     edi, [esi + 1]          ; с конца
        mov     ecx, edx
        sub     ecx, [ebx + uie.caret]
        inc     ecx
        std
        rep     movsb
        cld
        mov     ecx, [ebx + uie.caret]
        mov     [ebx + uie.text + ecx], al
        inc     dword [ebx + uie.caret]
        inc     dword [ebx + uie.count]
        popad
        clc
        ret
.full:
        popad
        stc
        ret

; edit_delete: EDI -> поле, EAX, EDX — удалить байты [EAX, EDX); курсор —
; на EAX
edit_delete:
        pushad
        mov     ebx, edi
        lea     edi, [ebx + uie.text + eax]
        lea     esi, [ebx + uie.text + edx]
        mov     ecx, [ebx + uie.count]
        sub     ecx, edx
        inc     ecx                     ; с нулём
        cld
        rep     movsb
        sub     edx, eax
        sub     [ebx + uie.count], edx
        mov     [ebx + uie.caret], eax
        popad
        ret

; prev_pos / next_pos: EDI -> поле, EAX = место (байт) -> EAX = начало
; предыдущего / следующего символа UTF-8 (байты продолжения 10xxxxxx
; пропускаются)
prev_pos:
        test    eax, eax
        jz      .done
.back:
        dec     eax
        jz      .done
        push    ecx
        mov     cl, [edi + uie.text + eax]
        and     cl, 0xC0
        cmp     cl, 0x80
        pop     ecx
        je      .back
.done:
        ret

next_pos:
        cmp     eax, [edi + uie.count]
        jae     .done
.fwd:
        inc     eax
        cmp     eax, [edi + uie.count]
        jae     .done
        push    ecx
        mov     cl, [edi + uie.text + eax]
        and     cl, 0xC0
        cmp     cl, 0x80
        pop     ecx
        je      .fwd
.done:
        ret

; prefix_width: EDI -> поле, EAX = байт -> EAX = ширина текста до него в
; точках (копия начала — в ui_tmp; окно — ui_dwin)
prefix_width:
        push    ecx
        push    esi
        push    edi
        mov     ecx, eax
        lea     esi, [edi + uie.text]
        mov     edi, ui_tmp
        cld
        rep     movsb
        mov     byte [edi], 0
        mov     esi, ui_tmp
        call    d_width
        pop     edi
        pop     esi
        pop     ecx
        ret

; edit_click: EDI -> поле, EAX = x щелчка — курсор на ближайшую границу
; символов: идём по границам, пока ширина начала не станет ≥ x
edit_click:
        pushad
        mov     ebx, [edi + uie.win]
        mov     [ui_dwin], ebx
        sub     eax, [edi + uie.x]
        sub     eax, EDIT_DX
        add     eax, [edi + uie.scroll]
        mov     edx, eax                ; EDX = x в тексте
        xor     ebx, ebx                ; EBX = прежняя граница,
        xor     ebp, ebp                ; EBP = её ширина
        xor     ecx, ecx                ; ECX = граница
.next:
        mov     eax, ecx
        call    prefix_width
        cmp     eax, edx
        jge     .found
        mov     ebx, ecx
        mov     ebp, eax
        cmp     ecx, [edi + uie.count]
        jae     .set
        mov     eax, ecx
        call    next_pos
        mov     ecx, eax
        jmp     .next
.found:                                 ; ближе эта или прежняя?
        sub     eax, edx
        mov     esi, edx
        sub     esi, ebp
        cmp     eax, esi
        jle     .set
        mov     ecx, ebx
.set:
        mov     [edi + uie.caret], ecx
        call    draw_elem
        popad
        ret

; draw_edit: EDI -> поле (из draw_elem): вдавленная рамка, белое поле,
; текст со сдвигом (курсор виден), курсор — если в фокусе
draw_edit:
        mov     eax, [edi + uie.x]
        mov     edx, [edi + uie.y]
        mov     ecx, [edi + uie.w]
        mov     esi, [edi + uie.h]
        mov     bl, WB_SUNKEN
        call    d_bevel
        add     eax, 2                  ; внутри — белое (недоступно — серое)
        add     edx, 2
        sub     ecx, 4
        sub     esi, 4
        call    inner_color
        call    d_fill
        call    d_clip                  ; дальше — только внутри рамки
..@draw_edit.scroll:
        mov     eax, [edi + uie.caret]  ; сдвиг: курсор должен быть виден
        call    prefix_width
        mov     [ui_dtext], eax         ; x курсора в тексте (BL — цвета)
        mov     ebx, eax                ; EBX = x курсора в тексте
        mov     ecx, [edi + uie.w]
        sub     ecx, EDIT_DX * 2        ; ECX = ширина места под текст
        mov     eax, ebx
        sub     eax, [edi + uie.scroll]
        cmp     eax, ecx
        jle     .not_right
        mov     eax, ebx                ; курсор правее края — сдвинуть
        sub     eax, ecx
        mov     [edi + uie.scroll], eax
.not_right:
        cmp     ebx, [edi + uie.scroll]
        jge     .not_left
        mov     [edi + uie.scroll], ebx ; левее — тоже
.not_left:
        mov     eax, [edi + uie.count]  ; текст стал короче — не оставлять
        call    prefix_width            ; пустоту справа
        sub     eax, ecx
        jns     .tail
        xor     eax, eax
.tail:
        cmp     eax, [edi + uie.scroll]
        jge     .text
        mov     [edi + uie.scroll], eax
.text:
        mov     eax, [edi + uie.x]
        add     eax, EDIT_DX
        sub     eax, [edi + uie.scroll]
        call    text_y
        lea     esi, [edi + uie.text]
        call    mark_color
        call    d_text
        cmp     dword [ui_dfocus], 0
        je      .done
        cmp     dword [ui_caret_off], 0 ; мигание (шаг 26): сейчас погашен
        jne     .done
..@draw_edit.caret:
        add     eax, [ui_dtext]         ; курсор — черта
        mov     ecx, eax
        dec     edx
        lea     esi, [edx + PF_H + 1]
        mov     bl, 0
        call    d_line
.done:
        ret
