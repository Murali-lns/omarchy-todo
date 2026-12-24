// Unit tests for the Todo plugin's pure JS model, run from the plugin folder:
//   node test_todo_model.mjs
//
// TodoModel.js is also loaded by the Omarchy shell through QML's JS import,
// so these tests exercise exactly the code the plugin ships.

import assert from "node:assert/strict"
import { createRequire } from "node:module"
import { test } from "node:test"

const require = createRequire(import.meta.url)
const TodoModel = require("./TodoModel.js")

// Monday, 21 September 2026, 14:30 local time.
const NOW = new Date(2026, 8, 21, 14, 30)

function due(input) {
  return TodoModel.parseDue(input, NOW)
}

test("parseDue treats empty input as no due date", () => {
  assert.deepEqual(due(""), { ok: true, value: "" })
  assert.deepEqual(due("   "), { ok: true, value: "" })
})

test("parseDue accepts a bare time as today", () => {
  assert.deepEqual(due("18:30"), { ok: true, value: "2026-09-21T18:30" })
  assert.deepEqual(due("9:05"), { ok: true, value: "2026-09-21T09:05" })
  assert.deepEqual(due("  14:00  "), { ok: true, value: "2026-09-21T14:00" })
})

test("parseDue accepts today/tomorrow with an optional time", () => {
  assert.deepEqual(due("today"), { ok: true, value: "2026-09-21T09:00" })
  assert.deepEqual(due("today 20:00"), { ok: true, value: "2026-09-21T20:00" })
  assert.deepEqual(due("tomorrow"), { ok: true, value: "2026-09-22T09:00" })
  assert.deepEqual(due("tomorrow 14:00"), { ok: true, value: "2026-09-22T14:00" })
})

test("parseDue accepts absolute dates with an optional time", () => {
  assert.deepEqual(due("2026-10-01"), { ok: true, value: "2026-10-01T09:00" })
  assert.deepEqual(due("2026-10-01 08:15"), { ok: true, value: "2026-10-01T08:15" })
  assert.deepEqual(due("2026-10-01T08:15"), { ok: true, value: "2026-10-01T08:15" })
})

test("parseDue rejects what it cannot understand", () => {
  assert.equal(due("tomorrowish").ok, false)
  assert.equal(due("next week").ok, false)
  assert.equal(due("13:5").ok, false)
  assert.equal(due("25:00").ok, false)
  assert.equal(due("12:60").ok, false)
  assert.equal(due("2026-02-30").ok, false)
  assert.equal(due("2026-13-01").ok, false)
  assert.match(due("next week").error, /HH:MM/)
})

test("parseValue round-trips a store value", () => {
  assert.deepEqual(TodoModel.parseValue("2026-09-21T18:00"), {
    year: 2026, month: 9, day: 21, hours: 18, minutes: 0
  })
  assert.equal(TodoModel.parseValue("2026-09-31T18:00"), null)
  assert.equal(TodoModel.parseValue("junk"), null)
})

test("formatDue labels the day and flags past times", () => {
  assert.deepEqual(TodoModel.formatDue("2026-09-21T18:00", NOW), { label: "Today 18:00", tone: "today" })
  assert.deepEqual(TodoModel.formatDue("2026-09-21T09:00", NOW), { label: "Today 09:00", tone: "overdue" })
  assert.deepEqual(TodoModel.formatDue("2026-09-22T09:00", NOW), { label: "Tomorrow 09:00", tone: "upcoming" })
  assert.deepEqual(TodoModel.formatDue("2026-09-20T09:00", NOW), { label: "Yesterday 09:00", tone: "overdue" })
  assert.deepEqual(TodoModel.formatDue("2026-09-25T07:30", NOW), { label: "Fri 25 Sep 07:30", tone: "upcoming" })
  assert.deepEqual(TodoModel.formatDue("2027-01-02T10:00", NOW), { label: "Sat 2 Jan 2027 10:00", tone: "upcoming" })
  assert.deepEqual(TodoModel.formatDue("", NOW), { label: "", tone: "none" })
  assert.deepEqual(TodoModel.formatDue("junk", NOW), { label: "", tone: "none" })
})

test("formatLead describes the reminder", () => {
  assert.equal(TodoModel.formatLead(null), "No reminder")
  assert.equal(TodoModel.formatLead(""), "No reminder")
  assert.equal(TodoModel.formatLead(0), "Reminds at due time")
  assert.equal(TodoModel.formatLead(60), "Reminds 1h before")
  assert.equal(TodoModel.formatLead(90), "Reminds 90m before")
  assert.equal(TodoModel.formatLead(1440), "Reminds 1d before")
})

