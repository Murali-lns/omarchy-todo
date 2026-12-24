# Todo

A private, local-only todo list for the Omarchy shell: a Todoist-style
overlay with Today, Upcoming, and Inbox, inline quick add, desktop
reminders, and full keyboard control.

![Todo overlay with the four views on the left and overdue and today's sample tasks on the right](preview.png)

## Install

```bash
omarchy plugin add https://github.com/Murali-lns/omarchy-todo.git --enable
```

The standard Omarchy plugin command clones and validates the repository. The
plugin runs with ordinary user permissions.

Optional keyboard shortcut: bind any free key in your own Hyprland bindings to
`omarchy-shell shell toggle io.github.murali-lns.todo`. The plugin does not
change your bindings or any other configuration.

## Remove

```bash
omarchy plugin remove io.github.murali-lns.todo
```

Your tasks stay in `~/.local/state/omarchy/todo/` after removal; delete that
folder by hand if you no longer want them.

## Requirements

- Omarchy 4.x shell (Quickshell)
- `python3` (part of a standard Omarchy install)
- No network access, no extra packages

## Usage

- Open the overlay from the bar icon or with
  `omarchy-shell shell toggle io.github.murali-lns.todo`.
- **Bar icon** (checklist, in the status cluster): left click toggles the
  overlay, right click opens the add composer directly. The tooltip shows
  the remaining count. A red dot means something is late; a dot in the
  theme's accent means something is still due today.
- The overlay is one card: the four views, their counts and today's progress
  on the left, the list on the right. **Today** shows overdue days plus anything
  due today. **Upcoming** groups later dues by day. **Inbox** is every open
  task (this list has no projects). Opening lands on Today when something is
  due, otherwise on Inbox so undated tasks stay visible.
- **+ Add task** expands an inline composer: title, optional due, reminder
  lead, then Add task. Cancel or Escape collapses it. After a successful add
  the composer stays open so the next task can be typed immediately.
- In the due field you can type a time (`18:30`, `tomorrow 18:00`) or click
  the **calendar button** at its right to pick a date and time from a popup:
  month grid (chevrons + Today), hour/minute steppers, then Clear or Set.
- Due field accepts `18:30`, `today 18:00`, `tomorrow`, `2026-09-25` or
  `2026-09-25 08:15`; a bare day means 09:00.
- Hover a circle to preview the check, then click it to complete a task.
  Open **Completed** to see finished tasks, with the completion time on the
  right. Anything a week old or older is grouped under **Older than one week**.
  Click the filled circle there to restore a task you ticked by mistake.
- Point at a row (or move the cursor to it) and click **Tomorrow** to push it
  on: a late, undated or today's task moves to tomorrow at the same time (09:00
  if it had none), and a later one moves by a day. Title, priority and reminder
  lead stay as they were.
- Slide a row left until **Delete** shows, then release, to remove it. There
  is no X button.
- Priority tags work like Todoist: P1 is urgent, P2 sits between urgent and
  accent, P3 uses the accent, P4 is the default. Set one while adding, or
  click a row's tag to step P4 → P3 → P2 → P1 → P4. P4 stays hidden until
  the row is hovered.
- `Escape` closes the date picker, then the composer, then the overlay.
- Reminders fire as Omarchy notifications `reminder_minutes` before the due
  time; clicking a notification opens the list. The notification does not
  show the task title, so it never appears in another process's arguments.

### Keyboard

Single keys act on the list. While a text field has focus they type instead.

| Key | Action |
|-----|--------|
| `↑` / `↓` (or `k` / `j`) | Move the cursor between tasks |
| `Space` or `x` | Complete, or restore in Completed |
| `Enter` or `e` | Edit the task |
| `t` or `D` | Edit with the due field focused |
| `a` or `n` | Open the add composer |
| `d` or `Delete` | Delete: first press asks, second press on the same row deletes |
| `p` | Cycle priority P4 → P3 → P2 → P1 |
| `s` | Push to tomorrow, or one day later if already due after today |
| `?` | Show every key in the footer, or only the main ones |
| `Tab` / `Shift+Tab`, `1`–`4` | Switch view (Today, Upcoming, Inbox, Completed) |
| `Ctrl+Enter` | Save the composer (plain `Enter` works too) |
| `Esc` | Cancel a pending delete, close the picker, composer, then overlay |

In Completed, Enter, `t`, `p` and `s` do nothing; the rest still applies.

## Storage

Everything stays on this machine, under
`~/.local/state/omarchy/todo/tasks.json` (directory `0700`, file `0600`,
atomic writes behind an exclusive lock). Set `OMARCHY_TODO_DATA_DIR` to
override, which the CLI honours.

## Files

| File | Purpose |
|------|---------|
| `TodoBar.qml` | Bar icon: toggle / quick add, tooltip count, due dot |
| `TodoOverlay.qml` | The overlay: state, keyboard, store calls, composer |
| `TodoRail.qml`, `TodoTaskRow.qml`, `TodoDuePicker.qml` | The view rail, one list row, the date picker |
| `TodoTheme.qml` and the small `Todo*.qml` controls | Shared colours, text and buttons |
| `Service.qml` | Reminder poller; sends notifications |
| `TodoModel.js` | Pure date parsing / formatting (shared, unit-tested) |
| `bin/todo_store.py` | Task store + CLI (`list`, `add`, `update`, `complete`, `delete`, `poll`) |
| `test_todo_store.py` | Store + CLI unit tests (stdlib `unittest`) |
| `test_todo_model.mjs` | Date parsing / formatting tests (node `--test`) |

## CLI

```sh
python3 bin/todo_store.py list
# The title is read from the first line of stdin, never from argv.
echo "Pay bill" | python3 bin/todo_store.py add --due "2026-09-25T18:00" --reminder-minutes 60
python3 bin/todo_store.py complete <task-id>
python3 bin/todo_store.py delete <task-id>
```

All commands answer with a single JSON object; errors print
`{"ok": false, "error": "..."}` and exit non-zero.

## Tests

```bash
python3 test_todo_store.py
node test_todo_model.mjs
omarchy plugin validate .
```

## License

MIT, see [LICENSE](LICENSE).
