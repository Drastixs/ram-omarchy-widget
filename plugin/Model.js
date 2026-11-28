// Pure helpers for the system widget. No QML here, so node can test it.
//
// `ramtop stats` and `ramtop snap` print one record a line, fields split by tabs:
//   mem   <percent> <used_kb> <total_kb>
//   memx  <total_kb> <available_kb> <cache_kb> <swap_total_kb> <swap_free_kb>
//   clk   <ticks per second> <cpu count>
//   cpu   all|<n> <user> <system> <iowait> <idle>              (ticks)
//   load  <1 min> <5 min> <15 min>
//   freq  <MHz>
//   temp  <degrees C>
//   disk  <name> <read bytes> <written bytes> <busy ms>
//   mount <path> <fs> <used_kb> <total_kb>
//   net   <iface> <rx bytes> <tx bytes>
//   route <iface>
//   addr  <iface> <ipv4>
//   proc  <pid> <ppid> <mine 0|1> <protected 0|1> <state> <nice> <threads>
//         <cpu ticks> <rss kb> <read bytes|-1> <write bytes|-1> <user> <name>

var GREEN = "#4ade80"
var AMBER = "#f5a524"
var RED = "#f05252"

// Series colors, one per resource. Checked for color blindness on a dark
// surface (blue, orange, teal pass all-pairs); network also gets a dash.
var SERIES = { cpu: "#338ced", mem: "#e76624", disk: "#00a888", net: "#9887ef" }
var LENSES = ["cpu", "mem", "disk", "net"]
var HISTORY = 60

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

// Raw counters from one `ramtop stats` or `ramtop snap` run. `procs` is null
// for `stats`, which has no process lines.
function parseSnap(raw) {
  var out = {
    mem: null, memx: null, clk: 100, ncpu: 1, cpu: {}, cores: [], load: null, freqMhz: 0, tempC: null,
    disks: [], mounts: [], nets: [], route: "", addrs: {}, procs: null
  }
  var lines = String(raw || "").split("\n")
  for (var i = 0; i < lines.length; i++) {
    var f = lines[i].split("\t")
    var k = f[0]
    if (k === "mem" && f.length >= 4) {
      out.mem = { percent: Number(f[1]), usedKb: Number(f[2]), totalKb: Number(f[3]) }
    } else if (k === "memx" && f.length >= 6) {
      out.memx = { totalKb: +f[1], availKb: +f[2], cacheKb: +f[3], swapTotalKb: +f[4], swapFreeKb: +f[5] }
    } else if (k === "clk" && f.length >= 3) {
      out.clk = Number(f[1]) || 100
      out.ncpu = Number(f[2]) || 1
    } else if (k === "cpu" && f.length >= 6) {
      var c = { user: +f[2], system: +f[3], iowait: +f[4], idle: +f[5] }
      if (f[1] === "all") out.cpu = c
      else out.cores[Number(f[1])] = c
    } else if (k === "load" && f.length >= 4) {
      out.load = [+f[1], +f[2], +f[3]]
    } else if (k === "freq") {
      out.freqMhz = Number(f[1]) || 0
    } else if (k === "temp") {
      out.tempC = Number(f[1])
    } else if (k === "disk" && f.length >= 5) {
      out.disks.push({ name: f[1], read: +f[2], write: +f[3], busyMs: +f[4] })
    } else if (k === "mount" && f.length >= 5) {
      out.mounts.push({ path: f[1], fs: f[2], usedKb: +f[3], totalKb: +f[4] })
    } else if (k === "net" && f.length >= 4) {
      out.nets.push({ name: f[1], rx: +f[2], tx: +f[3] })
    } else if (k === "route") {
      out.route = f[1] || ""
    } else if (k === "addr" && f.length >= 3) {
      if (!out.addrs[f[1]]) out.addrs[f[1]] = f[2]
    } else if (k === "proc" && f.length >= 14) {
      if (!out.procs) out.procs = []
      out.procs.push({
        pid: +f[1], ppid: +f[2], mine: f[3] === "1", protected: f[4] === "1", state: f[5],
        nice: +f[6], threads: +f[7], ticks: +f[8], rssKb: +f[9], readTotal: +f[10], writeTotal: +f[11],
        user: f[12].substring(0, 32), name: f.slice(13).join(" ").substring(0, 80)
      })
    }
  }
  return out
}

