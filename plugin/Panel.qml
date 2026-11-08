import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Model.js" as Model

// RAM usage in the bar, styled like omarchy.power, with a mini task manager
// in its panel. Data comes from ~/.local/bin/ramtop (source: ramtop/ramtop.c in this repo).
Panel {
  id: root
  moduleName: "ram.widget"
  ipcTarget: "ram.widget"
  manageIpc: false

  readonly property string ramtop: Quickshell.env("HOME") + "/.local/bin/ramtop"
  readonly property bool showPercentage: setting("showPercentage", true) === true
  readonly property real openPanelIndicatorWidth: showPercentage && !button.vertical ? button.glyphPaintedWidth : 0
  readonly property int maxRows: 14

  property real percent: 0
  property real usedKb: 0
  property real totalKb: 0
  property var sample: null
  property var processes: []
  property string sortKey: "ram"
  property int cursor: -1
  property var killedPids: ({})

  readonly property color levelColor: Model.levelColor(percent)
  readonly property var rows: {
    var list = Model.sortProcesses(processes, sortKey)
    var out = []
    for (var i = 0; i < list.length && out.length < maxRows; i++)
      if (!killedPids[list[i].pid]) out.push(list[i])
    return out
  }

  function togglePercentage() {
    root.settings = Object.assign({}, root.settings, { showPercentage: !root.showPercentage })
    if (root.bar && root.bar.shell) root.bar.shell.updateEntryInline(root.moduleName, root.settings)
  }

  function applyMem(mem) {
    if (!mem) return
    percent = mem.percent
    usedKb = mem.usedKb
    totalKb = mem.totalKb
  }

  function refreshList() {
    if (!listProc.running) listProc.running = true
  }

  function killPid(pid) {
    if (!pid) return
    Quickshell.execDetached(["kill", "-KILL", String(pid)])
    var next = Object.assign({}, killedPids)
    next[pid] = true
    killedPids = next
    refreshSoon.restart()
  }

  function killCursor() {
    if (cursor < 0 || cursor >= rows.length) return
    var row = rows[cursor]
    if (!row.protected) killPid(row.pid)
  }

  function moveCursor(dy) {
    if (rows.length === 0) return
    cursor = cursor < 0 ? 0 : Math.max(0, Math.min(rows.length - 1, cursor + dy))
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
      cursor = -1
      sample = null
      refreshList()
      // A second sample soon after the first gives CPU numbers quickly.
      firstDelta.restart()
    }
  }

  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  Process {
    id: memProc
    command: [root.ramtop, "mem"]
    stdout: StdioCollector { waitForEnd: true; onStreamFinished: root.applyMem(Model.parseMem(text)) }
  }

  Process {
    id: listProc
    command: [root.ramtop, "list"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        var next = Model.parseList(text, root.sample, Date.now())
        root.sample = next
        root.applyMem(next.mem)
        root.processes = next.processes
        // Forget killed pids once they are gone from the list.
        var alive = {}
        for (var i = 0; i < next.processes.length; i++) alive[next.processes[i].pid] = true
        var kept = {}
        for (var pid in root.killedPids) if (alive[pid]) kept[pid] = true
        root.killedPids = kept
        if (root.cursor >= root.rows.length) root.cursor = root.rows.length - 1
      }
    }
  }

  Timer {
    interval: 3000; running: !root.opened; repeat: true; triggeredOnStart: true
    onTriggered: if (!memProc.running) memProc.running = true
  }
  Timer { interval: 2000; running: root.opened; repeat: true; onTriggered: root.refreshList() }
  Timer { id: firstDelta; interval: 600; onTriggered: root.refreshList() }
  Timer { id: refreshSoon; interval: 300; onTriggered: root.refreshList() }

  BarIconButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: "󰍛"
    foreground: root.levelColor
    labelText: root.showPercentage && !vertical ? Commons.I18n.formatNumber(Math.round(root.percent)) + "%" : ""
    slotSize: Style.bar.iconSlot * (root.showPercentage && !vertical ? 2 : 1)
    tooltipText: ""
    onPressed: function(b) {
      if (b === Qt.RightButton) root.togglePercentage()
      else root.toggle()
    }
  }

  KeyboardPanel {
    id: panel
    anchorItem: button
    owner: root
    bar: root.bar
    open: root.opened
    focusTarget: panel.loadedContent
    contentWidth: panel.fittedContentWidth(Style.space(440))
    contentHeight: panel.fittedContentHeight(panel.loadedContentHeight)

    content: PanelKeyCatcher {
      anchors.fill: parent
      implicitHeight: column.implicitHeight
      onMoveRequested: function(dx, dy) {
        if (dy !== 0) root.moveCursor(dy)
        else if (dx !== 0) root.sortKey = root.sortKey === "ram" ? "cpu" : "ram"
      }
      onActivateRequested: root.killCursor()
      onDeleteRequested: root.killCursor()
      onCloseRequested: root.close()
      onTabRequested: function(direction) { root.switchPanel(direction) }

      Column {
        id: column
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        spacing: Style.space(14)

        // ---------- Hero: RAM icon · title/status · percentage ----------
        Item {
          width: parent.width
          implicitHeight: Math.max(heroIcon.implicitHeight, heroLabels.implicitHeight, heroPercent.implicitHeight)

          Text {
            id: heroIcon
            textFormat: Text.PlainText
            text: "󰍛"
            color: root.levelColor
            font.family: root.bar.fontFamily
            font.pixelSize: Style.font.display
            anchors.left: parent.left
            anchors.verticalCenter: parent.verticalCenter
            Behavior on color { ColorAnimation { duration: Style.duration(200) } }
          }

          Column {
            id: heroLabels
            anchors.left: heroIcon.right
            anchors.leftMargin: Style.space(14)
            anchors.right: heroPercent.left
            anchors.rightMargin: Style.space(10)
            anchors.verticalCenter: parent.verticalCenter
            spacing: Style.space(2)

            Text {
              text: "Memory"
              textFormat: Text.PlainText
              color: root.bar.foreground
              font.family: root.bar.fontFamily
              font.pixelSize: Style.font.title
              font.bold: true
              elide: Text.ElideRight
              width: parent.width
            }

            Text {
              textFormat: Text.PlainText
              text: (Model.formatKb(root.usedKb) + " of " + Model.formatKb(root.totalKb)).toUpperCase()
              color: Qt.darker(root.bar.foreground, 1.4)
              font.family: root.bar.fontFamily
              font.pixelSize: Style.font.caption
              font.bold: true
              font.letterSpacing: 1.2
              elide: Text.ElideRight
              width: parent.width
            }
          }

          Text {
            id: heroPercent
            textFormat: Text.PlainText
            text: Commons.I18n.formatNumber(Math.round(root.percent)) + "%"
            color: root.levelColor
            font.family: root.bar.fontFamily
            font.pixelSize: Style.font.displayLarge
            font.bold: true
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            Behavior on color { ColorAnimation { duration: Style.duration(200) } }
          }
        }

        // ---------- Usage bar ----------
        Item {
          width: parent.width
          implicitHeight: Style.space(8)

          Rectangle {
            id: barTrack
            anchors.fill: parent
            radius: height / 2
            color: Qt.rgba(root.bar.foreground.r, root.bar.foreground.g, root.bar.foreground.b, 0.12)
          }

          Rectangle {
            anchors.left: barTrack.left
            anchors.verticalCenter: barTrack.verticalCenter
            height: barTrack.height
            radius: barTrack.radius
            color: root.levelColor
            width: Math.max(barTrack.height, barTrack.width * Math.min(1, root.percent / 100))
            Behavior on width { NumberAnimation { duration: Style.duration(320); easing.type: Easing.OutCubic } }
            Behavior on color { ColorAnimation { duration: Style.duration(220) } }
          }
        }

        PanelSeparator { foreground: root.bar.foreground }

        // ---------- Process list ----------
        Column {
          id: table
          width: parent.width
          spacing: Style.space(4)

          readonly property real cpuWidth: Style.space(56)
          readonly property real ramWidth: Style.space(72)
          readonly property real killWidth: Style.space(48)
          readonly property real gap: Style.space(8)
          readonly property real nameWidth: width - cpuWidth - ramWidth - killWidth - gap * 3

          Row {
            spacing: table.gap
            height: Style.space(20)

            HeaderCell { width: table.nameWidth; text: "Process"; horizontalAlignment: Text.AlignLeft }
            HeaderCell { width: table.cpuWidth; text: "CPU"; sortable: "cpu" }
            HeaderCell { width: table.ramWidth; text: "RAM"; sortable: "ram" }
            Item { width: table.killWidth; height: 1 }
          }

          Repeater {
            model: root.rows

            Rectangle {
              id: rowItem
              required property var modelData
              required property int index
              readonly property bool hot: rowMouse.containsMouse || root.cursor === index

              width: table.width
              height: Style.space(26)
              radius: Style.space(4)
              color: hot ? Qt.rgba(root.bar.foreground.r, root.bar.foreground.g, root.bar.foreground.b, 0.08) : "transparent"

              MouseArea {
                id: rowMouse
                anchors.fill: parent
                hoverEnabled: true
                acceptedButtons: Qt.NoButton
                onContainsMouseChanged: if (containsMouse) root.cursor = rowItem.index
              }

              Row {
                anchors.verticalCenter: parent.verticalCenter
                spacing: table.gap

                Cell {
                  width: table.nameWidth
                  text: rowItem.modelData.name
                  horizontalAlignment: Text.AlignLeft
                  opacity: rowItem.modelData.protected ? 0.55 : 1
                }
                Cell { width: table.cpuWidth; text: Model.formatCpu(rowItem.modelData.cpu) }
                Cell { width: table.ramWidth; text: Model.formatKb(rowItem.modelData.rssKb) }

                Item {
                  width: table.killWidth
                  height: killText.implicitHeight + Style.space(6)

                  Rectangle {
                    anchors.fill: parent
                    visible: !rowItem.modelData.protected
                    radius: Style.space(4)
                    color: killMouse.containsMouse ? Model.RED : "transparent"
                    border.width: 1
                    border.color: Qt.rgba(1, 0.32, 0.32, rowItem.hot ? 0.9 : 0.45)
                  }

                  Text {
                    id: killText
                    anchors.centerIn: parent
                    visible: !rowItem.modelData.protected
                    textFormat: Text.PlainText
                    text: "Kill"
                    color: killMouse.containsMouse ? Commons.Color.background : Model.RED
                    font.family: root.bar.fontFamily
                    font.pixelSize: Style.font.caption
                    font.bold: true
                  }

                  MouseArea {
                    id: killMouse
                    anchors.fill: parent
                    enabled: !rowItem.modelData.protected
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.killPid(rowItem.modelData.pid)
                  }
                }
              }
            }
          }

          Text {
            visible: root.rows.length === 0
            textFormat: Text.PlainText
            text: "Loading…"
            color: root.bar.foreground
            opacity: 0.6
            font.family: root.bar.fontFamily
            font.pixelSize: Style.font.bodySmall
          }
        }
      }
    }
  }

  component Cell: Text {
    textFormat: Text.PlainText
    color: root.bar.foreground
    font.family: root.bar.fontFamily
    font.pixelSize: Style.font.bodySmall
    horizontalAlignment: Text.AlignRight
    elide: Text.ElideRight
    anchors.verticalCenter: parent ? parent.verticalCenter : undefined
  }

  component HeaderCell: Text {
    property string sortable: ""
    textFormat: Text.PlainText
    color: root.bar.foreground
    opacity: sortable !== "" && root.sortKey === sortable ? 1 : 0.6
    font.family: root.bar.fontFamily
    font.pixelSize: Style.font.caption
    font.bold: true
    font.letterSpacing: 1.2
    font.capitalization: Font.AllUppercase
    horizontalAlignment: Text.AlignRight
    verticalAlignment: Text.AlignVCenter
    height: parent ? parent.height : implicitHeight
    text: ""

    MouseArea {
      anchors.fill: parent
      enabled: parent.sortable !== ""
      cursorShape: Qt.PointingHandCursor
      onClicked: root.sortKey = parent.sortable
    }
  }
}