test("reminderFromUi maps chip values to store arguments", () => {
  assert.equal(TodoModel.reminderFromUi("none"), null)
  assert.equal(TodoModel.reminderFromUi(""), null)
  assert.equal(TodoModel.reminderFromUi("60"), 60)
  assert.equal(TodoModel.reminderFromUi(30), 30)
  assert.equal(TodoModel.reminderFromUi("banana"), null)
})

test("the preset list keeps a usable default", () => {
  const values = TodoModel.REMINDER_PRESETS.map((preset) => preset.value)
  assert.deepEqual(values, ["none", "5", "15", "30", "60", "180", "1440", "10080"])
  assert.ok(values.includes(TodoModel.DEFAULT_REMINDER))
})

test("calendarCells builds six Sunday-first weeks around the month", () => {
  const cells = TodoModel.calendarCells(2026, 9, NOW) // September 2026
  assert.equal(cells.length, 42)
  assert.equal(cells[0].key, "2026-08-30") // the Sunday on/before Sep 1
  assert.equal(cells[41].key, "2026-10-10")
  assert.equal(cells.filter((cell) => cell.inMonth).length, 30)
  const today = cells.find((cell) => cell.isToday)
  assert.equal(today.key, "2026-09-21")
  assert.equal(today.inMonth, true)
  assert.equal(cells[1].inMonth, false) // Aug 31
})

test("calendarCells handles leap years", () => {
  const cells = TodoModel.calendarCells(2028, 2, NOW) // February 2028
  assert.ok(cells.some((cell) => cell.key === "2028-02-29" && cell.inMonth))
  assert.equal(cells.filter((cell) => cell.inMonth).length, 29)
})

test("dueDraftFor writes a draft parseDue accepts back", () => {
  assert.equal(TodoModel.dueDraftFor(2026, 9, 21, 18, 0, NOW), "today 18:00")
  assert.equal(TodoModel.dueDraftFor(2026, 9, 22, 9, 5, NOW), "tomorrow 09:05")
  assert.equal(TodoModel.dueDraftFor(2026, 9, 25, 7, 30, NOW), "2026-09-25 07:30")
  assert.equal(TodoModel.dueDraftFor(2026, 9, 20, 8, 0, NOW), "2026-09-20 08:00")

  const drafts = [
    TodoModel.dueDraftFor(2026, 9, 21, 18, 0, NOW),
    TodoModel.dueDraftFor(2026, 9, 25, 7, 30, NOW)
  ]
  for (const draft of drafts) {
    const parsed = TodoModel.parseDue(draft, NOW)
    assert.equal(parsed.ok, true, `parseDue should accept "${draft}" `)
  }
})

test("draftDueForValue converts stored values to editable drafts", () => {
  assert.equal(TodoModel.draftDueForValue("", NOW), "")
  assert.equal(TodoModel.draftDueForValue(null, NOW), "")
  assert.equal(TodoModel.draftDueForValue("invalid", NOW), "")
  assert.equal(TodoModel.draftDueForValue("2026-09-21T18:00", NOW), "today 18:00")
  assert.equal(TodoModel.draftDueForValue("2026-09-22T09:05", NOW), "tomorrow 09:05")
  assert.equal(TodoModel.draftDueForValue("2026-09-25T07:30", NOW), "2026-09-25 07:30")
})

const SAMPLE = {
  overdue: { id: "1", title: "Old", due: "2026-09-20T09:00" },
  earlierToday: { id: "2", title: "Morning", due: "2026-09-21T09:00" },
  laterToday: { id: "3", title: "Evening", due: "2026-09-21T18:00" },
  tomorrow: { id: "4", title: "Tomorrow", due: "2026-09-22T09:00" },
  friday: { id: "5", title: "Friday", due: "2026-09-25T07:30" },
  undated: { id: "6", title: "Someday", due: "" }
}

function labels(rows) {
  return rows.map((row) => row.kind === "header" ? `#${row.label}` : row.task.title)
}

test("rowsForView keeps Today free of a redundant header", () => {
  const rows = TodoModel.rowsForView(
    [SAMPLE.laterToday],
    [],
    "today",
    NOW
  )
  assert.deepEqual(labels(rows), ["Evening"])
  assert.equal(TodoModel.taskCount(rows), 1)
})

