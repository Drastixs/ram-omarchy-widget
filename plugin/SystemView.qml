import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Model.js" as Model

// The panel content: four tiles (CPU, RAM, Disk, Net), a lens panel in
// Detail view, search, filter chips, and the process list. It only shows
// data and asks for actions; Panel.qml owns the data, kills, and settings.
PanelKeyCatcher {
  id: view

  property var bar: null
  property var stats: null            // the state Model.step() returns
  property var killed: ({})           // pid -> true, hidden until gone
  property string statusText: ""

  property string lens: "mem"
  property bool detail: false
  property bool grouped: true
  property bool onlyMine: false
  property bool heavy: false
  property bool killableOnly: false
  property string query: ""
  property var openGroups: ({})
  property string cursorKey: ""
  property bool searching: false

  signal killRequested(var pids, string name)
  signal panelCloseRequested()
  signal panelTabRequested(int direction)
  signal prefsChanged()

  blocked: searching
  implicitHeight: column.implicitHeight

  Commons.Translations { id: strings; directory: Qt.resolvedUrl("i18n") }

  readonly property color fg: bar ? bar.foreground : Commons.Color.popups.text
  readonly property string fontFamily: bar ? bar.fontFamily : Style.font.family
  readonly property color accent: Commons.Color.accent
  readonly property color dim: alpha(fg, 0.55)
  readonly property color line: alpha(fg, 0.10)
  readonly property color hoverFill: alpha(fg, 0.07)
  readonly property real rowH: Style.space(28)
  readonly property int visibleRows: detail ? 10 : 12
  readonly property var icons: ({
    cpu: String.fromCodePoint(0xF0EE0), mem: String.fromCodePoint(0xF035B),
    disk: String.fromCodePoint(0xF02CA), net: String.fromCodePoint(0xF06F3),
    search: String.fromCodePoint(0xF0349), lock: String.fromCodePoint(0xF033E),
    shield: String.fromCodePoint(0xF0483)
  })

  function alpha(c, o) { return Qt.rgba(c.r, c.g, c.b, o) }
  function fmt(n, d) { return Commons.I18n.formatNumber(n, d || 0) }

  readonly property var listData: stats
    ? Model.buildRows(stats.procs, {
        lens: lens, grouped: grouped, query: query, mine: onlyMine, heavy: heavy,
        killable: killableOnly, open: openGroups, killed: killed, limit: detail ? 40 : 12
      })
    : ({ rows: [], matched: 0, apps: 0, total: 0 })
  readonly property var rows: listData.rows
  readonly property int cursorIndex: {
    for (var i = 0; i < rows.length; i++) if (rows[i].key === cursorKey) return i
    return -1
  }

  // ---------- actions (keys and the test harness call these) ----------
  function setLens(l) { if (Model.LENSES.indexOf(l) >= 0 && l !== lens) { lens = l; prefsChanged() } }
  function cycleLens(d) { setLens(Model.LENSES[(Model.LENSES.indexOf(lens) + d + 4) % 4]) }
  function setDetail(v) { if (detail !== v) { detail = v; prefsChanged() } }
  function toggleGrouped() { grouped = !grouped; prefsChanged() }
  function toggleGroup(name) {
    var next = Object.assign({}, openGroups)
    if (next[name]) delete next[name]; else next[name] = true
    openGroups = next
  }
  function moveCursor(d) {
    if (!rows.length) return
    var i = cursorIndex < 0 ? (d > 0 ? 0 : rows.length - 1) : Math.max(0, Math.min(rows.length - 1, cursorIndex + d))
    cursorKey = rows[i].key
    ensureVisible(i)
  }
  function ensureVisible(i) {
    var y = i * rowH
    if (y < flick.contentY) flick.contentY = y
    else if (y + rowH > flick.contentY + flick.height) flick.contentY = y + rowH - flick.height
  }
  function activateCursor() {
    var r = rows[cursorIndex]
    if (r && r.kind === "group") toggleGroup(r.name)
  }
  function killRow(r) {
    if (r && r.killPids.length) killRequested(r.killPids, r.name)
  }
  function killCursor() { killRow(rows[cursorIndex]) }
  function startSearch() { searching = true; searchInput.forceActiveFocus() }
  function stopSearch() { searching = false; view.forceActiveFocus() }
  function setQuery(q) { query = q; if (searchInput.text !== q) searchInput.text = q }
  function reset() { cursorKey = ""; flick.contentY = 0; if (searching) stopSearch() }

  onMoveRequested: function(dx, dy) { if (dy !== 0) moveCursor(dy); else if (dx !== 0) cycleLens(dx) }
  onActivateRequested: activateCursor()
  onDeleteRequested: killCursor()
  onCloseRequested: panelCloseRequested()
  onTabRequested: function(direction) { panelTabRequested(direction) }
  onTextKey: function(t) {
    if (t >= "1" && t <= "4") setLens(Model.LENSES[Number(t) - 1])
    else if (t === "g") toggleGrouped()
    else if (t === "v") setDetail(!detail)
    else if (t === "m") onlyMine = !onlyMine
    else if (t === "/") startSearch()
  }

  Column {
    id: column
    anchors.left: parent.left
    anchors.right: parent.right
    anchors.top: parent.top
    spacing: Style.space(10)

    // ---------- tiles ----------
    Grid {
      id: tiles
      width: parent.width
      columns: view.detail ? 2 : 4
      spacing: Style.space(8)
      readonly property real tileW: (width - spacing * (columns - 1)) / columns
      readonly property var s: view.stats

      Tile {
        lensKey: "cpu"; keyHint: "1"
        label: strings.t("tile.cpu")
        valueText: tiles.s ? view.fmt(Math.round(tiles.s.cpu.total)) : "–"; unitText: "%"
        valueColor: tiles.s ? Model.levelColor(tiles.s.cpu.total) : view.fg
        sub: !tiles.s ? "" : (tiles.s.tempC !== null && tiles.s.tempC !== undefined
          ? strings.t("tile.cpuSub").arg(view.fmt(tiles.s.freqGhz, 1)).arg(view.fmt(tiles.s.tempC))
          : strings.t("tile.cpuSubNoTemp").arg(view.fmt(tiles.s.freqGhz, 1)))
        values: tiles.s ? tiles.s.hist.cpu : []; maxValue: 100
        leftNote: tiles.s ? strings.t("tile.load").arg(view.fmt(tiles.s.load[0], 2)) : ""
        rightNote: tiles.s ? strings.t("tile.userSys").arg(view.fmt(Math.round(tiles.s.cpu.user))).arg(view.fmt(Math.round(tiles.s.cpu.system))) : ""
      }
      Tile {
        lensKey: "mem"; keyHint: "2"
        label: strings.t("tile.mem")
        valueText: tiles.s ? view.fmt(Math.round(tiles.s.mem.percent)) : "–"; unitText: "%"
        valueColor: tiles.s ? Model.levelColor(tiles.s.mem.percent) : view.fg
        sub: tiles.s ? strings.t("tile.memSub").arg(Model.formatGb(tiles.s.mem.usedKb)).arg(Model.formatGb(tiles.s.mem.totalKb)) : ""
        values: tiles.s ? tiles.s.hist.mem : []; maxValue: 100
        leftNote: tiles.s ? strings.t("tile.avail").arg(Model.formatKb(tiles.s.mem.availKb)) : ""
        rightNote: tiles.s ? strings.t("tile.swap").arg(Model.formatKb(tiles.s.mem.swapUsedKb)) : ""
      }
      Tile {
        readonly property var parts: Model.splitUnit(Model.formatBps(tiles.s ? tiles.s.disk.readBps + tiles.s.disk.writeBps : 0))
        readonly property var root: tiles.s && tiles.s.disk.mounts.length ? tiles.s.disk.mounts[0] : null
        lensKey: "disk"; keyHint: "3"
        label: strings.t("tile.disk")
        valueText: parts[0]; unitText: " " + parts[1]
        sub: tiles.s ? strings.t("tile.diskSub").arg(Model.formatBps(tiles.s.disk.readBps)).arg(Model.formatBps(tiles.s.disk.writeBps)) : ""
        values: tiles.s ? tiles.s.hist.disk : []
        leftNote: root ? strings.t("tile.full").arg(root.path).arg(view.fmt(Math.round(root.usedKb / Math.max(1, root.totalKb) * 100))) : ""
        rightNote: tiles.s ? strings.t("tile.busy").arg(view.fmt(Math.round(tiles.s.disk.busyPct))) : ""
      }
      Tile {
        readonly property var parts: Model.splitUnit(Model.formatBps(tiles.s ? tiles.s.net.rxBps : 0))
        lensKey: "net"; keyHint: "4"
        label: strings.t("tile.net")
        valueText: parts[0]; unitText: " " + parts[1]
        sub: tiles.s ? strings.t("tile.netSub").arg(Model.formatBps(tiles.s.net.rxBps)).arg(Model.formatBps(tiles.s.net.txBps)) : ""
        values: tiles.s ? tiles.s.hist.rx : []
        values2: tiles.s ? tiles.s.hist.tx : []
        leftNote: tiles.s ? (tiles.s.net.iface || strings.t("tile.offline")) : ""
        rightNote: tiles.s ? tiles.s.net.ip : ""
      }
    }

    // ---------- lens panel (Detail) ----------
    Rectangle {
      visible: view.detail
      width: parent.width
      height: lensColumn.implicitHeight + Style.space(20)
      radius: Style.space(8)
      color: view.alpha(view.fg, 0.04)
      border.width: 1
      border.color: view.line

      Column {
        id: lensColumn
        x: Style.space(12); y: Style.space(10)
        width: parent.width - Style.space(24)
        spacing: Style.space(8)

        Item {
          width: parent.width
          implicitHeight: lensTitle.implicitHeight
          Caption { id: lensTitle; text: strings.t("lens." + view.lens) }
          Small {
            anchors.right: parent.right
            color: view.dim
            text: !view.stats ? "" : view.lens === "cpu"
              ? strings.t("lens.load").arg(view.fmt(view.stats.load[0], 2)).arg(view.fmt(view.stats.load[1], 2)).arg(view.fmt(view.stats.load[2], 2))
              : view.lens === "mem" ? strings.t("lens.memHint")
              : view.lens === "disk" ? strings.t("lens.busy").arg(view.stats.disk.disks.join(", ")).arg(view.fmt(Math.round(view.stats.disk.busyPct)))
              : (view.stats.net.ip || "")
          }
        }

        Loader {
          width: parent.width
          active: view.detail && view.stats !== null
          sourceComponent: view.lens === "cpu" ? cpuLens : view.lens === "mem" ? memLens : view.lens === "disk" ? diskLens : netLens
        }
      }
    }

    // ---------- search and view switch ----------
    Item {
      width: parent.width
      height: Style.space(30)

      Rectangle {
        id: searchBox
        anchors.left: parent.left
        anchors.right: viewSwitch.left
        anchors.rightMargin: Style.space(8)
        height: parent.height
        radius: Style.space(5)
        color: view.alpha(view.fg, 0.05)
        border.width: 1
        border.color: view.searching ? view.accent : view.line

        Text {
          id: searchIcon
          textFormat: Text.PlainText
          text: view.icons.search
          color: view.dim
          font.family: view.fontFamily
          font.pixelSize: Style.font.body
          anchors.left: parent.left
          anchors.leftMargin: Style.space(9)
          anchors.verticalCenter: parent.verticalCenter
        }

        FilterInput {
          id: searchInput
          anchors.left: searchIcon.right
          anchors.leftMargin: Style.space(8)
          anchors.right: slashHint.left
          anchors.rightMargin: Style.space(6)
          anchors.verticalCenter: parent.verticalCenter
          focus: false
          keyHandler: searchKeys
          color: view.fg
          font.family: view.fontFamily
          font.pixelSize: Style.font.bodySmall
          onTextChanged: if (text !== view.query) view.query = text
        }

        Text {
          textFormat: Text.PlainText
          anchors.fill: searchInput
          verticalAlignment: Text.AlignVCenter
          visible: !searchInput.text && !searchInput.preeditText
          text: strings.t("search.placeholder")
          color: view.dim
          font.family: view.fontFamily
          font.pixelSize: Style.font.bodySmall
          elide: Text.ElideRight
        }

        KeyHint { id: slashHint; text: "/"; anchors.right: parent.right; anchors.rightMargin: Style.space(7); anchors.verticalCenter: parent.verticalCenter }

        MouseArea {
          anchors.fill: parent
          cursorShape: Qt.IBeamCursor
          onClicked: view.startSearch()
        }

        // Sees keys before the search line types them.
        Item {
          id: searchKeys
          Keys.onPressed: function(event) {
            if (event.key === Qt.Key_Escape) {
              if (searchInput.text) view.setQuery(""); else view.stopSearch()
              event.accepted = true
            } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
              view.stopSearch(); event.accepted = true
            } else if (event.key === Qt.Key_Down || event.key === Qt.Key_Up) {
              view.stopSearch(); view.moveCursor(event.key === Qt.Key_Down ? 1 : -1); event.accepted = true
            } else if (event.key === Qt.Key_Tab || event.key === Qt.Key_Backtab) {
              event.accepted = true
            }
          }
        }
      }

      Row {
        id: viewSwitch
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        Segment { text: strings.t("view.simple"); on: !view.detail; first: true; onClicked: view.setDetail(false) }
        Segment { text: strings.t("view.detail"); on: view.detail; onClicked: view.setDetail(true) }
      }
    }

    // ---------- filter chips ----------
    Flow {
      width: parent.width
      spacing: Style.space(6)
      Chip { text: strings.t("chip.group"); on: view.grouped; onClicked: view.toggleGrouped() }
      Chip { text: strings.t("chip.mine"); on: view.onlyMine; onClicked: view.onlyMine = !view.onlyMine }
      Chip { text: strings.t("chip.heavy." + (view.lens === "net" ? "mem" : view.lens)); on: view.heavy; onClicked: view.heavy = !view.heavy }
      Chip { text: strings.t("chip.killable"); on: view.killableOnly; onClicked: view.killableOnly = !view.killableOnly }
    }

    // ---------- list ----------
    Column {
      id: table
      width: parent.width
      spacing: Style.space(2)

      readonly property real gap: Style.space(8)
      readonly property real pidW: view.detail ? Style.space(48) : 0
      readonly property real thrW: view.detail ? Style.space(38) : 0
      readonly property real otherW: view.detail ? Style.space(62) : 0
      readonly property real shareW: Style.space(view.detail ? 104 : 96)
      readonly property real valueW: Style.space(64)
      readonly property real killW: Style.space(62)
      readonly property real nameW: width - Style.space(12) - pidW - thrW - otherW - shareW - valueW - killW
        - gap * (view.detail ? 6 : 3)
      readonly property string lensCol: view.lens === "cpu" ? strings.t("col.cpu") : view.lens === "disk" ? strings.t("col.disk") : strings.t("col.ram")
      readonly property string otherCol: view.lens === "cpu" ? strings.t("col.ram") : strings.t("col.cpu")

      Row {
        x: Style.space(6)
        spacing: table.gap
        height: Style.space(20)
        Head { width: table.nameW; text: view.grouped ? strings.t("col.app") : strings.t("col.process"); horizontalAlignment: Text.AlignLeft }
        Head { visible: view.detail; width: table.pidW; text: strings.t("col.pid") }
        Head { visible: view.detail; width: table.thrW; text: strings.t("col.threads") }
        Head { visible: view.detail; width: table.otherW; text: table.otherCol }
        Head { width: table.shareW; text: strings.t("col.share"); horizontalAlignment: Text.AlignLeft }
        Head { width: table.valueW; text: table.lensCol + " ▾"; on: true }
        Item { width: table.killW; height: 1 }
      }

      Flickable {
        id: flick
        width: parent.width
        height: Math.min(contentHeight, view.rowH * view.visibleRows)
        contentHeight: rowColumn.height
        clip: true
        interactive: contentHeight > height
        boundsBehavior: Flickable.StopAtBounds

        Column {
          id: rowColumn
          width: flick.width
          Repeater {
            model: view.rows
            delegate: ProcRow {}
          }
        }
      }

      Small {
        visible: view.rows.length === 0
        x: Style.space(6)
        color: view.dim
        text: view.stats ? strings.t("empty") : strings.t("loading")
      }
    }

    // ---------- footer ----------
    Rectangle { width: parent.width; height: 1; color: view.line }

    Item {
      width: parent.width
      implicitHeight: footLeft.implicitHeight
      Small {
        id: footLeft
        color: view.statusText ? view.fg : view.dim
        width: parent.width - footRight.implicitWidth - Style.space(12)
        elide: Text.ElideRight
        text: view.statusText || (strings.tn("footer.processes", view.listData.matched).arg(view.fmt(view.listData.matched))
          + (view.grouped ? " · " + strings.tn("footer.apps", view.listData.apps).arg(view.fmt(view.listData.apps)) : ""))
      }
      Small { id: footRight; anchors.right: parent.right; color: view.dim; text: strings.t(view.detail ? "footer.keys" : "footer.keysShort") }
    }
  }

  // ================= lens bodies =================
  Component {
    id: cpuLens
    Row {
      spacing: Style.space(6)
      height: Style.space(150)
      Column {
        width: Style.space(24)
        height: parent.height
        Repeater {
          model: view.stats ? view.stats.cores.length : 0
          Text {
            required property int index
            width: parent.width
            height: parent.height / Math.max(1, view.stats.cores.length)
            verticalAlignment: Text.AlignVCenter
            textFormat: Text.PlainText
            text: String(index)
            color: view.dim
            font.family: view.fontFamily
            font.pixelSize: Math.min(Style.font.caption, height)
          }
        }
      }
      CoreHeatmap {
        width: parent.parent.width - Style.space(30)
        height: parent.height
        rows: view.stats ? view.stats.hist.cores : []
        slots: Model.HISTORY
        color: Model.SERIES.cpu
      }
    }
  }

  Component {
    id: memLens
    Column {
      spacing: Style.space(6)
      readonly property var shares: Model.memoryShares(view.stats.procs, 5)
      readonly property real sum: {
        var t = shares.otherKb
        for (var i = 0; i < shares.top.length; i++) t += shares.top[i].rssKb
        return Math.max(1, t)
      }
      Row {
        id: stack
        width: parent.width
        height: Style.space(26)
        spacing: 2
        readonly property real free: width - 2 * shares.top.length
        Repeater {
          model: shares.top
          Rectangle {
            required property var modelData
            required property int index
            width: Math.max(2, stack.free * modelData.rssKb / sum)
            height: parent.height
            radius: Style.space(3)
            color: Qt.rgba(0.906, 0.4, 0.141, [1, 0.82, 0.66, 0.52, 0.4][index])
            Text {
              anchors.fill: parent
              anchors.leftMargin: Style.space(6)
              verticalAlignment: Text.AlignVCenter
              textFormat: Text.PlainText
              text: modelData.name + " " + Model.formatKb(modelData.rssKb)
              color: "white"
              font.family: view.fontFamily
              font.pixelSize: Style.font.caption
              elide: Text.ElideRight
              visible: parent.width > Style.space(40)
            }
            MouseArea {
              anchors.fill: parent
              cursorShape: Qt.PointingHandCursor
              onClicked: view.setQuery(modelData.name)
            }
          }
        }
        Rectangle {
          width: Math.max(2, stack.free * shares.otherKb / sum)
          height: parent.height
          radius: Style.space(3)
          color: view.alpha(view.fg, 0.18)
          Text {
            anchors.fill: parent
            anchors.leftMargin: Style.space(6)
            verticalAlignment: Text.AlignVCenter
            textFormat: Text.PlainText
            text: strings.t("lens.other").arg(Model.formatKb(shares.otherKb))
            color: view.fg
            font.family: view.fontFamily
            font.pixelSize: Style.font.caption
            elide: Text.ElideRight
            visible: parent.width > Style.space(40)
          }
        }
      }
      KeyValue { leftText: strings.t("lens.used"); middleText: Model.formatKb(view.stats.mem.usedKb); rightText: view.fmt(Math.round(view.stats.mem.percent)) + "%" }
      KeyValue { leftText: strings.t("lens.cache"); middleText: Model.formatKb(view.stats.mem.cacheKb); rightText: strings.t("lens.cacheNote") }
      KeyValue { leftText: strings.t("lens.swap"); middleText: Model.formatKb(view.stats.mem.swapUsedKb); rightText: strings.t("lens.of").arg(Model.formatKb(view.stats.mem.swapTotalKb)) }
    }
  }

  Component {
    id: diskLens
    Column {
      spacing: Style.space(4)
      Repeater {
        model: view.stats.disk.mounts.slice(0, 4)
        Item {
          required property var modelData
          readonly property real pct: modelData.usedKb / Math.max(1, modelData.totalKb) * 100
          width: parent.width
          height: Style.space(22)
          Small { anchors.verticalCenter: parent.verticalCenter; width: parent.width * 0.45; elide: Text.ElideMiddle; text: modelData.path + "  " + modelData.fs }
          Small {
            anchors.verticalCenter: parent.verticalCenter
            anchors.right: meter.left; anchors.rightMargin: Style.space(10)
            text: Model.formatKb(modelData.usedKb) + " / " + Model.formatKb(modelData.totalKb)
          }
          Meter { id: meter; anchors.right: parent.right; anchors.verticalCenter: parent.verticalCenter; width: Style.space(80); value: pct; fill: Model.levelColor(pct) }
        }
      }
      Caption { text: strings.t("lens.topIo"); topPadding: Style.space(4) }
      Repeater {
        model: Model.topIo(view.stats.procs, 4)
        KeyValue {
          required property var modelData
          leftText: modelData.name + "  " + modelData.pid
          middleText: strings.t("lens.read").arg(Model.formatBps(modelData.readBps))
          rightText: strings.t("lens.write").arg(Model.formatBps(modelData.writeBps))
        }
      }
      Small { visible: Model.topIo(view.stats.procs, 1).length === 0; color: view.dim; text: strings.t("lens.noIo") }
    }
  }

  Component {
    id: netLens
    Column {
      spacing: Style.space(4)
      KeyValue { leftText: strings.t("lens.iface"); middleText: strings.t("lens.down"); rightText: strings.t("lens.up"); faint: true }
      Repeater {
        model: view.stats.net.ifaces.slice(0, 6)
        KeyValue {
          required property var modelData
          leftText: modelData.name + (modelData.ip ? "  " + modelData.ip : "")
          middleText: Model.formatBps(modelData.rxBps)
          rightText: Model.formatBps(modelData.txBps)
          strong: modelData.name === view.stats.net.iface
        }
      }
      Small {
        width: parent.width
        wrapMode: Text.WordWrap
        color: view.dim
        topPadding: Style.space(4)
        text: strings.t("lens.netNote").arg(Model.formatBytes(view.stats.net.rxTotal)).arg(Model.formatBytes(view.stats.net.txTotal))
      }
    }
  }

  // ================= parts =================
  component Small: Text {
    textFormat: Text.PlainText
    color: view.fg
    font.family: view.fontFamily
    font.pixelSize: Style.font.bodySmall
  }

  component Caption: Text {
    textFormat: Text.PlainText
    color: view.dim
    font.family: view.fontFamily
    font.pixelSize: Style.font.caption
    font.bold: true
    font.letterSpacing: 1.2
    font.capitalization: Font.AllUppercase
  }

  component Head: Caption {
    property bool on: false
    color: on ? view.fg : view.dim
    horizontalAlignment: Text.AlignRight
    verticalAlignment: Text.AlignVCenter
    height: parent ? parent.height : implicitHeight
    elide: Text.ElideRight
  }

  component KeyHint: Rectangle {
    property alias text: hintText.text
    width: hintText.implicitWidth + Style.space(8)
    height: hintText.implicitHeight + Style.space(2)
    radius: Style.space(3)
    color: "transparent"
    border.width: 1
    border.color: view.line
    Text {
      id: hintText
      anchors.centerIn: parent
      textFormat: Text.PlainText
      color: view.dim
      font.family: view.fontFamily
      font.pixelSize: Style.font.caption
    }
  }

  component Meter: Rectangle {
    property real value: 0
    property color fill: view.accent
    height: Style.space(5)
    radius: height / 2
    color: view.alpha(view.fg, 0.10)
    Rectangle {
      height: parent.height
      radius: parent.radius
      width: Math.max(parent.height, parent.width * Math.min(1, Math.max(0, parent.value) / 100))
      color: parent.fill
      Behavior on width { NumberAnimation { duration: Style.duration(280); easing.type: Easing.OutCubic } }
    }
  }

  component KeyValue: Item {
    property string leftText: ""
    property string middleText: ""
    property string rightText: ""
    property bool faint: false
    property bool strong: false
    width: parent ? parent.width : 0
    implicitHeight: Style.space(20)
    Small { width: parent.width * 0.5; elide: Text.ElideRight; text: parent.leftText; color: parent.faint ? view.dim : view.fg; font.bold: parent.strong; anchors.verticalCenter: parent.verticalCenter }
    Small { x: parent.width * 0.5; width: parent.width * 0.25; horizontalAlignment: Text.AlignRight; text: parent.middleText; color: parent.faint ? view.dim : view.fg; anchors.verticalCenter: parent.verticalCenter }
    Small { x: parent.width * 0.75; width: parent.width * 0.25; horizontalAlignment: Text.AlignRight; text: parent.rightText; color: view.dim; anchors.verticalCenter: parent.verticalCenter }
  }

  component Chip: Rectangle {
    id: chip
    property string text: ""
    property bool on: false
    signal clicked()
    width: chipText.implicitWidth + Style.space(18)
    height: chipText.implicitHeight + Style.space(4)
    radius: height / 2
    color: on ? view.accent : (chipMouse.containsMouse ? view.hoverFill : "transparent")
    border.width: 1
    border.color: on ? view.accent : view.line
    Text {
      id: chipText
      anchors.centerIn: parent
      textFormat: Text.PlainText
      text: chip.text
      color: chip.on ? Commons.Color.popups.background : view.fg
      font.family: view.fontFamily
      font.pixelSize: Style.font.caption
    }
    MouseArea { id: chipMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: chip.clicked() }
  }

  component Segment: Rectangle {
    id: seg
    property string text: ""
    property bool on: false
    property bool first: false
    signal clicked()
    width: segText.implicitWidth + Style.space(18)
    height: Style.space(26)
    radius: Style.space(4)
    color: on ? view.alpha(view.fg, 0.14) : (segMouse.containsMouse ? view.hoverFill : "transparent")
    border.width: 1
    border.color: view.line
    Text {
      id: segText
      anchors.centerIn: parent
      textFormat: Text.PlainText
      text: seg.text
      color: seg.on ? view.fg : view.dim
      font.family: view.fontFamily
      font.pixelSize: Style.font.caption
    }
    MouseArea { id: segMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: seg.clicked() }
  }

  component Tile: Rectangle {
    id: tile
    property string lensKey: ""
    property string keyHint: ""
    property string label: ""
    property string valueText: ""
    property string unitText: ""
    property color valueColor: view.fg
    property string sub: ""
    property var values: []
    property var values2: []
    property real maxValue: 0
    property string leftNote: ""
    property string rightNote: ""
    readonly property bool on: view.lens === lensKey

    width: tiles.tileW
    height: tileColumn.implicitHeight + Style.space(16)
    radius: Style.space(8)
    color: tileMouse.containsMouse ? view.alpha(view.fg, 0.08) : view.alpha(view.fg, 0.04)
    border.width: on ? 2 : 1
    border.color: on ? view.accent : view.line
    Behavior on color { ColorAnimation { duration: Style.duration(120) } }

    Column {
      id: tileColumn
      x: Style.space(10); y: Style.space(8)
      width: parent.width - Style.space(20)
      spacing: Style.space(2)

      Item {
        width: parent.width
        implicitHeight: tileLabel.implicitHeight
        Row {
          spacing: Style.space(5)
          Text {
            textFormat: Text.PlainText
            text: view.icons[tile.lensKey]
            color: Model.SERIES[tile.lensKey]
            font.family: view.fontFamily
            font.pixelSize: Style.font.bodySmall
          }
          Caption { id: tileLabel; color: tile.on ? view.fg : view.dim; text: tile.label }
        }
        KeyHint { anchors.right: parent.right; text: tile.keyHint; opacity: 0.8 }
      }

      Row {
        // A long rate shrinks to fit a narrow tile instead of running over it.
        scale: Math.min(1, parent.width / Math.max(1, implicitWidth))
        transformOrigin: Item.Left
        Text {
          textFormat: Text.PlainText
          text: tile.valueText
          color: tile.valueColor
          font.family: view.fontFamily
          font.pixelSize: Style.font.display
          font.bold: true
          Behavior on color { ColorAnimation { duration: Style.duration(200) } }
        }
        Text {
          anchors.baseline: parent.children[0].baseline
          textFormat: Text.PlainText
          text: tile.unitText
          color: view.dim
          font.family: view.fontFamily
          font.pixelSize: Style.font.bodySmall
        }
      }

      Small { width: parent.width; elide: Text.ElideRight; color: view.dim; font.pixelSize: Style.font.caption; text: tile.sub }

      Sparkline {
        width: parent.width
        height: Style.space(view.detail ? 52 : 26)
        values: tile.values
        values2: tile.values2
        max: tile.maxValue
        color: Model.SERIES[tile.lensKey]
        slots: Model.HISTORY
        grid: view.detail
        gridColor: view.alpha(view.fg, 0.07)
      }

      Item {
        visible: view.detail
        width: parent.width
        implicitHeight: noteLeft.implicitHeight
        Small { id: noteLeft; font.pixelSize: Style.font.caption; color: view.dim; text: tile.leftNote; width: parent.width / 2; elide: Text.ElideRight }
        Small { anchors.right: parent.right; font.pixelSize: Style.font.caption; color: view.dim; text: tile.rightNote; width: parent.width / 2; horizontalAlignment: Text.AlignRight; elide: Text.ElideLeft }
      }
    }

    MouseArea { id: tileMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: view.setLens(tile.lensKey) }
  }

  component ProcRow: Rectangle {
    id: row
    required property var modelData
    required property int index
    readonly property bool selected: view.cursorKey === modelData.key
    readonly property bool hot: rowMouse.containsMouse || selected
    readonly property bool child: modelData.kind === "child"
    readonly property bool blocked: modelData.killPids.length === 0
    readonly property var lensKey: view.lens === "net" ? "mem" : view.lens

    width: rowColumn.width
    height: view.rowH
    radius: Style.space(4)
    color: hot ? view.hoverFill : "transparent"

    Rectangle { visible: row.selected; width: 2; height: parent.height - Style.space(8); anchors.verticalCenter: parent.verticalCenter; color: view.accent }

    MouseArea {
      id: rowMouse
      anchors.fill: parent
      hoverEnabled: true
      onClicked: {
        view.cursorKey = row.modelData.key
        if (row.modelData.kind === "group") view.toggleGroup(row.modelData.name)
      }
    }

    Row {
      x: Style.space(6)
      anchors.verticalCenter: parent.verticalCenter
      spacing: table.gap

      Item {
        width: table.nameW
        height: view.rowH
        Text {
          id: caret
          x: row.child ? Style.space(14) : 0
          width: Style.space(12)
          anchors.verticalCenter: parent.verticalCenter
          textFormat: Text.PlainText
          text: row.modelData.kind === "group" ? "›" : ""
          rotation: row.modelData.open ? 90 : 0
          color: view.dim
          font.family: view.fontFamily
          font.pixelSize: Style.font.body
          Behavior on rotation { NumberAnimation { duration: Style.duration(140); easing.type: Easing.OutCubic } }
        }
        Small {
          anchors.left: caret.right
          anchors.right: parent.right
          anchors.verticalCenter: parent.verticalCenter
          elide: Text.ElideRight
          color: row.blocked ? view.dim : (row.child ? view.alpha(view.fg, 0.8) : view.fg)
          text: row.child ? strings.t("child").arg(row.modelData.pid).arg(row.modelData.state) : row.modelData.name
        }
        Small {
          visible: row.modelData.kind === "group"
          anchors.right: parent.right
          anchors.verticalCenter: parent.verticalCenter
          color: view.dim
          font.pixelSize: Style.font.caption
          text: "×" + row.modelData.count
        }
      }
      Cell { visible: view.detail; width: table.pidW; color: view.dim; text: row.modelData.kind === "group" ? "–" : String(row.modelData.pid) }
      Cell { visible: view.detail; width: table.thrW; color: view.dim; text: view.fmt(row.modelData.threads) }
      Cell {
        visible: view.detail; width: table.otherW; color: view.dim
        text: view.lens === "cpu" ? Model.formatKb(row.modelData.rssKb) : Model.formatCpu(row.modelData.cpu)
      }
      Item {
        width: table.shareW
        height: view.rowH
        Meter {
          anchors.left: parent.left; anchors.right: parent.right; anchors.verticalCenter: parent.verticalCenter
          value: row.modelData.share * 100
          fill: Model.SERIES[row.lensKey]
        }
      }
      Cell {
        width: table.valueW
        text: row.lensKey === "cpu" ? Model.formatCpu(row.modelData.cpu)
          : row.lensKey === "disk" ? (row.modelData.ioBps > 1024 ? Model.formatBps(row.modelData.ioBps) : "–")
          : Model.formatKb(row.modelData.rssKb)
        color: row.blocked ? view.dim : view.fg
      }
      Item {
        width: table.killW
        height: view.rowH

        Text {
          visible: row.blocked
          anchors.centerIn: parent
          textFormat: Text.PlainText
          text: row.modelData.reason === "protected" ? view.icons.shield : view.icons.lock
          color: view.dim
          font.family: view.fontFamily
          font.pixelSize: Style.font.bodySmall
          MouseArea { id: lockMouse; anchors.fill: parent; anchors.margins: -4; hoverEnabled: true }
          PanelToolTip {
            visible: lockMouse.containsMouse
            text: row.modelData.reason === "protected" ? strings.t("reason.protected") : strings.t("reason.other").arg(row.modelData.user)
            fontFamily: view.fontFamily
          }
        }

        Rectangle {
          visible: !row.blocked
          anchors.centerIn: parent
          width: parent.width
          height: killText.implicitHeight + Style.space(6)
          radius: Style.space(4)
          color: killMouse.containsMouse ? Model.RED : "transparent"
          border.width: 1
          border.color: Qt.rgba(0.94, 0.32, 0.32, row.hot ? 0.9 : 0.45)
          Text {
            id: killText
            anchors.centerIn: parent
            textFormat: Text.PlainText
            text: row.modelData.kind === "group" ? strings.t("killN").arg(row.modelData.killPids.length) : strings.t("kill")
            color: killMouse.containsMouse ? Commons.Color.popups.background : Model.RED
            font.family: view.fontFamily
            font.pixelSize: Style.font.caption
            font.bold: true
          }
          MouseArea {
            id: killMouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: view.killRow(row.modelData)
          }
        }
      }
    }
  }

  component Cell: Small {
    horizontalAlignment: Text.AlignRight
    elide: Text.ElideRight
    anchors.verticalCenter: parent ? parent.verticalCenter : undefined
  }
}
