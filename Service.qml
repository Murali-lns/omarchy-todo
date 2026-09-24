import Quickshell
import Quickshell.Io
import QtQuick
import "TodoModel.js" as TodoModel

// Reminder delivery for the Todo plugin.
//
// Runs for as long as the plugin is enabled: polls the private task store,
// turns every due reminder into an Omarchy notification exactly once (the
// store claims each reminder atomically, so overlapping polls and restarts
// cannot repeat one), and bumps `revision` so an open overlay re-pulls.
//
// A task reminds at `due - reminder_minutes`; tasks with no due time or no
// reminder never produce events.
Item {
  id: root

  property string omarchyPath: Quickshell.env("OMARCHY_PATH")
  property var shell: null
  property var manifest: null

  readonly property string pluginId: (root.manifest && root.manifest.id) || "io.github.murali-lns.todo"
  readonly property string python: "/usr/bin/python3"
  readonly property string storeScript: Qt.resolvedUrl("bin/todo_store.py").toString().replace(/^file:\/\//, "")
  readonly property string notifier: root.omarchyPath + "/bin/omarchy-notification-send"
  readonly property string shellCli: root.omarchyPath + "/bin/omarchy-shell"

  // Seconds between polls; a reminder fires within one interval of its lead
  // time. 30s keeps a due-time reminder effectively punctual for a desktop.
  readonly property int pollSeconds: 30

  // Bumped whenever a poll claimed reminders, so an open overlay re-pulls.
  property int revision: 0

  // Latest active-task count from the store; -1 until the first poll lands.
  // The bar widget reads this through the plugin service facade.
  property int remainingCount: -1

  Timer {
    interval: root.pollSeconds * 1000
    running: true
    repeat: true
    triggeredOnStart: true
    onTriggered: root.poll()
  }

  function poll() {
    if (!pollProcess.running) pollProcess.running = true
  }

  function handleResult(raw) {
    var payload = null
    try { payload = JSON.parse(raw || "") } catch (e) { payload = null }
    if (!payload || payload.ok !== true) return
    if (typeof payload.count === "number") root.remainingCount = payload.count
    var events = payload.events || []
    for (var i = 0; i < events.length; i++) root.announce(events[i])
    if (events.length > 0) root.revision += 1
  }

  function announce(event) {
    var due = TodoModel.formatDue(event.due, new Date())
    var description = due.label !== "" ? "Due " + due.label : ""
    Quickshell.execDetached([
      root.notifier,
      "--app-name", "Todo",
      "-u", "normal",
      String(event.title || "Task"),
      description,
      "--exec", root.shellCli, "shell", "toggle", root.pluginId
    ])
  }

  Process {
    id: pollProcess
    command: [root.python, root.storeScript, "poll"]
    stdout: StdioCollector {
      id: pollOut
      waitForEnd: true
      onStreamFinished: root.handleResult(pollOut.text)
    }
  }

  IpcHandler {
    target: root.pluginId

    function ping(): string {
      return "ok"
    }

    function pollNow(): string {
      root.poll()
      return "ok"
    }
  }
}