test("rowsForView splits overdue days from earlier-today", () => {
  const rows = TodoModel.rowsForView(
    [SAMPLE.overdue, SAMPLE.earlierToday, SAMPLE.laterToday, SAMPLE.undated],
    [SAMPLE.tomorrow, SAMPLE.friday],
    "today",
    NOW
  )
  assert.deepEqual(labels(rows), ["#Overdue", "Old", "#Today", "Morning", "Evening"])
  assert.equal(rows[0].tone, "overdue")
  assert.equal(rows[2].tone, "today")
  assert.equal(TodoModel.dayOffset(SAMPLE.earlierToday.due, NOW), 0)
  assert.equal(TodoModel.formatDue(SAMPLE.earlierToday.due, NOW).tone, "overdue")
})

test("rowsForView groups Upcoming by day and Inbox by bucket", () => {
  const remaining = [SAMPLE.overdue, SAMPLE.laterToday, SAMPLE.undated]
  const upcoming = [SAMPLE.tomorrow, SAMPLE.friday]
  assert.deepEqual(labels(TodoModel.rowsForView(remaining, upcoming, "upcoming", NOW)), [
    "#Tomorrow", "Tomorrow", "#Fri 25 Sep", "Friday"
  ])
  assert.deepEqual(labels(TodoModel.rowsForView(remaining, upcoming, "inbox", NOW)), [
    "#Overdue", "Old", "#Today", "Evening", "#Upcoming", "Tomorrow", "Friday", "#No date", "Someday"
  ])
  assert.equal(TodoModel.viewTitle("inbox"), "Inbox")
  assert.equal(TodoModel.viewSubtitle("today"), "", "the rail shows the date")
  assert.equal(TodoModel.dayName(NOW) + " " + TodoModel.dateText(NOW), "Monday 21 September")
  assert.equal(TodoModel.emptyCopy("upcoming"), "Nothing scheduled ahead.")
  assert.equal(TodoModel.elsewhereCopy(0), "")
  assert.equal(TodoModel.elsewhereCopy(1), "1 open task in Inbox")
  assert.equal(TodoModel.elsewhereCopy(4), "4 open tasks in Inbox")
  assert.equal(TodoModel.preferredFilter([SAMPLE.laterToday], [], NOW), "today")
  assert.equal(TodoModel.preferredFilter([SAMPLE.undated], [], NOW), "inbox")
  assert.equal(TodoModel.preferredFilter([], [], NOW), "today")
  assert.equal(TodoModel.taskCount([]), 0)
})

test("completedRows groups a week-old task and keeps the side date", () => {
  const rows = TodoModel.completedRows([
    { id: "a", title: "Recent", completed_at: "2026-09-21T10:00:00+05:30" },
    { id: "b", title: "Yesterday", completed_at: "2026-09-20T09:00:00+05:30" },
    { id: "c", title: "Old", completed_at: "2026-09-14T08:00:00+05:30" },
    { id: "d", title: "Unknown", completed_at: "" }
  ], NOW)
  assert.deepEqual(labels(rows), ["#Today", "Recent", "#Yesterday", "Yesterday", "#Older than one week", "Old", "Unknown"])
  assert.equal(TodoModel.formatCompleted("2026-09-21T10:00:00+05:30", NOW).label, "Today 10:00")
  assert.equal(TodoModel.formatCompleted("2026-09-14T08:00:00+05:30", NOW).tone, "older")
  assert.equal(TodoModel.nextPriority(4), 3)
  assert.equal(TodoModel.nextPriority(1), 4)
  assert.equal(TodoModel.priorityOf({}), 4)
  assert.equal(TodoModel.viewTitle("completed"), "Completed")
})

// Display rows as the overlay renders them: a header, two tasks, a header, one task.
const KEY_ROWS = [
  { kind: "header", label: "Overdue", tone: "overdue" },
  { kind: "task", task: { id: "a" } },
  { kind: "header", label: "Today", tone: "today" },
  { kind: "task", task: { id: "b" } },
  { kind: "task", task: { id: "c" } }
]

test("listAction maps every keyboard binding and ignores the rest", () => {
  const expected = {
    j: "down", Down: "down", k: "up", Up: "up",
    Tab: "next-view", Backtab: "prev-view",
    1: "view:today", 2: "view:upcoming", 3: "view:inbox", 4: "view:completed",
    Space: "toggle", x: "toggle",
    Return: "edit", Enter: "edit", e: "edit",
    a: "add", n: "add",
    Delete: "delete", d: "delete",
    p: "priority", t: "due", D: "due", s: "snooze", "?": "help"
  }
  for (const [token, action] of Object.entries(expected)) {
    assert.equal(TodoModel.listAction(token), action, `token ${token}`)
  }
  assert.equal(TodoModel.listAction("D"), "due", "Shift+D is due, not delete")
  assert.equal(TodoModel.listAction("z"), "")
  assert.equal(TodoModel.listAction(""), "")
  assert.equal(TodoModel.listAction(undefined), "")
  assert.equal(TodoModel.listAction("toString"), "", "prototype keys must not leak in")
})

