#!/bin/bash
# ============================================================================
#  AsmOS — tools/qrun.sh: запуск в QEMU без окна по сценарию
#
#  Для автономной проверки (человеком или ИИ-агентом): QEMU стартует без
#  окна, монитор QEMU (HMP) — на стандартном вводе; скрипт подаёт клавиши
#  и движения мыши, в конце снимает экран (PNG), текстовый экран
#  (0xB8000 -> текст) и журнал порта E9h (если ядро собрано с -DDEBUGCON).
#
#  tools/qrun.sh [ключи] действие...
#    -o файл.png   снимок экрана в конце           (build/qrun.png)
#    -t файл.txt   текстовый экран 80×25 в конце   (build/qrun.txt)
#    -l файл.log   журнал порта E9h                (build/qrun.log)
#    -w сек        ждать загрузки до первого действия (4)
#    -d            пересобрать ядро с -DDEBUGCON (вывод консоли — в журнал)
#    -T сек        предельное время работы QEMU (120)
#
#  Действия (по порядку):
#    type:текст    набрать текст (латиница, цифры, пробел, - / . , _ & " ! ~ = \)
#    key:имя       клавиша по имени QEMU: ret, esc, backspace, tab, f12,
#                  up, down, ctrl-c, shift-a ...
#    sleep:сек     подождать (можно дробное: sleep:0.5)
#    mouseto:x,y   указатель в точку экрана (сначала — в угол 0,0)
#    mouse:dx,dy   сдвинуть указатель
#    click         щелчок левой кнопкой (click:2 — правой, click:4 — средней)
#    down / up     нажать / отпустить левую кнопку (перетаскивание)
#    shot:файл.png снимок экрана сейчас
#    mon:команда   любая команда монитора QEMU
#
#  Пример: оконная система, в терминале — hello, снимок.
#    tools/qrun.sh -o /tmp/s.png type:wm key:ret sleep:2 type:hello key:ret sleep:1
#
#  Вывод: пути к файлам и текстовый экран. Код выхода 0 — QEMU отработал,
#  1 — нет образа или QEMU не запустился.
# ============================================================================
set -u
cd "$(dirname "$0")/.." || exit 1

SHOT=build/qrun.png
TEXT=build/qrun.txt
LOG=build/qrun.log
WAIT=4
LIMIT=120
DEBUG=0
while getopts "o:t:l:w:T:d" opt; do
    case $opt in
        o) SHOT=$OPTARG ;;
        t) TEXT=$OPTARG ;;
        l) LOG=$OPTARG ;;
        w) WAIT=$OPTARG ;;
        T) LIMIT=$OPTARG ;;
        d) DEBUG=1 ;;
        *) sed -n '4,35p' "$0"; exit 1 ;;
    esac
done
shift $((OPTIND - 1))

IMG=disk/asmos.img
# Ядро собрано с теми же ключами, что и в прошлый раз? Нет — пересобрать
# (make не следит за KERNELFLAGS сам)
FLAGS=""
[ $DEBUG -eq 1 ] && FLAGS=-DDEBUGCON
mkdir -p build
# В метке — ключи и время kernel.sys: ядро пересобрал кто-то другой
# (обычный make) — ключи неизвестны, пересобрать
stamp() { echo "$FLAGS $(stat -c %Y build/kernel.sys 2>/dev/null)"; }
if [ "$(cat build/qrun.flags 2>/dev/null)" != "$(stamp)" ]; then
    rm -f build/kernel.sys build/files.stamp
fi
make --no-print-directory KERNELFLAGS="$FLAGS" >/dev/null || { echo "qrun: make failed"; exit 1; }
stamp > build/qrun.flags
[ -f $IMG ] || { echo "qrun: нет образа $IMG"; exit 1; }

