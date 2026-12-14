# ============================================================================
#  AsmOS
#  tools/schema/schema.awk — сборщик данных интерактивной схемы
#
#  Читает два файла:
#    1. указатель меток: вывод  grep -nH -E '^метка:' *.asm
#       (строки вида  boot/mbr.asm:62:start:)
#    2. описание схем:  doc/schema.txt
#  и печатает данные для просмотрщика в виде JavaScript:
#       const SCHEMA = { ... };
#
#  Для каждого узла схемы находит метку в исходнике и подставляет файл
#  и номер строки. Если метки нет, процедура не описана или формат строки
#  неверен — печатает ошибку с номером строки schema.txt и завершается
#  с кодом 1: make остановится, и схема не разойдётся с кодом незаметно.
#
#  Написано на переносимом awk (POSIX): работает и в mawk (по умолчанию
#  в Ubuntu), и в GNU awk.
#
#  Формат schema.txt — см. комментарий в начале самого doc/schema.txt.
# ============================================================================

BEGIN {
    nprocs = 0
    errors = 0
    nanchors = 0
    ndup = 0
    nlocal = 0
}

# ----------------------------------------------------------------------------
#  Файл 1: указатель меток
# ----------------------------------------------------------------------------
FNR == NR {
    # файл:строка:метка:остаток
    n = split($0, part, ":")
    if (n < 3) next
    file = part[1]; line = part[2] + 0; label = part[3]
    if (label !~ /^[.A-Za-z_][A-Za-z0-9_.@]*$/) next
    # Якорь схемы ..@процедура.точка — отдельный учёт: имя уникально
    # во всех исходниках, а на механизм локальных меток NASM он не влияет
    if (substr(label, 1, 3) == "..@") {
        name = substr(label, 4)
        if (name in anchor_file) {
            dup_anchor[++ndup] = name
            dup_where[ndup] = file ":" line
        } else {
            anchor_file[name] = file
            anchor_line[name] = line
            anchor_order[++nanchors] = name
        }
        next
    }
    cnt = ++label_count[file, label]
    label_line[file, label, cnt] = line
    next
}

