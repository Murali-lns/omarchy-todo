import QtQuick
import Quickshell
import qs.Commons
import qs.Ui

// Bar presence for the Todo plugin: one checklist icon in the status cluster.
//
// Left click toggles the overlay (the same action as SUPER+SHIFT+T); right
// click opens it straight on the add screen for a quick capture. The tooltip
// carries the remaining count, read from the plugin's own reminder service —
// the service already polls every 30s, so the bar runs no second poller.
BarWidget {
  id: root
  moduleName: "io.github.murali-lns.todo"

  readonly property var todoService: root.bar && root.bar.shell && typeof root.bar.shell.serviceFor === "function"
    ? root.bar.shell.serviceFor(root.moduleName)
    : null
  readonly property int remainingCount: root.todoService ? root.todoService.remainingCount : -1
  readonly property string tooltip: root.remainingCount > 0
    ? "Todo — " + root.remainingCount + " remaining"
    : (root.remainingCount === 0 ? "Todo — all clear" : "Todo")

  // The trusted built-in bar hands this widget a service-capable facade; the
  // CLI fallback covers any bar that only exposes run().
  function toggleOverlay(payloadJson) {
    if (root.bar && root.bar.shell && typeof root.bar.shell.toggle === "function") {
      root.bar.shell.toggle(root.moduleName, payloadJson || "{}")
      return
    }
    if (root.bar) root.bar.run("omarchy-shell shell toggle " + root.moduleName)
  }

  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  BarIconButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: "\uf0ae"
    slotSize: Style.bar.statusSlot
    fontSize: Style.font.caption
    tooltipText: root.tooltip
    onPressed: function(button) {
      if (button === Qt.RightButton) root.toggleOverlay("{\"view\":\"add\"}")
      else if (button === Qt.LeftButton) root.toggleOverlay("{}")
    }
  }
}
