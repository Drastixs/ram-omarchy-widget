// Pure helpers for the RAM widget. `ramtop list` output, one record a line:
//   mem  <percent> <used_kb> <total_kb>
//   clk  <ticks per second> <cpu count>
//   p    <pid> <cpu ticks> <rss kb> <protected 0|1> <name>

var GREEN = "#4ade80"
var AMBER = "#f5a524"
var RED = "#f05252"

function level(percent) {
  if (percent >= 85) return "high"
  if (percent >= 60) return "medium"
  return "low"
}

function levelColor(percent) {
  var l = level(percent)
  return l === "high" ? RED : (l === "medium" ? AMBER : GREEN)
}

function parseMem(raw) {
  var lines = String(raw || "").split("\n")
  for (var i = 0; i < lines.length; i++) {
    var f = lines[i].split("\t")
    if (f[0] === "mem" && f.length >= 4)
      return { percent: Number(f[1]), usedKb: Number(f[2]), totalKb: Number(f[3]) }
  }
  return null
}

// Returns { mem, processes, ticks } where `ticks` maps pid -> cpu ticks for
// the next sample. CPU is the share of the whole machine since `previous`.
function parseList(raw, previous, nowMs) {
  var lines = String(raw || "").split("\n")
  var clk = 100, ncpu = 1
  var mem = null
  var processes = []
  var ticks = {}
  var prevTicks = previous && previous.ticks ? previous.ticks : {}
  var dt = previous && previous.atMs ? (nowMs - previous.atMs) / 1000 : 0

  for (var i = 0; i < lines.length; i++) {
    var f = lines[i].split("\t")
    if (f[0] === "mem" && f.length >= 4) {
      mem = { percent: Number(f[1]), usedKb: Number(f[2]), totalKb: Number(f[3]) }
    } else if (f[0] === "clk" && f.length >= 3) {
      clk = Number(f[1]) || 100
      ncpu = Number(f[2]) || 1
    } else if (f[0] === "p" && f.length >= 6) {
      var pid = Number(f[1])
      var t = Number(f[2])
      ticks[pid] = t
      var cpu = -1
      if (dt > 0 && prevTicks[pid] !== undefined)
        cpu = Math.max(0, (t - prevTicks[pid]) / clk / dt / ncpu * 100)
      processes.push({
        pid: pid,
        rssKb: Number(f[3]),
        protected: f[4] === "1",
        name: f.slice(5).join(" ").substring(0, 80),
        cpu: cpu
      })
    }
  }
  return { mem: mem, processes: processes, ticks: ticks, atMs: nowMs }
}

function sortProcesses(processes, key) {
  var list = processes.slice()
  list.sort(function(a, b) {
    if (key === "cpu" && b.cpu !== a.cpu) return b.cpu - a.cpu
    return b.rssKb - a.rssKb
  })
  return list
}

function formatKb(kb) {
  if (kb >= 1024 * 1024) return (kb / 1024 / 1024).toFixed(1) + " GB"
  return Math.round(kb / 1024) + " MB"
}

function formatCpu(cpu) {
  if (cpu < 0) return "—"
  return cpu.toFixed(cpu >= 10 ? 0 : 1) + "%"
}

if (typeof module !== "undefined") {
  module.exports = {
    GREEN: GREEN, AMBER: AMBER, RED: RED,
    level: level, levelColor: levelColor, parseMem: parseMem, parseList: parseList,
    sortProcesses: sortProcesses, formatKb: formatKb, formatCpu: formatCpu
  }
}
