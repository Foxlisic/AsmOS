## Песочница / тулчейн

- `tools/qrun.sh` требует **bash**, а не `sh`: в Debian `sh` = dash, и прогон падает на `Syntax error: Bad for loop variable` (массив/`for` в скрипте). Вызывать `bash tools/qrun.sh ...`.
- `tools/qrun.sh` не принимает ключи после действий (`-o` после `shot:`) — печатает usage и exit 1; легко спутать при автоматическом прогоне. Можно уточнить usage: «ключи до действий».
- В образе песочницы нет `/dev/kvm` → QEMU идёт на TCG (для 16 МиБ гостя хватает: `make test` ~15 с, `qrun.sh` ~10 с). Для ускорения можно дать контейнеру `--device /dev/kvm`, менять Dockerfile не нужно.
- Опционально (не требуется Makefile): `gdb` — для разбора исключений ядра через QEMU gdbstub (`-s -W`, `target remote :1234`, `set architecture i386`).

## События окон: чем можно расширить main loop (идеи, не задача)

Сейчас 6 типов (`WE_MOUSE_MOVE/DOWN/UP`, `WE_KEY`, `WE_CLOSE`, `WE_RESIZE`); struct `wevent` = 16 байт (`type resd`, `win resd`, `x resw`, `y resw`, `data resd`), очередь окна `WM_QUEUE = 32` (`kernel/wm.inc.asm:50`), переполнение — `wm_lost_events++` (событие теряется, `:664`, счётчик виден в `wmcmd`).

Дешёвые расширения (место в коде уже готово):
- **`WE_WHEEL`** — колесо есть в драйвере (`mouse_event.wheel`, `kernel/mouse.inc.asm:85`, со знаком) и в WM не используется нигде, кроме `mousecmd` (paint). Хук: `wm_mouse` (`kernel/wm.inc.asm:1360-1420`) → `wm_post_mouse`.
- **`WE_MINIMIZE` / `WE_RESTORE`** — `wm_minimize` (`:1553`) и `wm_toggle_max` (`:1576`) ничего не сообщают (max приходит как `WE_RESIZE` и неотличим от ручного ресайза).
- **`WE_FOCUS` / `WE_UNFOCUS`** — `wm_set_focus` (`:438`) уже знает старого и нового владельца; событие не постится. Нужно редактору/терминалу (курсор, «серый» режим).
- **`WE_TIMER`** — периодический тик окну: цикл `wm_run` (`:2198`) и `timer_ticks` уже есть. Без правки ядра альтернатива — `win_wait` с таймаутом (возврат 0 = тик), так делает `clock.asm`.
- **`SYS_WIN_POST`** — `wm_post` доступен только циклу WM (процесс 0): программа не может разбудить своё окно из собственного обработчика или послать событие другому своему окну; слоты `kernel/event.inc.asm` в оконные события не переводятся.
- Любое расширение `wevent` (например `.z` для колеса) ломает `wevent_size` во всех местах (`kernel/syscall.inc.asm:1038-1111`, очередь `wm.inc.asm` `shl 4`) и тесты `wmtest` — менять только вместе с `doc/schema.txt`.

## Схема / карта

- `doc/schema.txt` не покрывает `kernel/selftest.inc.asm`, `fscmd`, `monitor`, `printf` и тестовые блоки (`proctest`, `exectest`, `membench`, `heaptest`, `vgatest`, `mousetest`, `wmtest`) — расхождение их меток с кодом `make schema` не ловит. С 2025-12-07 частично закрыто: `make schema-coverage` показывает пробел (покрытие 718 глобальных меток — 26.7%), `make schema-draft` печатает заготовки `proc`-блоков. Остается открытым: coverage — отчёт, не проверка (падение только для меток, уже упомянутых в схеме); семантику шагов (`check`/`loop`/`ret`, человеческие формулировки) автопроверки не ловят — метка может остаться на месте, а логика в коде измениться.
