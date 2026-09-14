pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import "." as Local

// Tells the user when a newer version of the plugin is on origin. Omarchy
// keeps installed plugins as git checkouts under ~/.config/omarchy/plugins
// and updates them only when asked (`omarchy plugin update <id>`), so
// nothing else would ever mention it.
//
// The check is `git ls-remote origin HEAD` against the local HEAD: read-only
// on the checkout, quiet when offline or when this is not a git checkout.
// Nothing is ever installed from here: the plugin hands the user the command
// to run, so what lands on disk is always their call (and the marketplace's
// reviewed-commit boundary is theirs to respect, not ours to bypass).
Scope {
  id: service

  readonly property string pluginId: "io.github.decadentsavant.bookmark-everything"
  readonly property string omarchyPath: Quickshell.env("OMARCHY_PATH") || "/usr/share/omarchy"
  readonly property string pluginDir: decodeURIComponent(String(Qt.resolvedUrl(".")).replace(/^file:\/\//, "").replace(/\/$/, ""))

  property string localHead: ""       // HEAD of the installed checkout
  property string remoteHead: ""      // HEAD of origin, "" until a check succeeds
  property bool checking: false
  property double lastCheck: 0        // ms since epoch, 0 = never
  property int retained: 0

  readonly property bool available: remoteHead !== "" && localHead !== "" && remoteHead !== localHead
  // What to paste into a terminal. The shell keeps this launcher loaded
  // across a plugin rescan, so the restart is part of the command. The
  // update itself triggers a plugin reload, and on a slow machine a restart
  // that follows too closely finds the old shell still exiting and gives up,
  // leaving no shell at all; the pause lets the reload settle first.
  readonly property string updateCommand: "omarchy plugin update " + pluginId + " && sleep 3 && omarchy restart shell"
  readonly property string status: {
    if (checking) return "Checking for updates…"
    if (available) return "Update available"
    if (remoteHead) return "Up to date"
    return ""
  }

  // The overlay and the bar widget hold a reference while loaded; the timers
  // only run while something does, so a disabled plugin never phones home.
  function retain() {
    retained++
    if (retained === 1) { firstCheck.start(); poll.start() }
  }

  function release() {
    retained = Math.max(0, retained - 1)
    if (retained === 0) { firstCheck.stop(); poll.stop() }
  }

  // Opening Options checks again unless one just ran, so a release made
  // after the last poll shows up right away. Settings load asynchronously,
  // and "updateCheck": false in the file must win, so nothing runs before
  // they have.
  function check(force) {
    if (checking || retained <= 0) return
    if (!Local.HotkeyService.settingsLoaded || !Local.HotkeyService.updateCheck) return
    if (!force && lastCheck && Date.now() - lastCheck < 30 * 1000) return
    checking = true
    checkProc.running = true
  }

  function handleCheck(text) {
    checking = false
    lastCheck = Date.now()
    var lines = String(text || "").trim().split("\n")
    if (lines.length < 2) return   // offline, no remote, or not a git checkout
    var local = lines[0].trim()
    var remote = lines[1].trim().split(/\s+/)[0]
    if (!/^[0-9a-f]{40}$/.test(local) || !/^[0-9a-f]{40}$/.test(remote)) return
    localHead = local
    remoteHead = remote
    if (!available) return
    // One notification per new remote commit, remembered in the settings
    // file so it does not repeat at every login.
    if (Local.HotkeyService.noticedUpdate === remote) return
    Local.HotkeyService.setNoticedUpdate(remote)
    notify("A new version is available. Right-click the bookmark icon for the command to update, or run: " + updateCommand)
  }

  function notify(body) {
    Quickshell.execDetached([omarchyPath + "/bin/omarchy-notification-send", "Bookmark Everything", body])
  }

  Process {
    id: checkProc
    command: ["sh", "-c",
      'cd "$1" && git rev-parse HEAD && ' +
      'GIT_TERMINAL_PROMPT=0 GIT_SSH_COMMAND="ssh -oBatchMode=yes" timeout 20 git ls-remote --quiet origin HEAD',
      "sh", service.pluginDir]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: service.handleCheck(text)
    }
  }

  // Shortly after login, then every six hours (the same cadence as the
  // system-update widget in the bar).
  Timer { id: firstCheck; interval: 60 * 1000; repeat: false; onTriggered: service.check(true) }
  Timer { id: poll; interval: 6 * 60 * 60 * 1000; repeat: true; onTriggered: service.check(true) }
}