test("viewStep walks the views in order and wraps both ways", () => {
  assert.equal(TodoModel.viewStep("today", 1), "upcoming")
  assert.equal(TodoModel.viewStep("inbox", 1), "completed")
  assert.equal(TodoModel.viewStep("completed", 1), "today")
  assert.equal(TodoModel.viewStep("today", -1), "completed")
  assert.equal(TodoModel.viewStep("upcoming", -1), "today")
})

test("moveSelection steps between task rows and stops at the ends", () => {
  assert.equal(TodoModel.moveSelection(KEY_ROWS, 1, 1), 3, "skips the header below")
  assert.equal(TodoModel.moveSelection(KEY_ROWS, 3, 1), 4)
  assert.equal(TodoModel.moveSelection(KEY_ROWS, 4, 1), 4, "no wrap at the bottom")
  assert.equal(TodoModel.moveSelection(KEY_ROWS, 1, -1), 1, "no wrap at the top")
  assert.equal(TodoModel.moveSelection(KEY_ROWS, 3, -1), 1, "skips the header above")
})

test("moveSelection from a header or from nothing lands on the nearest task", () => {
  assert.equal(TodoModel.moveSelection(KEY_ROWS, 2, 1), 3)
  assert.equal(TodoModel.moveSelection(KEY_ROWS, 2, -1), 1)
  assert.equal(TodoModel.moveSelection(KEY_ROWS, -1, 1), 1)
  assert.equal(TodoModel.moveSelection(KEY_ROWS, -1, -1), 1)
  assert.equal(TodoModel.moveSelection(KEY_ROWS, 0, 1), 1)
  assert.equal(TodoModel.moveSelection(KEY_ROWS, NaN, 1), 1)
  assert.equal(TodoModel.moveSelection(KEY_ROWS, 3, 0), 3, "zero step keeps the cursor")
})

test("moveSelection and clampSelection report -1 when nothing is selectable", () => {
  assert.equal(TodoModel.moveSelection([], 0, 1), -1)
  assert.equal(TodoModel.moveSelection([{ kind: "header", label: "x" }], 0, 1), -1)
  assert.equal(TodoModel.clampSelection([], 0), -1)
})

test("clampSelection keeps the cursor on a task after the list shrinks", () => {
  assert.equal(TodoModel.clampSelection(KEY_ROWS, 9), 4, "past the end clamps to the last task")
  assert.equal(TodoModel.clampSelection(KEY_ROWS, 2), 3, "a header position moves forward")
  assert.equal(TodoModel.clampSelection(KEY_ROWS, -5), 1)
  assert.equal(TodoModel.clampSelection(KEY_ROWS, 3), 3, "a task position is kept")
})

test("resolveSelection follows the task id across a refresh", () => {
  assert.equal(TodoModel.indexOfTask(KEY_ROWS, "c"), 4)
  assert.equal(TodoModel.indexOfTask(KEY_ROWS, "missing"), -1)
  assert.equal(TodoModel.indexOfTask(KEY_ROWS, ""), -1)
  assert.equal(TodoModel.indexOfTask(KEY_ROWS, undefined), -1)
  // The task moved down a group: follow it, not the old index.
  assert.equal(TodoModel.resolveSelection(KEY_ROWS, "b", 9), 3)
  // The task left the view: fall back to the old index, clamped.
  assert.equal(TodoModel.resolveSelection(KEY_ROWS, "gone", 3), 3)
  assert.equal(TodoModel.resolveSelection(KEY_ROWS, "gone", 4), 4)
  assert.equal(TodoModel.resolveSelection([], "gone", 0), -1)
})

test("rowTask returns the task only for task rows", () => {
  assert.equal(TodoModel.rowTask(KEY_ROWS, 1).id, "a")
  assert.equal(TodoModel.rowTask(KEY_ROWS, 2), null, "header")
  assert.equal(TodoModel.rowTask(KEY_ROWS, -1), null)
  assert.equal(TodoModel.rowTask(KEY_ROWS, 99), null)
  assert.equal(TodoModel.rowTask(null, 0), null)
})

