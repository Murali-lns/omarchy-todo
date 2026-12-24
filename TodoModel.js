// Pure date parsing and display formatting for the Todo plugin.
//
// Everything here is locale-free and takes `now` explicitly so it can be
// unit tested under node (test/test_todo_model.mjs) and shared by both the
// overlay and the reminder service.

// The reminder lead-time chips, in minutes; "none" disables the reminder.
var REMINDER_PRESETS = [
  { value: "none", label: "None" },
  { value: "5", label: "5m" },
  { value: "15", label: "15m" },
  { value: "30", label: "30m" },
  { value: "60", label: "1h" },
  { value: "180", label: "3h" },
  { value: "1440", label: "1d" },
  { value: "10080", label: "1w" }
]

// What a task with a due date starts with until the user picks otherwise.
var DEFAULT_REMINDER = "60"

var WEEKDAYS_SHORT = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
var WEEKDAYS_LONG = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]
var WEEKDAY_INITIALS = ["Su", "Mo", "Tu", "We", "Th", "Fr", "Sa"]
var MONTHS_SHORT = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
var MONTHS_LONG = [
  "January", "February", "March", "April", "May", "June",
  "July", "August", "September", "October", "November", "December"
]

function pad2(value) {
  return (value < 10 ? "0" : "") + value
}

function dateKey(year, month, day) {
  return year + "-" + pad2(month) + "-" + pad2(day)
}

// 42 cells (6 weeks) for the picker grid, Sunday-first, starting on the
// Sunday on or before the 1st so the month's shape never shifts.
function calendarCells(year, month, now) {
  var current = now || new Date()
  var todayKey = dateKey(current.getFullYear(), current.getMonth() + 1, current.getDate())
  var lead = new Date(year, month - 1, 1)
  lead.setDate(1 - lead.getDay())

  var cells = []
  for (var i = 0; i < 42; i++) {
    var d = new Date(lead.getFullYear(), lead.getMonth(), lead.getDate() + i)
    var cellMonth = d.getMonth() + 1
    var key = dateKey(d.getFullYear(), cellMonth, d.getDate())
    cells.push({
      key: key,
      year: d.getFullYear(),
      month: cellMonth,
      day: d.getDate(),
      inMonth: cellMonth === month && d.getFullYear() === year,
      isToday: key === todayKey
    })
  }
  return cells
}

// The picker's chosen date+time -> what the Due field shows. Today and
// tomorrow get their names so the field stays readable; anything else stays
// absolute. Every form is accepted back by parseDue.
function dueDraftFor(year, month, day, hours, minutes, now) {
  var current = now || new Date()
  var target = new Date(year, month - 1, day)
  var today = new Date(current.getFullYear(), current.getMonth(), current.getDate())
  var diff = Math.round((target.getTime() - today.getTime()) / 86400000)
  var time = pad2(hours) + ":" + pad2(minutes)
  if (diff === 0) return "today " + time
  if (diff === 1) return "tomorrow " + time
  return dateKey(year, month, day) + " " + time
}

function draftDueForValue(value, now) {
  var parts = parseValue(value)
  if (!parts) return ""
  return dueDraftFor(parts.year, parts.month, parts.day, parts.hours, parts.minutes, now)
}

function timeFromParts(hoursText, minutesText) {
  var hours = Number(hoursText)
  var minutes = Number(minutesText)
  if (!isFinite(hours) || !isFinite(minutes)) return null
  if (hours < 0 || hours > 23 || minutes < 0 || minutes > 59) return null
  return { hours: hours, minutes: minutes }
}

function dateExists(parts) {
  if (parts.month < 1 || parts.month > 12 || parts.day < 1 || parts.day > 31) return false
  var probe = new Date(parts.year, parts.month - 1, parts.day)
  return probe.getFullYear() === parts.year && probe.getMonth() + 1 === parts.month && probe.getDate() === parts.day
}

