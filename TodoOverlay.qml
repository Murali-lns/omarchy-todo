import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import QtQuick
import qs.Commons
import qs.Ui
import "TodoModel.js" as TodoModel

// Todoist-style quick add and task list for the Omarchy shell.
//
// Shape contract for `omarchy-shell shell summon/hide/toggle <id>`:
//   open(payloadJson)  shows the overlay — the add screen while nothing is
//                      left to do, the task list once tasks exist
//   close()            hides it (the shell's hide path calls this)
//   dismiss()          hides through the shell so its open state stays in sync
//   opened             the shell's isPluginOpen() reads this
//
// Tasks live in a private local store (bin/todo_store.py); nothing leaves
// this machine.
Item {
  id: root

  property string omarchyPath: Quickshell.env("OMARCHY_PATH")
  property var shell: null
  property var manifest: null
  property var service: null

  readonly property string pluginId: (root.manifest && root.manifest.id) || "io.github.murali-lns.todo"
  readonly property string python: "/usr/bin/python3"
  readonly property string storeScript: Qt.resolvedUrl("bin/todo_store.py").toString().replace(/^file:\/\//, "")

  property bool opened: false
  property string view: "add"           // "add" | "list"
  property bool forceAddView: false     // payload {"view":"add"} wants the add screen
  property string errorText: ""
  property string reminder: TodoModel.DEFAULT_REMINDER
  property var snapshot: ({ count: 0, remaining: [], upcoming: [] })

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
  readonly property var pickerCells: TodoModel.calendarCells(root.pickerViewYear, root.pickerViewMonth, new Date())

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
  readonly property int cardWidth: Math.min(Style.space(400), panel.width - Style.gapsOut * 2)
  readonly property int listMaxHeight: Style.space(400)
  readonly property int addCardHeight: addColumn.implicitHeight + card.contentTopInset + card.contentBottomInset
  readonly property int listCardHeight: Math.min(listColumn.implicitHeight + card.contentTopInset + card.contentBottomInset, panel.height - Style.gapsOut * 2)

  // ---- Lifecycle ---------------------------------------------------------

  function open(payloadJson) {
    var payload = ({})
    try { payload = JSON.parse(payloadJson || "{}") } catch (e) { payload = ({}) }
    if (payload && payload.fontFamily) root.fontFamily = payload.fontFamily

    root.opened = true
    root.errorText = ""
    root.resetForm()
    // {"view": "add"} — the bar icon's right-click quick capture — forces the
    // add screen; otherwise decide from the last known snapshot so the right
    // screen is up before the first pull lands, and an empty list opens
    // straight onto Add Task.
    root.forceAddView = !!payload && String(payload.view || "") === "add"
    root.view = root.forceAddView ? "add" : (root.snapshot.count > 0 ? "list" : "add")
    root.refresh()
    Qt.callLater(function() { root.focusForView() })
  }

  function close() {
    root.opened = false
  }

  function dismiss() {
    root.opened = false
    if (root.shell && typeof root.shell.hide === "function")
      root.shell.hide(root.pluginId)
  }

  function toggle() {
    if (root.opened) root.dismiss()
    else root.open("{}")
  }

  function focusForView() {
    if (!root.opened) return
    if (root.view === "add") titleField.forceActiveFocus()
    else keyHost.forceActiveFocus()
  }

  function resetForm() {
    titleField.text = ""
    dueField.text = ""
    root.reminder = TodoModel.DEFAULT_REMINDER
    root.pickerOpen = false
  }

  function showAddView() {
    root.errorText = ""
    root.view = "add"
    Qt.callLater(function() { root.focusForView() })
  }

  function showListView() {
    root.forceAddView = false
    root.view = "list"
    Qt.callLater(function() { root.focusForView() })
  }

  function handleEscape() {
    if (root.view === "add" && root.snapshot.count > 0) root.showListView()
    else root.dismiss()
  }

  // ---- Date/time picker --------------------------------------------------

  // Opens on whatever the field already means, so re-picking an existing due
  // edits it instead of starting over; a fresh field starts at today 09:00.
  function openPicker() {
    var now = new Date()
    var parsed = TodoModel.parseDue(dueField.text, now)
    var base = parsed.ok && parsed.value !== "" ? TodoModel.parseValue(parsed.value) : null
    if (base) {
      root.pickerYear = base.year
      root.pickerMonth = base.month
      root.pickerDay = base.day
      root.pickerHour = base.hours
      root.pickerMinute = base.minutes
    } else {
      root.pickerYear = now.getFullYear()
      root.pickerMonth = now.getMonth() + 1
      root.pickerDay = now.getDate()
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
    var now = new Date()
    root.pickerViewYear = now.getFullYear()
    root.pickerViewMonth = now.getMonth() + 1
    root.pickerYear = now.getFullYear()
    root.pickerMonth = now.getMonth() + 1
    root.pickerDay = now.getDate()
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
      root.pickerHour, root.pickerMinute, new Date())
    root.closePicker()
  }

  function clearDue() {
    dueField.text = ""
    root.closePicker()
  }

  // ---- Store access ------------------------------------------------------

  function refresh() {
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
    // The first pull after an open may upgrade the add screen to the list —
    // but never under the user's fingers once they started composing, and
    // never against an explicit {"view":"add"} quick capture.
    if (root.view === "add" && payload.count > 0 && !root.forceAddView
        && titleField.text === "" && dueField.text === "") {
      root.showListView()
    }
  }

  // One action at a time; the store serializes on its own lock and every
  // action ends in a refresh, so a dropped duplicate click cannot lose state.
  function runAction(kind, command) {
    if (actionProcess.running) return
    root.actionKind = kind
    root.errorText = ""
    actionProcess.command = command
    actionProcess.running = true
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
    var parsed = TodoModel.parseDue(dueField.text, new Date())
    if (!parsed.ok) {
      root.errorText = parsed.error
      dueField.forceActiveFocus()
      return
    }
    var args = [root.python, root.storeScript, "add", "--title", title, "--due", parsed.value]
    var minutes = TodoModel.reminderFromUi(root.reminder)
    if (parsed.value !== "" && minutes !== null) args.push("--reminder-minutes", String(minutes))
    root.runAction("add", args)
  }

  function completeTask(taskId) {
    root.runAction("complete", [root.python, root.storeScript, "complete", String(taskId)])
  }

  function deleteTask(taskId) {
    root.runAction("delete", [root.python, root.storeScript, "delete", String(taskId)])
  }

  function handleActionResult(raw) {
    var payload = null
    try { payload = JSON.parse(raw || "") } catch (e) { payload = null }
    if (!payload || payload.ok !== true) {
      root.errorText = (payload && payload.error) ? String(payload.error) : "The task store did not answer"
    } else {
      if (root.actionKind === "add") {
        root.resetForm()
        root.forceAddView = false
        root.view = "list"
        Qt.callLater(function() { root.focusForView() })
      }
      root.errorText = ""
    }
    root.refresh()
  }

  property string actionKind: ""

  // ---- Processes ---------------------------------------------------------

  Process {
    id: listProcess
    command: [root.python, root.storeScript, "list"]
    stdout: StdioCollector {
      id: listOut
      waitForEnd: true
      onStreamFinished: root.handleSnapshot(listOut.text)
    }
  }

  Process {
    id: actionProcess
    stdout: StdioCollector {
      id: actionOut
      waitForEnd: true
      onStreamFinished: root.handleActionResult(actionOut.text)
    }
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
      color: root.scrim
    }

    MouseArea {
      anchors.fill: parent
      onClicked: root.dismiss()
    }

    BorderSurface {
      id: card
      width: root.cardWidth
      height: root.view === "add" ? root.addCardHeight : root.listCardHeight
      radius: root.cornerRadius
      anchors.centerIn: parent
      color: root.background
      borderSpec: root.borderSpec
      padding: root.contentMargin

      MouseArea { anchors.fill: parent; onClicked: {} }

      Item {
        id: keyHost
        anchors.fill: parent
        anchors.topMargin: card.contentTopInset
        anchors.rightMargin: card.contentRightInset
        anchors.bottomMargin: card.contentBottomInset
        anchors.leftMargin: card.contentLeftInset

        // While the list is up this holds focus so Escape reaches the
        // handlers below; the add view hands focus to its title field, and
        // these handlers still see its keys first (BeforeItem, ancestor).
        focus: root.opened && root.view === "list"
        Keys.priority: Keys.BeforeItem
        Keys.onPressed: function(event) {
          if (event.key === Qt.Key_Escape) {
            if (root.pickerOpen) root.closePicker()
            else root.handleEscape()
            event.accepted = true
          } else if ((event.key === Qt.Key_Return || event.key === Qt.Key_Enter)
                     && (event.modifiers & Qt.ControlModifier) && root.view === "add") {
            root.submitAdd()
            event.accepted = true
          }
        }

        // ---- Add view ----------------------------------------------------

        Column {
          id: addColumn
          visible: root.view === "add"
          anchors.left: parent.left
          anchors.right: parent.right
          anchors.top: parent.top
          spacing: root.gap

          Text {
            textFormat: Text.PlainText
            text: "NEW TASK"
            color: root.muted
            font.family: root.fontFamily
            font.pixelSize: Style.font.caption
            font.letterSpacing: 1
            font.bold: true
          }

          TextField {
            id: titleField
            width: parent.width
            activeFocusOnTab: true
            placeholderText: "What needs doing?"
            foreground: root.foreground
            accent: Color.accent
            onAccepted: root.submitAdd()
          }

          Item {
            id: dueRow
            width: parent.width
            height: dueField.implicitHeight

            TextField {
              id: dueField
              width: parent.width
              activeFocusOnTab: true
              rightPadding: Style.spacing.controlPaddingX + Style.space(26)
              placeholderText: "Due (optional) — e.g. tomorrow 18:00"
              foreground: root.foreground
              accent: Color.accent
              onAccepted: root.submitAdd()
            }

            // The click path for a due: opens the calendar + time picker.
            // Typing in the field itself stays the fast path.
            Button {
              id: duePickButton
              anchors.right: parent.right
              anchors.rightMargin: 1
              anchors.verticalCenter: parent.verticalCenter
              text: "\uf073"
              tooltipText: "Pick date & time"
              focusable: false
              fontSize: Style.font.body
              foreground: root.foreground
              accent: Color.accent
              onClicked: root.pickerOpen ? root.closePicker() : root.openPicker()
            }
          }

          Column {
            width: parent.width
            spacing: Style.spacing.labelGap

            Text {
              textFormat: Text.PlainText
              text: "REMINDER"
              color: root.muted
              font.family: root.fontFamily
              font.pixelSize: Style.font.caption
              font.letterSpacing: 1
              font.bold: true
            }

            // A reminder only means something against a due time, so the
            // chips rest until one is typed. 1h is the default lead.
            ButtonGroup {
              options: TodoModel.REMINDER_PRESETS
              value: root.reminder
              foreground: root.foreground
              accent: Color.accent
              fontFamily: root.fontFamily
              fontSize: Style.font.caption
              enabled: dueField.text.trim() !== ""
              opacity: enabled ? 1 : 0.45
              onChanged: function(next) { root.reminder = next }
            }
          }

          Text {
            width: parent.width
            visible: root.errorText !== ""
            textFormat: Text.PlainText
            text: root.errorText
            color: root.danger
            wrapMode: Text.WordWrap
            font.family: root.fontFamily
            font.pixelSize: Style.font.caption
          }

          Button {
            id: addButton
            width: parent.width
            text: "Add Task"
            focusable: true
            bordered: true
            foreground: root.foreground
            accent: Color.accent
            fontFamily: root.fontFamily
            fontSize: Style.font.body
            onClicked: root.submitAdd()
          }
        }

        // ---- List view ---------------------------------------------------

        Column {
          id: listColumn
          visible: root.view === "list"
          anchors.left: parent.left
          anchors.right: parent.right
          anchors.top: parent.top
          spacing: root.gap

          Item {
            width: parent.width
            height: headerRow.implicitHeight

            Row {
              id: headerRow
              spacing: Style.spacing.labelGap

              Text {
                textFormat: Text.PlainText
                text: "TASKS"
                color: root.muted
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
                font.letterSpacing: 1
                font.bold: true
              }

              Text {
                textFormat: Text.PlainText
                text: String(root.snapshot.count)
                color: root.muted
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
              }
            }
          }

          Text {
            width: parent.width
            visible: root.errorText !== ""
            textFormat: Text.PlainText
            text: root.errorText
            color: root.danger
            wrapMode: Text.WordWrap
            font.family: root.fontFamily
            font.pixelSize: Style.font.caption
          }

          Flickable {
            id: sectionsFlick
            width: parent.width
            height: Math.min(sectionsColumn.implicitHeight, root.listMaxHeight)
            contentHeight: sectionsColumn.implicitHeight
            boundsBehavior: Flickable.StopAtBounds
            clip: true
            interactive: contentHeight > height

            Column {
              id: sectionsColumn
              width: sectionsFlick.width
              spacing: root.gap

              Text {
                visible: root.snapshot.remaining.length > 0
                textFormat: Text.PlainText
                text: "REMAINING"
                color: root.muted
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
                font.letterSpacing: 1
                font.bold: true
              }

              Repeater {
                model: root.snapshot.remaining
                delegate: taskRow
              }

              Text {
                visible: root.snapshot.upcoming.length > 0
                textFormat: Text.PlainText
                text: "UPCOMING"
                color: root.muted
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
                font.letterSpacing: 1
                font.bold: true
              }

              Repeater {
                model: root.snapshot.upcoming
                delegate: taskRow
              }

              Text {
                visible: root.snapshot.count === 0
                textFormat: Text.PlainText
                text: "All clear."
                color: root.muted
                font.family: root.fontFamily
                font.pixelSize: Style.font.body
              }
            }
          }

          Button {
            id: addMoreButton
            width: parent.width
            text: "Add Task"
            focusable: true
            bordered: true
            foreground: root.foreground
            accent: Color.accent
            fontFamily: root.fontFamily
            fontSize: Style.font.body
            onClicked: root.showAddView()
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
      x: card.x + card.contentLeftInset + addColumn.x + dueRow.x
      y: card.y + card.contentTopInset + addColumn.y + dueRow.y + dueRow.height + root.gap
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
        spacing: Style.spacing.sm

        Row {
          id: pickerHeader
          width: parent.width
          spacing: Style.spacing.sm

          Button {
            id: pickerPrevButton
            text: "‹"
            focusable: false
            foreground: root.foreground
            accent: Color.accent
            fontFamily: root.fontFamily
            onClicked: root.shiftMonth(-1)
          }

          Item {
            width: pickerHeader.width - pickerPrevButton.implicitWidth - pickerNextButton.implicitWidth - pickerHeader.spacing * 2
            height: pickerPrevButton.implicitHeight

            Text {
              anchors.centerIn: parent
              textFormat: Text.PlainText
              text: TodoModel.MONTHS_LONG[root.pickerViewMonth - 1] + " " + root.pickerViewYear
              color: root.foreground
              font.family: root.fontFamily
              font.pixelSize: Style.font.body
            }
          }

          Button {
            id: pickerNextButton
            text: "›"
            focusable: false
            foreground: root.foreground
            accent: Color.accent
            fontFamily: root.fontFamily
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
              radius: Style.cornerRadius
              color: dayCell.selected
                ? Style.selectedFillFor(root.foreground, Color.accent)
                : (dayMouse.containsMouse ? Style.hoverFillFor(root.foreground, Color.accent) : "transparent")
              border.width: modelData.isToday ? Math.max(1, Style.spacing.hairline) : 0
              border.color: Style.normalBorderFor(root.foreground, Color.accent)

              Text {
                anchors.centerIn: parent
                textFormat: Text.PlainText
                text: dayCell.modelData.day
                color: dayCell.modelData.inMonth ? root.foreground : Qt.darker(root.foreground, 2.4)
                font.family: root.fontFamily
                font.pixelSize: Style.font.bodySmall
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

        Row {
          spacing: Style.spacing.sm

          Text {
            anchors.verticalCenter: parent.verticalCenter
            textFormat: Text.PlainText
            text: "TIME"
            color: root.muted
            font.family: root.fontFamily
            font.pixelSize: Style.font.caption
            font.letterSpacing: 1
            font.bold: true
          }

          Button {
            text: "‹"
            focusable: false
            foreground: root.foreground
            accent: Color.accent
            fontFamily: root.fontFamily
            onClicked: root.adjustHour(-1)
          }

          Text {
            width: Style.space(26)
            horizontalAlignment: Text.AlignHCenter
            anchors.verticalCenter: parent.verticalCenter
            textFormat: Text.PlainText
            text: TodoModel.pad2(root.pickerHour)
            color: root.foreground
            font.family: root.fontFamily
            font.pixelSize: Style.font.body
          }

          Button {
            text: "›"
            focusable: false
            foreground: root.foreground
            accent: Color.accent
            fontFamily: root.fontFamily
            onClicked: root.adjustHour(1)
          }

          Text {
            anchors.verticalCenter: parent.verticalCenter
            textFormat: Text.PlainText
            text: ":"
            color: root.foreground
            font.family: root.fontFamily
            font.pixelSize: Style.font.body
          }

          Button {
            text: "‹"
            focusable: false
            foreground: root.foreground
            accent: Color.accent
            fontFamily: root.fontFamily
            onClicked: root.adjustMinute(-5)
          }

          Text {
            width: Style.space(26)
            horizontalAlignment: Text.AlignHCenter
            anchors.verticalCenter: parent.verticalCenter
            textFormat: Text.PlainText
            text: TodoModel.pad2(root.pickerMinute)
            color: root.foreground
            font.family: root.fontFamily
            font.pixelSize: Style.font.body
          }

          Button {
            text: "›"
            focusable: false
            foreground: root.foreground
            accent: Color.accent
            fontFamily: root.fontFamily
            onClicked: root.adjustMinute(5)
          }
        }

        Row {
          spacing: Style.spacing.sm

          Button {
            text: "Today"
            focusable: false
            foreground: root.foreground
            accent: Color.accent
            fontFamily: root.fontFamily
            fontSize: Style.font.caption
            onClicked: root.pickToday()
          }

          Button {
            text: "Clear"
            focusable: false
            foreground: root.foreground
            accent: Color.accent
            fontFamily: root.fontFamily
            fontSize: Style.font.caption
            onClicked: root.clearDue()
          }

          Button {
            text: "Set"
            focusable: false
            bordered: true
            foreground: root.foreground
            accent: Color.accent
            fontFamily: root.fontFamily
            fontSize: Style.font.caption
            onClicked: root.applyPicker()
          }
        }
      }
    }
  }

  // ---- Task row ----------------------------------------------------------

  Component {
    id: taskRow

    Item {
      id: row
      required property var modelData
      width: parent.width
      height: Math.max(Style.space(30), titleText.implicitHeight + Style.spacing.sm)

      readonly property bool hovered: rowMouse.containsMouse
      readonly property var dueInfo: TodoModel.formatDue(modelData.due, new Date())

      Rectangle {
        anchors.fill: parent
        radius: Style.cornerRadius
        color: row.hovered ? Style.hoverFillFor(root.foreground, Color.accent) : "transparent"
      }

      MouseArea {
        id: rowMouse
        anchors.fill: parent
        hoverEnabled: true
        onClicked: {}
      }

      Item {
        id: completeArea
        width: Style.space(30)
        height: parent.height
        anchors.left: parent.left
        anchors.verticalCenter: parent.verticalCenter

        Rectangle {
          width: Style.space(16)
          height: Style.space(16)
          radius: width / 2
          anchors.centerIn: parent
          color: "transparent"
          border.width: Math.max(1, Style.spacing.hairline)
          border.color: completeMouse.containsMouse ? Color.accent : root.muted
        }

        MouseArea {
          id: completeMouse
          anchors.fill: parent
          hoverEnabled: true
          cursorShape: Qt.PointingHandCursor
          onClicked: root.completeTask(row.modelData.id)
        }
      }

      Text {
        id: titleText
        textFormat: Text.PlainText
        anchors.left: completeArea.right
        anchors.right: dueText.left
        anchors.rightMargin: root.gap
        anchors.verticalCenter: parent.verticalCenter
        text: row.modelData.title
        elide: Text.ElideRight
        color: root.foreground
        font.family: root.fontFamily
        font.pixelSize: Style.font.body
      }

      Text {
        id: dueText
        visible: text !== ""
        anchors.right: deleteArea.left
        anchors.rightMargin: root.gap
        anchors.verticalCenter: parent.verticalCenter
        textFormat: Text.PlainText
        text: row.dueInfo.label
        color: row.dueInfo.tone === "overdue" ? root.danger : root.muted
        font.family: root.fontFamily
        font.pixelSize: Style.font.caption
      }

      Item {
        id: deleteArea
        width: Style.space(26)
        height: parent.height
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter

        Text {
          anchors.centerIn: parent
          textFormat: Text.PlainText
          text: "✕"
          color: row.hovered && deleteMouse.containsMouse ? root.danger : root.muted
          opacity: row.hovered ? 1 : 0
          font.family: root.fontFamily
          font.pixelSize: Style.font.caption
        }

        MouseArea {
          id: deleteMouse
          anchors.fill: parent
          hoverEnabled: true
          cursorShape: Qt.PointingHandCursor
          onClicked: root.deleteTask(row.modelData.id)
        }
      }
    }
  }
}
