import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import QtQuick
import qs.Commons
import qs.Ui
import "TodoModel.js" as TodoModel

// Todoist-style task surface for the Omarchy shell.
//
// One card, not two screens: a large view title, Today / Upcoming / Inbox,
// an inline "+ Add task" composer, and rows with a hover check and a due chip.
// Right-click on the bar icon still opens straight into the composer.
//
// Shape contract for `omarchy-shell shell summon/hide/toggle <id>`:
//   open(payloadJson)  shows the overlay. {"view":"add"} opens the composer.
//   close()            hides it (the shell's hide path calls this)
//   dismiss()          hides through the shell so its open state stays in sync
//   opened             the shell's isPluginOpen() reads this
//
// Tasks live in a private local store (bin/todo_store.py); nothing leaves
// this machine. Inbox means every open task; there are no projects.
Item {
  id: root

  // Fixed trusted root, never taken from the environment.
  property string omarchyPath: "/usr/share/omarchy"
  property var shell: null
  property var manifest: null
  property var service: null

  readonly property string pluginId: (root.manifest && root.manifest.id) || "io.github.murali-lns.todo"
  readonly property string python: "/usr/bin/python3"
  // Helpers start with only what they read: HOME and the two store-location
  // overrides. Nothing else from the shell environment reaches Python.
  readonly property var childEnv: {
    var env = { HOME: String(Quickshell.env("HOME") || "") }
    var keys = ["XDG_STATE_HOME", "OMARCHY_TODO_DATA_DIR"]
    for (var i = 0; i < keys.length; i++) {
      var value = Quickshell.env(keys[i])
      if (value) env[keys[i]] = String(value)
    }
    return env
  }
  // A store call is a few milliseconds; past this it is stuck, not slow.
  readonly property int helperDeadlineMs: 10000
  readonly property string storeScript: Qt.resolvedUrl("bin/todo_store.py").toString().replace(/^file:\/\//, "")

  property bool opened: false
  property string filter: "today"       // "today" | "upcoming" | "inbox" | "completed"
  property bool composerOpen: false
  property string editingTaskId: ""
  readonly property bool isEditing: root.editingTaskId !== ""
  property bool autoFilter: true
  property string errorText: ""
  property string reminder: TodoModel.DEFAULT_REMINDER
  property string priority: TodoModel.DEFAULT_PRIORITY
  property var snapshot: ({ count: 0, remaining: [], upcoming: [], completed: [] })
  property var now: new Date()

  readonly property var rows: root.filter === "completed"
    ? TodoModel.completedRows(root.snapshot.completed, root.now)
    : TodoModel.rowsForView(root.snapshot.remaining, root.snapshot.upcoming, root.filter, root.now)
  readonly property int viewCount: TodoModel.taskCount(root.rows)
  readonly property string viewTitle: TodoModel.viewTitle(root.filter)
  readonly property string viewSubtitle: TodoModel.viewSubtitle(root.filter, root.now)
  readonly property string emptyCopy: TodoModel.emptyCopy(root.filter)

  // ---- Keyboard cursor. The id follows a task across refreshes; the index is
  //      only the fallback for when that task has left the view.
  property string selectedId: ""
  property int selectedIndex: -1
  property string armedDeleteId: ""
  readonly property var selectedTask: TodoModel.rowTask(root.rows, root.selectedIndex)
  readonly property var armedTask: TodoModel.rowTask(root.rows, TodoModel.indexOfTask(root.rows, root.armedDeleteId))
  readonly property string armedTitle: root.armedTask ? String(root.armedTask.title || "") : ""
  onRowsChanged: root.syncSelection()
  onSelectedIndexChanged: Qt.callLater(function() { root.scrollSelectionIntoView() })
  readonly property int slideDeleteWidth: Style.space(96)

  // ---- Date/time picker (opens from the Due field's calendar button).
  property bool pickerOpen: false
  readonly property int pickerCellSize: Style.space(30)
  readonly property int pickerGap: Style.space(4)
  property int pickerViewYear: new Date().getFullYear()
  property int pickerViewMonth: new Date().getMonth() + 1
  property int pickerYear: new Date().getFullYear()
  property int pickerMonth: new Date().getMonth() + 1
  property int pickerDay: new Date().getDate()
  property int pickerHour: 9
  property int pickerMinute: 0
  readonly property var pickerCells: TodoModel.calendarCells(root.pickerViewYear, root.pickerViewMonth, root.now)

  // ---- Menu surface tokens: whatever the theme styles the menu with, this
  //      overlay follows (same composition as the reminders flow).
  property color background: Color.menu.background
  property color foreground: Color.menu.text
  property color border: Color.menu.border
  property var borderSpec: Border.surfaceSpec("menu", "border", border, Math.max(1, Style.space(2)))
  property color scrim: Color.menu.scrim
  readonly property color muted: Qt.darker(foreground, 1.6)
  readonly property color danger: Color.urgent
  readonly property int cornerRadius: Style.cornerRadius
  property string fontFamily: Style.font.menuFamily
  property int contentMargin: Style.spacing.panelPadding
  property int gap: Style.spacing.md
  readonly property int cardWidth: Math.min(Style.space(560), panel.width - Style.gapsOut * 2)
  readonly property int listMaxHeight: root.composerOpen ? Style.space(200) : Style.space(440)
  readonly property int cardHeight: Math.min(listColumn.implicitHeight + card.contentTopInset + card.contentBottomInset, panel.height - Style.gapsOut * 2)

  // ---- Display-only tokens and derived counts (no store logic here).
  readonly property color accent: Color.accent
  readonly property color hairline: Util.alpha(root.foreground, 0.08)
  readonly property color surface: Util.alpha(root.foreground, 0.035)
  readonly property color surfaceHot: Util.alpha(root.foreground, 0.07)
  readonly property int innerRadius: root.cornerRadius > 0 ? Math.round(root.cornerRadius * 0.6) : 0
  readonly property int softRadius: Math.max(root.innerRadius, Style.space(3))
  readonly property color viewInk: root.filter === "completed" ? Qt.tint(root.muted, Util.alpha(root.accent, 0.5)) : root.accent
  readonly property string viewGlyph: root.filter === "upcoming" ? "\uf073"
    : (root.filter === "inbox" ? "\uf01c" : (root.filter === "completed" ? "\uf058" : "\uf274"))
  readonly property int todayOpen: TodoModel.taskCount(TodoModel.rowsForView(root.snapshot.remaining, root.snapshot.upcoming, "today", root.now))
  readonly property int upcomingOpen: TodoModel.taskCount(TodoModel.rowsForView(root.snapshot.remaining, root.snapshot.upcoming, "upcoming", root.now))
  readonly property int inboxOpen: TodoModel.taskCount(TodoModel.rowsForView(root.snapshot.remaining, root.snapshot.upcoming, "inbox", root.now))
  readonly property string todayKey: Qt.formatDate(root.now, "yyyy-MM-dd")
  readonly property int doneToday: {
    var list = root.snapshot.completed || []
    var n = 0
    for (var i = 0; i < list.length; i++)
      if (list[i] && String(list[i].completed_at || "").slice(0, 10) === root.todayKey) n++
    return n
  }
  readonly property int progressTotal: root.doneToday + root.todayOpen
  readonly property real progressRatio: root.progressTotal > 0 ? root.doneToday / root.progressTotal : 0
  readonly property var viewOptions: [
    { value: "today", label: "Today", glyph: "\uf274", count: root.todayOpen },
    { value: "upcoming", label: "Upcoming", glyph: "\uf073", count: root.upcomingOpen },
    { value: "inbox", label: "Inbox", glyph: "\uf01c", count: root.inboxOpen },
    { value: "completed", label: "Done", glyph: "\uf058" }
  ]
  readonly property var priorityOptions: [
    { value: "1", label: "P1", glyph: "\uf024", ink: root.priorityColor(1) },
    { value: "2", label: "P2", glyph: "\uf024", ink: root.priorityColor(2) },
    { value: "3", label: "P3", glyph: "\uf024", ink: root.priorityColor(3) },
    { value: "4", label: "P4", glyph: "\uf024", ink: root.foreground }
  ]

  // ---- Lifecycle ---------------------------------------------------------

  function open(payloadJson) {
    var payload = ({})
    try { payload = JSON.parse(payloadJson || "{}") } catch (e) { payload = ({}) }
    if (payload && payload.fontFamily) root.fontFamily = payload.fontFamily

    root.opened = true
    openAnim.restart()
    root.errorText = ""
    root.now = new Date()
    root.resetForm()
    // {"view":"add"} opens the composer. {"filter":"inbox"} pins a view.
    // Otherwise the first snapshot picks Today when something is due, else Inbox.
    var requested = payload && String(payload.filter || "")
    if (requested === "today" || requested === "upcoming" || requested === "inbox" || requested === "completed") {
      root.filter = requested
      root.autoFilter = false
    } else {
      root.autoFilter = true
    }
    root.composerOpen = !!payload && String(payload.view || "") === "add"
    root.armedDeleteId = ""
    root.selectedId = ""
    root.selectedIndex = 0
    root.refresh()
    Qt.callLater(function() { root.focusForView() })
  }

  function close() {
    root.opened = false
    root.pickerOpen = false
    root.armedDeleteId = ""
  }

  function dismiss() {
    root.opened = false
    root.pickerOpen = false
    if (root.shell && typeof root.shell.hide === "function")
      root.shell.hide(root.pluginId)
  }

  function toggle() {
    if (root.opened) root.dismiss()
    else root.open("{}")
  }

  function focusForView() {
    if (!root.opened) return
    if (root.composerOpen) titleField.forceActiveFocus()
    else keyHost.forceActiveFocus()
  }

  function resetForm() {
    root.editingTaskId = ""
    titleField.text = ""
    dueField.text = ""
    root.reminder = TodoModel.DEFAULT_REMINDER
    root.priority = TodoModel.DEFAULT_PRIORITY
    root.pickerOpen = false
  }

  function openComposer() {
    root.editingTaskId = ""
    root.resetForm()
    root.errorText = ""
    root.composerOpen = true
    Qt.callLater(function() { root.focusForView() })
  }

  function closeComposer() {
    root.pickerOpen = false
    root.composerOpen = false
    root.editingTaskId = ""
    root.resetForm()
    Qt.callLater(function() { root.focusForView() })
  }

  function startEditTask(task, focusDue) {
    if (!task || !task.id) return
    if (root.editingTaskId === String(task.id) && root.composerOpen) {
      root.closeComposer()
      return
    }
    root.now = new Date()
    root.editingTaskId = String(task.id)
    titleField.text = String(task.title || "")
    dueField.text = TodoModel.draftDueForValue(task.due, root.now)
    root.priority = String(task.priority || TodoModel.DEFAULT_PRIORITY)
    root.reminder = (task.reminder_minutes !== null && task.reminder_minutes !== undefined && String(task.reminder_minutes) !== "")
      ? String(task.reminder_minutes)
      : (task.due ? TodoModel.DEFAULT_REMINDER : "none")
    root.pickerOpen = false
    root.errorText = ""
    root.composerOpen = true
    Qt.callLater(function() {
      if (focusDue) dueField.forceActiveFocus()
      else titleField.forceActiveFocus()
    })
  }

  function handleEscape() {
    if (root.composerOpen) root.closeComposer()
    else root.dismiss()
  }

  // ---- Keyboard ----------------------------------------------------------
  // Single-key bindings act on the list only. A focused text field owns every
  // key, so typing "d" or "1" into a title never deletes or switches view.

  // Qt key -> the token TodoModel.listAction reads. Printable keys pass their
  // character through so Shift+D stays distinct from d.
  function keyToken(event) {
    if (event.key === Qt.Key_Tab) return (event.modifiers & Qt.ShiftModifier) ? "Backtab" : "Tab"
    if (event.key === Qt.Key_Backtab) return "Backtab"
    if (event.key === Qt.Key_Up) return "Up"
    if (event.key === Qt.Key_Down) return "Down"
    if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) return "Return"
    if (event.key === Qt.Key_Delete) return "Delete"
    if (event.key === Qt.Key_Space) return "Space"
    return String(event.text || "")
  }

  function typingFocus() {
    return titleField.activeFocus || dueField.activeFocus
  }

  function setView(view) {
    if (view === root.filter) return
    root.autoFilter = false
    root.armedDeleteId = ""
    root.filter = view
    // A new view starts at its top row, not at whatever sat at the old index.
    root.selectedId = ""
    root.selectedIndex = 0
    root.syncSelection()
  }

  function syncSelection() {
    if (root.armedDeleteId !== "" && TodoModel.indexOfTask(root.rows, root.armedDeleteId) < 0)
      root.armedDeleteId = ""
    root.selectRow(TodoModel.resolveSelection(root.rows, root.selectedId, root.selectedIndex))
  }

  function selectRow(index) {
    var task = TodoModel.rowTask(root.rows, index)
    root.selectedIndex = task ? index : -1
    root.selectedId = task ? String(task.id) : ""
  }

  function moveCursor(delta) {
    root.selectRow(TodoModel.moveSelection(root.rows, root.selectedIndex, delta))
  }

  // Keeps the cursor row inside the flick's viewport. Clamped by hand because
  // a Flickable does not snap contentY back on programmatic writes.
  function scrollSelectionIntoView() {
    var item = root.selectedIndex >= 0 ? rowRepeater.itemAt(root.selectedIndex) : null
    if (!item) return
    var viewTop = sectionsFlick.contentY
    var viewBottom = viewTop + sectionsFlick.height
    var next = viewTop
    if (item.y < viewTop) next = item.y
    else if (item.y + item.height > viewBottom) next = item.y + item.height - sectionsFlick.height
    var maxY = Math.max(0, sectionsFlick.contentHeight - sectionsFlick.height)
    sectionsFlick.contentY = Math.max(0, Math.min(maxY, next))
  }

  function handleKey(event) {
    if (event.key === Qt.Key_Shift || event.key === Qt.Key_Control
        || event.key === Qt.Key_Alt || event.key === Qt.Key_Meta) {
      event.accepted = false
      return
    }
    if (event.key === Qt.Key_Escape) {
      event.accepted = true
      if (root.pickerOpen) root.closePicker()
      else if (root.armedDeleteId !== "") root.armedDeleteId = ""
      else root.handleEscape()
      return
    }
    // In the composer only Ctrl+Enter is ours; plain Enter already submits
    // from the field, and every other key must reach the text field.
    if (root.composerOpen) {
      var submit = (event.key === Qt.Key_Return || event.key === Qt.Key_Enter)
        && (event.modifiers & Qt.ControlModifier)
      event.accepted = !!submit
      if (submit) root.submitComposer()
      return
    }
    event.accepted = false
    if (root.typingFocus()) return
    if (event.modifiers & (Qt.ControlModifier | Qt.AltModifier | Qt.MetaModifier)) return
    var action = TodoModel.listAction(root.keyToken(event))
    if (action === "") {
      root.armedDeleteId = ""
      return
    }
    event.accepted = true
    if (action !== "delete") root.armedDeleteId = ""
    if (TodoModel.actionAllowed(action, root.filter)) root.runListAction(action)
  }

  function runListAction(action) {
    if (action.indexOf("view:") === 0) {
      root.setView(action.slice(5))
    } else if (action === "next-view" || action === "prev-view") {
      root.setView(TodoModel.viewStep(root.filter, action === "next-view" ? 1 : -1))
    } else if (action === "up" || action === "down") {
      root.moveCursor(action === "up" ? -1 : 1)
    } else if (action === "add") {
      root.openComposer()
    } else if (root.selectedTask) {
      var task = root.selectedTask
      var id = String(task.id)
      if (action === "toggle") {
        if (root.filter === "completed") root.uncompleteTask(id)
        else root.completeTask(id)
      } else if (action === "edit") {
        root.startEditTask(task, false)
      } else if (action === "due") {
        root.startEditTask(task, true)
      } else if (action === "priority") {
        root.cyclePriority(task)
      } else if (action === "delete") {
        // The first press arms the row; a second press on the same row deletes.
        if (root.armedDeleteId === id) {
          root.armedDeleteId = ""
          root.deleteTask(id)
        } else {
          root.armedDeleteId = id
        }
      }
    }
  }

  // ---- Date/time picker --------------------------------------------------

  // Opens on whatever the field already means, so re-picking an existing due
  // edits it instead of starting over; a fresh field starts at today 09:00.
  function openPicker() {
    var parsed = TodoModel.parseDue(dueField.text, root.now)
    var base = parsed.ok && parsed.value !== "" ? TodoModel.parseValue(parsed.value) : null
    if (base) {
      root.pickerYear = base.year
      root.pickerMonth = base.month
      root.pickerDay = base.day
      root.pickerHour = base.hours
      root.pickerMinute = base.minutes
    } else {
      root.pickerYear = root.now.getFullYear()
      root.pickerMonth = root.now.getMonth() + 1
      root.pickerDay = root.now.getDate()
      root.pickerHour = 9
      root.pickerMinute = 0
    }
    root.pickerViewYear = root.pickerYear
    root.pickerViewMonth = root.pickerMonth
    root.pickerOpen = true
  }

  function closePicker() {
    root.pickerOpen = false
  }

  function shiftMonth(delta) {
    var step = Number(delta)
    if (!isFinite(step) || step === 0) return
    var month = root.pickerViewMonth + step
    var year = root.pickerViewYear
    while (month < 1) { month += 12; year -= 1 }
    while (month > 12) { month -= 12; year += 1 }
    root.pickerViewMonth = month
    root.pickerViewYear = year
  }

  function pickDay(key) {
    var parts = TodoModel.parseValue(String(key) + "T00:00")
    if (!parts) return
    root.pickerYear = parts.year
    root.pickerMonth = parts.month
    root.pickerDay = parts.day
  }

  function pickToday() {
    root.pickerViewYear = root.now.getFullYear()
    root.pickerViewMonth = root.now.getMonth() + 1
    root.pickerYear = root.now.getFullYear()
    root.pickerMonth = root.now.getMonth() + 1
    root.pickerDay = root.now.getDate()
  }

  function adjustHour(delta) {
    root.pickerHour = (root.pickerHour + Number(delta) + 24) % 24
  }

  function adjustMinute(delta) {
    root.pickerMinute = ((root.pickerMinute + Number(delta)) % 60 + 60) % 60
  }

  function applyPicker() {
    dueField.text = TodoModel.dueDraftFor(
      root.pickerYear, root.pickerMonth, root.pickerDay,
      root.pickerHour, root.pickerMinute, root.now)
    root.closePicker()
  }

  function clearDue() {
    dueField.text = ""
    root.closePicker()
  }

  // ---- Store access ------------------------------------------------------

  function refresh() {
    root.now = new Date()
    if (!listProcess.running) listProcess.running = true
  }

  function handleSnapshot(raw) {
    var payload = null
    try { payload = JSON.parse(raw || "") } catch (e) { payload = null }
    if (!payload || payload.ok !== true) {
      root.errorText = "Could not read the task list"
      return
    }
    root.snapshot = payload
    if (root.autoFilter) {
      var next = TodoModel.preferredFilter(payload.remaining, payload.upcoming, root.now)
      if (next !== root.filter) root.setView(next)
      root.autoFilter = false
    }
  }

  // One action at a time; the store serializes on its own lock and every
  // action ends in a refresh, so a dropped duplicate click cannot lose state.
  // Task titles go to the store over stdin, not argv, so other local
  // accounts cannot read them from the process table.
  function runAction(kind, command, title) {
    if (actionProcess.running) return
    root.actionKind = kind
    root.errorText = ""
    root.pendingTitle = title === undefined ? "" : String(title)
    actionProcess.command = command
    actionProcess.running = true
  }

  function submitComposer() {
    if (root.isEditing) root.submitEdit()
    else root.submitAdd()
  }

  function submitAdd() {
    // Enter (or the icon's own Set) with the picker up means "take the pick".
    if (root.pickerOpen) {
      root.applyPicker()
      return
    }
    var title = String(titleField.text || "").trim()
    if (title === "") {
      root.errorText = "A title is required"
      titleField.forceActiveFocus()
      return
    }
    var parsed = TodoModel.parseDue(dueField.text, root.now)
    if (!parsed.ok) {
      root.errorText = parsed.error
      dueField.forceActiveFocus()
      return
    }
    var args = [root.python, "-I", "-S", root.storeScript, "add", "--due", parsed.value, "--priority", String(root.priority)]
    var minutes = TodoModel.reminderFromUi(root.reminder)
    if (parsed.value !== "" && minutes !== null) args.push("--reminder-minutes", String(minutes))
    root.runAction("add", args, title)
  }

  function submitEdit() {
    if (root.pickerOpen) {
      root.applyPicker()
      return
    }
    var title = String(titleField.text || "").trim()
    if (title === "") {
      root.errorText = "A title is required"
      titleField.forceActiveFocus()
      return
    }
    var parsed = TodoModel.parseDue(dueField.text, root.now)
    if (!parsed.ok) {
      root.errorText = parsed.error
      dueField.forceActiveFocus()
      return
    }
    var args = [
      root.python, "-I", "-S", root.storeScript, "update", root.editingTaskId,
      "--due", parsed.value,
      "--priority", String(root.priority)
    ]
    var minutes = TodoModel.reminderFromUi(root.reminder)
    if (parsed.value !== "" && minutes !== null) {
      args.push("--reminder-minutes", String(minutes))
    }
    root.runAction("update", args, title)
  }

  function completeTask(taskId) {
    if (!taskId) return
    root.runAction("complete", [root.python, "-I", "-S", root.storeScript, "complete", String(taskId)])
  }

  function deleteTask(taskId) {
    if (!taskId) return
    root.runAction("delete", [root.python, "-I", "-S", root.storeScript, "delete", String(taskId)])
  }

  function uncompleteTask(taskId) {
    if (!taskId) return
    root.runAction("uncomplete", [root.python, "-I", "-S", root.storeScript, "uncomplete", String(taskId)])
  }

  function cyclePriority(task) {
    if (!task || !task.id) return
    var next = TodoModel.nextPriority(task.priority)
    root.runAction("priority", [root.python, "-I", "-S", root.storeScript, "priority", String(task.id), "--level", String(next)])
  }

  function priorityColor(level) {
    var n = TodoModel.priorityOf({ priority: level })
    // Distinct hues even when the theme accent sits close to red.
    if (n === 1) return root.danger
    if (n === 2) return Color.accent
    if (n === 3) return Qt.tint(root.foreground, Util.alpha(Color.accent, 0.15))
    return root.muted
  }

  function handleActionResult(raw) {
    var payload = null
    try { payload = JSON.parse(raw || "") } catch (e) { payload = null }
    if (!payload || payload.ok !== true) {
      root.errorText = (payload && payload.error) ? String(payload.error) : "The task store did not answer"
    } else if (root.actionKind === "add") {
      root.resetForm()
      root.composerOpen = true
      root.errorText = ""
      Qt.callLater(function() { root.focusForView() })
    } else if (root.actionKind === "update") {
      root.resetForm()
      root.editingTaskId = ""
      root.composerOpen = false
      root.errorText = ""
      Qt.callLater(function() { root.focusForView() })
    } else {
      root.errorText = ""
    }
    root.refresh()
  }

  property string actionKind: ""
  property string pendingTitle: ""

  // ---- Processes ---------------------------------------------------------

  Process {
    id: listProcess
    clearEnvironment: true
    environment: root.childEnv
    command: [root.python, "-I", "-S", root.storeScript, "list"]
    stdout: StdioCollector {
      id: listOut
      waitForEnd: true
      onStreamFinished: root.handleSnapshot(listOut.text)
    }
  }

  Timer {
    interval: root.helperDeadlineMs
    running: listProcess.running
    onTriggered: listProcess.running = false
  }

  Process {
    id: actionProcess
    clearEnvironment: true
    environment: root.childEnv
    stdinEnabled: true
    onStarted: {
      actionProcess.write(root.pendingTitle + "\n")
      root.pendingTitle = ""
    }
    stdout: StdioCollector {
      id: actionOut
      waitForEnd: true
      onStreamFinished: root.handleActionResult(actionOut.text)
    }
  }

  Timer {
    interval: root.helperDeadlineMs
    running: actionProcess.running
    onTriggered: actionProcess.running = false
  }

  // A reminder found by the service means the store changed behind this UI.
  Connections {
    target: root.service
    function onRevisionChanged() { if (root.opened) root.refresh() }
  }

  // ---- Visual building blocks ---------------------------------------------
  // Every colour derives from the live theme, so the card follows
  // `omarchy theme set`. Square themes (rounding 0) keep square surfaces.

  component Glyph: Text {
    textFormat: Text.PlainText
    font.family: root.fontFamily
    font.pixelSize: Style.font.bodySmall
    color: root.muted
    verticalAlignment: Text.AlignVCenter
    horizontalAlignment: Text.AlignHCenter
  }

  component SectionLabel: Row {
    property string text: ""
    spacing: Style.spacing.md
    Text {
      textFormat: Text.PlainText
      text: parent.text
      color: root.muted
      font.family: root.fontFamily
      font.pixelSize: Style.font.caption
      font.letterSpacing: Style.space(1)
      font.bold: true
    }
  }

  // Pill-style picker: [{ value, label, glyph?, count?, ink? }].
  component Segmented: Rectangle {
    id: seg
    property var options: []
    property string value: ""
    property bool stretch: false
    property real fontSize: Style.font.caption
    readonly property int pad: Style.spacing.xxs
    readonly property int itemHeight: Style.space(26)
    signal picked(string value)
    implicitWidth: segRow.implicitWidth + seg.pad * 2
    implicitHeight: seg.itemHeight + seg.pad * 2
    radius: root.innerRadius
    color: root.surface
    border.width: 1
    border.color: root.hairline

    Row {
      id: segRow
      x: seg.pad
      anchors.verticalCenter: parent.verticalCenter
      spacing: seg.pad
      Repeater {
        model: seg.options
        Rectangle {
          id: segItem
          required property var modelData
          required property int index
          readonly property bool chosen: seg.value === String(modelData.value)
          readonly property color ink: modelData.ink !== undefined ? modelData.ink : root.accent
          height: seg.itemHeight
          width: seg.stretch
            ? (seg.width - seg.pad * 2 - segRow.spacing * (seg.options.length - 1)) / Math.max(1, seg.options.length)
            : segLabel.implicitWidth + Style.spacing.xl * 2
          radius: Math.max(0, root.innerRadius - 1)
          color: segItem.chosen ? Util.alpha(segItem.ink, 0.18) : (segMouse.containsMouse ? root.surfaceHot : "transparent")
          border.width: segItem.chosen ? 1 : 0
          border.color: Util.alpha(segItem.ink, 0.35)
          Behavior on color { ColorAnimation { duration: 140 } }

          Row {
            id: segLabel
            anchors.centerIn: parent
            spacing: Style.spacing.md
            Glyph {
              anchors.verticalCenter: parent.verticalCenter
              visible: !!segItem.modelData.glyph
              text: segItem.modelData.glyph || ""
              font.pixelSize: seg.fontSize
              color: segItem.chosen ? segItem.ink : root.muted
            }
            Text {
              anchors.verticalCenter: parent.verticalCenter
              textFormat: Text.PlainText
              text: segItem.modelData.label
              color: segItem.chosen ? segItem.ink : root.foreground
              font.family: root.fontFamily
              font.pixelSize: seg.fontSize
              font.bold: segItem.chosen
            }
            Rectangle {
              anchors.verticalCenter: parent.verticalCenter
              visible: segItem.modelData.count !== undefined && segItem.modelData.count > 0
              height: Style.space(15)
              width: Math.max(height, segCount.implicitWidth + Style.spacing.md * 2)
              radius: height / 2
              color: segItem.chosen ? Util.alpha(segItem.ink, 0.25) : Util.alpha(root.foreground, 0.08)
              Text {
                id: segCount
                anchors.centerIn: parent
                textFormat: Text.PlainText
                text: String(segItem.modelData.count || "")
                color: segItem.chosen ? segItem.ink : root.muted
                font.family: root.fontFamily
                font.pixelSize: Math.max(8, Style.font.caption - 1)
                font.bold: true
              }
            }
          }
          MouseArea {
            id: segMouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: seg.enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
            onClicked: seg.picked(String(segItem.modelData.value))
          }
        }
      }
    }
  }

  // Small square icon button with hover tint.
  component IconButton: Rectangle {
    id: ib
    property string glyph: ""
    property color ink: root.muted
    property color hotInk: root.foreground
    property bool danger: false
    signal clicked()
    width: Style.space(26)
    height: width
    radius: root.innerRadius
    color: ibMouse.containsMouse ? (ib.danger ? Util.alpha(root.danger, 0.16) : root.surfaceHot) : "transparent"
    Behavior on color { ColorAnimation { duration: 120 } }
    Glyph {
      anchors.centerIn: parent
      text: ib.glyph
      color: ibMouse.containsMouse ? (ib.danger ? root.danger : ib.hotInk) : ib.ink
    }
    MouseArea {
      id: ibMouse
      anchors.fill: parent
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      onClicked: ib.clicked()
    }
  }

  // Primary / secondary action button.
  component ActionButton: Rectangle {
    id: ab
    property string text: ""
    property string glyph: ""
    property bool primary: false
    signal clicked()
    implicitWidth: abRow.implicitWidth + Style.spacing.xxl * 2
    implicitHeight: Style.space(32)
    radius: root.innerRadius
    color: ab.primary
      ? (abMouse.containsMouse ? Qt.lighter(root.accent, 1.12) : root.accent)
      : (abMouse.containsMouse ? root.surfaceHot : root.surface)
    border.width: ab.primary ? 0 : 1
    border.color: root.hairline
    Behavior on color { ColorAnimation { duration: 120 } }
    Row {
      id: abRow
      anchors.centerIn: parent
      spacing: Style.spacing.md
      Glyph {
        anchors.verticalCenter: parent.verticalCenter
        visible: ab.glyph !== ""
        text: ab.glyph
        color: ab.primary ? root.background : root.foreground
      }
      Text {
        anchors.verticalCenter: parent.verticalCenter
        textFormat: Text.PlainText
        text: ab.text
        color: ab.primary ? root.background : root.foreground
        font.family: root.fontFamily
        font.pixelSize: Style.font.bodySmall
        font.bold: ab.primary
      }
    }
    MouseArea {
      id: abMouse
      anchors.fill: parent
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      onClicked: ab.clicked()
    }
  }

  // ---- Window ------------------------------------------------------------

  PanelWindow {
    id: panel
    visible: root.opened
    anchors { top: true; bottom: true; left: true; right: true }
    color: "transparent"
    WlrLayershell.namespace: "omarchy-todo"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive
    exclusionMode: ExclusionMode.Ignore

    Rectangle {
      anchors.fill: parent
      color: root.scrim
    }

    MouseArea {
      anchors.fill: parent
      onClicked: root.dismiss()
    }

    BorderSurface {
      id: card
      width: root.cardWidth
      height: root.cardHeight
      radius: root.cornerRadius
      anchors.centerIn: parent
      color: root.background
      borderSpec: root.borderSpec
      padding: root.contentMargin + Style.spacing.xs

      ParallelAnimation {
        id: openAnim
        NumberAnimation { target: card; property: "opacity"; from: 0; to: 1; duration: 170; easing.type: Easing.OutCubic }
        NumberAnimation { target: card; property: "scale"; from: 0.975; to: 1; duration: 210; easing.type: Easing.OutCubic }
      }

      MouseArea { anchors.fill: parent; onClicked: {} }

      Item {
        id: keyHost
        anchors.fill: parent
        anchors.topMargin: card.contentTopInset
        anchors.rightMargin: card.contentRightInset
        anchors.bottomMargin: card.contentBottomInset
        anchors.leftMargin: card.contentLeftInset

        focus: root.opened && !root.composerOpen
        Keys.priority: Keys.BeforeItem
        Keys.onPressed: function(event) { root.handleKey(event) }

        Column {
          id: listColumn
          anchors.left: parent.left
          anchors.right: parent.right
          anchors.top: parent.top
          spacing: root.gap + Style.spacing.xs

          // ── Header: icon, view title + count, subtitle, close ──
          Column {
            id: headerBlock
            width: parent.width
            spacing: Style.spacing.xl

            Item {
              width: parent.width
              height: Math.max(headIcon.height, headText.implicitHeight)

              Rectangle {
                id: headIcon
                anchors.left: parent.left
                anchors.verticalCenter: parent.verticalCenter
                width: Style.space(42)
                height: width
                radius: root.softRadius
                color: Util.alpha(root.viewInk, 0.16)
                border.width: 1
                border.color: Util.alpha(root.viewInk, 0.35)
                Glyph {
                  anchors.centerIn: parent
                  text: root.viewGlyph
                  color: root.viewInk
                  font.pixelSize: Style.font.iconLarge
                }
              }

              Column {
                id: headText
                anchors.left: headIcon.right
                anchors.leftMargin: Style.spacing.xl
                anchors.right: closeButton.left
                anchors.verticalCenter: parent.verticalCenter
                spacing: Style.spacing.xxs

                Row {
                  spacing: Style.spacing.lg
                  Text {
                    id: titleLabel
                    textFormat: Text.PlainText
                    text: root.viewTitle
                    color: root.foreground
                    font.family: root.fontFamily
                    font.pixelSize: Style.font.display
                    font.bold: true
                  }
                  Rectangle {
                    anchors.verticalCenter: parent.verticalCenter
                    height: Style.space(20)
                    width: Math.max(height, viewCountText.implicitWidth + Style.spacing.lg * 2)
                    radius: height / 2
                    color: Util.alpha(root.viewInk, 0.18)
                    Text {
                      id: viewCountText
                      anchors.centerIn: parent
                      textFormat: Text.PlainText
                      text: String(root.viewCount)
                      color: root.viewInk
                      font.family: root.fontFamily
                      font.pixelSize: Style.font.caption
                      font.bold: true
                    }
                  }
                }

                Text {
                  width: parent.width
                  textFormat: Text.PlainText
                  text: root.viewSubtitle
                  color: root.muted
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.bodySmall
                  elide: Text.ElideRight
                }
              }

              IconButton {
                id: closeButton
                anchors.right: parent.right
                anchors.top: parent.top
                glyph: "\uf00d"
                danger: true
                onClicked: root.dismiss()
              }
            }

            // Today's progress: completed today against what is still due today.
            Column {
              width: parent.width
              visible: root.progressTotal > 0
              spacing: Style.spacing.sm
              Item {
                width: parent.width
                height: progressLabel.implicitHeight
                Text {
                  id: progressLabel
                  textFormat: Text.PlainText
                  text: root.doneToday + " of " + root.progressTotal + " done today"
                  color: root.muted
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.caption
                }
                Text {
                  anchors.right: parent.right
                  textFormat: Text.PlainText
                  text: Math.round(root.progressRatio * 100) + "%"
                  color: root.progressRatio >= 1 ? root.accent : root.muted
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.caption
                  font.bold: root.progressRatio >= 1
                }
              }
              Rectangle {
                width: parent.width
                height: Math.max(3, Style.space(4))
                radius: height / 2
                color: Util.alpha(root.foreground, 0.08)
                Rectangle {
                  width: root.progressRatio > 0 ? Math.max(parent.height, parent.width * root.progressRatio) : 0
                  height: parent.height
                  radius: parent.radius
                  color: root.accent
                  Behavior on width { NumberAnimation { duration: 320; easing.type: Easing.OutCubic } }
                }
              }
            }

            Segmented {
              width: parent.width
              stretch: true
              value: root.filter
              options: root.viewOptions
              onPicked: function(next) {
                root.setView(next)
                if (next === "completed") {
                  root.pickerOpen = false
                  root.composerOpen = false
                }
              }
            }
          }

          // ── Collapsed quick-add ──
          Rectangle {
            id: addRow
            visible: !root.composerOpen && root.filter !== "completed"
            width: parent.width
            height: visible ? Style.space(40) : 0
            radius: root.innerRadius
            color: addMouse.containsMouse ? Util.alpha(root.accent, 0.08) : "transparent"
            border.width: 1
            border.color: addMouse.containsMouse ? Util.alpha(root.accent, 0.45) : root.hairline
            Behavior on color { ColorAnimation { duration: 140 } }

            Rectangle {
              id: addPlus
              anchors.left: parent.left
              anchors.leftMargin: Style.spacing.xl
              anchors.verticalCenter: parent.verticalCenter
              width: Style.space(20)
              height: width
              radius: width / 2
              color: addMouse.containsMouse ? root.accent : Util.alpha(root.accent, 0.18)
              Glyph {
                anchors.centerIn: parent
                text: "\uf067"
                color: addMouse.containsMouse ? root.background : root.accent
                font.pixelSize: Style.font.caption
              }
            }

            Text {
              id: addLabel
              anchors.left: addPlus.right
              anchors.leftMargin: Style.spacing.lg
              anchors.verticalCenter: parent.verticalCenter
              textFormat: Text.PlainText
              text: "Add task"
              color: addMouse.containsMouse ? root.accent : root.muted
              font.family: root.fontFamily
              font.pixelSize: Style.font.body
            }

            Text {
              anchors.right: parent.right
              anchors.rightMargin: Style.spacing.xl
              anchors.verticalCenter: parent.verticalCenter
              textFormat: Text.PlainText
              text: "today · tomorrow · 18:30"
              color: Util.alpha(root.muted, 0.8)
              font.family: root.fontFamily
              font.pixelSize: Style.font.caption
              visible: addMouse.containsMouse
            }

            MouseArea {
              id: addMouse
              anchors.fill: parent
              hoverEnabled: true
              cursorShape: Qt.PointingHandCursor
              onClicked: root.openComposer()
            }
          }

          // ── Composer (add / edit) ──
          Rectangle {
            id: composerCard
            visible: root.composerOpen
            width: parent.width
            height: visible ? composerForm.implicitHeight + Style.spacing.xxl * 2 : 0
            radius: root.innerRadius
            color: Util.alpha(root.foreground, 0.03)
            border.width: visible ? 1 : 0
            border.color: Util.alpha(root.accent, 0.35)

            Rectangle {
              anchors.left: parent.left
              anchors.top: parent.top
              anchors.bottom: parent.bottom
              anchors.margins: 1
              width: Style.space(3)
              color: root.accent
              radius: Math.min(width / 2, root.innerRadius)
            }

            Column {
              id: composerForm
              anchors.left: parent.left
              anchors.right: parent.right
              anchors.top: parent.top
              anchors.margins: Style.spacing.xxl
              anchors.leftMargin: Style.spacing.xxl + Style.space(3)
              spacing: Style.spacing.xl

              Row {
                width: parent.width
                spacing: Style.spacing.md
                Glyph {
                  anchors.verticalCenter: parent.verticalCenter
                  text: root.isEditing ? "\uf044" : "\uf067"
                  color: root.accent
                  font.pixelSize: Style.font.caption
                }
                Text {
                  anchors.verticalCenter: parent.verticalCenter
                  textFormat: Text.PlainText
                  text: root.isEditing ? "EDIT TASK" : "NEW TASK"
                  color: root.accent
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.caption
                  font.letterSpacing: Style.space(1)
                  font.bold: true
                }
              }

              TextField {
                id: titleField
                width: parent.width
                activeFocusOnTab: true
                placeholderText: root.isEditing ? "Edit task name" : "What needs doing?"
                font.family: root.fontFamily
                font.pixelSize: Style.font.subtitle
                foreground: root.foreground
                accent: Color.accent
                onAccepted: root.submitComposer()
              }

              Item {
                id: dueRow
                width: parent.width
                height: dueField.implicitHeight

                TextField {
                  id: dueField
                  width: parent.width
                  activeFocusOnTab: true
                  leftPadding: Style.space(32)
                  rightPadding: Style.spacing.controlPaddingX + Style.space(30)
                  placeholderText: "Due: today, tomorrow, 18:30"
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.bodySmall
                  foreground: root.foreground
                  accent: Color.accent
                  onAccepted: root.submitComposer()
                }

                Glyph {
                  anchors.left: parent.left
                  anchors.leftMargin: Style.spacing.xl
                  anchors.verticalCenter: parent.verticalCenter
                  text: "\uf017"
                  color: dueField.activeFocus ? root.accent : root.muted
                }

                IconButton {
                  id: duePickButton
                  anchors.right: parent.right
                  anchors.rightMargin: Style.spacing.xs
                  anchors.verticalCenter: parent.verticalCenter
                  glyph: "\uf073"
                  ink: root.pickerOpen ? root.accent : root.muted
                  hotInk: root.accent
                  onClicked: root.pickerOpen ? root.closePicker() : root.openPicker()
                }
              }

              Column {
                width: parent.width
                spacing: Style.spacing.md
                SectionLabel { text: "PRIORITY" }
                Segmented {
                  width: parent.width
                  stretch: true
                  value: root.priority
                  options: root.priorityOptions
                  onPicked: function(next) { root.priority = next }
                }
              }

              Column {
                width: parent.width
                spacing: Style.spacing.md
                enabled: dueField.text.trim() !== ""
                opacity: enabled ? 1 : 0.4
                SectionLabel { text: "REMINDER" }
                Segmented {
                  width: parent.width
                  stretch: true
                  value: root.reminder
                  options: TodoModel.REMINDER_PRESETS
                  onPicked: function(next) { root.reminder = next }
                }
              }

              Item {
                width: parent.width
                height: addButton.implicitHeight

                Text {
                  anchors.left: parent.left
                  anchors.verticalCenter: parent.verticalCenter
                  textFormat: Text.PlainText
                  text: "Enter or Ctrl+Enter to save · Esc to close"
                  color: root.muted
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.caption
                }

                Row {
                  anchors.right: parent.right
                  spacing: Style.spacing.md
                  ActionButton {
                    id: cancelButton
                    text: "Cancel"
                    onClicked: root.closeComposer()
                  }
                  ActionButton {
                    id: addButton
                    primary: true
                    glyph: root.isEditing ? "\uf00c" : "\uf067"
                    text: root.isEditing ? "Save changes" : "Add task"
                    onClicked: root.submitComposer()
                  }
                }
              }
            }
          }

          Rectangle {
            width: parent.width
            visible: root.errorText !== ""
            height: visible ? errorLabel.implicitHeight + Style.spacing.md * 2 : 0
            radius: root.innerRadius
            color: Util.alpha(root.danger, 0.12)
            border.width: 1
            border.color: Util.alpha(root.danger, 0.4)
            Glyph {
              id: errorGlyph
              anchors.left: parent.left
              anchors.leftMargin: Style.spacing.lg
              anchors.verticalCenter: parent.verticalCenter
              text: "\uf071"
              color: root.danger
            }
            Text {
              id: errorLabel
              anchors.left: errorGlyph.right
              anchors.leftMargin: Style.spacing.md
              anchors.right: parent.right
              anchors.rightMargin: Style.spacing.lg
              anchors.verticalCenter: parent.verticalCenter
              textFormat: Text.PlainText
              text: root.errorText
              color: root.danger
              wrapMode: Text.WordWrap
              font.family: root.fontFamily
              font.pixelSize: Style.font.caption
            }
          }

          // ── Task list ──
          Flickable {
            id: sectionsFlick
            width: parent.width
            height: Math.min(sectionsColumn.implicitHeight, root.listMaxHeight)
            contentHeight: sectionsColumn.implicitHeight
            boundsBehavior: Flickable.StopAtBounds
            clip: true
            interactive: contentHeight > height
            flickableDirection: Flickable.VerticalFlick

            Column {
              id: sectionsColumn
              width: sectionsFlick.width - (sectionsFlick.interactive ? Style.space(8) : 0)
              spacing: Style.spacing.sm

              // Empty state
              Column {
                width: parent.width
                visible: root.rows.length === 0
                topPadding: Style.spacing.xxl
                bottomPadding: Style.spacing.lg
                spacing: Style.spacing.lg

                Rectangle {
                  anchors.horizontalCenter: parent.horizontalCenter
                  width: Style.space(52)
                  height: width
                  radius: width / 2
                  color: Util.alpha(root.viewInk, 0.12)
                  Glyph {
                    anchors.centerIn: parent
                    text: root.filter === "completed" ? "\uf058" : "\uf00c"
                    color: root.viewInk
                    font.pixelSize: Style.font.display
                  }
                }
                Text {
                  width: parent.width
                  horizontalAlignment: Text.AlignHCenter
                  textFormat: Text.PlainText
                  text: root.emptyCopy
                  color: root.foreground
                  wrapMode: Text.WordWrap
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.body
                }
                Text {
                  id: elsewhereLink
                  width: parent.width
                  horizontalAlignment: Text.AlignHCenter
                  visible: root.filter !== "inbox" && root.snapshot.count > 0
                  textFormat: Text.PlainText
                  text: TodoModel.elsewhereCopy(root.snapshot.count) + "  \u2192"
                  color: Color.accent
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.bodySmall
                  font.underline: elsewhereMouse.containsMouse

                  MouseArea {
                    id: elsewhereMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.setView("inbox")
                  }
                }
              }

              Repeater {
                id: rowRepeater
                model: root.rows

                delegate: Item {
                  id: row
                  required property var modelData
                  required property int index
                  readonly property bool isHeader: modelData.kind === "header"
                  readonly property bool done: root.filter === "completed" && !isHeader
                  readonly property var task: isHeader
                    ? ({ id: "", title: "", due: "", priority: 4, completed_at: "" })
                    : (modelData.task || ({ id: "", title: "", due: "", priority: 4, completed_at: "" }))
                  readonly property int level: TodoModel.priorityOf(task)
                  readonly property color levelInk: done ? root.viewInk : root.priorityColor(level)
                  readonly property var dueInfo: TodoModel.formatDue(task.due, root.now)
                  readonly property var doneInfo: TodoModel.formatCompleted(task.completed_at, root.now)
                  readonly property string sideLabel: done ? doneInfo.label : dueInfo.label
                  readonly property bool isEditingRow: root.editingTaskId !== "" && root.editingTaskId === String(task.id)
                  readonly property bool isSelected: root.selectedIndex === index && !root.composerOpen
                  readonly property bool armed: isSelected && root.armedDeleteId === String(task.id)
                  readonly property color chipColor: done
                    ? root.muted
                    : (dueInfo.tone === "overdue" ? root.danger : (dueInfo.tone === "today" ? Color.accent : root.foreground))
                  property real slideX: 0

                  width: sectionsColumn.width
                  height: isHeader
                    ? sectionHead.implicitHeight + (index > 0 ? Style.spacing.xl : Style.spacing.xs)
                    : Math.max(Style.space(44), titleText.implicitHeight + Style.spacing.xl)
                  clip: true

                  // Section header: label + rule
                  Item {
                    id: sectionHead
                    visible: row.isHeader
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.bottom: parent.bottom
                    anchors.bottomMargin: Style.spacing.xxs
                    implicitHeight: sectionLabel.implicitHeight
                    readonly property color ink: {
                      var tone = row.modelData.tone || ""
                      if (tone === "overdue") return root.danger
                      if (tone === "today") return Color.accent
                      return root.muted
                    }
                    Text {
                      id: sectionLabel
                      anchors.left: parent.left
                      anchors.verticalCenter: parent.verticalCenter
                      textFormat: Text.PlainText
                      text: row.isHeader ? String(row.modelData.label || "").toUpperCase() : ""
                      color: sectionHead.ink
                      font.family: root.fontFamily
                      font.pixelSize: Style.font.caption
                      font.letterSpacing: Style.space(1)
                      font.bold: true
                    }
                    Rectangle {
                      anchors.left: sectionLabel.right
                      anchors.leftMargin: Style.spacing.lg
                      anchors.right: parent.right
                      anchors.verticalCenter: parent.verticalCenter
                      height: 1
                      color: Util.alpha(sectionHead.ink, 0.18)
                    }
                  }

                  // Revealed behind a left slide
                  Rectangle {
                    visible: !row.isHeader && row.slideX < 0
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.bottom: parent.bottom
                    width: Math.max(0, -row.slideX)
                    radius: root.innerRadius
                    color: row.slideX <= -Style.space(56) ? root.danger : Util.alpha(root.danger, 0.55)

                    Row {
                      anchors.centerIn: parent
                      visible: parent.width > Style.space(48)
                      spacing: Style.spacing.md
                      Glyph {
                        anchors.verticalCenter: parent.verticalCenter
                        text: "\uf1f8"
                        color: root.background
                      }
                      Text {
                        anchors.verticalCenter: parent.verticalCenter
                        textFormat: Text.PlainText
                        text: "Delete"
                        color: root.background
                        font.family: root.fontFamily
                        font.pixelSize: Style.font.caption
                        font.bold: true
                      }
                    }
                  }

                  Item {
                    id: slideBody
                    visible: !row.isHeader
                    x: row.slideX
                    width: parent.width
                    height: parent.height

                    Rectangle {
                      anchors.fill: parent
                      radius: root.innerRadius
                      color: row.slideX < 0
                        ? root.background
                        : (row.isEditingRow
                            ? Util.alpha(Color.accent, 0.12)
                            : ((row.isSelected || slideMouse.containsMouse) ? root.surfaceHot : root.surface))
                      border.width: 1
                      border.color: row.armed
                        ? Util.alpha(root.danger, 0.7)
                        : ((row.isSelected || row.isEditingRow) ? Util.alpha(root.accent, 0.6) : root.hairline)
                      Behavior on color { ColorAnimation { duration: 120 } }
                    }

                    // Keyboard cursor: a bar on the left edge, so it reads without relying on tint.
                    Rectangle {
                      visible: row.isSelected
                      anchors.left: parent.left
                      anchors.verticalCenter: parent.verticalCenter
                      width: Style.space(3)
                      height: parent.height - Style.spacing.md * 2
                      radius: width / 2
                      color: row.armed ? root.danger : root.accent
                      z: 3
                    }

                    MouseArea {
                      id: slideMouse
                      anchors.fill: parent
                      hoverEnabled: true
                      preventStealing: true
                      cursorShape: row.done ? Qt.ArrowCursor : Qt.PointingHandCursor
                      property real originX: 0
                      property real originY: 0
                      property bool sliding: false
                      onPressed: function(mouse) {
                        originX = mouse.x
                        originY = mouse.y
                        sliding = false
                      }
                      onPositionChanged: function(mouse) {
                        if (!pressed) return
                        var dx = mouse.x - originX
                        var dy = mouse.y - originY
                        if (!sliding) {
                          if (Math.abs(dy) > 8 && Math.abs(dy) > Math.abs(dx)) return
                          if (dx > -8) return
                          sliding = true
                        }
                        row.slideX = Math.max(-root.slideDeleteWidth, Math.min(0, dx))
                      }
                      onReleased: {
                        if (sliding && row.slideX <= -Style.space(56)) root.deleteTask(row.task.id)
                        row.slideX = 0
                        sliding = false
                      }
                      onCanceled: {
                        row.slideX = 0
                        sliding = false
                      }
                      onClicked: {
                        if (sliding) return
                        root.selectRow(row.index)
                        if (!row.done) root.startEditTask(row.task)
                      }
                    }

                    // Todoist-style check: ring tinted by priority.
                    Item {
                      id: completeArea
                      width: Style.space(40)
                      height: parent.height
                      anchors.left: parent.left
                      z: 2

                      Rectangle {
                        width: Style.space(18)
                        height: width
                        radius: width / 2
                        anchors.centerIn: parent
                        color: row.done
                          ? row.levelInk
                          : Util.alpha(row.levelInk, completeMouse.containsMouse ? 0.28 : (row.level < 4 ? 0.12 : 0))
                        border.width: Math.max(1.5, Style.space(1.5))
                        border.color: row.done ? row.levelInk : (row.level < 4 ? row.levelInk : Util.alpha(root.foreground, 0.4))
                        Behavior on color { ColorAnimation { duration: 140 } }

                        Glyph {
                          anchors.centerIn: parent
                          visible: row.done || completeMouse.containsMouse
                          text: "\uf00c"
                          color: row.done ? root.background : row.levelInk
                          font.pixelSize: Math.max(8, Style.font.caption - 1)
                        }
                      }

                      MouseArea {
                        id: completeMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                          root.selectRow(row.index)
                          if (row.done) root.uncompleteTask(row.task.id)
                          else root.completeTask(row.task.id)
                        }
                      }
                    }

                    Text {
                      id: titleText
                      textFormat: Text.PlainText
                      anchors.left: completeArea.right
                      anchors.right: metaRow.left
                      anchors.rightMargin: Style.spacing.lg
                      anchors.verticalCenter: parent.verticalCenter
                      text: row.task.title || ""
                      elide: Text.ElideRight
                      color: row.done ? root.muted : root.foreground
                      font.strikeout: row.done
                      font.family: root.fontFamily
                      font.pixelSize: Style.font.body
                    }

                    Row {
                      id: metaRow
                      anchors.right: parent.right
                      anchors.rightMargin: Style.spacing.md
                      anchors.verticalCenter: parent.verticalCenter
                      spacing: Style.spacing.md

                      // Priority flag; click cycles P1 → P4.
                      Rectangle {
                        id: priorityTag
                        anchors.verticalCenter: parent.verticalCenter
                        visible: !row.done && (row.level < 4 || slideMouse.containsMouse || priorityMouse.containsMouse)
                        width: priorityRow.implicitWidth + Style.spacing.lg * 2
                        height: Style.space(20)
                        radius: root.softRadius
                        color: Util.alpha(row.levelInk, priorityMouse.containsMouse ? 0.28 : (row.level === 4 ? 0.08 : 0.16))
                        z: 2
                        Row {
                          id: priorityRow
                          anchors.centerIn: parent
                          spacing: Style.spacing.sm
                          Glyph {
                            anchors.verticalCenter: parent.verticalCenter
                            text: "\uf024"
                            color: row.levelInk
                            font.pixelSize: Math.max(8, Style.font.caption - 1)
                          }
                          Text {
                            anchors.verticalCenter: parent.verticalCenter
                            textFormat: Text.PlainText
                            text: "P" + row.level
                            color: row.levelInk
                            font.family: root.fontFamily
                            font.pixelSize: Style.font.caption
                            font.bold: row.level < 4
                          }
                        }
                        MouseArea {
                          id: priorityMouse
                          anchors.fill: parent
                          hoverEnabled: true
                          cursorShape: Qt.PointingHandCursor
                          onClicked: root.cyclePriority(row.task)
                        }
                      }

                      Rectangle {
                        id: dueChip
                        anchors.verticalCenter: parent.verticalCenter
                        visible: row.sideLabel !== ""
                        width: dueChipRow.implicitWidth + Style.spacing.lg * 2
                        height: Style.space(20)
                        radius: root.softRadius
                        color: Util.alpha(row.chipColor, 0.14)
                        Row {
                          id: dueChipRow
                          anchors.centerIn: parent
                          spacing: Style.spacing.sm
                          Glyph {
                            anchors.verticalCenter: parent.verticalCenter
                            text: row.done ? "\uf00c" : (row.dueInfo.tone === "overdue" ? "\uf071" : "\uf073")
                            color: row.chipColor
                            font.pixelSize: Math.max(8, Style.font.caption - 1)
                          }
                          Text {
                            id: dueChipText
                            anchors.verticalCenter: parent.verticalCenter
                            textFormat: Text.PlainText
                            text: row.sideLabel
                            color: row.chipColor
                            font.family: root.fontFamily
                            font.pixelSize: Style.font.caption
                          }
                        }
                      }

                      IconButton {
                        id: editButton
                        anchors.verticalCenter: parent.verticalCenter
                        visible: !row.done
                        glyph: "\uf044"
                        ink: row.isEditingRow ? root.accent : (slideMouse.containsMouse ? root.foreground : Util.alpha(root.muted, 0.7))
                        hotInk: root.accent
                        z: 2
                        onClicked: root.startEditTask(row.task)
                      }

                      IconButton {
                        anchors.verticalCenter: parent.verticalCenter
                        visible: row.done
                        glyph: "\uf0e2"
                        ink: root.muted
                        hotInk: root.accent
                        z: 2
                        onClicked: root.uncompleteTask(row.task.id)
                      }
                    }
                  }
                }
              }
            }

            Rectangle {
              visible: sectionsFlick.interactive
              x: sectionsFlick.width - width
              y: sectionsFlick.contentY + sectionsFlick.visibleArea.yPosition * sectionsFlick.height
              width: Style.space(3)
              height: Math.max(Style.space(24), sectionsFlick.visibleArea.heightRatio * sectionsFlick.height)
              radius: width / 2
              color: Util.alpha(root.foreground, 0.22)
            }
          }

          // ── Key hints; the delete confirm replaces them while armed ──
          Column {
            width: parent.width
            spacing: Style.spacing.sm

            Text {
              width: parent.width
              visible: root.armedDeleteId !== ""
              textFormat: Text.PlainText
              text: TodoModel.deleteArmedCopy(root.armedTitle)
              color: root.danger
              wrapMode: Text.WordWrap
              font.family: root.fontFamily
              font.pixelSize: Style.font.caption
            }

            Flow {
              width: parent.width
              spacing: Style.spacing.md
              visible: root.armedDeleteId === ""

              Repeater {
                model: TodoModel.keyHints(root.filter)
                Row {
                  required property var modelData
                  spacing: Style.spacing.sm
                  Rectangle {
                    anchors.verticalCenter: parent.verticalCenter
                    height: Style.space(18)
                    width: Math.max(height, keyText.implicitWidth + Style.spacing.md * 2)
                    radius: root.softRadius
                    color: Util.alpha(root.foreground, 0.06)
                    border.width: 1
                    border.color: root.hairline
                    Text {
                      id: keyText
                      anchors.centerIn: parent
                      textFormat: Text.PlainText
                      text: modelData.k
                      color: root.foreground
                      font.family: root.fontFamily
                      font.pixelSize: Math.max(8, Style.font.caption - 1)
                    }
                  }
                  Text {
                    anchors.verticalCenter: parent.verticalCenter
                    textFormat: Text.PlainText
                    text: modelData.t
                    color: root.muted
                    font.family: root.fontFamily
                    font.pixelSize: Style.font.caption
                  }
                }
              }
            }
          }
        }
      }
    }

    // While the picker is up, a click anywhere outside it closes just the
    // picker (first click), keeping the overlay itself for the next one.
    MouseArea {
      anchors.fill: parent
      visible: root.pickerOpen
      onClicked: root.closePicker()
    }

    // The date/time picker: a month grid plus hour/minute steppers, hung under
    // the Due field like a dropdown. Typing in the field stays the fast path;
    // this is the click path.
    BorderSurface {
      id: pickerCard
      visible: root.pickerOpen
      width: root.contentMargin * 2 + 7 * root.pickerCellSize + 6 * root.pickerGap + pickerCard.borderLeft + pickerCard.borderRight
      height: pickerColumn.implicitHeight + pickerCard.contentTopInset + pickerCard.contentBottomInset
      x: card.x + card.contentLeftInset + listColumn.x + composerCard.x + composerForm.x + dueRow.x
      y: card.y + card.contentTopInset + listColumn.y + composerCard.y + composerForm.y + dueRow.y + dueRow.height + root.gap
      radius: root.cornerRadius
      color: root.background
      borderSpec: root.borderSpec
      padding: root.contentMargin

      MouseArea { anchors.fill: parent; onClicked: {} }

      Column {
        id: pickerColumn
        anchors.fill: parent
        anchors.topMargin: pickerCard.contentTopInset
        anchors.rightMargin: pickerCard.contentRightInset
        anchors.bottomMargin: pickerCard.contentBottomInset
        anchors.leftMargin: pickerCard.contentLeftInset
        spacing: Style.spacing.lg

        Item {
          id: pickerHeader
          width: parent.width
          height: Style.space(26)

          IconButton {
            id: pickerPrevButton
            anchors.left: parent.left
            glyph: "\uf053"
            onClicked: root.shiftMonth(-1)
          }
          Text {
            anchors.centerIn: parent
            textFormat: Text.PlainText
            text: TodoModel.MONTHS_LONG[root.pickerViewMonth - 1] + " " + root.pickerViewYear
            color: root.foreground
            font.family: root.fontFamily
            font.pixelSize: Style.font.body
            font.bold: true
          }
          IconButton {
            id: pickerNextButton
            anchors.right: parent.right
            glyph: "\uf054"
            onClicked: root.shiftMonth(1)
          }
        }

        Row {
          spacing: root.pickerGap

          Repeater {
            model: TodoModel.WEEKDAY_INITIALS

            delegate: Text {
              required property var modelData
              width: root.pickerCellSize
              horizontalAlignment: Text.AlignHCenter
              textFormat: Text.PlainText
              text: modelData
              color: root.muted
              font.family: root.fontFamily
              font.pixelSize: Style.font.caption
              font.bold: true
            }
          }
        }

        Grid {
          columns: 7
          spacing: root.pickerGap

          Repeater {
            model: root.pickerCells

            delegate: Rectangle {
              id: dayCell
              required property var modelData
              readonly property bool selected: modelData.year === root.pickerYear
                && modelData.month === root.pickerMonth && modelData.day === root.pickerDay

              width: root.pickerCellSize
              height: root.pickerCellSize
              radius: root.softRadius
              color: dayCell.selected
                ? root.accent
                : (dayMouse.containsMouse ? root.surfaceHot : "transparent")
              border.width: modelData.isToday && !dayCell.selected ? 1 : 0
              border.color: Util.alpha(root.accent, 0.6)

              Text {
                anchors.centerIn: parent
                textFormat: Text.PlainText
                text: dayCell.modelData.day
                color: dayCell.selected
                  ? root.background
                  : (dayCell.modelData.isToday ? root.accent : (dayCell.modelData.inMonth ? root.foreground : Qt.darker(root.foreground, 2.4)))
                font.family: root.fontFamily
                font.pixelSize: Style.font.bodySmall
                font.bold: dayCell.selected || dayCell.modelData.isToday
              }

              MouseArea {
                id: dayMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: root.pickDay(dayCell.modelData.key)
              }
            }
          }
        }

        Rectangle {
          width: parent.width
          height: 1
          color: root.hairline
        }

        Item {
          width: parent.width
          height: Style.space(26)

          Row {
            anchors.left: parent.left
            anchors.verticalCenter: parent.verticalCenter
            spacing: Style.spacing.md
            Glyph {
              anchors.verticalCenter: parent.verticalCenter
              text: "\uf017"
              color: root.accent
            }
            SectionLabel { anchors.verticalCenter: parent.verticalCenter; text: "TIME" }
          }

          Row {
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            spacing: Style.spacing.xs

            IconButton { glyph: "\uf053"; onClicked: root.adjustHour(-1) }
            Text {
              width: Style.space(24)
              horizontalAlignment: Text.AlignHCenter
              anchors.verticalCenter: parent.verticalCenter
              textFormat: Text.PlainText
              text: TodoModel.pad2(root.pickerHour)
              color: root.foreground
              font.family: root.fontFamily
              font.pixelSize: Style.font.body
              font.bold: true
            }
            IconButton { glyph: "\uf054"; onClicked: root.adjustHour(1) }
            Text {
              anchors.verticalCenter: parent.verticalCenter
              textFormat: Text.PlainText
              text: ":"
              color: root.muted
              font.family: root.fontFamily
              font.pixelSize: Style.font.body
            }
            IconButton { glyph: "\uf053"; onClicked: root.adjustMinute(-5) }
            Text {
              width: Style.space(24)
              horizontalAlignment: Text.AlignHCenter
              anchors.verticalCenter: parent.verticalCenter
              textFormat: Text.PlainText
              text: TodoModel.pad2(root.pickerMinute)
              color: root.foreground
              font.family: root.fontFamily
              font.pixelSize: Style.font.body
              font.bold: true
            }
            IconButton { glyph: "\uf054"; onClicked: root.adjustMinute(5) }
          }
        }

        Row {
          anchors.right: parent.right
          spacing: Style.spacing.md
          ActionButton { text: "Today"; onClicked: root.pickToday() }
          ActionButton { text: "Clear"; onClicked: root.clearDue() }
          ActionButton { text: "Set"; primary: true; onClicked: root.applyPicker() }
        }
      }
    }
  }
}
