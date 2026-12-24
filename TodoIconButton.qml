import QtQuick
import qs.Commons

// Small square icon button with a hover tint.
Rectangle {
  id: button
  required property var theme
  property string glyph: ""
  property color ink: theme.muted
  property color hotInk: theme.foreground
  property bool danger: false
  signal clicked()

  width: Style.space(26)
  height: width
  radius: theme.innerRadius
  color: mouse.containsMouse ? (danger ? Util.alpha(theme.danger, 0.16) : theme.surfaceHot) : "transparent"
  Behavior on color { ColorAnimation { duration: 120 } }

  TodoGlyph {
    theme: button.theme
    anchors.centerIn: parent
    text: button.glyph
    color: mouse.containsMouse ? (button.danger ? button.theme.danger : button.hotInk) : button.ink
  }
  MouseArea {
    id: mouse
    anchors.fill: parent
    hoverEnabled: true
    cursorShape: Qt.PointingHandCursor
    onClicked: button.clicked()
  }
}
