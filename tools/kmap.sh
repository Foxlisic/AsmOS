#!/bin/sh
# kmap.sh — карта исходников AsmOS, чтобы не читать большие .asm целиком.
#
#   ./tools/kmap.sh --list                 размеры всех .asm
#   ./tools/kmap.sh --ranges               размеры + число меток (куда лезть)
#   ./tools/kmap.sh kernel/wm.inc.asm      метки со строками и комментариями
#   ./tools/kmap.sh --all kernel/heap.inc.asm   то же, включая локальные метки
#   ./tools/kmap.sh --short kernel/ user/  одна строка на метку (без комментариев)
#   ./tools/kmap.sh --grep fs_open         метку где определена (файл:строка)
#   ./tools/kmap.sh --range kernel/wm.inc.asm:128-300
#                                          кусок файла с номерами строк
#
# Аргументы — файлы или папки (папки рекурсивно). Быстрая карта: tools/kmap.awk.

AWKMAP=$(dirname "$0")/kmap.awk

asm_files() {
  [ $# -eq 0 ] && return 0
  for a in "$@"; do
    if [ -d "$a" ]; then find "$a" -name '*.asm' | sort
    elif [ -f "$a" ]; then printf '%s\n' "$a"
    else printf '%s\n' "$@" | grep '\.asm$' | sort; break; fi
  done
}

case "$1" in
  --list)
    find boot kernel include user -name '*.asm' | sort | while read -r f; do
      printf "%-30s %6d строк %6d КБ\n" "$f" "$(wc -l < "$f")" "$(( $(wc -c < "$f") / 1024 ))"
    done
    ;;
  --ranges)
    find boot kernel include user -name '*.asm' | sort | while read -r f; do
      n=$(grep -cE '^[A-Za-z_.][A-Za-z0-9_.$]*:' "$f")
      printf "%-30s %6d строк %6d КБ %5d меток\n" "$f" "$(wc -l < "$f")" "$(( $(wc -c < "$f") / 1024 ))" "$n"
    done
    ;;
  --grep)
    shift
    pat="$1"; shift
    if [ $# -eq 0 ]; then set -- boot kernel include user; fi
    asm_files "$@" | while read -r f; do
      grep -nE "^[A-Za-z_.]*${pat}" "$f" | sed "s|^|$f:|"
    done
    ;;
  --range)
    shift
    spec="$1"
    file=$(printf '%s' "$spec" | cut -d: -f1)
    rng=$(printf '%s' "$spec" | cut -s -d: -f2)
    [ -z "$rng" ] && rng="1-60"
    from=$(printf '%s' "$rng" | cut -d- -f1)
    to=$(printf '%s' "$rng" | cut -d- -f2)
    [ "$to" = "$rng" ] && to=$((from + 60))
    awk -v a="$from" -v b="$to" 'NR>=a && NR<=b { printf "%5d| %s\n", NR, $0 }' "$file"
    ;;
  --all)
    shift; all=1
    pat="$1"; shift
    asm_files $pat | while read -r f; do
      echo "### $f ($(wc -l < "$f") строк)"; awk -v all=1 -f "$AWKMAP" "$f"
    done
    ;;
  --short)
    shift
    pat="$1"; shift
    asm_files $pat | while read -r f; do
      printf '### %s (%s строк)\n' "$f" "$(wc -l < "$f")"
      awk -f "$AWKMAP" "$f" | grep -E '^[ ]*[0-9]+  [A-Za-z]' | cut -c1-70
    done
    ;;
  *)
    pat="$1"; shift
    asm_files $pat | while read -r f; do
      echo "### $f ($(wc -l < "$f") строк)"
      awk ${all:+-v all=1} -f "$AWKMAP" "$f"
    done
    ;;
esac