# ----------------------------------------------------------------------------
#  Файл 2: schema.txt
# ----------------------------------------------------------------------------
{
    src_line = FNR
    text = $0
    sub(/\r$/, "", text)

    # Пустые строки и комментарии
    if (text ~ /^[ \t]*$/ || text ~ /^[ \t]*#/) next

    # Строка описания: "| текст" — к последнему узлу или к процедуре
    if (text ~ /^[ \t]*\|/) {
        sub(/^[ \t]*\|[ \t]?/, "", text)
        if (cur == "") { error("строка описания вне процедуры"); next }
        if (node_count[cur] == 0) {
            proc_desc[cur] = proc_desc[cur] (proc_desc[cur] == "" ? "" : "\n") text
        } else {
            k = node_count[cur]
            node_desc[cur, k] = node_desc[cur, k] (node_desc[cur, k] == "" ? "" : "\n") text
        }
        next
    }

    ntok = tokenize(text)
    kw = tok[1]

    if (kw == "proc") {
        # proc ID ФАЙЛ МЕТКА "заголовок"
        if (ntok != 5 || !is_str[5]) { error("ожидается: proc ID ФАЙЛ МЕТКА \"заголовок\""); next }
        cur = tok[2]
        if (cur in proc_title) { error("процедура " cur " описана дважды"); next }
        proc_order[++nprocs] = cur
        proc_file[cur] = tok[3]
        proc_label[cur] = tok[4]
        proc_title[cur] = tok[5]
        proc_src[cur] = src_line
        node_count[cur] = 0
        proc_line[cur] = 0
        if (tok[3] != "-") {
            proc_line[cur] = find_label(tok[3], tok[4], 0)
        }
        next
    }

    if (kw == "end") { cur = ""; next }

    if (cur == "") { error("узел вне процедуры: " kw); next }

    k = ++node_count[cur]
    node_kind[cur, k] = kw
    node_src[cur, k] = src_line
    node_label[cur, k] = ""
    node_line[cur, k] = 0
    node_target[cur, k] = ""
    node_fail_label[cur, k] = ""
    node_fail_line[cur, k] = 0
    node_fail_text[cur, k] = ""
    node_fail_kind[cur, k] = ""
    node_file[cur, k] = ""
    node_fail_file[cur, k] = ""

    if (kw == "step" || kw == "loop" || kw == "halt") {
        # step МЕТКА "текст"
        if (ntok != 3 || !is_str[3]) { error("ожидается: " kw " МЕТКА \"текст\""); next }
        set_label(k, tok[2])
        node_text[cur, k] = tok[3]
    } else if (kw == "call" || kw == "next") {
        # call ПРОЦЕДУРА "текст"
        if (ntok != 3 || !is_str[3]) { error("ожидается: " kw " ПРОЦЕДУРА \"текст\""); next }
        node_target[cur, k] = tok[2]
        node_text[cur, k] = tok[3]
    } else if (kw == "check") {
        # check МЕТКА "условие" fail=МЕТКА "текст ошибки"
        # check МЕТКА "условие" else=МЕТКА "что делается иначе"
        if (ntok != 5 || !is_str[3] || tok[4] !~ /^(fail|else)=/ || !is_str[5]) {
            error("ожидается: check МЕТКА \"условие\" fail=|else=МЕТКА \"текст\""); next
        }
        set_label(k, tok[2])
        node_text[cur, k] = tok[3]
        node_fail_kind[cur, k] = (substr(tok[4], 1, 5) == "fail=") ? "fail" : "alt"
        fl = substr(tok[4], 6)
        node_fail_label[cur, k] = fl
        if (fl != "-") {
            node_fail_line[cur, k] = find_label(proc_file[cur], fl, proc_line[cur])
            if (found_file != proc_file[cur]) node_fail_file[cur, k] = found_file
        }
        node_fail_text[cur, k] = tok[5]
    } else if (kw == "ret") {
        # ret "текст"
        if (ntok != 2 || !is_str[2]) { error("ожидается: ret \"текст\""); next }
        node_text[cur, k] = tok[2]
    } else {
        error("неизвестное слово: " kw)
        node_count[cur]--
    }
}

# ----------------------------------------------------------------------------
#  Вывод
# ----------------------------------------------------------------------------
END {
    # Ссылки на процедуры проверяем в конце: процедура может быть описана
    # ниже, чем на неё сослались
    for (i = 1; i <= nprocs; i++) {
        p = proc_order[i]
        for (k = 1; k <= node_count[p]; k++) {
            t = node_target[p, k]
            if (t != "" && !(t in proc_title)) {
                src_line = node_src[p, k]
                error("ссылка на неописанную процедуру: " t)
            }
        }
    }
    if (nprocs == 0) error("не описано ни одной процедуры")

    # Локальная метка ищется после начала процедуры. Если её убрали из
    # процедуры, поиск нашёл бы одноимённую метку следующей процедуры того
    # же файла — молча и неверно. Поэтому найденная строка не должна лежать
    # за началом другой процедуры этого файла.
    for (i = 1; i <= nlocal; i++) {
        for (j = 1; j <= nprocs; j++) {
            q = proc_order[j]
            if (q == local_proc[i] || proc_file[q] != local_file[i]) continue
            if (proc_line[q] > local_after[i] && proc_line[q] <= local_found[i]) {
                src_line = local_src[i]
                error("локальная метка " local_label[i] " найдена в " local_file[i] ":" local_found[i] \
                      " — это уже процедура " q " (" proc_label[q] ", строка " proc_line[q] ")")
                break
            }
        }
    }

    # Якоря: имя уникально, и каждый якорь упомянут в схеме. Иначе
    # скопированный или осиротевший якорь остался бы незамеченным.
    for (i = 1; i <= ndup; i++)
        src_error(dup_where[i], "якорь ..@" dup_anchor[i] " уже есть в " \
                  anchor_file[dup_anchor[i]] ":" anchor_line[dup_anchor[i]])
    for (i = 1; i <= nanchors; i++) {
        a = anchor_order[i]
        if (!(a in anchor_used))
            src_error(anchor_file[a] ":" anchor_line[a], "якорь ..@" a \
                      " не упомянут в doc/schema.txt (удалите его или добавьте узел @" a ")")
    }

    if (errors > 0) exit 1

    print "// Сгенерировано tools/schema/schema.awk из doc/schema.txt. Не редактировать."
    print "const SCHEMA = {"
    print "  root: " js(proc_order[1]) ","
    print "  procs: {"
    for (i = 1; i <= nprocs; i++) {
        p = proc_order[i]
        print "    " js(p) ": {"
        print "      title: " js(proc_title[p]) ","
        print "      file: " js(proc_file[p] == "-" ? "" : proc_file[p]) ","
        print "      label: " js(proc_label[p] == "-" ? "" : proc_label[p]) ","
        print "      line: " proc_line[p] ","
        print "      desc: " js(proc_desc[p]) ","
        print "      nodes: ["
        for (k = 1; k <= node_count[p]; k++) {
            s = "        { kind: " js(node_kind[p, k])
            s = s ", text: " js(node_text[p, k])
            if (node_label[p, k] != "")  s = s ", label: " js(node_label[p, k]) ", line: " node_line[p, k]
            if (node_file[p, k] != "")   s = s ", file: " js(node_file[p, k])
            if (node_target[p, k] != "") s = s ", target: " js(node_target[p, k])
            if (node_kind[p, k] == "check") {
                s = s ", fail: { kind: " js(node_fail_kind[p, k]) ", text: " js(node_fail_text[p, k])
                if (node_fail_label[p, k] != "-")
                    s = s ", label: " js(node_fail_label[p, k]) ", line: " node_fail_line[p, k]
                if (node_fail_file[p, k] != "") s = s ", file: " js(node_fail_file[p, k])
                s = s " }"
            }
            if (node_desc[p, k] != "") s = s ", desc: " js(node_desc[p, k])
            print s " },"
        }
        print "      ]"
        print "    },"
    }
    print "  }"
    print "};"
}

# ----------------------------------------------------------------------------
#  Вспомогательные функции
# ----------------------------------------------------------------------------

# Сообщение об ошибке с указанием строки schema.txt
function error(msg) {
    printf "doc/schema.txt:%d: %s\n", src_line, msg > "/dev/stderr"
    errors++
}

# Ошибка, привязанная к строке исходника, а не schema.txt
function src_error(where, msg) {
    printf "%s: %s\n", where, msg > "/dev/stderr"
    errors++
}

# Метка узла: "-" — без метки
function set_label(k, lbl) {
    if (lbl == "-") return
    node_label[cur, k] = lbl
    node_line[cur, k] = find_label(proc_file[cur], lbl, proc_line[cur])
    if (found_file != proc_file[cur]) node_file[cur, k] = found_file
}

# Якорь: @точка — это ..@<текущая процедура>.точка,
#        @проц.точка — ..@проц.точка (якорь другой процедуры того же файла)
function find_anchor(file, lbl,    name) {
    name = substr(lbl, 2)
    if (name !~ /^[A-Za-z0-9_]+(\.[A-Za-z0-9_]+)?$/) { error("неверное имя якоря " lbl); return 0 }
    if (index(name, ".") == 0) name = cur "." name
    if (!(name in anchor_file)) {
        error("якорь ..@" name ": не найден в исходниках (ожидается строка «..@" name ":» в " file ")")
        return 0
    }
    anchor_used[name] = 1
    # Якорь может лежать и в другом файле (шаг процедуры, выполняемый
    # другой программой или модулем) — тогда у узла будет свой файл
    found_file = anchor_file[name]
    return anchor_line[name]
}

# Номер строки метки в файле. Локальная метка (.имя) в NASM относится
# к последней глобальной, поэтому ищется первое вхождение ПОСЛЕ строки
# after — начала процедуры. Глобальная метка ищется по всему файлу.
function find_label(file, lbl, after,    c, j) {
    found_file = file
    if (file == "-" || file == "") { error("у процедуры нет файла, метка " lbl " не найдётся"); return 0 }
    if (substr(lbl, 1, 1) == "@") return find_anchor(file, lbl)
    c = label_count[file, lbl] + 0
    if (c == 0) { error("метка " lbl " не найдена в " file); return 0 }
    if (substr(lbl, 1, 1) != ".") return label_line[file, lbl, 1]
    for (j = 1; j <= c; j++)
        if (label_line[file, lbl, j] > after) {
            # запомнить для проверки границы процедуры (см. END)
            nlocal++
            local_proc[nlocal] = cur; local_file[nlocal] = file; local_label[nlocal] = lbl
            local_after[nlocal] = after; local_found[nlocal] = label_line[file, lbl, j]
            local_src[nlocal] = src_line
            return label_line[file, lbl, j]
        }
    error("локальная метка " lbl " не найдена в " file " после строки " after)
    return 0
}

# Разбор строки на слова. Слово — последовательность непробельных
# символов или строка в кавычках "...". Внутри строки: \" — кавычка,
# \\ — обратная косая черта, \n — перевод строки. Результат: tok[1..n],
# is_str[i] = 1, если i-е слово было строкой в кавычках.
function tokenize(s,    n, i, c, w, instr, quoted) {
    n = 0; w = ""; instr = 0; quoted = 0
    for (i = 1; i <= length(s); i++) {
        c = substr(s, i, 1)
        if (instr) {
            if (c == "\\" && i < length(s)) {
                i++; c = substr(s, i, 1)
                if (c == "n") w = w "\n"; else w = w c
            } else if (c == "\"") {
                instr = 0
            } else {
                w = w c
            }
        } else if (c == "\"") {
            instr = 1; quoted = 1
        } else if (c == " " || c == "\t") {
            if (w != "" || quoted) { tok[++n] = w; is_str[n] = quoted; w = ""; quoted = 0 }
        } else {
            w = w c
        }
    }
    if (instr) error("незакрытая кавычка")
    if (w != "" || quoted) { tok[++n] = w; is_str[n] = quoted }
    return n
}

# Строка -> литерал JavaScript в двойных кавычках
function js(s,    r, i, c) {
    r = ""
    for (i = 1; i <= length(s); i++) {
        c = substr(s, i, 1)
        if (c == "\\") r = r "\\\\"
        else if (c == "\"") r = r "\\\""
        else if (c == "\n") r = r "\\n"
        else if (c == "<") r = r "\\x3C"       # не закрыть случайно </script>
        else r = r c
    }
    return "\"" r "\""
}
