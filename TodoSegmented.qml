import QtQuick
import qs.Commons

// Pill-style picker that fills its width: [{ value, label, glyph?, ink? }].
Rectangle {
  id: seg
  required property var theme
  property var options: []
  property string value: ""
  readonly property int pad: Style.spacing.xxs
  readonly property int itemHeight: Style.space(26)
  signal picked(string value)

  implicitHeight: itemHeight + pad * 2
  radius: theme.innerRadius
  color: theme.surface
  border.width: 1
  border.color: theme.hairline

  Row {
    id: items
    x: seg.pad
    anchors.verticalCenter: parent.verticalCenter
    spacing: seg.pad

    Repeater {
      model: seg.options

      Rectangle {
        id: item
        required property var modelData
        readonly property bool chosen: seg.value === String(modelData.value)
        readonly property color ink: modelData.ink !== undefined ? modelData.ink : seg.theme.accent
        height: seg.itemHeight
        width: (seg.width - seg.pad * 2 - items.spacing * (seg.options.length - 1)) / Math.max(1, seg.options.length)
        radius: Math.max(0, seg.theme.innerRadius - 1)
        color: chosen ? Util.alpha(ink, 0.18) : (mouse.containsMouse ? seg.theme.surfaceHot : "transparent")
        border.width: chosen ? 1 : 0
        border.color: Util.alpha(ink, 0.35)
        Behavior on color { ColorAnimation { duration: 140 } }

        Row {
          anchors.centerIn: parent
          spacing: Style.spacing.md
          TodoGlyph {
            theme: seg.theme
            anchors.verticalCenter: parent.verticalCenter
            visible: !!item.modelData.glyph
            text: item.modelData.glyph || ""
            font.pixelSize: Style.font.caption
            color: item.chosen ? item.ink : seg.theme.muted
          }
          TodoText {
            theme: seg.theme
            anchors.verticalCenter: parent.verticalCenter
            text: item.modelData.label
            color: item.chosen ? item.ink : seg.theme.foreground
            font.pixelSize: Style.font.caption
            font.bold: item.chosen
          }
        }
        MouseArea {
          id: mouse
          anchors.fill: parent
          hoverEnabled: true
          cursorShape: seg.enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
          onClicked: seg.picked(String(item.modelData.value))
        }
      }
    }
  }
}
