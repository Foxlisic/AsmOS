# ============================================================================
#  AsmOS
#  tools/schema/coverage.awk — наглядно: какая часть кода описана схемой
#
#  Входы (по порядку):
#    1. указатель меток  — вывод grep -nH -E '^[.A-Za-z_][A-Za-z0-9_.]*:' *.asm
#                          (тот же build/labels.txt, что читает schema.awk)
#    2. описание схем    — doc/schema.txt
#  Выход: по каждому файлу — сколько глобальных меток, сколько из них упомянуто
#  в схеме (в proc или в шагах), и список не упомянутых (в порядке строк).
#  Это отчёт, а не проверка: код выхода всегда 0.
#
#  Ключи: -v list=0   — только сводка (по умолчанию список печатается)
#         -v only=kernel/wm.inc.asm  — показать один файл
#
#  Переносимый POSIX awk: работает и в gawk, и в mawk.
# ============================================================================

BEGIN { list_on = (list == "") ? 1 : list + 0 }

# --- файл 1: метки исходников (в порядке строк) ---------------------------
FNR == NR {
    n = split($0, part, ":")
    if (n < 3) next
    file = part[1]; line = part[2] + 0; label = part[3]
    if (label !~ /^[A-Za-z_][A-Za-z0-9_.]*$/) next      # локальные .xxx не считаем
    if (only != "" && file != only) next
    if ((file SUBSEP label) in seen) next
    seen[file SUBSEP label] = 1
    if (!(file in has)) { has[file] = 1; files[++nfiles] = file }
    cnt[file]++
    lab[file, cnt[file]] = label
    ln[file, cnt[file]] = line
    next
}

# --- файл 2: doc/schema.txt — что упомянуто ---------------------------------
/^proc[ \t]/    { mention($3); next }                  # proc id file label "..."
/^(step|call|ret|jump|check|loop|wait|halt|note|api|irq)[ \t]/ { mention($2); next }

function mention(label) {
    if (label !~ /^[A-Za-z_][A-Za-z0-9_.]*$/) return    # "-" и локальные .xxx
    mentioned[label] = 1
}

END {
    sum_all = 0; sum_cov = 0
    for (i = 1; i <= nfiles; i++) {
        f = files[i]; c = 0
        for (j = 1; j <= cnt[f]; j++) if (lab[f, j] in mentioned) c++
        cov[f] = c; sum_all += cnt[f]; sum_cov += c
    }
    printf "%-34s %6s %8s %9s\n", "файл", "меток", "в схеме", "покрытие"
    for (i = 1; i <= nfiles; i++)
        printf "%-34s %6d %8d %8.1f%%\n", files[i], cnt[files[i]], cov[files[i]],
               (cnt[files[i]] ? 100 * cov[files[i]] / cnt[files[i]] : 0)
    printf "%-34s %6d %8d %8.1f%%\n", "ИТОГО", sum_all, sum_cov, 100 * sum_cov / sum_all

    if (!list_on) exit 0
    print ""
    print "Метки, которых нет ни в proc, ни в шагах (кандидаты в описание схемы):"
    for (i = 1; i <= nfiles; i++) {
        f = files[i]; n = 0
        for (j = 1; j <= cnt[f]; j++)
            if (!(lab[f, j] in mentioned)) printf("  %s:%d  %s\n", f, ln[f, j], lab[f, j])
    }
}