// "YYYY-MM-DDTHH:MM" -> { year, month, day, hours, minutes } or null. Parsed by
// hand so a value can never be reinterpreted through UTC by the Date parser.
function parseValue(value) {
  var match = String(value || "").match(/^([0-9]{4})-([0-9]{2})-([0-9]{2})T([0-9]{2}):([0-9]{2})$/)
  if (!match) return null
  var parts = {
    year: Number(match[1]), month: Number(match[2]), day: Number(match[3]),
    hours: Number(match[4]), minutes: Number(match[5])
  }
  if (!dateExists(parts)) return null
  if (parts.hours > 23 || parts.minutes > 59) return null
  return parts
}

// What the user typed in the Due field -> the store's canonical value.
// Accepts "" (no due), "HH:MM", "today [HH:MM]", "tomorrow [HH:MM]",
// "YYYY-MM-DD" and "YYYY-MM-DD [HH:MM|T HH:MM]"; a bare date or day word
// means 09:00 local.
function parseDue(input, now) {
  var text = String(input === undefined || input === null ? "" : input).trim().replace(/\s+/g, " ")
  if (text === "") return { ok: true, value: "" }

  var current = now || new Date()
  var day = null
  var time = null
  var match = text.match(/^([0-9]{1,2}):([0-9]{2})$/)

  if (match) {
    day = { year: current.getFullYear(), month: current.getMonth() + 1, day: current.getDate() }
    time = timeFromParts(match[1], match[2])
    if (!time) return { ok: false, error: "That time does not exist (use 00:00-23:59)" }
  }

  if (!time) {
    match = text.match(/^(today|tomorrow)(?: ([0-9]{1,2}):([0-9]{2}))?$/)
    if (match) {
      var base = new Date(current.getFullYear(), current.getMonth(), current.getDate())
      if (match[1] === "tomorrow") base.setDate(base.getDate() + 1)
      day = { year: base.getFullYear(), month: base.getMonth() + 1, day: base.getDate() }
      if (match[2] !== undefined) {
        time = timeFromParts(match[2], match[3])
        if (!time) return { ok: false, error: "That time does not exist (use 00:00-23:59)" }
      } else {
        time = { hours: 9, minutes: 0 }
      }
    }
  }

  if (!time) {
    match = text.match(/^([0-9]{4})-([0-9]{2})-([0-9]{2})(?:[T ]([0-9]{1,2}):([0-9]{2}))?$/)
    if (match) {
      day = { year: Number(match[1]), month: Number(match[2]), day: Number(match[3]) }
      if (!dateExists(day)) return { ok: false, error: "That date does not exist" }
      if (match[4] !== undefined) {
        time = timeFromParts(match[4], match[5])
        if (!time) return { ok: false, error: "That time does not exist (use 00:00-23:59)" }
      } else {
        time = { hours: 9, minutes: 0 }
      }
    }
  }

  if (!day || !time) return { ok: false, error: "Use HH:MM, today, tomorrow, or YYYY-MM-DD HH:MM" }
  return { ok: true, value: day.year + "-" + pad2(day.month) + "-" + pad2(day.day) + "T" + pad2(time.hours) + ":" + pad2(time.minutes) }
}

// The store value -> the row label ("Today 18:00", "Mon 22 Sep 09:00") and a
// tone for colouring. `tone` is time-based; the label is day-based, so an
// earlier-today due reads "Today 09:00" in the overdue colour, which is the
// honest combination.
function formatDue(value, now) {
  var parts = parseValue(value)
  if (!parts) return { label: "", tone: "none" }
  var current = now || new Date()
  var due = new Date(parts.year, parts.month - 1, parts.day, parts.hours, parts.minutes)
  var tone = due.getTime() < current.getTime() ? "overdue" : (sameDay(due, current) ? "today" : "upcoming")
  return { label: dayLabel(parts, current) + " " + pad2(parts.hours) + ":" + pad2(parts.minutes), tone: tone }
}

