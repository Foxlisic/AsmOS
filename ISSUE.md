## Песочница / тулчейн

- `tools/qrun.sh` требует **bash**, а не `sh`: в Debian `sh` = dash, и прогон падает на `Syntax error: Bad for loop variable` (массив/`for` в скрипте). Вызывать `bash tools/qrun.sh ...`.
- `tools/qrun.sh` не принимает ключи после действий (`-o` после `shot:`) — печатает usage и exit 1; легко спутать при автоматическом прогоне. Можно уточнить usage: «ключи до действий».
- В образе песочницы нет `/dev/kvm` → QEMU идёт на TCG (для 16 МиБ гостя хватает: `make test` ~15 с, `qrun.sh` ~10 с). Для ускорения можно дать контейнеру `--device /dev/kvm`, менять Dockerfile не нужно.
- Опционально (не требуется Makefile): `gdb` — для разбора исключений ядра через QEMU gdbstub (`-s -W`, `target remote :1234`, `set architecture i386`).

## Схема / карта

[Убрано из контекста: 712 симв., уже выполнено]
- `doc/schema.txt` не покрывает `kernel/selftest.inc.asm`, `fscmd`, `monitor`, `printf` и тестовые блоки (`proctest`, `exectest`, `membench`, `heaptest`, `vgatest`, `mousetest`, `wmtest`) — расхождение их меток с кодом `make schema` не ловит.
