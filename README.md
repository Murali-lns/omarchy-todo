# Todo

A private, local-only todo list for the Omarchy shell — quick add with a
keyboard shortcut, Remaining and Upcoming task lists, and desktop reminders
with a customizable lead time.

## Usage

- `SUPER + SHIFT + T` — open the todo overlay (also available as
  `omarchy shell toggle io.github.murali-lns.todo`).
- **Bar icon** (checklist, in the status cluster): left click toggles the
  overlay, right click opens the quick-add screen directly. The tooltip
  shows the remaining count.
- While the list is empty the overlay opens straight onto the add screen:
  type a title, optionally a due time, pick a reminder lead, press
  **Add Task**. Once tasks exist the overlay opens onto the task list.
- In the due field you can type a time (`18:30`, `tomorrow 18:00`) or click
  the **calendar button** at its right to pick a date and time from a popup:
  month grid (chevrons + Today), hour/minute steppers, then Clear or Set.
- Due field accepts `18:30`, `today 18:00`, `tomorrow`, `2026-09-25` or
  `2026-09-25 08:15`; a bare day means 09:00.
- Click the circle to complete a task; hover a row and click `✕` to delete.
- `Escape` steps back from the add screen to the list, or closes the overlay.
- Reminders fire as Omarchy notifications `reminder_minutes` before the due
  time; clicking a notification opens the list.

## Storage

Everything stays on this machine, under
`~/.local/state/omarchy/todo/tasks.json` (directory `0700`, file `0600`,
atomic writes behind an exclusive lock). Set `OMARCHY_TODO_DATA_DIR` to
override, which the CLI honours.

## Files

| File | Purpose |
|------|---------|
| `TodoBar.qml` | Bar icon: toggle / quick add, tooltip count |
| `TodoOverlay.qml` | The overlay: quick add + task list |
| `Service.qml` | Reminder poller; sends notifications |
| `TodoModel.js` | Pure date parsing / formatting (shared, unit-tested) |
| `bin/todo_store.py` | Task store + CLI (`list`, `add`, `update`, `complete`, `delete`, `poll`) |
| `test_todo_store.py` | Store + CLI unit tests (stdlib `unittest`) |
| `test_todo_model.mjs` | Date parsing / formatting tests (node `--test`) |

## CLI

```sh
python3 bin/todo_store.py list
python3 bin/todo_store.py add --title "Pay bill" --due "2026-09-25T18:00" --reminder-minutes 60
python3 bin/todo_store.py complete <task-id>
python3 bin/todo_store.py delete <task-id>
```

All commands answer with a single JSON object; errors print
`{"ok": false, "error": "..."}` and exit non-zero.