// The due text beside a row. The list is already grouped by day, so today's and
// Upcoming's rows need only the time, and an old due says how late it is.
function rowDue(value, view, now) {
  var info = formatDue(value, now)
  var parts = parseValue(value)
  if (!parts) return info
  var offset = dayOffset(value, now)
  if (view === "upcoming" || offset === 0) info.label = pad2(parts.hours) + ":" + pad2(parts.minutes)
  else if (offset <= -2) info.label = parts.day + " " + MONTHS_SHORT[parts.month - 1] + ", " + (-offset) + " days late"
  return info
}

// "Push it on": tomorrow at the same time of day (09:00 when undated), or one
// more day for something already due later than that.
function snoozeValue(value, now) {
  var current = now || new Date()
  var parts = parseValue(value)
  var offset = parts ? Math.max(0, dayOffset(value, current)) : 0
  var day = new Date(current.getFullYear(), current.getMonth(), current.getDate() + offset + 1)
  return dateKey(day.getFullYear(), day.getMonth() + 1, day.getDate())
    + "T" + pad2(parts ? parts.hours : 9) + ":" + pad2(parts ? parts.minutes : 0)
}

function snoozeLabel(value, now) {
  var offset = dayOffset(value, now)
  return offset !== null && offset >= 1 ? "+1 day" : "Tomorrow"
}

function lateCount(tasks, now) {
  return (tasks || []).filter(function(task) { return formatDue(task && task.due, now).tone === "overdue" }).length
}

function dayName(now) { return WEEKDAYS_LONG[now.getDay()] }
function dateText(now) { return now.getDate() + " " + MONTHS_LONG[now.getMonth()] }

function sameDay(left, right) {
  return left.getFullYear() === right.getFullYear()
    && left.getMonth() === right.getMonth()
    && left.getDate() === right.getDate()
}

function dayLabel(parts, current) {
  var dueDay = new Date(parts.year, parts.month - 1, parts.day)
  var today = new Date(current.getFullYear(), current.getMonth(), current.getDate())
  var diff = Math.round((dueDay.getTime() - today.getTime()) / 86400000)
  if (diff === 0) return "Today"
  if (diff === 1) return "Tomorrow"
  if (diff === -1) return "Yesterday"
  var text = WEEKDAYS_SHORT[dueDay.getDay()] + " " + dueDay.getDate() + " " + MONTHS_SHORT[dueDay.getMonth()]
  if (dueDay.getFullYear() !== today.getFullYear()) text += " " + dueDay.getFullYear()
  return text
}

// Reminder minutes -> short lead label ("1h", "30m", "1d").
function leadLabel(minutes) {
  var m = Number(minutes)
  if (!isFinite(m) || m <= 0) return ""
  if (m % 1440 === 0) return (m / 1440) + "d"
  if (m % 60 === 0) return (m / 60) + "h"
  return m + "m"
}

// Reminder minutes -> sentence for the row and the notification.
function formatLead(minutes) {
  if (minutes === null || minutes === undefined || minutes === "") return "No reminder"
  var m = Number(minutes)
  if (!isFinite(m) || m < 0) return "No reminder"
  if (m === 0) return "Reminds at due time"
  return "Reminds " + leadLabel(m) + " before"
}

// ButtonGroup value ("60", "none") -> store argument (60, null).
function reminderFromUi(value) {
  var text = String(value === undefined || value === null ? "" : value)
  if (text === "" || text === "none") return null
  var m = Number(text)
  if (!isFinite(m) || m < 0) return null
  return Math.round(m)
}

// The chip an edit starts on. A dated task without a reminder was saved that
// way on purpose, so saving another change must not switch one on; an undated
// task gets the usual default, ready for when a date is typed.
function reminderForEdit(task) {
  var minutes = task ? task.reminder_minutes : null
  if (minutes !== null && minutes !== undefined && String(minutes) !== "") return String(minutes)
  return task && task.due ? "none" : DEFAULT_REMINDER
}

