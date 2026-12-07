#!/bin/sh
# genmap.sh — собрать карту исходников AsmOS в Markdown
cd "$(dirname "$0")/.." 2>/dev/null || cd /tmp/workspace
out="${1:-doc/kernel_map.md}"
{
echo "# Карта исходников AsmOS"
echo
echo "Автогенерация: \`tools/kmap.sh\` / \`tools/genmap.sh\`. Метки с номерами строк и первым содержательным комментарием."
echo
echo "## Размеры файлов"
echo
echo "| файл | строк | КБ | меток |"
echo "|---|---|---|---|"
for f in $(find boot kernel include user -name '*.asm' | sort); do
  printf "| %s | %d | %d | %d |\n" "$f" "$(wc -l < "$f")" "$(( $(wc -c < "$f") / 1024 ))" "$(grep -cE '^[A-Za-z_.][A-Za-z0-9_.$]*:' "$f")"
done
echo
echo "## Метки по файлам"
echo
for f in $(find boot kernel include user -name '*.asm' | sort); do
  echo "### $f ($(wc -l < "$f") строк)"
  echo
  echo '```'
  awk -f tools/kmap.awk "$f" | cut -c1-110
  echo '```'
  echo
done
} > "$out"
wc -l -c "$out"
