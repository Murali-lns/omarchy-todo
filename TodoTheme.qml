import QtQuick
import qs.Commons
import qs.Ui
import "TodoModel.js" as TodoModel

// Every colour and radius the Todo surface uses, derived from the live theme so
// the card follows `omarchy theme set`. Square themes (rounding 0) stay square.
QtObject {
  id: theme

  property string fontFamily: Style.font.menuFamily

  readonly property color background: Color.menu.background
  readonly property color foreground: Color.menu.text
  readonly property color accent: Color.accent
  // Faded, not darkened: darkening makes quiet text the loudest on a light theme.
  readonly property color muted: Util.alpha(foreground, 0.65)
  // Some themes map "urgent" to a cream or grey that reads as normal text, which
  // would make an overdue task look like any other. Those get a plain red.
  readonly property color danger: Color.urgent.hslSaturation > 0.25
    && (Color.urgent.hslHue < 0.09 || Color.urgent.hslHue > 0.9)
    && Color.urgent.hslLightness < 0.85 ? Color.urgent : "#e5645a"
  readonly property color hairline: Util.alpha(foreground, 0.08)
  readonly property color surface: Util.alpha(foreground, 0.035)
  readonly property color surfaceHot: Util.alpha(foreground, 0.07)

  readonly property int cornerRadius: Style.cornerRadius
  readonly property int innerRadius: cornerRadius > 0 ? Math.round(cornerRadius * 0.6) : 0
  readonly property int softRadius: Math.max(innerRadius, Style.space(3))
  readonly property var borderSpec: Border.surfaceSpec("menu", "border", Color.menu.border, Math.max(1, Style.space(2)))

  // Distinct hues even when the theme accent sits close to red.
  function priorityInk(level) {
    var n = TodoModel.priorityOf({ priority: level })
    if (n === 1) return danger
    if (n === 2) return accent
    if (n === 3) return Qt.tint(foreground, Util.alpha(accent, 0.15))
    return muted
  }
}