// The three surfaces the overlay offers. Inbox is every open task; this
// plugin has no projects, so Inbox is the whole list, not a project bucket.
var VIEWS = [
  { value: "today", label: "Today" },
  { value: "upcoming", label: "Upcoming" },
  { value: "inbox", label: "Inbox" },
  { value: "completed", label: "Completed" }
]

var PRIORITIES = [
  { value: "1", label: "P1" },
  { value: "2", label: "P2" },
  { value: "3", label: "P3" },
  { value: "4", label: "P4" }
]
var DEFAULT_PRIORITY = "4"

function viewTitle(view) {
  if (view === "upcoming") return "Upcoming"
  if (view === "inbox") return "Inbox"
  if (view === "completed") return "Completed"
  return "Today"
}

function viewSubtitle(view) {
  if (view === "upcoming") return "After today"
  if (view === "inbox") return "Everything still open"
  if (view === "completed") return "Tick a circle to restore"
  // The rail already says what day it is.
  return ""
}

function emptyCopy(view) {
  if (view === "upcoming") return "Nothing scheduled ahead."
  if (view === "inbox") return "Inbox zero."
  if (view === "completed") return "Nothing completed yet."
  return "Nothing due today."
}

function elsewhereCopy(count) {
  var n = Number(count)
  if (!isFinite(n) || n <= 0) return ""
  if (n === 1) return "1 open task in Inbox"
  return n + " open tasks in Inbox"
}

// Today when something is due or overdue; otherwise Inbox so undated work
// is not hidden behind an empty Today. An explicit pill click wins.
function preferredFilter(remaining, upcoming, now) {
  if (taskCount(rowsForView(remaining, upcoming, "today", now)) > 0) return "today"
  if ((remaining || []).length + (upcoming || []).length > 0) return "inbox"
  return "today"
}

// Whole days from today to the due date. Null means no due date. Time of day
// does not move a task between Overdue and Today: an earlier-today due stays
// in Today and keeps the overdue chip colour from formatDue.
function dayOffset(value, now) {
  var parts = parseValue(value)
  if (!parts) return null
  var current = now || new Date()
  var dueDay = new Date(parts.year, parts.month - 1, parts.day)
  var today = new Date(current.getFullYear(), current.getMonth(), current.getDate())
  return Math.round((dueDay.getTime() - today.getTime()) / 86400000)
}

function bucketOf(task, now) {
  var offset = dayOffset(task && task.due, now)
  if (offset === null) return "none"
  if (offset < 0) return "overdue"
  if (offset === 0) return "today"
  return "upcoming"
}

function dayHeading(task, now) {
  var parts = parseValue(task && task.due)
  if (!parts) return "No date"
  return dayLabel(parts, now || new Date())
}

function pushGroup(rows, label, tasks, tone) {
  var ordered = sortByPriority(tasks)
  if (!ordered.length) return
  rows.push({ kind: "header", label: label, tone: tone || "none" })
  for (var i = 0; i < ordered.length; i++) rows.push({ kind: "task", task: ordered[i] })
}

function pushTasks(rows, tasks) {
  var ordered = sortByPriority(tasks)
  for (var i = 0; i < ordered.length; i++) rows.push({ kind: "task", task: ordered[i] })
}

function splitBuckets(tasks, now) {
  var buckets = { overdue: [], today: [], upcoming: [], none: [] }
  var list = tasks || []
  for (var i = 0; i < list.length; i++) buckets[bucketOf(list[i], now)].push(list[i])
  return buckets
}

