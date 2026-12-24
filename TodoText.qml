import QtQuick
import qs.Commons

// Text in the Todo surface: plain, themed, body size unless told otherwise.
Text {
  required property var theme
  textFormat: Text.PlainText
  color: theme.foreground
  font.family: theme.fontFamily
  font.pixelSize: Style.font.body
}
