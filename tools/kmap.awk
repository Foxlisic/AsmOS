# kmap.awk — карта .asm-файла: глобальные метки с номерами строк и первым
# содержательным комментарием перед ними; %include тоже показаны.
# Использование: awk -f tools/kmap.awk [-v all=1] file.asm
# all=1 — печатать и локальные метки (.foo).
function clean(s) {
  sub(/^;+ */, "", s);
  gsub(/^[-=~* ]+|[-=~* ]+$/, "", s);
  return s;
}
function emit_comment(s) {
  c = clean(s);
  if (c == "" || length(c) < 4) return;
  if (c ~ /^={10,}/ || c ~ /^-{10,}/ || c ~ /^\*{10,}/) return;
  if (c !~ /[A-Za-z]/) return;
  if (cmt == "") cmt = c; else if (cmt ~ /\.\.\.$/) cmt = cmt " " c;
  if (length(cmt) > 100) cmt = substr(cmt, 1, 100);
}
/^[A-Za-z_.][A-Za-z0-9_.$]*:/ {
  lab = $0; sub(/:.*$/, "", lab);
  isloc = (lab ~ /^[\._]/);
  if (isloc && !all) { cmt = ""; next }
  printf "%5d  %-24s %s\n", NR, lab, cmt;
  cmt = "";
}
/^[ \t]*%include[ \t]*"/ { printf "%5d  %s\n", NR, $0 }
/^[ \t]*;/ {
  if ($0 ~ /^[ \t]*;[ \t]*={3,}/) {
    getline nx; c = clean(nx);
    if (c != "" && c !~ /^={10,}/ && c ~ /[A-Za-z]/) printf "%5d  -- %s\n", NR, c;
  } else emit_comment($0)
}