// Display rows for one view. `remaining` / `upcoming` are the store snapshot
// arrays; order inside a bucket is preserved. Today omits a redundant header
// when every visible task is already today.
function rowsForView(remaining, upcoming, view, now) {
  var current = now || new Date()
  var name = view === "upcoming" || view === "inbox" ? view : "today"
  var rows = []

  if (name === "upcoming") {
    var later = upcoming || []
    var batch = []
    var last = ""
    for (var i = 0; i < later.length; i++) {
      var heading = dayHeading(later[i], current)
      if (last !== "" && heading !== last) {
        pushGroup(rows, last, batch, "upcoming")
        batch = []
      }
      last = heading
      batch.push(later[i])
    }
    if (last !== "") pushGroup(rows, last, batch, "upcoming")
    return rows
  }

  var buckets = splitBuckets([].concat(remaining || [], upcoming || []), current)
  if (name === "today") {
    if (buckets.overdue.length && buckets.today.length) {
      pushGroup(rows, "Overdue", buckets.overdue, "overdue")
      pushGroup(rows, "Today", buckets.today, "today")
    } else if (buckets.overdue.length) {
      pushGroup(rows, "Overdue", buckets.overdue, "overdue")
    } else {
      pushTasks(rows, buckets.today)
    }
    return rows
  }

  pushGroup(rows, "Overdue", buckets.overdue, "overdue")
  pushGroup(rows, "Today", buckets.today, "today")
  pushGroup(rows, "Upcoming", buckets.upcoming, "upcoming")
  pushGroup(rows, "No date", buckets.none, "none")
  return rows
}

function taskCount(rows) {
  var n = 0
  var list = rows || []
  for (var i = 0; i < list.length; i++) {
    if (list[i] && list[i].kind === "task") n += 1
  }
  return n
}

function priorityOf(task) {
  var n = Number(task && task.priority)
  if (n === 1 || n === 2 || n === 3) return n
  return 4
}

function nextPriority(current) {
  var n = priorityOf({ priority: current })
  if (n === 4) return 3
  if (n === 3) return 2
  if (n === 2) return 1
  return 4
}

function sortByPriority(tasks) {
  var copy = []
  var list = tasks || []
  for (var i = 0; i < list.length; i++) copy.push({ task: list[i], index: i })
  copy.sort(function(a, b) {
    var diff = priorityOf(a.task) - priorityOf(b.task)
    return diff !== 0 ? diff : a.index - b.index
  })
  var out = []
  for (var j = 0; j < copy.length; j++) out.push(copy[j].task)
  return out
}

function parseStamp(value) {
  var match = String(value || "").match(/^([0-9]{4})-([0-9]{2})-([0-9]{2})T([0-9]{2}):([0-9]{2})/)
  if (!match) return null
  return {
    year: Number(match[1]), month: Number(match[2]), day: Number(match[3]),
    hours: Number(match[4]), minutes: Number(match[5])
  }
}

function stampOffset(value, now) {
  var parts = parseStamp(value)
  if (!parts) return null
  var current = now || new Date()
  var day = new Date(parts.year, parts.month - 1, parts.day)
  var today = new Date(current.getFullYear(), current.getMonth(), current.getDate())
  return Math.round((day.getTime() - today.getTime()) / 86400000)
}

function formatCompleted(value, now) {
  var parts = parseStamp(value)
  if (!parts) return { label: "", tone: "none" }
  var current = now || new Date()
  var offset = stampOffset(value, current)
  return {
    label: dayLabel(parts, current) + " " + pad2(parts.hours) + ":" + pad2(parts.minutes),
    tone: offset !== null && offset <= -7 ? "older" : "recent"
  }
}

// Recent completions keep a day heading and a side date. Anything completed
// seven or more days ago, or with no completion time, sits under one group.
function completedRows(tasks, now) {
  var current = now || new Date()
  var list = (tasks || []).slice()
  list.sort(function(a, b) {
    var left = String((b && b.completed_at) || "")
    var right = String((a && a.completed_at) || "")
    if (left === right) return 0
    return left < right ? -1 : 1
  })
  var recent = []
  var older = []
  for (var i = 0; i < list.length; i++) {
    var offset = stampOffset(list[i] && list[i].completed_at, current)
    if (offset === null || offset <= -7) older.push(list[i])
    else recent.push(list[i])
  }
  var rows = []
  var last = ""
  for (var j = 0; j < recent.length; j++) {
    var parts = parseStamp(recent[j].completed_at)
    var heading = parts ? dayLabel(parts, current) : "Completed"
    if (heading !== last) {
      rows.push({ kind: "header", label: heading, tone: heading === "Today" ? "today" : "recent" })
      last = heading
    }
    rows.push({ kind: "task", task: recent[j] })
  }
  if (older.length) {
    rows.push({ kind: "header", label: "Older than one week", tone: "older" })
    for (var k = 0; k < older.length; k++) rows.push({ kind: "task", task: older[k] })
  }
  return rows
}

