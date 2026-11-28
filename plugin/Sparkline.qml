import QtQuick

// A small history graph: `values` as a line with a soft fill, and optional
// `values2` as a dashed line on the same scale (network upload).
Canvas {
  id: root

  property var values: []
  property var values2: []
  property real max: 0          // 0 = fit to the data
  property color color: "#338ced"
  property int slots: 60        // the x axis always spans this many samples
  property bool grid: false
  property color gridColor: Qt.rgba(1, 1, 1, 0.07)

  onValuesChanged: requestPaint()
  onAvailableChanged: if (available) requestPaint()
  onValues2Changed: requestPaint()
  onWidthChanged: requestPaint()
  onHeightChanged: requestPaint()
  onColorChanged: requestPaint()

  function scaleTop() {
    if (root.max > 0) return root.max
    var m = 1
    var all = (root.values || []).concat(root.values2 || [])
    for (var i = 0; i < all.length; i++) if (all[i] > m) m = all[i]
    return m * 1.15
  }

  onPaint: {
    var ctx = getContext("2d")
    ctx.reset()
    var w = width, h = height
    if (w <= 0 || h <= 0) return
    if (root.grid) {
      ctx.strokeStyle = root.gridColor
      ctx.lineWidth = 1
      for (var g = 1; g < 4; g++) {
        var gy = Math.round(h * g / 4) + 0.5
        ctx.beginPath(); ctx.moveTo(0, gy); ctx.lineTo(w, gy); ctx.stroke()
      }
    }
    var m = scaleTop()
    var n = Math.max(2, root.slots)
    function path(list) {
      var start = n - list.length
      for (var i = 0; i < list.length; i++) {
        var x = (start + i) / (n - 1) * w
        var y = h - 1 - Math.min(list[i], m) / m * (h - 3)
        if (i === 0) ctx.moveTo(x, y); else ctx.lineTo(x, y)
      }
      return start
    }
    var a = root.values || []
    if (a.length > 1) {
      ctx.beginPath()
      var start = path(a)
      ctx.lineTo(w, h); ctx.lineTo(start / (n - 1) * w, h); ctx.closePath()
      var grad = ctx.createLinearGradient(0, 0, 0, h)
      grad.addColorStop(0, Qt.rgba(root.color.r, root.color.g, root.color.b, 0.35))
      grad.addColorStop(1, Qt.rgba(root.color.r, root.color.g, root.color.b, 0.02))
      ctx.fillStyle = grad
      ctx.fill()
      ctx.beginPath(); path(a)
      ctx.strokeStyle = root.color; ctx.lineWidth = 1.5; ctx.lineJoin = "round"
      ctx.stroke()
    }
    var b = root.values2 || []
    if (b.length > 1) {
      ctx.beginPath(); path(b)
      ctx.setLineDash([4, 3])
      ctx.strokeStyle = root.color; ctx.lineWidth = 1.2
      ctx.stroke()
      ctx.setLineDash([])
    }
  }
}