MEM=build/qrun_vga.bin
rm -f "$SHOT" "$MEM" "$LOG"
abs() { case "$1" in /*) echo "$1" ;; *) echo "$PWD/$1" ;; esac; }

# Клавиша QEMU для символа
keyname() {
    case "$1" in
        " ") echo spc ;;      "-") echo minus ;;   "/") echo slash ;;
        ".") echo dot ;;      ",") echo comma ;;   "=") echo equal ;;
        "_") echo shift-minus ;;  "&") echo shift-7 ;;  "!") echo shift-1 ;;
        '"') echo shift-apostrophe ;;  "~") echo shift-grave_accent ;;
        ":") echo shift-semicolon ;;   ";") echo semicolon ;;
        "*") echo shift-8 ;;  "+") echo shift-equal ;;
        '\') echo backslash ;;                  # шаг 29: аргументы с \"
        [A-Z]) echo "shift-${1,,}" ;;
        *) echo "$1" ;;
    esac
}

# Сдвиг мыши кусками (у PS/2 сдвиг за пакет — до ±255)
move() {
    local dx=$1 dy=$2 sx sy
    while [ "$dx" -ne 0 ] || [ "$dy" -ne 0 ]; do
        sx=$dx; sy=$dy
        [ "$sx" -gt 100 ] && sx=100;  [ "$sx" -lt -100 ] && sx=-100
        [ "$sy" -gt 100 ] && sy=100;  [ "$sy" -lt -100 ] && sy=-100
        echo "mouse_move $sx $sy"; sleep 0.05
        dx=$((dx - sx)); dy=$((dy - sy))
    done
}

script() {
    sleep "$WAIT"
    for a in "$@"; do
        case "$a" in
            type:*) s="${a#type:}"
                    for ((i = 0; i < ${#s}; i++)); do
                        echo "sendkey $(keyname "${s:i:1}")"; sleep 0.08
                    done ;;
            key:*)  echo "sendkey ${a#key:}"; sleep 0.15 ;;
            sleep:*) sleep "${a#sleep:}" ;;
            mouseto:*) p=${a#mouseto:}
                    move -700 -500; sleep 0.1; move "${p%,*}" "${p#*,}"; sleep 0.1 ;;
            mouse:*) p=${a#mouse:}; move "${p%,*}" "${p#*,}"; sleep 0.1 ;;
            click)  echo "mouse_button 1"; sleep 0.15; echo "mouse_button 0"; sleep 0.2 ;;
            click:*) echo "mouse_button ${a#click:}"; sleep 0.15; echo "mouse_button 0"; sleep 0.2 ;;
            down)   echo "mouse_button 1"; sleep 0.15 ;;
            up)     echo "mouse_button 0"; sleep 0.15 ;;
            shot:*) echo "screendump \"$(abs "${a#shot:}")\" -f png"; sleep 0.5 ;;
            mon:*)  echo "${a#mon:}"; sleep 0.2 ;;
            *) echo "qrun: неизвестное действие $a" >&2 ;;
        esac
    done
    sleep 1
    echo "screendump \"$(abs "$SHOT")\" -f png"
    echo "pmemsave 0xb8000 4000 \"$(abs "$MEM")\""
    sleep 1
    echo quit
}

script "$@" | timeout "$LIMIT" qemu-system-i386 -cpu 486 -m 64M -boot c \
    -rtc base=localtime -display none -monitor stdio \
    -debugcon file:"$LOG" \
    -drive file=$IMG,format=raw,if=none,id=hd0 \
    -device ide-hd,drive=hd0,bus=ide.0,unit=0,cyls=32,heads=16,secs=63 \
    >/dev/null 2>&1

[ -f "$SHOT" ] || { echo "qrun: QEMU не сделал снимок (не запустился?)"; exit 1; }
# Текстовый экран: символы из видеопамяти (в графике там старое содержимое).
# Строка — 160 байт: символ, атрибут, символ, ...
od -An -v -tu1 -w160 "$MEM" | awk '{
    line = ""
    for (i = 1; i <= NF; i += 2)
        line = line sprintf("%c", ($i >= 32 && $i < 127) ? $i : 32)
    sub(/ +$/, "", line)
    print line
}' > "$TEXT"
rm -f "$MEM"
echo "screenshot: $SHOT"
echo "text:       $TEXT"
[ -s "$LOG" ] && echo "debugcon:   $LOG"
echo "--- text screen ---"
grep -v '^$' "$TEXT"
exit 0
