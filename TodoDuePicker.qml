import QtQuick
import qs.Commons
import qs.Ui
import "TodoModel.js" as TodoModel

// The date/time picker: a month grid plus hour/minute steppers, hung under the
// Due field like a dropdown. Typing in the field stays the fast path; this is
// the click path. It edits a draft and hands back text the field understands.
BorderSurface {
  id: picker
  required property var theme
  property bool open: false
  property var now: new Date()

  readonly property int cellSize: Style.space(30)
  readonly property int gap: Style.space(4)
  property int viewYear: now.getFullYear()
  property int viewMonth: now.getMonth() + 1
  property int year: now.getFullYear()
  property int month: now.getMonth() + 1
  property int day: now.getDate()
  property int hour: 9
  property int minute: 0
  readonly property var cells: TodoModel.calendarCells(viewYear, viewMonth, now)

  signal picked(string draft)

  // Opens on whatever the field already means, so re-picking an existing due
  // edits it instead of starting over; a fresh field starts at today 09:00.
  function openFor(text, current) {
    now = current
    var parsed = TodoModel.parseDue(text, now)
    var base = parsed.ok && parsed.value !== "" ? TodoModel.parseValue(parsed.value) : null
    if (base) {
      year = base.year
      month = base.month
      day = base.day
      hour = base.hours
      minute = base.minutes
      viewYear = year
      viewMonth = month
    } else {
      pickToday()
      hour = 9
      minute = 0
    }
    open = true
  }

  function shiftMonth(delta) {
    var step = Number(delta)
    if (!isFinite(step) || step === 0) return
    var nextMonth = viewMonth + step
    var nextYear = viewYear
    while (nextMonth < 1) { nextMonth += 12; nextYear -= 1 }
    while (nextMonth > 12) { nextMonth -= 12; nextYear += 1 }
    viewMonth = nextMonth
    viewYear = nextYear
  }

  function pickDay(key) {
    var parts = TodoModel.parseValue(String(key) + "T00:00")
    if (!parts) return
    year = parts.year
    month = parts.month
    day = parts.day
  }

  function pickToday() {
    viewYear = now.getFullYear()
    viewMonth = now.getMonth() + 1
    year = viewYear
    month = viewMonth
    day = now.getDate()
  }

  function adjustHour(delta) { hour = (hour + Number(delta) + 24) % 24 }
  function adjustMinute(delta) { minute = ((minute + Number(delta)) % 60 + 60) % 60 }

  function finish(draft) {
    open = false
    picked(draft)
  }
  function apply() { finish(TodoModel.dueDraftFor(year, month, day, hour, minute, now)) }

  visible: open
  width: padding * 2 + 7 * cellSize + 6 * gap + borderLeft + borderRight
  height: body.implicitHeight + contentTopInset + contentBottomInset
  radius: theme.cornerRadius
  color: Qt.rgba(theme.background.r, theme.background.g, theme.background.b, 1)
  borderSpec: theme.borderSpec
  padding: Style.spacing.panelPadding

  MouseArea { anchors.fill: parent; onClicked: {} }

  Column {
    id: body
    anchors.fill: parent
    anchors.topMargin: picker.contentTopInset
    anchors.rightMargin: picker.contentRightInset
    anchors.bottomMargin: picker.contentBottomInset
    anchors.leftMargin: picker.contentLeftInset
    spacing: Style.spacing.lg

    Item {
      id: pickerHeader
      width: parent.width
      height: Style.space(26)

      TodoIconButton {
        id: pickerPrevButton
        theme: picker.theme
        anchors.left: parent.left
        glyph: "\uf053"
        onClicked: picker.shiftMonth(-1)
      }
      TodoText {
        theme: picker.theme
        anchors.centerIn: parent
        text: TodoModel.MONTHS_LONG[picker.viewMonth - 1] + " " + picker.viewYear
        color: picker.theme.foreground
        font.pixelSize: Style.font.body
        font.bold: true
      }
      TodoIconButton {
        id: pickerNextButton
        theme: picker.theme
        anchors.right: parent.right
        glyph: "\uf054"
        onClicked: picker.shiftMonth(1)
      }
    }

    Row {
      spacing: picker.gap

      Repeater {
        model: TodoModel.WEEKDAY_INITIALS
        delegate: TodoText {
          theme: picker.theme
          required property var modelData
          width: picker.cellSize
          horizontalAlignment: Text.AlignHCenter
          text: modelData
          color: picker.theme.muted
          font.pixelSize: Style.font.caption
          font.bold: true
        }
      }
    }

    Grid {
      columns: 7
      spacing: picker.gap

      Repeater {
        model: picker.cells
        delegate: Rectangle {
          id: dayCell
          required property var modelData
          readonly property bool selected: modelData.year === picker.year
            && modelData.month === picker.month && modelData.day === picker.day
          width: picker.cellSize
          height: picker.cellSize
          radius: picker.theme.softRadius
          color: dayCell.selected
            ? picker.theme.accent
            : (dayMouse.containsMouse ? picker.theme.surfaceHot : "transparent")
          border.width: modelData.isToday && !dayCell.selected ? 1 : 0
          border.color: Util.alpha(picker.theme.accent, 0.6)

          TodoText {
            theme: picker.theme
            anchors.centerIn: parent
            text: dayCell.modelData.day
            color: dayCell.selected
              ? picker.theme.background
              : (dayCell.modelData.isToday ? picker.theme.accent : (dayCell.modelData.inMonth ? picker.theme.foreground : Qt.darker(picker.theme.foreground, 2.4)))
            font.pixelSize: Style.font.bodySmall
            font.bold: dayCell.selected || dayCell.modelData.isToday
          }

          MouseArea {
            id: dayMouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: picker.pickDay(dayCell.modelData.key)
          }
        }
      }
    }

    Rectangle {
      width: parent.width
      height: 1
      color: picker.theme.hairline
    }

    Item {
      width: parent.width
      height: Style.space(26)

      Row {
        anchors.left: parent.left
        anchors.verticalCenter: parent.verticalCenter
        spacing: Style.spacing.md
        TodoGlyph {
          theme: picker.theme
          anchors.verticalCenter: parent.verticalCenter
          text: "\uf017"
          color: picker.theme.accent
        }
        TodoText { theme: picker.theme; anchors.verticalCenter: parent.verticalCenter; text: "Time"; color: theme.muted; font.pixelSize: Style.font.bodySmall }
      }

      Row {
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        spacing: Style.spacing.xs

        TodoIconButton { theme: picker.theme; glyph: "\uf053"; onClicked: picker.adjustHour(-1) }
        TodoText {
          theme: picker.theme
          width: Style.space(24)
          horizontalAlignment: Text.AlignHCenter
          anchors.verticalCenter: parent.verticalCenter
          text: TodoModel.pad2(picker.hour)
          color: picker.theme.foreground
          font.pixelSize: Style.font.body
          font.bold: true
        }
        TodoIconButton { theme: picker.theme; glyph: "\uf054"; onClicked: picker.adjustHour(1) }
        TodoText {
          theme: picker.theme
          anchors.verticalCenter: parent.verticalCenter
          text: ":"
          color: picker.theme.muted
          font.pixelSize: Style.font.body
        }
        TodoIconButton { theme: picker.theme; glyph: "\uf053"; onClicked: picker.adjustMinute(-5) }
        TodoText {
          theme: picker.theme
          width: Style.space(24)
          horizontalAlignment: Text.AlignHCenter
          anchors.verticalCenter: parent.verticalCenter
          text: TodoModel.pad2(picker.minute)
          color: picker.theme.foreground
          font.pixelSize: Style.font.body
          font.bold: true
        }
        TodoIconButton { theme: picker.theme; glyph: "\uf054"; onClicked: picker.adjustMinute(5) }
      }
    }

    Row {
      anchors.right: parent.right
      spacing: Style.spacing.md
      TodoActionButton { theme: picker.theme; text: "Today"; onClicked: picker.pickToday() }
      TodoActionButton { theme: picker.theme; text: "Clear"; onClicked: picker.finish("") }
      TodoActionButton { theme: picker.theme; text: "Set"; primary: true; onClicked: picker.apply() }
    }
  }
}
