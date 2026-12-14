# ============================================================================
#  AsmOS — tools/pfont/font2asm.awk
#  Пропорциональный шрифт: tools/pfont/font.h (C, массивы font_bitmap,
#  font_size, font_offset) -> kernel/pfont.inc.asm (NASM)
#
#      make pfont
#
#  Из font.h берутся только числа внутри фигурных скобок трёх массивов;
#  комментарии // отбрасываются. Проверяется, что чисел столько, сколько
#  нужно: 11 строк × 112 байт, 162 ширины, 162 смещения.
# ============================================================================
BEGIN { arr = "" }

/const[ \t]+[A-Za-z_]+[ \t]+font_(bitmap|size|offset)[ \t]*\[/ {
    match($0, /font_(bitmap|size|offset)/)
    arr = substr($0, RSTART, RLENGTH)
    inside = 0
}

arr != "" {
    line = $0
    sub(/\/\/.*/, "", line)
    if (!inside) {
        p = index(line, "{")
        if (p == 0) next
        line = substr(line, p + 1)
        inside = 1
    }
    done = 0
    p = index(line, "}")
    if (p > 0) { line = substr(line, 1, p - 1); done = 1 }
    n = split(line, tok, /[^0-9A-Fa-fx]+/)
    for (i = 1; i <= n; i++) {
        t = tok[i]
        if (t == "") continue
        v = (t ~ /^0[xX]/) ? hex(substr(t, 3)) : t + 0
        val[arr, ++cnt[arr]] = v
    }
    if (done) arr = ""
}

function hex(s,    i, c, v) {
    v = 0
    s = tolower(s)
    for (i = 1; i <= length(s); i++) {
        c = index("0123456789abcdef", substr(s, i, 1)) - 1
        v = v * 16 + c
    }
    return v
}

END {
    if (cnt["font_bitmap"] != 11 * 112 || cnt["font_size"] != 162 || cnt["font_offset"] != 162) {
        printf "font2asm: ожидалось 1232/162/162 чисел, найдено %d/%d/%d\n", \
            cnt["font_bitmap"], cnt["font_size"], cnt["font_offset"] > "/dev/stderr"
        exit 1
    }
    print "; ============================================================================"
    print ";  AsmOS"
    print ";  kernel/pfont.inc.asm — пропорциональный шрифт (шаг 21)"
    print ";"
    print ";  СОБРАНО АВТОМАТИЧЕСКИ из tools/pfont/font.h (make pfont): правьте font.h."
    print ";  Устройство — doc/21_pfont.md."
    print "; ============================================================================"
    print ""
    print "PF_HEIGHT       equ 11                  ; строк в символе"
    print "PF_STRIDE       equ 112                 ; байт в строке картинки шрифта"
    print "PF_GLYPHS       equ 162                 ; символов: 95 ASCII, DEL, 64 + Ё ё"
    print ""
    print "        section .rodata"
    print ""
    print "; Картинка: 11 строк по 896 точек (112 байт), старший бит — левая точка."
    print "; Символ — столбцы [смещение, смещение + ширина) каждой строки. Два нуля в"
    print "; конце: символ у правого края читается тремя байтами и не выходит за"
    print "; таблицу."
    print "pf_bitmap:"
    for (r = 0; r < 11; r++) {
        for (c = 0; c < 112; c += 16) {
            s = "        db      "
            for (k = 0; k < 16; k++) {
                s = s sprintf("0x%02X", val["font_bitmap", r * 112 + c + k + 1])
                if (k < 15) s = s ","
            }
            print s
        }
    }
    print "        db      0, 0"
    print ""
    print "; Ширина символа в точках (вместе с промежутком справа)"
    print "pf_size:"
    for (i = 0; i < 162; i += 16) {
        s = "        db      "
        for (k = i; k < i + 16 && k < 162; k++)
            s = s val["font_size", k + 1] (k < i + 15 && k < 161 ? ", " : "")
        print s
    }
    print ""
    print "; Смещение символа: номер первого столбца в строке картинки"
    print "pf_offset:"
    for (i = 0; i < 162; i += 16) {
        s = "        dw      "
        for (k = i; k < i + 16 && k < 162; k++)
            s = s val["font_offset", k + 1] (k < i + 15 && k < 161 ? ", " : "")
        print s
    }
    print ""
    print "        section .text"
}