// ---- Keyboard -----------------------------------------------------------
//
// The overlay turns Qt key codes into these tokens (Qt constants do not exist
// under node), so the bindings stay plain data. Printable keys match by
// character so Shift+D (due date) never fires the d (delete) binding.
var LIST_ACTIONS = {
  Up: "up", k: "up",
  Down: "down", j: "down",
  Tab: "next-view", Backtab: "prev-view",
  "1": "view:today", "2": "view:upcoming", "3": "view:inbox", "4": "view:completed",
  Space: "toggle", x: "toggle",
  Return: "edit", Enter: "edit", e: "edit",
  a: "add", n: "add",
  Delete: "delete", d: "delete",
  p: "priority",
  t: "due", D: "due",
  s: "snooze",
  "?": "help"
}

function listAction(token) {
  var key = String(token === undefined || token === null ? "" : token)
  return Object.prototype.hasOwnProperty.call(LIST_ACTIONS, key) ? LIST_ACTIONS[key] : ""
}

function viewIndex(view) {
  for (var i = 0; i < VIEWS.length; i++) {
    if (VIEWS[i].value === view) return i
  }
  return 0
}

// Tab walks the view pills in order and wraps at both ends.
function viewStep(view, delta) {
  var n = VIEWS.length
  var step = Number(delta) < 0 ? -1 : 1
  return VIEWS[(((viewIndex(view) + step) % n) + n) % n].value
}

// The cursor indexes the display rows, headers included, so these helpers
// must see the same array the list renders.
function taskRowIndexes(rows) {
  var out = []
  var list = rows || []
  for (var i = 0; i < list.length; i++) {
    if (list[i] && list[i].kind === "task") out.push(i)
  }
  return out
}

function rowTask(rows, index) {
  var row = (rows || [])[index]
  return row && row.kind === "task" ? row.task : null
}

// Ids survive a refresh; the index is only the fallback when the task has
// left the view (completed, deleted, moved to another day).
function indexOfTask(rows, taskId) {
  var id = String(taskId === undefined || taskId === null ? "" : taskId)
  if (id === "") return -1
  var tasks = taskRowIndexes(rows)
  for (var i = 0; i < tasks.length; i++) {
    var task = rowTask(rows, tasks[i])
    if (task && String(task.id) === id) return tasks[i]
  }
  return -1
}

// The first task row at or after `index`, else the last one before it, so a
// cursor left behind by a removed row lands on its neighbour. -1 when there
// is nothing to select.
function clampSelection(rows, index) {
  var tasks = taskRowIndexes(rows)
  if (!tasks.length) return -1
  var at = Number(index)
  if (!isFinite(at)) at = 0
  for (var i = 0; i < tasks.length; i++) {
    if (tasks[i] >= at) return tasks[i]
  }
  return tasks[tasks.length - 1]
}

function resolveSelection(rows, taskId, index) {
  var found = indexOfTask(rows, taskId)
  return found >= 0 ? found : clampSelection(rows, index)
}

