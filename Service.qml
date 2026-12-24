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

  // Fixed trusted root, never taken from the environment.
  property string omarchyPath: "/usr/share/omarchy"
  property var shell: null
  property var manifest: null

  readonly property string pluginId: (root.manifest && root.manifest.id) || "io.github.murali-lns.todo"
  readonly property string python: "/usr/bin/python3"
  // Helpers start with only what they read: HOME and the two store-location
  // overrides. Nothing else from the shell environment reaches Python.
  readonly property var childEnv: {
    var env = { HOME: String(Quickshell.env("HOME") || "") }
    var keys = ["XDG_STATE_HOME", "OMARCHY_TODO_DATA_DIR"]
    for (var i = 0; i < keys.length; i++) {
      var value = Quickshell.env(keys[i])
      if (value) env[keys[i]] = String(value)
    }
    return env
  }
  // A store call is a few milliseconds; past this it is stuck, not slow.
  readonly property int helperDeadlineMs: 10000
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
  // Already late, and still to come today: the bar's red and accent dots.
  property int overdueCount: 0
  property int todayCount: 0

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
    root.overdueCount = Number(payload.overdue) || 0
    root.todayCount = Number(payload.today) || 0
    var events = payload.events || []
    for (var i = 0; i < events.length; i++) root.announce(events[i])
    if (events.length > 0) root.revision += 1
  }

  function announce(event) {
    var due = TodoModel.formatDue(event.due, new Date())
    var description = due.label !== "" ? "A task is due " + due.label : "A task is due"
    // The title stays out of the notifier's argv for the same reason the
    // overlay pipes it to the store; the click opens the list instead.
    Quickshell.execDetached([
      root.notifier,
      "--app-name", "Todo",
      "-u", "normal",
      "Todo reminder",
      description,
      "--exec", root.shellCli, "shell", "toggle", root.pluginId
    ])
  }

  Process {
    id: pollProcess
    clearEnvironment: true
    environment: root.childEnv
    command: [root.python, "-I", "-S", root.storeScript, "poll"]
    stdout: StdioCollector {
      id: pollOut
      waitForEnd: true
      onStreamFinished: root.handleResult(pollOut.text)
    }
  }

  Timer {
    interval: root.helperDeadlineMs
    running: pollProcess.running
    onTriggered: pollProcess.running = false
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
