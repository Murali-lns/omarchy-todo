import QtQuick
import qs.Commons

// Primary / secondary action button.
Rectangle {
  id: button
  required property var theme
  property string text: ""
  property string glyph: ""
  property bool primary: false
  signal clicked()

  implicitWidth: label.implicitWidth + Style.spacing.xxl * 2
  implicitHeight: Style.space(32)
  radius: theme.innerRadius
  color: primary
    ? (mouse.containsMouse ? Qt.lighter(theme.accent, 1.12) : theme.accent)
    : (mouse.containsMouse ? theme.surfaceHot : theme.surface)
  border.width: primary ? 0 : 1
  border.color: theme.hairline
  Behavior on color { ColorAnimation { duration: 120 } }

  Row {
    id: label
    anchors.centerIn: parent
    spacing: Style.spacing.md
    TodoGlyph {
      theme: button.theme
      anchors.verticalCenter: parent.verticalCenter
      visible: button.glyph !== ""
      text: button.glyph
      color: button.primary ? button.theme.background : button.theme.foreground
    }
    TodoText {
      theme: button.theme
      anchors.verticalCenter: parent.verticalCenter
      text: button.text
      color: button.primary ? button.theme.background : button.theme.foreground
      font.pixelSize: Style.font.bodySmall
      font.bold: button.primary
    }
  }
  MouseArea {
    id: mouse
    anchors.fill: parent
    hoverEnabled: true
    cursorShape: Qt.PointingHandCursor
    onClicked: button.clicked()
  }
}