// One task row up or down. Stops at the ends rather than wrapping. From a
// header (or no selection) the step lands on the nearest task that way.
function moveSelection(rows, index, delta) {
  var tasks = taskRowIndexes(rows)
  if (!tasks.length) return -1
  var at = Number(index)
  if (!isFinite(at)) at = -1
  var step = Number(delta) > 0 ? 1 : (Number(delta) < 0 ? -1 : 0)
  var pos = tasks.indexOf(at)
  if (pos >= 0) return tasks[Math.max(0, Math.min(tasks.length - 1, pos + step))]
  if (step === 0) return clampSelection(rows, at)
  if (step > 0) {
    for (var i = 0; i < tasks.length; i++) {
      if (tasks[i] > at) return tasks[i]
    }
    return tasks[tasks.length - 1]
  }
  for (var j = tasks.length - 1; j >= 0; j--) {
    if (tasks[j] < at) return tasks[j]
  }
  return tasks[0]
}

// The Done view lists finished work: it can restore, delete and move, but
// editing a finished task is not offered (the mouse path does not offer it).
function actionAllowed(action, view) {
  if (view !== "completed") return true
  return action !== "edit" && action !== "due" && action !== "priority" && action !== "snooze"
}

// Footer chips. Kept next to the bindings so the hint line cannot drift. The
// `core` ones always show; the rest unfold with "?".
function keyHints(view) {
  if (view === "completed") {
    return [
      { k: "\u2191\u2193", t: "move" },
      { k: "Space", t: "restore", core: true },
      { k: "d", t: "delete", core: true },
      { k: "Tab 1-4", t: "view" },
      { k: "Esc", t: "close" }
    ]
  }
  return [
    { k: "\u2191\u2193", t: "move" },
    { k: "a", t: "add", core: true },
    { k: "Space", t: "done", core: true },
    { k: "Enter", t: "edit", core: true },
    { k: "s", t: "tomorrow", core: true },
    { k: "d", t: "delete" },
    { k: "p", t: "priority" },
    { k: "t", t: "due" },
    { k: "Tab 1-4", t: "view" },
    { k: "Esc", t: "close" }
  ]
}

function deleteArmedCopy(title) {
  var name = String(title || "").trim()
  var subject = name === "" ? "this task" : "\"" + name + "\""
  return "Delete " + subject + "? Press d or Delete again. Esc cancels."
}

if (typeof module !== "undefined" && module.exports) {
  module.exports = {
    LIST_ACTIONS: LIST_ACTIONS,
    listAction: listAction,
    viewStep: viewStep,
    taskRowIndexes: taskRowIndexes,
    rowTask: rowTask,
    indexOfTask: indexOfTask,
    clampSelection: clampSelection,
    resolveSelection: resolveSelection,
    moveSelection: moveSelection,
    actionAllowed: actionAllowed,
    keyHints: keyHints,
    deleteArmedCopy: deleteArmedCopy,
    REMINDER_PRESETS: REMINDER_PRESETS,
    DEFAULT_REMINDER: DEFAULT_REMINDER,
    WEEKDAY_INITIALS: WEEKDAY_INITIALS,
    MONTHS_LONG: MONTHS_LONG,
    pad2: pad2,
    dateKey: dateKey,
    calendarCells: calendarCells,
    dueDraftFor: dueDraftFor,
    draftDueForValue: draftDueForValue,
    parseDue: parseDue,
    parseValue: parseValue,
    formatDue: formatDue,
    rowDue: rowDue,
    snoozeValue: snoozeValue,
    snoozeLabel: snoozeLabel,
    lateCount: lateCount,
    dayName: dayName,
    dateText: dateText,
    leadLabel: leadLabel,
    formatLead: formatLead,
    reminderFromUi: reminderFromUi,
    reminderForEdit: reminderForEdit,
    VIEWS: VIEWS,
    viewTitle: viewTitle,
    viewSubtitle: viewSubtitle,
    emptyCopy: emptyCopy,
    elsewhereCopy: elsewhereCopy,
    preferredFilter: preferredFilter,
    dayOffset: dayOffset,
    rowsForView: rowsForView,
    taskCount: taskCount,
    PRIORITIES: PRIORITIES,
    DEFAULT_PRIORITY: DEFAULT_PRIORITY,
    priorityOf: priorityOf,
    nextPriority: nextPriority,
    formatCompleted: formatCompleted,
    completedRows: completedRows
  }
}
