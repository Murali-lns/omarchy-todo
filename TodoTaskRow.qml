import QtQuick
import qs.Commons
import "TodoModel.js" as TodoModel

// One line of the list: a section heading or a task. Click edits, the ring
// completes, a left slide deletes; the quieter actions appear under the pointer
// or on the row the keyboard is on.
Item {
  id: row
  required property var modelData
  required property int index
  required property var theme
  property string view: "today"
  property var now: new Date()
  property bool selected: false
  property bool armed: false        // first delete press landed here
  property bool editing: false

  signal chosen()
  signal toggled()
  signal editRequested()
  signal deleteRequested()
  signal priorityRequested()
  signal snoozeRequested()

  readonly property bool isHeader: modelData.kind === "header"
  readonly property bool done: view === "completed" && !isHeader
  readonly property var task: (!isHeader && modelData.task) || ({ id: "", title: "", due: "", priority: 4, completed_at: "" })
  readonly property int level: TodoModel.priorityOf(task)
  readonly property color levelInk: done ? theme.muted : theme.priorityInk(level)
  readonly property var dueInfo: TodoModel.rowDue(task.due, view, now)
  readonly property string sideLabel: done ? TodoModel.formatCompleted(task.completed_at, now).label : dueInfo.label
  readonly property bool hot: bodyMouse.containsMouse || ringMouse.containsMouse || priorityMouse.containsMouse
    || snoozeMouse.containsMouse
  readonly property int slideLimit: Style.space(96)
  readonly property int slideTrigger: Style.space(56)
  property real slideX: 0

  height: isHeader ? headText.implicitHeight + (index > 0 ? Style.space(18) : Style.spacing.xs) + Style.spacing.sm
                   : Style.space(40)
  clip: true

  TodoText {
    id: headText
    theme: row.theme
    visible: row.isHeader
    x: Style.space(10)
    anchors.bottom: parent.bottom
    anchors.bottomMargin: Style.spacing.sm
    text: row.isHeader ? String(row.modelData.label || "") : ""
    color: row.modelData.tone === "overdue" ? theme.danger : theme.muted
    font.pixelSize: Style.font.bodySmall
    font.bold: true
  }

  // Revealed behind a left slide.
  Rectangle {
    visible: !row.isHeader && row.slideX < 0
    anchors.right: parent.right
    anchors.top: parent.top
    anchors.bottom: parent.bottom
    width: Math.max(0, -row.slideX)
    radius: row.theme.innerRadius
    color: row.slideX <= -row.slideTrigger ? row.theme.danger : Util.alpha(row.theme.danger, 0.55)
    TodoText {
      theme: row.theme
      anchors.centerIn: parent
      visible: parent.width > Style.space(48)
      text: "Delete"
      color: theme.background
      font.pixelSize: Style.font.caption
      font.bold: true
    }
  }

  Item {
    visible: !row.isHeader
    x: row.slideX
    width: parent.width
    height: parent.height

    Rectangle {
      anchors.fill: parent
      radius: row.theme.innerRadius
      color: row.slideX < 0 ? row.theme.background
        : row.armed ? Util.alpha(row.theme.danger, 0.14)
        : row.editing || row.selected ? Util.alpha(row.theme.accent, 0.11)
        : row.hot ? row.theme.surfaceHot : "transparent"
      Behavior on color { ColorAnimation { duration: 120 } }
    }
    // Keyboard cursor: an edge bar, so it reads without relying on the tint.
    Rectangle {
      visible: row.selected
      anchors.verticalCenter: parent.verticalCenter
      width: Style.space(3)
      height: parent.height - Style.spacing.md * 2
      radius: width / 2
      color: row.armed ? row.theme.danger : row.theme.accent
    }

    MouseArea {
      id: bodyMouse
      anchors.fill: parent
      hoverEnabled: true
      preventStealing: true
      cursorShape: row.done ? Qt.ArrowCursor : Qt.PointingHandCursor
      property real originX: 0
      property real originY: 0
      property bool sliding: false
      onPressed: function(mouse) { originX = mouse.x; originY = mouse.y; sliding = false }
      onPositionChanged: function(mouse) {
        if (!pressed) return
        var dx = mouse.x - originX
        var dy = mouse.y - originY
        if (!sliding) {
          if (Math.abs(dy) > 8 && Math.abs(dy) > Math.abs(dx)) return
          if (dx > -8) return
          sliding = true
        }
        row.slideX = Math.max(-row.slideLimit, Math.min(0, dx))
      }
      onReleased: {
        if (sliding && row.slideX <= -row.slideTrigger) row.deleteRequested()
        row.slideX = 0
      }
      onCanceled: { row.slideX = 0; sliding = false }
      onClicked: {
        if (sliding) { sliding = false; return }
        row.chosen()
        if (!row.done) row.editRequested()
      }
    }

    // Todoist-style check: a ring tinted by priority.
    Item {
      id: ringArea
      width: Style.space(40)
      height: parent.height
      Rectangle {
        width: Style.space(18)
        height: width
        radius: width / 2
        anchors.centerIn: parent
        color: row.done ? row.levelInk
          : Util.alpha(row.levelInk, ringMouse.containsMouse ? 0.28 : (row.level < 4 ? 0.12 : 0))
        border.width: Math.max(1.5, Style.space(1.5))
        border.color: row.done || row.level < 4 ? row.levelInk : Util.alpha(row.theme.foreground, 0.4)
        Behavior on color { ColorAnimation { duration: 140 } }
        TodoGlyph {
          theme: row.theme
          anchors.centerIn: parent
          visible: row.done || ringMouse.containsMouse
          text: "\uf00c"
          color: row.done ? theme.background : row.levelInk
          font.pixelSize: Math.max(8, Style.font.caption - 1)
        }
      }
      MouseArea {
        id: ringMouse
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: { row.chosen(); row.toggled() }
      }
    }

    TodoText {
      theme: row.theme
      anchors.left: ringArea.right
      anchors.right: side.left
      anchors.rightMargin: Style.spacing.lg
      anchors.verticalCenter: parent.verticalCenter
      text: row.task.title || ""
      elide: Text.ElideRight
      color: row.done ? theme.muted : theme.foreground
      font.strikeout: row.done
    }

    Row {
      id: side
      anchors.right: parent.right
      anchors.rightMargin: Style.space(10)
      anchors.verticalCenter: parent.verticalCenter
      spacing: Style.space(10)

      // Late, or simply not today: one click moves it on.
      Rectangle {
        anchors.verticalCenter: parent.verticalCenter
        visible: !row.done && (row.hot || row.selected)
        width: snoozeText.implicitWidth + Style.spacing.lg * 2
        height: Style.space(22)
        radius: row.theme.softRadius
        color: snoozeMouse.containsMouse ? Util.alpha(row.theme.accent, 0.22) : row.theme.surfaceHot
        TodoText {
          id: snoozeText
          theme: row.theme
          anchors.centerIn: parent
          text: TodoModel.snoozeLabel(row.task.due, row.now)
          font.pixelSize: Style.font.caption
        }
        MouseArea {
          id: snoozeMouse
          anchors.fill: parent
          hoverEnabled: true
          cursorShape: Qt.PointingHandCursor
          onClicked: row.snoozeRequested()
        }
      }

      // Priority flag; click cycles P4 -> P1. P4 shows only when wanted.
      Item {
        anchors.verticalCenter: parent.verticalCenter
        visible: !row.done && (row.level < 4 || row.hot)
        width: priorityText.implicitWidth
        height: Style.space(22)
        TodoText {
          id: priorityText
          theme: row.theme
          anchors.centerIn: parent
          text: "\uf024 P" + row.level
          color: priorityMouse.containsMouse ? theme.foreground : row.levelInk
          font.pixelSize: Style.font.caption
          font.bold: row.level < 4
        }
        MouseArea {
          id: priorityMouse
          anchors.fill: parent
          anchors.margins: -Style.spacing.sm
          hoverEnabled: true
          cursorShape: Qt.PointingHandCursor
          onClicked: row.priorityRequested()
        }
      }

      TodoText {
        theme: row.theme
        anchors.verticalCenter: parent.verticalCenter
        visible: text !== ""
        text: row.sideLabel
        color: !row.done && row.dueInfo.tone === "overdue" ? theme.danger : theme.muted
        font.pixelSize: Style.font.bodySmall
      }

      TodoIconButton {
        theme: row.theme
        anchors.verticalCenter: parent.verticalCenter
        visible: row.done
        glyph: "\uf0e2"
        hotInk: theme.accent
        onClicked: row.toggled()
      }
    }
  }
}
