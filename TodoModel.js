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

if (typeof module !== "undefined" && module.exports) {
  module.exports = {
    REMINDER_PRESETS: REMINDER_PRESETS,
    DEFAULT_REMINDER: DEFAULT_REMINDER,
    WEEKDAY_INITIALS: WEEKDAY_INITIALS,
    MONTHS_LONG: MONTHS_LONG,
    pad2: pad2,
    dateKey: dateKey,
    calendarCells: calendarCells,
    dueDraftFor: dueDraftFor,
    parseDue: parseDue,
    parseValue: parseValue,
    formatDue: formatDue,
    leadLabel: leadLabel,
    formatLead: formatLead,
    reminderFromUi: reminderFromUi
  }
}