function busy(prev, cur) {
  if (!prev || !cur) return null
  var used = (cur.user - prev.user) + (cur.system - prev.system)
  var total = used + (cur.iowait - prev.iowait) + (cur.idle - prev.idle)
  if (total <= 0) return null
  return {
    total: used / total * 100,
    user: (cur.user - prev.user) / total * 100,
    system: (cur.system - prev.system) / total * 100,
    iowait: (cur.iowait - prev.iowait) / total * 100
  }
}

function rate(prev, cur, seconds) {
  if (prev === undefined || prev === null || cur < 0 || prev < 0 || seconds <= 0) return 0
  return Math.max(0, (cur - prev) / seconds)
}

function pushed(list, value, size) {
  var out = (list || []).slice(-(size - 1))
  out.push(value)
  return out
}

// Turns two samples of raw counters into rates and adds them to the history.
// `prev` is the state this function returned last time (or null).
function step(prev, snap, nowMs) {
  var dt = prev && prev.atMs ? (nowMs - prev.atMs) / 1000 : 0
  var last = prev ? prev.raw : null
  var s = {
    atMs: nowMs, raw: snap, ready: !!(prev && dt > 0), ncpu: snap.ncpu,
    load: snap.load || [0, 0, 0], freqGhz: snap.freqMhz / 1000, tempC: snap.tempC
  }

  // CPU
  var all = busy(last && last.cpu, snap.cpu)
  s.cpu = all ? all : (prev ? prev.cpu : { total: 0, user: 0, system: 0, iowait: 0 })
  s.cores = []
  for (var i = 0; i < snap.cores.length; i++) {
    var b = busy(last && last.cores[i], snap.cores[i])
    s.cores.push(b ? b.total : (prev && prev.cores[i] !== undefined ? prev.cores[i] : 0))
  }

  // Memory
  var m = snap.memx || {}
  var total = m.totalKb || (snap.mem ? snap.mem.totalKb : 0)
  var used = snap.mem ? snap.mem.usedKb : total - (m.availKb || 0)
  s.mem = {
    totalKb: total, usedKb: used, percent: snap.mem ? snap.mem.percent : (total ? used / total * 100 : 0),
    availKb: m.availKb || 0, cacheKb: m.cacheKb || 0,
    swapTotalKb: m.swapTotalKb || 0, swapUsedKb: Math.max(0, (m.swapTotalKb || 0) - (m.swapFreeKb || 0))
  }

  // Disk: rates summed over whole disks; busy is the busiest disk.
  var lastDisks = {}
  if (last) for (i = 0; i < last.disks.length; i++) lastDisks[last.disks[i].name] = last.disks[i]
  var rd = 0, wr = 0, busyPct = 0
  for (i = 0; i < snap.disks.length; i++) {
    var d = snap.disks[i], pd = lastDisks[d.name]
    if (!pd) continue
    rd += rate(pd.read, d.read, dt)
    wr += rate(pd.write, d.write, dt)
    if (dt > 0) busyPct = Math.max(busyPct, Math.min(100, (d.busyMs - pd.busyMs) / (dt * 1000) * 100))
  }
  s.disk = { readBps: rd, writeBps: wr, busyPct: busyPct, mounts: snap.mounts, disks: snap.disks.map(function(x) { return x.name }) }

  // Network: the default-route interface is the headline.
  var lastNets = {}
  if (last) for (i = 0; i < last.nets.length; i++) lastNets[last.nets[i].name] = last.nets[i]
  var ifaces = []
  for (i = 0; i < snap.nets.length; i++) {
    var n = snap.nets[i], pn = lastNets[n.name]
    ifaces.push({ name: n.name, ip: snap.addrs[n.name] || "", rxBps: pn ? rate(pn.rx, n.rx, dt) : 0, txBps: pn ? rate(pn.tx, n.tx, dt) : 0, rxTotal: n.rx, txTotal: n.tx })
  }
  var main = null
  for (i = 0; i < ifaces.length; i++) if (ifaces[i].name === snap.route) main = ifaces[i]
  if (!main && ifaces.length) main = ifaces[0]
  s.net = {
    iface: main ? main.name : "", ip: main ? main.ip : "", rxBps: main ? main.rxBps : 0, txBps: main ? main.txBps : 0,
    rxTotal: main ? main.rxTotal : 0, txTotal: main ? main.txTotal : 0, ifaces: ifaces
  }

  // Processes: CPU as a share of the whole machine, like `top` with Irix off.
  if (snap.procs) {
    var lastProcs = {}
    var prevProcs = last && last.procs ? last.procs : (prev && prev.lastProcRaw ? prev.lastProcRaw : null)
    var pdt = prev && prev.procAtMs ? (nowMs - prev.procAtMs) / 1000 : 0
    if (prevProcs) for (i = 0; i < prevProcs.length; i++) lastProcs[prevProcs[i].pid] = prevProcs[i]
    s.procs = []
    for (i = 0; i < snap.procs.length; i++) {
      var p = snap.procs[i], pp = lastProcs[p.pid]
      var cpu = pp && pdt > 0 ? Math.max(0, (p.ticks - pp.ticks) / snap.clk / pdt / snap.ncpu * 100) : -1
      var r = pp ? rate(pp.readTotal, p.readTotal, pdt) : 0
      var w = pp ? rate(pp.writeTotal, p.writeTotal, pdt) : 0
      s.procs.push({
        pid: p.pid, ppid: p.ppid, mine: p.mine, protected: p.protected, state: p.state, nice: p.nice,
        threads: p.threads, rssKb: p.rssKb, cpu: cpu, readBps: r, writeBps: w, ioBps: r + w,
        user: p.user, name: p.name
      })
    }
    s.lastProcRaw = snap.procs
    s.procAtMs = nowMs
  } else {
    s.procs = prev ? prev.procs : []
    s.lastProcRaw = prev ? prev.lastProcRaw : null
    s.procAtMs = prev ? prev.procAtMs : 0
  }

  // History, oldest first. Only real rates go in, never the first sample.
  var h = prev && prev.hist ? prev.hist : { cpu: [], mem: [], disk: [], diskBusy: [], rx: [], tx: [], cores: [] }
  if (s.ready) {
    var cores = []
    for (i = 0; i < s.cores.length; i++) cores.push(pushed(h.cores[i], s.cores[i], HISTORY))
    h = {
      cpu: pushed(h.cpu, s.cpu.total, HISTORY), mem: pushed(h.mem, s.mem.percent, HISTORY),
      disk: pushed(h.disk, rd + wr, HISTORY), diskBusy: pushed(h.diskBusy, busyPct, HISTORY),
      rx: pushed(h.rx, s.net.rxBps, HISTORY), tx: pushed(h.tx, s.net.txBps, HISTORY), cores: cores
    }
  } else if (!prev || !prev.hist) {
    h = { cpu: [], mem: [s.mem.percent], disk: [], diskBusy: [], rx: [], tx: [], cores: [] }
  }
  s.hist = h
  return s
}

