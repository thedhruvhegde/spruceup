# Spruce Up: Room Showdown

A round-based Roblox room-design competition. Build brief: see the master build prompt. Architecture: `docs/architecture.md`. Decisions: `docs/decisions.md`. Work plan: `docs/tasks.md`. Human tasks: `docs/human-todo.md`.

## Dev loop

```bash
aftman install
```

```bash
lune run tests/run
```

```bash
python3 tools/validate_data.py
```

```bash
stylua --check src tests && selene src tests
```

```bash
rojo serve
```

Status: **M0–M5 code complete, untested in Studio.** See `docs/STATUS.md`.
