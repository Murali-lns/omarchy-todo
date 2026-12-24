import QtQuick
import qs.Commons

// The left rail: what day it is, the four views with their counts, and how much
// of today is done. It never scrolls and never changes width between views.
Item {
  id: rail
  required property var theme
  property string dayName: ""
  property string dateText: ""
  property string view: "today"
  property var views: []            // [{ value, label, glyph, count, late }]
  property int doneToday: 0
  property int totalToday: 0
  readonly property real ratio: totalToday > 0 ? doneToday / totalToday : 0
  signal picked(string view)

  Column {
    id: heading
    width: parent.width
    spacing: Style.spacing.xxs
    TodoText { theme: rail.theme; text: rail.dayName; font.pixelSize: Style.font.heading; font.bold: true }
    TodoText { theme: rail.theme; text: rail.dateText; color: theme.muted; font.pixelSize: Style.font.bodySmall }
  }

  Column {
    anchors.top: heading.bottom
    anchors.topMargin: Style.space(18)
    width: parent.width
    spacing: Style.spacing.xxs

    Repeater {
      model: rail.views

      Rectangle {
        id: entry
        required property var modelData
        readonly property bool chosen: rail.view === modelData.value
        width: parent.width
        height: Style.space(34)
        radius: rail.theme.innerRadius
        color: chosen ? Util.alpha(rail.theme.accent, 0.14) : (mouse.containsMouse ? rail.theme.surfaceHot : "transparent")
        Behavior on color { ColorAnimation { duration: 120 } }

        TodoGlyph {
          id: mark
          theme: rail.theme
          x: Style.space(10)
          width: Style.space(16)
          anchors.verticalCenter: parent.verticalCenter
          text: entry.modelData.glyph
          color: entry.chosen ? rail.theme.accent : rail.theme.muted
        }
        TodoText {
          theme: rail.theme
          anchors.left: mark.right
          anchors.leftMargin: Style.space(10)
          anchors.verticalCenter: parent.verticalCenter
          text: entry.modelData.label
          font.bold: entry.chosen
        }
        TodoText {
          theme: rail.theme
          anchors.right: parent.right
          anchors.rightMargin: Style.space(10)
          anchors.verticalCenter: parent.verticalCenter
          visible: entry.modelData.count > 0
          text: String(entry.modelData.count)
          // Red only when something in that view is already late.
          color: entry.modelData.late ? rail.theme.danger : rail.theme.muted
          font.pixelSize: Style.font.bodySmall
          font.bold: !!entry.modelData.late
        }
        MouseArea {
          id: mouse
          anchors.fill: parent
          hoverEnabled: true
          cursorShape: Qt.PointingHandCursor
          onClicked: rail.picked(String(entry.modelData.value))
        }
      }
    }
  }

  Column {
    visible: rail.totalToday > 0
    anchors.bottom: parent.bottom
    width: parent.width
    spacing: Style.spacing.md
    TodoText {
      theme: rail.theme
      text: rail.ratio >= 1 ? "All done today" : rail.doneToday + " of " + rail.totalToday + " done today"
      color: rail.ratio >= 1 ? theme.accent : theme.muted
      font.pixelSize: Style.font.caption
    }
    Rectangle {
      width: parent.width
      height: Math.max(3, Style.space(4))
      radius: height / 2
      color: Util.alpha(rail.theme.foreground, 0.08)
      Rectangle {
        width: rail.ratio > 0 ? Math.max(parent.height, parent.width * rail.ratio) : 0
        height: parent.height
        radius: parent.radius
        color: rail.theme.accent
        Behavior on width { NumberAnimation { duration: 320; easing.type: Easing.OutCubic } }
      }
    }
  }
}
