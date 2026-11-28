import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Model.js" as Model

// System monitor in the bar: CPU, RAM, disk, and network as four mini bars
// plus the RAM percentage, and a panel with four tiles and a task manager.
// Data comes from ~/.local/bin/ramtop (source: ramtop/ramtop.c in this repo).
Panel {
  id: root
  moduleName: "ram.widget"
  ipcTarget: "ram.widget"
  manageIpc: false

  readonly property string ramtop: Quickshell.env("HOME") + "/.local/bin/ramtop"
  readonly property bool showPercentage: setting("showPercentage", true) === true
  readonly property real openPanelIndicatorWidth: showPercentage && !button.vertical ? button.glyphPaintedWidth : 0

  property var sys: null
  property var killed: ({})
  property string statusText: ""
  property var pendingKill: null

  readonly property real ramPercent: sys ? sys.mem.percent : 0
  readonly property color levelColor: Model.levelColor(ramPercent)
  readonly property var chipBars: sys ? [
    sys.cpu.total,
    sys.mem.percent,
    sys.disk.busyPct,
    Math.min(100, Math.sqrt(sys.net.rxBps / (12.5 * 1024 * 1024)) * 100) // 100 Mbit/s fills it
  ] : [0, 0, 0, 0]

  Commons.Translations { id: strings; directory: Qt.resolvedUrl("i18n") }

  function saveSettings(patch) {
    root.settings = Object.assign({}, root.settings, patch)
    if (root.bar && root.bar.shell) root.bar.shell.updateEntryInline(root.moduleName, root.settings)
  }

  function togglePercentage() { saveSettings({ showPercentage: !root.showPercentage }) }

  function sample(snap) {
    if (!snapProc.running && !statsProc.running) {
      if (snap) snapProc.running = true
      else statsProc.running = true
    }
  }

  function apply(text) {
    root.sys = Model.step(root.sys, Model.parseSnap(text), Date.now())
    // Forget killed pids once they are gone from the list.
    if (root.sys.procs && Object.keys(root.killed).length) {
      var alive = {}
      for (var i = 0; i < root.sys.procs.length; i++) alive[root.sys.procs[i].pid] = true
      var kept = {}
      for (var pid in root.killed) if (alive[pid]) kept[pid] = true
      root.killed = kept
    }
  }

  // Only pids the list says are ours and not protected get here; ramtop
  // checks each one again before it sends SIGKILL.
  function killPids(pids, name) {
    if (!pids || !pids.length || killProc.running) return
    var args = [root.ramtop, "killpid"]
    for (var i = 0; i < pids.length; i++) args.push(String(pids[i]))
    root.pendingKill = { name: name, count: pids.length }
    killProc.command = args
    killProc.running = true
  }

  function killDone(text) {
    var lines = String(text || "").split("\n")
    var next = Object.assign({}, root.killed)
    var n = 0, freedKb = 0, refused = ""
    for (var i = 0; i < lines.length; i++) {
      var f = lines[i].split("\t")
      if (f[0] === "killed") { next[f[1]] = true; n++; freedKb += Number(f[2]) || 0 }
      else if (f[0] === "refused" && !refused) refused = f[2] || ""
    }
    root.killed = next
    var job = root.pendingKill || { name: "", count: 0 }
    if (n === 0) root.statusText = strings.t("status.refused").arg(job.name).arg(refused)
    else if (job.count > 1) root.statusText = strings.tn("status.killedMany", n).arg(n).arg(job.name).arg(Model.formatKb(freedKb))
    else root.statusText = strings.t("status.killed").arg(job.name).arg(Model.formatKb(freedKb))
    statusClear.restart()
    refreshSoon.restart()
  }

  ShellIpc {
    target: "ram.widget"

    function open() { root.open() }
    function close() { root.close() }
    function show() { root.open() }
    function hide() { root.close() }
    function toggle() { root.toggle() }
    function togglePercentage() { root.togglePercentage() }
  }

  onOpenedChanged: {
    if (opened) {
      if (panel.loadedContent) panel.loadedContent.reset()
      root.sample(true)
      // A second sample soon after the first gives process CPU numbers quickly.
      firstDelta.restart()
    }
  }

  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  Process {
    id: statsProc
    command: [root.ramtop, "stats"]
    stdout: StdioCollector { waitForEnd: true; onStreamFinished: root.apply(text) }
  }

  Process {
    id: snapProc
    command: [root.ramtop, "snap"]
    stdout: StdioCollector { waitForEnd: true; onStreamFinished: root.apply(text) }
  }

  Process {
    id: killProc
    stdout: StdioCollector { waitForEnd: true; onStreamFinished: root.killDone(text) }
  }

  Timer {
    interval: 3000; running: !root.opened; repeat: true; triggeredOnStart: true
    onTriggered: root.sample(false)
  }
  Timer { interval: 2000; running: root.opened; repeat: true; onTriggered: root.sample(true) }
  Timer { id: firstDelta; interval: 700; onTriggered: root.sample(true) }
  Timer { id: refreshSoon; interval: 300; onTriggered: root.sample(true) }
  Timer { id: statusClear; interval: 5000; onTriggered: root.statusText = "" }

  BarIconButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    foreground: root.levelColor
    iconComponent: miniBars
    labelText: root.showPercentage && !vertical ? Commons.I18n.formatNumber(Math.round(root.ramPercent)) + "%" : ""
    slotSize: Style.bar.iconSlot * (root.showPercentage && !vertical ? 2 : 1)
    tooltipText: root.sys && !root.opened
      ? strings.t("tooltip").arg(Commons.I18n.formatNumber(Math.round(root.sys.cpu.total))).arg(Commons.I18n.formatNumber(Math.round(root.ramPercent)))
      : ""
    onPressed: function(b) {
      if (b === Qt.RightButton) root.togglePercentage()
      else root.toggle()
    }
  }

  // CPU, RAM, disk busy, network: one thin bar each on a faint track. The
  // transparent box keeps the icon's measured size steady as the bars move.
  Component {
    id: miniBars
    Rectangle {
      width: 16
      height: 16
      color: "transparent"
      Row {
        anchors.bottom: parent.bottom
        anchors.horizontalCenter: parent.horizontalCenter
        spacing: 1.5
        Repeater {
          model: 4
          Rectangle {
            required property int index
            width: 2.75
            height: 16
            radius: 1
            readonly property color fg: root.bar ? root.bar.foreground : Commons.Color.foreground
            color: Qt.rgba(fg.r, fg.g, fg.b, 0.18)
            Rectangle {
              anchors.bottom: parent.bottom
              width: parent.width
              radius: 1
              height: Math.max(1.5, parent.height * Math.min(100, root.chipBars[index]) / 100)
              color: Model.SERIES[Model.LENSES[index]]
              Behavior on height { NumberAnimation { duration: Style.duration(260); easing.type: Easing.OutCubic } }
            }
          }
        }
      }
    }
  }

  KeyboardPanel {
    id: panel
    anchorItem: button
    owner: root
    bar: root.bar
    open: root.opened
    focusTarget: panel.loadedContent
    contentWidth: panel.fittedContentWidth(Style.space(panel.loadedContent && panel.loadedContent.detail ? 640 : 480))
    contentHeight: panel.fittedContentHeight(panel.loadedContentHeight)

    content: SystemView {
      anchors.fill: parent
      bar: root.bar
      stats: root.sys
      killed: root.killed
      statusText: root.statusText
      lens: root.setting("lens", "mem")
      detail: root.setting("detail", false) === true
      grouped: root.setting("grouped", true) !== false
      onKillRequested: function(pids, name) { root.killPids(pids, name) }
      onPanelCloseRequested: root.close()
      onPanelTabRequested: function(direction) { root.switchPanel(direction) }
      onPrefsChanged: root.saveSettings({ lens: lens, detail: detail, grouped: grouped })
    }
  }
}
