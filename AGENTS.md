# AsmOS — notes for coding agents

Read first:

- `doc/aicode.md` — how to write, build and test programs (system facts, syscalls,
  windows, headless QEMU runner).
- `doc/00_overview.md` — project rules (kernel and system libraries: NASM only; programs on
  disk may be in any language — C via gcc, step 29; 80386 only; Russian comments).
- `doc/schema.md` — the execution schema and its anchors.

## Execution schema: keep it in sync

`doc/schema.txt` maps the execution flow onto the sources. Nodes point at labels or at
**anchors** — zero-size labels used only by the schema:

```nasm
..@mbr.read_ok:                 ; node "@read_ok" of schema proc "mbr"
        jc      error_read
```

- Move anchors with the code they mark.
- Deleted a step → delete its `..@` line and its node in `doc/schema.txt`.
- New check / call / branch worth showing → add a node and an anchor `..@PROC.POINT:`
  (own line, column 0, right before the first instruction of the step).
- `..@` lines are not dead code: never delete or rename them without the schema.
- `make` validates the schema (missing, duplicate and unused anchors, local labels
  resolved past the end of their procedure). A schema error is a build error;
  the message gives the file and line to fix.

## Build and check

```bash
make            # disk image + schema check
make test       # kernel self-test in QEMU, headless
make schema     # doc/schema.html
```
