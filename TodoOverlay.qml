import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import QtQuick
import qs.Commons
import qs.Ui
import "TodoModel.js" as TodoModel

// Todoist-style task surface for the Omarchy shell.
//
// One card of a fixed size: a rail with the four views, and beside it the list
// with an inline "+ Add task" composer. The rows, the rail, the date picker and
// the small controls live in their own Todo*.qml files; this one owns the state,
// the keyboard and the store.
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
  readonly property string viewSubtitle: TodoModel.viewSubtitle(root.filter)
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
  property bool helpOpen: false

  // The date/time picker opens from the Due field's calendar button.
  property alias pickerOpen: duePicker.open

  // ---- Look: every colour comes from the theme object, shared with the parts.
  TodoTheme { id: skin }
  property alias fontFamily: skin.fontFamily
  readonly property int cardWidth: Math.min(Style.space(760), panel.width - Style.gapsOut * 2)
  // One height for every view, so switching never moves the card.
  readonly property int cardHeight: Math.min(Style.space(520), panel.height - Style.gapsOut * 2)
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
  readonly property var viewOptions: [
    { value: "today", label: "Today", glyph: "\uf274", count: root.todayOpen,
      late: TodoModel.lateCount(root.snapshot.remaining, root.now) > 0 },
    { value: "upcoming", label: "Upcoming", glyph: "\uf073", count: root.upcomingOpen },
    { value: "inbox", label: "Inbox", glyph: "\uf01c", count: root.inboxOpen },
    { value: "completed", label: "Completed", glyph: "\uf058", count: 0 }
  ]
  readonly property var priorityOptions: [1, 2, 3, 4].map(function(level) {
    return { value: String(level), label: "P" + level, glyph: "\uf024",
             ink: level === 4 ? skin.foreground : skin.priorityInk(level) }
  })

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
    root.helpOpen = false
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
    root.reminder = TodoModel.reminderForEdit(task)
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
    if (view === "completed" && root.composerOpen) root.closeComposer()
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
    } else if (action === "help") {
      root.helpOpen = !root.helpOpen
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
      } else if (action === "snooze") {
        root.snoozeTask(task)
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

  // Hung under the Due field. Its place is read on opening, because the card
  // does not move while the picker is up.
  function openPicker() {
    var at = dueRow.mapToItem(panel.contentItem, 0, dueRow.height + Style.spacing.md)
    duePicker.x = Math.max(0, Math.min(at.x, panel.width - duePicker.width - Style.gapsOut))
    duePicker.y = Math.max(0, Math.min(at.y, panel.height - duePicker.height - Style.gapsOut))
    duePicker.openFor(dueField.text, root.now)
  }

  function closePicker() {
    root.pickerOpen = false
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
      duePicker.apply()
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
      duePicker.apply()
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

  // Same title, priority and reminder lead; only the day moves on.
  function snoozeTask(task) {
    if (!task || !task.id) return
    var args = [
      root.python, "-I", "-S", root.storeScript, "update", String(task.id),
      "--due", TodoModel.snoozeValue(task.due, new Date()),
      "--priority", String(TodoModel.priorityOf(task))
    ]
    if (typeof task.reminder_minutes === "number") args.push("--reminder-minutes", String(task.reminder_minutes))
    root.runAction("snooze", args, task.title)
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
    // The bar's dot and count should not wait for the next 30 s poll.
    if (root.service && typeof root.service.poll === "function") root.service.poll()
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
      color: Color.menu.scrim
    }

    MouseArea {
      anchors.fill: parent
      onClicked: root.dismiss()
    }

    BorderSurface {
      id: card
      width: root.cardWidth
      height: root.cardHeight
      radius: skin.cornerRadius
      anchors.centerIn: parent
      color: skin.background
      borderSpec: skin.borderSpec
      padding: Style.spacing.panelPadding + Style.spacing.xs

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

        TodoRail {
          id: rail
          theme: skin
          anchors.left: parent.left
          anchors.top: parent.top
          anchors.bottom: parent.bottom
          width: Style.space(168)
          dayName: TodoModel.dayName(root.now)
          dateText: TodoModel.dateText(root.now)
          view: root.filter
          views: root.viewOptions
          doneToday: root.doneToday
          totalToday: root.progressTotal
          onPicked: function(view) { root.setView(view) }
        }

        Rectangle {
          id: divider
          anchors.left: rail.right
          anchors.leftMargin: Style.space(16)
          anchors.top: parent.top
          anchors.bottom: parent.bottom
          width: 1
          color: skin.hairline
        }

        Item {
          id: main
          anchors.left: divider.right
          anchors.leftMargin: Style.space(16)
          anchors.right: parent.right
          anchors.top: parent.top
          anchors.bottom: parent.bottom

          // ── View title, what it holds, close ──
          Item {
            id: head
            width: parent.width
            height: Math.max(titleLabel.implicitHeight, closeButton.height)
            TodoText {
              id: titleLabel
              theme: skin
              anchors.verticalCenter: parent.verticalCenter
              text: root.viewTitle
              font.pixelSize: Style.font.heading
              font.bold: true
            }
            TodoText {
              theme: skin
              anchors.left: titleLabel.right
              anchors.leftMargin: Style.space(10)
              anchors.right: closeButton.left
              anchors.baseline: titleLabel.baseline
              text: root.viewSubtitle
              color: skin.muted
              font.pixelSize: Style.font.bodySmall
              elide: Text.ElideRight
            }
            TodoIconButton {
              id: closeButton
              theme: skin
              anchors.right: parent.right
              anchors.verticalCenter: parent.verticalCenter
              glyph: "\uf00d"
              danger: true
              onClicked: root.dismiss()
            }
          }

          Column {
            id: tools
            anchors.top: head.bottom
            anchors.topMargin: Style.space(12)
            width: parent.width
            spacing: Style.space(10)

            // ── Collapsed quick-add ──
            Rectangle {
              id: addRow
              visible: !root.composerOpen && root.filter !== "completed"
              width: parent.width
              height: Style.space(38)
              radius: skin.innerRadius
              color: addMouse.containsMouse ? Util.alpha(skin.accent, 0.08) : skin.surface
              border.width: 1
              border.color: addMouse.containsMouse ? Util.alpha(skin.accent, 0.45) : skin.hairline
              Behavior on color { ColorAnimation { duration: 140 } }

              TodoGlyph {
                id: addPlus
                theme: skin
                width: Style.space(40)
                anchors.verticalCenter: parent.verticalCenter
                text: "\uf067"
                color: skin.accent
              }
              TodoText {
                theme: skin
                anchors.left: addPlus.right
                anchors.verticalCenter: parent.verticalCenter
                text: "Add task"
                color: addMouse.containsMouse ? skin.accent : skin.muted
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
              height: composerForm.implicitHeight + Style.spacing.xxl * 2
              radius: skin.innerRadius
              color: skin.surface
              border.width: 1
              border.color: Util.alpha(skin.accent, 0.35)

              Column {
                id: composerForm
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.margins: Style.spacing.xxl
                spacing: Style.spacing.xl

                TextField {
                  id: titleField
                  width: parent.width
                  activeFocusOnTab: true
                  placeholderText: root.isEditing ? "Edit task name" : "What needs doing?"
                  font.family: skin.fontFamily
                  font.pixelSize: Style.font.subtitle
                  foreground: skin.foreground
                  accent: skin.accent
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
                    font.family: skin.fontFamily
                    font.pixelSize: Style.font.bodySmall
                    foreground: skin.foreground
                    accent: skin.accent
                    onAccepted: root.submitComposer()
                  }
                  TodoGlyph {
                    theme: skin
                    anchors.left: parent.left
                    anchors.leftMargin: Style.spacing.xl
                    anchors.verticalCenter: parent.verticalCenter
                    text: "\uf017"
                    color: dueField.activeFocus ? skin.accent : skin.muted
                  }
                  TodoIconButton {
                    theme: skin
                    anchors.right: parent.right
                    anchors.rightMargin: Style.spacing.xs
                    anchors.verticalCenter: parent.verticalCenter
                    glyph: "\uf073"
                    ink: root.pickerOpen ? skin.accent : skin.muted
                    hotInk: skin.accent
                    onClicked: root.pickerOpen ? root.closePicker() : root.openPicker()
                  }
                }

                Row {
                  width: parent.width
                  TodoText {
                    id: priorityLabel
                    theme: skin
                    width: Style.space(76)
                    anchors.verticalCenter: parent.verticalCenter
                    text: "Priority"
                    color: skin.muted
                    font.pixelSize: Style.font.bodySmall
                  }
                  TodoSegmented {
                    theme: skin
                    width: parent.width - priorityLabel.width
                    value: root.priority
                    options: root.priorityOptions
                    onPicked: function(next) { root.priority = next }
                  }
                }

                Row {
                  width: parent.width
                  // A reminder counts back from the due time, so it needs one.
                  enabled: dueField.text.trim() !== ""
                  opacity: enabled ? 1 : 0.4
                  TodoText {
                    id: reminderLabel
                    theme: skin
                    width: Style.space(76)
                    anchors.verticalCenter: parent.verticalCenter
                    text: "Remind"
                    color: skin.muted
                    font.pixelSize: Style.font.bodySmall
                  }
                  TodoSegmented {
                    theme: skin
                    width: parent.width - reminderLabel.width
                    value: root.reminder
                    options: TodoModel.REMINDER_PRESETS
                    onPicked: function(next) { root.reminder = next }
                  }
                }

                Item {
                  width: parent.width
                  height: submitButton.implicitHeight
                  TodoText {
                    theme: skin
                    anchors.verticalCenter: parent.verticalCenter
                    text: "Enter saves, Esc closes"
                    color: skin.muted
                    font.pixelSize: Style.font.caption
                  }
                  Row {
                    anchors.right: parent.right
                    spacing: Style.spacing.md
                    TodoActionButton { theme: skin; text: "Cancel"; onClicked: root.closeComposer() }
                    TodoActionButton {
                      id: submitButton
                      theme: skin
                      primary: true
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
              height: errorLabel.implicitHeight + Style.spacing.md * 2
              radius: skin.innerRadius
              color: Util.alpha(skin.danger, 0.12)
              border.width: 1
              border.color: Util.alpha(skin.danger, 0.4)
              TodoGlyph {
                id: errorGlyph
                theme: skin
                anchors.left: parent.left
                anchors.leftMargin: Style.spacing.lg
                anchors.verticalCenter: parent.verticalCenter
                text: "\uf071"
                color: skin.danger
              }
              TodoText {
                id: errorLabel
                theme: skin
                anchors.left: errorGlyph.right
                anchors.leftMargin: Style.spacing.md
                anchors.right: parent.right
                anchors.rightMargin: Style.spacing.lg
                anchors.verticalCenter: parent.verticalCenter
                text: root.errorText
                wrapMode: Text.WordWrap
                font.pixelSize: Style.font.bodySmall
              }
            }
          }

          // ── Empty view ──
          Column {
            visible: root.rows.length === 0 && !root.composerOpen
            anchors.centerIn: sectionsFlick
            width: parent.width
            spacing: Style.spacing.lg
            TodoGlyph {
              theme: skin
              width: parent.width
              text: "\uf00c"
              color: skin.accent
              font.pixelSize: Style.font.display
            }
            TodoText {
              theme: skin
              width: parent.width
              horizontalAlignment: Text.AlignHCenter
              text: root.emptyCopy
              wrapMode: Text.WordWrap
            }
            TodoText {
              theme: skin
              width: parent.width
              horizontalAlignment: Text.AlignHCenter
              visible: root.filter !== "inbox" && root.snapshot.count > 0
              text: TodoModel.elsewhereCopy(root.snapshot.count) + "  \u2192"
              color: skin.accent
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

          // ── Task list ──
          Flickable {
            id: sectionsFlick
            anchors.top: tools.bottom
            anchors.topMargin: Style.space(8)
            anchors.bottom: footer.top
            anchors.bottomMargin: Style.space(8)
            width: parent.width
            contentHeight: sectionsColumn.implicitHeight
            boundsBehavior: Flickable.StopAtBounds
            clip: true
            interactive: contentHeight > height
            flickableDirection: Flickable.VerticalFlick

            Column {
              id: sectionsColumn
              width: sectionsFlick.width - (sectionsFlick.interactive ? Style.space(8) : 0)

              Repeater {
                id: rowRepeater
                model: root.rows

                delegate: TodoTaskRow {
                  width: sectionsColumn.width
                  theme: skin
                  view: root.filter
                  now: root.now
                  selected: root.selectedIndex === index && !root.composerOpen
                  armed: selected && root.armedDeleteId !== "" && root.armedDeleteId === String(task.id)
                  editing: root.editingTaskId !== "" && root.editingTaskId === String(task.id)
                  onChosen: root.selectRow(index)
                  onToggled: done ? root.uncompleteTask(task.id) : root.completeTask(task.id)
                  onEditRequested: root.startEditTask(task, false)
                  onDeleteRequested: root.deleteTask(task.id)
                  onPriorityRequested: root.cyclePriority(task)
                  onSnoozeRequested: root.snoozeTask(task)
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
              color: Util.alpha(skin.foreground, 0.22)
            }
          }

          // ── Key hints; the delete confirm replaces them while armed ──
          Item {
            id: footer
            anchors.bottom: parent.bottom
            width: parent.width
            height: armedText.visible ? armedText.implicitHeight : hints.implicitHeight

            TodoText {
              id: armedText
              theme: skin
              width: parent.width
              visible: root.armedDeleteId !== ""
              text: TodoModel.deleteArmedCopy(root.armedTitle)
              color: skin.danger
              wrapMode: Text.WordWrap
              font.pixelSize: Style.font.bodySmall
            }

            Flow {
              id: hints
              width: parent.width
              spacing: Style.space(12)
              visible: !armedText.visible

              Repeater {
                model: TodoModel.keyHints(root.filter)
                  .filter(function(hint) { return root.helpOpen || hint.core })
                  .concat([{ k: "?", t: root.helpOpen ? "fewer keys" : "all keys" }])
                Row {
                  id: hint
                  required property var modelData
                  spacing: Style.spacing.sm
                  TodoText { theme: skin; text: hint.modelData.k; font.pixelSize: Style.font.caption }
                  TodoText { theme: skin; text: hint.modelData.t; color: skin.muted; font.pixelSize: Style.font.caption }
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

    TodoDuePicker {
      id: duePicker
      theme: skin
      onPicked: function(draft) { dueField.text = draft }
    }
  }
}