test("actionAllowed keeps Done read-only apart from toggle and delete", () => {
  assert.equal(TodoModel.actionAllowed("edit", "completed"), false)
  assert.equal(TodoModel.actionAllowed("due", "completed"), false)
  assert.equal(TodoModel.actionAllowed("priority", "completed"), false)
  assert.equal(TodoModel.actionAllowed("snooze", "completed"), false)
  assert.equal(TodoModel.actionAllowed("toggle", "completed"), true)
  assert.equal(TodoModel.actionAllowed("delete", "completed"), true)
  assert.equal(TodoModel.actionAllowed("edit", "today"), true)
  assert.equal(TodoModel.actionAllowed("priority", "inbox"), true)
})

test("keyHints lists the bindings for each view and the delete prompt names the task", () => {
  const open = TodoModel.keyHints("today").map((h) => h.k)
  for (const key of ["Space", "Enter", "a", "d", "p", "t", "Tab 1-4", "Esc"]) {
    assert.ok(open.includes(key), `open list hints ${key}`)
  }
  assert.ok(open.includes("s"), "the new push-to-tomorrow key is hinted")
  assert.ok(TodoModel.keyHints("today").some((h) => h.core), "some hints show without asking")
  const done = TodoModel.keyHints("completed").map((h) => h.k)
  assert.ok(done.includes("Space"))
  assert.equal(done.includes("Enter"), false, "Done offers no edit hint")
  assert.equal(done.includes("p"), false, "Done offers no priority hint")
  for (const hint of TodoModel.keyHints("inbox")) {
    assert.ok(hint.k && hint.t, "every chip has a key and a label")
  }
  assert.match(TodoModel.deleteArmedCopy("Milk"), /"Milk".*Press d/)
  assert.match(TodoModel.deleteArmedCopy("  "), /this task/)
})

// NOW is Monday, 21 September 2026, 14:30.
test("snoozeValue moves late, today's and undated tasks to tomorrow", () => {
  assert.equal(TodoModel.snoozeValue("2026-08-20T20:00", NOW), "2026-09-22T20:00")
  assert.equal(TodoModel.snoozeValue("2026-09-21T18:15", NOW), "2026-09-22T18:15")
  assert.equal(TodoModel.snoozeValue("", NOW), "2026-09-22T09:00")
})

test("snoozeValue adds a day to something already due later, across a month end", () => {
  assert.equal(TodoModel.snoozeValue("2026-09-22T09:00", NOW), "2026-09-23T09:00")
  assert.equal(TodoModel.snoozeValue("2026-09-30T09:00", NOW), "2026-10-01T09:00")
  assert.equal(TodoModel.snoozeLabel("2026-09-22T09:00", NOW), "+1 day")
  assert.equal(TodoModel.snoozeLabel("2026-08-20T20:00", NOW), "Tomorrow")
  assert.equal(TodoModel.snoozeLabel("", NOW), "Tomorrow")
})

test("rowDue drops the day the heading already gives and counts how late", () => {
  assert.deepEqual(TodoModel.rowDue("2026-09-21T18:00", "today", NOW), { label: "18:00", tone: "today" })
  assert.deepEqual(TodoModel.rowDue("2026-09-21T09:00", "today", NOW), { label: "09:00", tone: "overdue" })
  assert.equal(TodoModel.rowDue("2026-09-20T09:00", "today", NOW).label, "Yesterday 09:00")
  assert.equal(TodoModel.rowDue("2026-08-20T20:00", "today", NOW).label, "20 Aug, 32 days late")
  assert.equal(TodoModel.rowDue("2026-09-25T08:00", "upcoming", NOW).label, "08:00")
  assert.equal(TodoModel.rowDue("2026-09-25T08:00", "inbox", NOW).label, "Fri 25 Sep 08:00")
  assert.equal(TodoModel.rowDue("", "inbox", NOW).label, "")
})

test("lateCount counts only dues that have passed", () => {
  const tasks = [{ due: "2026-09-21T09:00" }, { due: "2026-09-21T18:00" }, { due: "" }, { due: "2026-09-01T09:00" }]
  assert.equal(TodoModel.lateCount(tasks, NOW), 2)
  assert.equal(TodoModel.lateCount(undefined, NOW), 0)
})

test("editing a dated task without a reminder does not switch one on", () => {
  assert.equal(TodoModel.reminderForEdit({ due: "2026-09-25T08:00", reminder_minutes: null }), "none")
  assert.equal(TodoModel.reminderForEdit({ due: "2026-09-25T08:00", reminder_minutes: 0 }), "0")
  assert.equal(TodoModel.reminderForEdit({ due: "2026-09-25T08:00", reminder_minutes: 15 }), "15")
  assert.equal(TodoModel.reminderForEdit({ due: "", reminder_minutes: null }), TodoModel.DEFAULT_REMINDER)
})