// Why a process has no Kill button, or "" when it can be killed.
function killReason(p) {
  if (p.protected) return "protected"
  if (!p.mine) return "other"
  return ""
}

function metric(p, lens) {
  if (lens === "cpu") return Math.max(0, p.cpu)
  if (lens === "disk") return p.ioBps || 0
  return p.rssKb
}

// Search: free words match the name, user, or pid. Filters:
//   cpu>5  cpu<1  mem>500m  ram>1g  io>1m  threads>20
//   user:root  state:R  is:mine  is:killable  is:protected
var UNIT_KB = { k: 1, m: 1024, g: 1024 * 1024 }
var UNIT_B = { k: 1024, m: 1024 * 1024, g: 1024 * 1024 * 1024 }

function parseQuery(text) {
  var tokens = String(text || "").trim().toLowerCase().split(/\s+/).filter(function(t) { return t !== "" })
  var tests = []
  tokens.forEach(function(tok) {
    var m = tok.match(/^(cpu|mem|ram|io|threads)(>=|<=|>|<|=)([\d.]+)([kmg]?)b?%?$/)
    if (m) {
      var field = m[1], op = m[2], v = parseFloat(m[3]), unit = m[4]
      var get
      if (field === "cpu") get = function(p) { return Math.max(0, p.cpu) }
      else if (field === "threads") get = function(p) { return p.threads }
      else if (field === "io") { v = v * (unit ? UNIT_B[unit] : 1); get = function(p) { return p.ioBps || 0 } }
      else { v = v * (unit ? UNIT_KB[unit] : 1024); get = function(p) { return p.rssKb } } // mem without a unit is MB
      tests.push(function(p) {
        var a = get(p)
        return op === ">" ? a > v : op === "<" ? a < v : op === ">=" ? a >= v : op === "<=" ? a <= v : a === v
      })
      return
    }
    m = tok.match(/^(user|state|is|pid):(.+)$/)
    if (m) {
      var key = m[1], val = m[2]
      if (key === "user") tests.push(function(p) { return p.user.toLowerCase().indexOf(val) === 0 })
      else if (key === "state") tests.push(function(p) { return p.state.toLowerCase() === val })
      else if (key === "pid") tests.push(function(p) { return String(p.pid).indexOf(val) === 0 })
      else tests.push(function(p) {
        if (val === "mine") return p.mine
        if (val === "killable") return killReason(p) === ""
        if (val === "protected") return p.protected
        if (val === "root") return p.user === "root"
        return true
      })
      return
    }
    tests.push(function(p) {
      return p.name.toLowerCase().indexOf(tok) >= 0 || p.user.toLowerCase().indexOf(tok) === 0 || String(p.pid).indexOf(tok) === 0
    })
  })
  return tests
}

