import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import "Model.js" as Model

// Renders SystemView offscreen with live ramtop data, drives it like a user,
// checks the results, and saves screenshots. Kill requests are recorded,
// never sent. Run by tests/look.sh.
ShellRoot {
  id: root
  property var view: null
  property var sys: null
  property int samples: 0
  property int step: 0
  property int failures: 0
  property var killAsk: null

  function check(name, ok, detail) {
    if (!ok) failures++
    console.log("TEST " + (ok ? "ok   " : "FAIL ") + name + (detail !== undefined ? "  [" + detail + "]" : ""))
  }
  function shot(name) { shotTimer.name = name; shotTimer.restart() }
  // Canvases show their first paint a frame or two later, so wait a little.
  Timer { id: shotTimer; property string name: ""; interval: 200; onTriggered: frame.grabToImage(function(r) { r.saveToFile("@OUT@/" + shotTimer.name + ".png") }) }
  function fit() {
    view.width = Style.space(view.detail ? 640 : 480)
    frame.width = Qt.binding(function() { return root.view.width + 28 })
    frame.height = Qt.binding(function() { return root.view.implicitHeight + 28 })
  }

  QtObject { id: fakeBar; property color foreground: Commons.Color.popups.text; property string fontFamily: Style.font.family }

  Process {
    id: snap
    command: ["@RAMTOP@", "snap"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: { root.sys = Model.step(root.sys, Model.parseSnap(text), Date.now()); root.samples++ }
    }
  }

  FloatingWindow {
    implicitWidth: 720
    implicitHeight: 1100
    color: Commons.Color.background
    Rectangle {
      id: frame
      width: 520; height: 600
      color: Commons.Color.popups.background
      border.width: 2
      border.color: Commons.Color.popups.border
    }
  }

  Timer {
    interval: 350
    repeat: true
    running: true
    onTriggered: {
      if (root.samples < 8) { if (!snap.running) snap.running = true; return }
      var v = root.view
      if (root.step === 0) {
        var c = Qt.createComponent("file://@PLUGIN@/SystemView.qml")
        if (c.status !== Component.Ready) { console.log("TEST FAIL load " + c.errorString()); Qt.quit(); return }
        v = root.view = c.createObject(frame, { x: 14, y: 14, bar: fakeBar, stats: Qt.binding(function() { return root.sys }) })
        v.killRequested.connect(function(pids, name) { root.killAsk = { pids: pids, name: name } })
        root.fit()
      } else if (root.step === 1) {
        check("has rows", v.rows.length > 0, v.rows.length)
        check("starts on the RAM lens, grouped", v.lens === "mem" && v.grouped)
        check("rows sorted by RAM", v.rows.length < 2 || v.rows[0].rssKb >= v.rows[1].rssKb)
        check("root processes are listed but locked", v.rows.some(function(r) { return r.reason === "other" }))
        root.fit(); shot("1-simple-ram")
      } else if (root.step === 2) {
        v.textKey("1", 0)
        check("key 1 picks the CPU lens", v.lens === "cpu")
        root.fit(); shot("2-simple-cpu")
      } else if (root.step === 3) {
        v.textKey("v", 0)
        check("v opens Detail", v.detail)
        root.fit(); shot("3-detail-cpu")
      } else if (root.step === 4) {
        v.moveRequested(1, 0)
        check("right arrow moves to the next lens", v.lens === "mem")
        root.fit(); shot("4-detail-ram")
      } else if (root.step === 5) {
        v.textKey("3", 0); root.fit(); shot("5-detail-disk")
      } else if (root.step === 6) {
        v.textKey("4", 0); root.fit(); shot("6-detail-net")
        check("net lens lists memory", v.rows.length < 2 || v.rows[0].rssKb >= v.rows[1].rssKb)
      } else if (root.step === 7) {
        v.textKey("2", 0)
        v.setQuery("Isolated")
        check("search filters by name", v.rows.length > 0 && v.rows.every(function(r) { return r.name.indexOf("Isolated") === 0 }), v.rows.length)
        v.moveRequested(0, 1)
        check("down selects the first row", v.cursorIndex === 0)
        var groupRow = v.rows[0], before = v.rows.length
        v.activateRequested(0)
        check("enter opens a group", groupRow.kind !== "group" || v.rows.length === before + groupRow.count, before + " -> " + v.rows.length)
        root.fit(); shot("7-search-open-group")
      } else if (root.step === 8) {
        root.killAsk = null
        v.deleteRequested()
        check("delete asks to kill the selected app", root.killAsk && root.killAsk.pids.length > 0, root.killAsk ? root.killAsk.pids.length : 0)
        v.setQuery("is:protected")
        v.reset(); v.moveRequested(0, 1)
        root.killAsk = null
        v.deleteRequested()
        check("protected rows never ask to kill", root.killAsk === null)
        v.setQuery("user:root")
        check("other users' rows have no kill", v.rows.every(function(r) { return r.killPids.length === 0 }), v.rows.length)
        v.setQuery("cpu>1000")
        root.fit(); shot("8-empty")
        check("impossible filter shows nothing", v.rows.length === 0)
      } else if (root.step === 9) {
        v.setQuery("")
        v.textKey("g", 0)
        check("g turns grouping off", !v.grouped && v.rows.every(function(r) { return r.kind === "proc" }))
        v.textKey("v", 0)
        v.statusText = "Killed firefox · 1.2 GB freed"
        root.fit(); shot("9-simple-flat-status")
      } else if (root.step === 10) {
        v.startSearch()
        check("slash search blocks list keys", v.blocked)
        v.stopSearch()
        check("search ends", !v.searching)
      } else if (root.step === 11) {
        console.log("TEST done " + (root.failures ? root.failures + " failed" : "all passed"))
        Qt.quit()
      }
      root.step++
    }
  }
}
