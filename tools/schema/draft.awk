# ============================================================================
#  AsmOS
#  tools/schema/draft.awk — каркас proc-блоков doc/schema.txt из исходника
#
#  Читает .asm и для каждой глобальной метки печатает заготовку блока схемы:
#      proc <id> <file> <label> "<заголовок>"
#      | <подсказка из комментария перед меткой>
#      step  <label> "что делает — дописать"
#  Заголовок и подсказку скрипт берёт из комментария перед меткой (шапка вида
#  ";  имя — ..." и последующие строки ";"). Человеческие шаги (check/loop/ret,
#  формулировки «зачем») скрипт придумать не может — их дописывает человек.
#
#  Вход:  awk -f tools/schema/draft.awk [-v skip=doc/schema.txt] файл.asm ...
#  -v skip=файл  — пропустить метки, уже упомянутые в схеме (тогда вывод —
#                  только то, чего в схеме нет)
#  -v quiet=1    — не печатать step-заготовку (только proc + подсказку)
#
#  Переносимый POSIX awk: gawk и mawk.
# ============================================================================

BEGIN {
    if (skip != "") read_skip(skip)
}

function read_skip(f,   line, n, p) {
    while ((getline line < f) > 0) {
        n = split(line, p, /[ \t]+/)
        if (p[1] == "proc") used[p[4]] = 1
        else if (p[1] ~ /^(step|call|ret|jump|check|loop|wait|halt)$/) used[p[2]] = 1
    }
    close(f)
}

# шапка комментария перед меткой -> одна строка-подсказка
function flush_doc(   i, s, out) {
    out = ""
    for (i = 1; i <= ndoc; i++) {
        s = doc[i]
        if (s == "") continue
        gsub(/"/, "\\\"", s)
        out = out (out == "" ? "" : " ") s
    }
    ndoc = 0
    return out
}

{ line = $0 }
line ~ /^[ \t]*;[ \t]*[=-]+[ \t]*$/ { next }
line ~ /^[ \t]*;/ {
    s = line
    sub(/^[ \t]*;[ \t]*/, "", s)
    if (s != "") { doc[++ndoc] = s; if (ndoc > 8) ndoc = 8 }
    next
}
line ~ /^[ \t]*$/ { ndoc = 0; next }

/^[A-Za-z_][A-Za-z0-9_.]*:/ {
    label = $0
    sub(/:.*/, "", label)
    docline = flush_doc()
    if (label in used) next
    printf "proc %-24s %-28s %-24s \"%s\"\n", label, FILENAME, label,
           (docline == "" ? label " — описание нужно" : docline)
    printf "| (дописать: зачем нужна и что возвращает)\n"
    if (!quiet) printf "step  %s \"%s — что делает\"\n", label, label
    next
}