function filterProcs(procs, opts) {
  var tests = parseQuery(opts.query)
  var lens = opts.lens || "mem"
  return (procs || []).filter(function(p) {
    if (opts.killed && opts.killed[p.pid]) return false
    if (opts.mine && !p.mine) return false
    if (opts.killable && killReason(p) !== "") return false
    if (opts.heavy && !isHeavy(p, lens)) return false
    for (var i = 0; i < tests.length; i++) if (!tests[i](p)) return false
    return true
  })
}

function isHeavy(p, lens) {
  if (lens === "cpu") return p.cpu > 5
  if (lens === "disk") return (p.ioBps || 0) > 1024 * 1024
  return p.rssKb > 300 * 1024
}

function byMetric(lens) {
  return function(a, b) { return metric(b, lens) - metric(a, lens) || b.rssKb - a.rssKb || a.pid - b.pid }
}

// The rows the list shows. Each row:
//   { key, kind: "group"|"child"|"proc", name, count, pid, pids, killPids, reason,
//     value, share, cpu, rssKb, ioBps, threads, open, state, user }
// `share` is the row's part of the lens total over all listed processes.
function buildRows(procs, opts) {
  var lens = opts.lens === "net" ? "mem" : (opts.lens || "mem")
  var list = filterProcs(procs, opts)
  var total = 0
  for (var i = 0; i < list.length; i++) total += metric(list[i], lens)
  var limit = opts.limit || 12
  var rows = []
  var share = function(v) { return total > 0 ? v / total : 0 }
  var procRow = function(p, kind) {
    var reason = killReason(p)
    var v = metric(p, lens)
    return {
      key: "p" + p.pid, kind: kind, name: p.name, count: 1, pid: p.pid, pids: [p.pid],
      killPids: reason ? [] : [p.pid], reason: reason, value: v, share: share(v),
      cpu: p.cpu, rssKb: p.rssKb, ioBps: p.ioBps || 0, threads: p.threads, open: false, state: p.state, user: p.user
    }
  }
  if (!opts.grouped) {
    list.sort(byMetric(lens))
    for (i = 0; i < list.length && rows.length < limit; i++) rows.push(procRow(list[i], "proc"))
    return { rows: rows, matched: list.length, apps: countApps(list), total: total }
  }
  var groups = {}, order = []
  for (i = 0; i < list.length; i++) {
    var p = list[i]
    if (!groups[p.name]) { groups[p.name] = []; order.push(p.name) }
    groups[p.name].push(p)
  }
  var gs = order.map(function(name) {
    var members = groups[name].slice().sort(byMetric(lens))
    var g = { name: name, members: members, value: 0, cpu: 0, rssKb: 0, ioBps: 0, threads: 0 }
    members.forEach(function(m) {
      g.value += metric(m, lens); g.cpu += Math.max(0, m.cpu); g.rssKb += m.rssKb; g.ioBps += m.ioBps || 0; g.threads += m.threads
    })
    return g
  })
  gs.sort(function(a, b) { return b.value - a.value || b.rssKb - a.rssKb || (a.name < b.name ? -1 : 1) })
  for (i = 0; i < gs.length && rows.length < limit; i++) {
    var g = gs[i]
    if (g.members.length === 1) { rows.push(procRow(g.members[0], "proc")); continue }
    var killPids = [], reason = ""
    g.members.forEach(function(m) { var r = killReason(m); if (r) reason = reason || r; else killPids.push(m.pid) })
    var open = !!(opts.open && opts.open[g.name])
    rows.push({
      key: "g" + g.name, kind: "group", name: g.name, count: g.members.length, pid: 0,
      pids: g.members.map(function(m) { return m.pid }), killPids: killPids, reason: killPids.length ? "" : reason,
      value: g.value, share: share(g.value), cpu: g.cpu, rssKb: g.rssKb, ioBps: g.ioBps, threads: g.threads,
      open: open, state: "", user: g.members[0].user
    })
    if (open) for (var j = 0; j < g.members.length; j++) rows.push(procRow(g.members[j], "child"))
  }
  return { rows: rows, matched: list.length, apps: gs.length, total: total }
}

