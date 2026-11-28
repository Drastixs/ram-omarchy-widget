import QtQuick

// One row per core, one cell per sample: darker = idle, brighter = busy.
Canvas {
  id: root

  property var rows: []         // [[percent, ...] per core], oldest first
  property int slots: 60
  property color color: "#338ced"

  onRowsChanged: requestPaint()
  onAvailableChanged: if (available) requestPaint()
  onWidthChanged: requestPaint()
  onHeightChanged: requestPaint()

  onPaint: {
    var ctx = getContext("2d")
    ctx.reset()
    var list = root.rows || []
    if (!list.length || width <= 0 || height <= 0) return
    var cw = width / root.slots, ch = height / list.length
    var rgb = Math.round(root.color.r * 255) + "," + Math.round(root.color.g * 255) + "," + Math.round(root.color.b * 255)
    for (var r = 0; r < list.length; r++) {
      var row = list[r] || []
      var start = root.slots - row.length
      for (var c = 0; c < row.length; c++) {
        // Square root, so the 1–10% a quiet core spends still shows.
        var v = Math.sqrt(Math.max(0, Math.min(100, row[c])) / 100)
        ctx.fillStyle = "rgba(" + rgb + "," + (0.08 + v * 0.92).toFixed(3) + ")"
        ctx.fillRect((start + c) * cw, r * ch, Math.max(1, cw - 0.5), Math.max(1, ch - 1.5))
      }
    }
  }
}
