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
    assert.equal(parsed.ok, true, `parseDue should accept "${draft}"`)
  }
})