function countApps(list) {
  var seen = {}, n = 0
  for (var i = 0; i < list.length; i++) if (!seen[list[i].name]) { seen[list[i].name] = true; n++ }
  return n
}

// Top apps by memory for the "where your RAM goes" bar: up to `count`,
// then everything else as one "other" entry.
function memoryShares(procs, count) {
  var g = {}
  ;(procs || []).forEach(function(p) { g[p.name] = (g[p.name] || 0) + p.rssKb })
  var list = Object.keys(g).map(function(k) { return { name: k, rssKb: g[k] } })
  list.sort(function(a, b) { return b.rssKb - a.rssKb })
  var top = list.slice(0, count)
  var rest = 0
  list.slice(count).forEach(function(x) { rest += x.rssKb })
  return { top: top, otherKb: rest }
}

function topIo(procs, count) {
  return (procs || []).filter(function(p) { return (p.ioBps || 0) > 1024 })
    .sort(function(a, b) { return b.ioBps - a.ioBps }).slice(0, count)
}

function formatKb(kb) {
  if (kb >= 1024 * 1024) return (kb / 1024 / 1024).toFixed(1) + " GB"
  if (kb >= 1024) return Math.round(kb / 1024) + " MB"
  return Math.round(kb) + " KB"
}

function formatGb(kb) {
  var gb = kb / 1024 / 1024
  return gb >= 100 ? gb.toFixed(0) : gb.toFixed(1)
}

function formatBps(b) {
  if (b >= 1024 * 1024 * 1024) return (b / 1024 / 1024 / 1024).toFixed(1) + " GB/s"
  if (b >= 100 * 1024 * 1024) return Math.round(b / 1024 / 1024) + " MB/s"
  if (b >= 1024 * 1024) return (b / 1024 / 1024).toFixed(1) + " MB/s"
  if (b >= 1024) return Math.round(b / 1024) + " KB/s"
  return Math.round(b) + " B/s"
}

function formatBytes(b) {
  if (b >= 1024 * 1024 * 1024) return (b / 1024 / 1024 / 1024).toFixed(1) + " GB"
  if (b >= 1024 * 1024) return Math.round(b / 1024 / 1024) + " MB"
  return Math.round(b / 1024) + " KB"
}

function formatCpu(cpu) {
  if (cpu < 0) return "—"
  return cpu.toFixed(cpu >= 10 ? 0 : 1) + "%"
}

// Splits "4.2 MB/s" into ["4.2", "MB/s"] for a big number with a small unit.
function splitUnit(text) {
  var i = String(text).indexOf(" ")
  return i < 0 ? [String(text), ""] : [text.substring(0, i), text.substring(i + 1)]
}

if (typeof module !== "undefined") {
  module.exports = {
    GREEN: GREEN, AMBER: AMBER, RED: RED, SERIES: SERIES, LENSES: LENSES, HISTORY: HISTORY,
    level: level, levelColor: levelColor, parseMem: parseMem, parseSnap: parseSnap, step: step,
    killReason: killReason, metric: metric, parseQuery: parseQuery, filterProcs: filterProcs,
    isHeavy: isHeavy, buildRows: buildRows, memoryShares: memoryShares, topIo: topIo,
    formatKb: formatKb, formatGb: formatGb, formatBps: formatBps, formatBytes: formatBytes,
    formatCpu: formatCpu, splitUnit: splitUnit
  }
}
