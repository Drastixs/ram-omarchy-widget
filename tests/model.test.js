const test = require("node:test")
const assert = require("node:assert")
const Model = require("../plugin/Model.js")

test("level colors follow the thresholds", () => {
  assert.strictEqual(Model.level(10), "low")
  assert.strictEqual(Model.level(59.9), "low")
  assert.strictEqual(Model.level(60), "medium")
  assert.strictEqual(Model.level(84.9), "medium")
  assert.strictEqual(Model.level(85), "high")
  assert.strictEqual(Model.levelColor(90), Model.RED)
})

test("parseMem reads the mem line", () => {
  assert.deepStrictEqual(Model.parseMem("mem\t65.7\t100\t200\n"), { percent: 65.7, usedKb: 100, totalKb: 200 })
  assert.strictEqual(Model.parseMem(""), null)
})

// Two samples, 2 s apart. Counters grow by known amounts so every rate is exact.
const snap = (n) => [
  "mem\t50.0\t8000\t16000",
  "memx\t16000\t8000\t3000\t4000\t3000",
  "clk\t100\t4",
  `cpu\tall\t${100 + n * 200}\t${50 + n * 100}\t0\t${1000 + n * 500}`,
  `cpu\t0\t${10 + n * 150}\t0\t0\t${100 + n * 50}`,
  `cpu\t1\t10\t0\t0\t${100 + n * 200}`,
  "load\t1.50\t1.00\t0.50",
  "freq\t2400",
  "temp\t55",
  `disk\tnvme0n1\t${n * 4194304}\t${n * 2097152}\t${n * 1000}`,
  "mount\t/\tbtrfs\t100\t400",
  `net\twlo1\t${n * 204800}\t${n * 20480}`,
  `net\tdocker0\t${n * 10}\t0`,
  "route\twlo1",
  "addr\twlo1\t10.0.0.2",
  `proc\t10\t1\t1\t0\tS\t0\t40\t${100 + n * 200}\t512000\t${n * 2097152}\t0\tjack\tfirefox`,
  "proc\t11\t10\t1\t0\tS\t0\t20\t5\t204800\t0\t0\tjack\tIsolated Web Co",
  "proc\t12\t10\t1\t0\tS\t0\t20\t5\t102400\t0\t0\tjack\tIsolated Web Co",
  "proc\t13\t1\t1\t1\tS\t0\t9\t0\t409600\t0\t0\tjack\tquickshell",
  "proc\t14\t1\t0\t0\tS\t0\t60\t0\t307200\t-1\t-1\troot\tk3s-server",
  "proc\t15\t1\t1\t0\tR\t0\t1\t0\t100\t0\t0\tjack\tname\twith\ttabs",
].join("\n") + "\n"

test("parseSnap reads every record", () => {
  const s = Model.parseSnap(snap(0))
  assert.strictEqual(s.ncpu, 4)
  assert.strictEqual(s.cores.length, 2)
  assert.deepStrictEqual(s.load, [1.5, 1, 0.5])
  assert.strictEqual(s.freqMhz, 2400)
  assert.strictEqual(s.tempC, 55)
  assert.strictEqual(s.disks[0].name, "nvme0n1")
  assert.strictEqual(s.mounts[0].fs, "btrfs")
  assert.strictEqual(s.route, "wlo1")
  assert.strictEqual(s.addrs.wlo1, "10.0.0.2")
  assert.strictEqual(s.procs.length, 6)
  assert.strictEqual(s.procs[4].mine, false)
  assert.strictEqual(s.procs[4].readTotal, -1)
  assert.strictEqual(s.procs[5].name, "name with tabs")
})

test("stats output has no process list", () => {
  const stats = snap(0).split("\n").filter((l) => !l.startsWith("proc")).join("\n")
  assert.strictEqual(Model.parseSnap(stats).procs, null)
})

test("step turns counters into rates", () => {
  const a = Model.step(null, Model.parseSnap(snap(0)), 1000)
  assert.strictEqual(a.ready, false)
  assert.strictEqual(a.procs[0].cpu, -1)
  const b = Model.step(a, Model.parseSnap(snap(1)), 3000)
  assert.strictEqual(b.ready, true)
  // 300 busy of 800 ticks.
  assert.strictEqual(b.cpu.total, 37.5)
  assert.strictEqual(b.cores[0], 75)
  assert.strictEqual(b.cores[1], 0)
  assert.strictEqual(b.disk.readBps, 2097152)
  assert.strictEqual(b.disk.writeBps, 1048576)
  assert.strictEqual(b.disk.busyPct, 50)
  assert.strictEqual(b.net.iface, "wlo1")
  assert.strictEqual(b.net.rxBps, 102400)
  assert.strictEqual(b.net.ip, "10.0.0.2")
  assert.strictEqual(b.mem.swapUsedKb, 1000)
  // 200 ticks at 100/s over 2 s on 4 cores = one core = 25%.
  assert.strictEqual(b.procs[0].cpu, 25)
  assert.strictEqual(b.procs[0].readBps, 1048576)
  assert.strictEqual(b.procs[4].ioBps, 0)
  assert.deepStrictEqual(b.hist.cpu, [37.5])
  assert.strictEqual(b.hist.cores.length, 2)
})

test("step keeps process rates across stats-only samples", () => {
  const a = Model.step(null, Model.parseSnap(snap(0)), 1000)
  const stats = snap(1).split("\n").filter((l) => !l.startsWith("proc")).join("\n")
  const b = Model.step(a, Model.parseSnap(stats), 3000)
  assert.strictEqual(b.procs.length, 6)
  const c = Model.step(b, Model.parseSnap(snap(2)), 5000)
  // 400 ticks since the last process sample, 4 s ago.
  assert.strictEqual(c.procs[0].cpu, 25)
})

test("history is capped", () => {
  let s = null
  for (let i = 0; i < Model.HISTORY + 10; i++) s = Model.step(s, Model.parseSnap(snap(i)), 1000 + i * 2000)
  assert.strictEqual(s.hist.cpu.length, Model.HISTORY)
  assert.strictEqual(s.hist.cores[0].length, Model.HISTORY)
})

function procs() {
  const a = Model.step(null, Model.parseSnap(snap(0)), 1000)
  return Model.step(a, Model.parseSnap(snap(1)), 3000).procs
}

test("kill reasons", () => {
  const p = procs()
  assert.strictEqual(Model.killReason(p[0]), "")
  assert.strictEqual(Model.killReason(p[3]), "protected")
  assert.strictEqual(Model.killReason(p[4]), "other")
})

test("search words and filters", () => {
  const p = procs()
  const names = (q) => Model.filterProcs(p, { query: q }).map((x) => x.pid)
  assert.deepStrictEqual(names("isolated"), [11, 12])
  assert.deepStrictEqual(names("cpu>10"), [10])
  assert.deepStrictEqual(names("mem>350m"), [10, 13])
  assert.deepStrictEqual(names("ram>0.4g"), [10])
  assert.deepStrictEqual(names("mem>299"), [10, 13, 14])
  assert.deepStrictEqual(names("io>512k"), [10])
  assert.deepStrictEqual(names("user:root"), [14])
  assert.deepStrictEqual(names("is:protected"), [13])
  assert.deepStrictEqual(names("is:killable threads>30"), [10])
  assert.deepStrictEqual(names("state:r"), [15])
  assert.deepStrictEqual(names("pid:1"), [10, 11, 12, 13, 14, 15])
  assert.deepStrictEqual(names("nothing-matches"), [])
})

test("chips filter the list", () => {
  const p = procs()
  const ids = (o) => Model.filterProcs(p, o).map((x) => x.pid)
  assert.deepStrictEqual(ids({ mine: true }), [10, 11, 12, 13, 15])
  assert.deepStrictEqual(ids({ killable: true }), [10, 11, 12, 15])
  assert.deepStrictEqual(ids({ heavy: true, lens: "mem" }), [10, 13])
  assert.deepStrictEqual(ids({ heavy: true, lens: "cpu" }), [10])
  assert.deepStrictEqual(ids({ killed: { 10: true } }), [11, 12, 13, 14, 15])
})

test("grouped rows join apps and sort by the lens", () => {
  const p = procs()
  const r = Model.buildRows(p, { lens: "mem", grouped: true, limit: 10 })
  assert.deepStrictEqual(r.rows.map((x) => x.name), ["firefox", "quickshell", "Isolated Web Co", "k3s-server", "name with tabs"])
  const g = r.rows[2]
  assert.strictEqual(g.kind, "group")
  assert.strictEqual(g.count, 2)
  assert.strictEqual(g.rssKb, 307200)
  assert.deepStrictEqual(g.killPids, [11, 12])
  assert.strictEqual(r.rows[1].reason, "protected")
  assert.deepStrictEqual(r.rows[1].killPids, [])
  assert.strictEqual(r.matched, 6)
  assert.strictEqual(r.apps, 5)
  const sum = r.rows.reduce((a, x) => a + x.share, 0)
  assert.ok(Math.abs(sum - 1) < 1e-9)
})

test("an open group lists its processes", () => {
  const r = Model.buildRows(procs(), { lens: "mem", grouped: true, open: { "Isolated Web Co": true } })
  const i = r.rows.findIndex((x) => x.kind === "group")
  assert.strictEqual(r.rows[i].open, true)
  assert.deepStrictEqual(r.rows.slice(i + 1, i + 3).map((x) => [x.kind, x.pid]), [["child", 11], ["child", 12]])
})

test("flat rows, cpu lens, limit, and the net lens falls back to memory", () => {
  const p = procs()
  const r = Model.buildRows(p, { lens: "cpu", grouped: false, limit: 2 })
  assert.strictEqual(r.rows.length, 2)
  assert.strictEqual(r.rows[0].pid, 10)
  assert.strictEqual(r.matched, 6)
  const n = Model.buildRows(p, { lens: "net", grouped: false, limit: 1 })
  assert.strictEqual(n.rows[0].pid, 10)
})

test("memory shares and top I/O", () => {
  const p = procs()
  const m = Model.memoryShares(p, 2)
  assert.deepStrictEqual(m.top.map((x) => x.name), ["firefox", "quickshell"])
  assert.strictEqual(m.otherKb, 307200 + 307200 + 100)
  assert.deepStrictEqual(Model.topIo(p, 3).map((x) => x.pid), [10])
})

test("formatters", () => {
  assert.strictEqual(Model.formatKb(512 * 1024), "512 MB")
  assert.strictEqual(Model.formatKb(3 * 1024 * 1024), "3.0 GB")
  assert.strictEqual(Model.formatKb(100), "100 KB")
  assert.strictEqual(Model.formatBps(2.5 * 1024 * 1024), "2.5 MB/s")
  assert.strictEqual(Model.formatBps(300), "300 B/s")
  assert.strictEqual(Model.formatBps(117.1 * 1024 * 1024), "117 MB/s")
  assert.strictEqual(Model.formatBytes(3 * 1024 ** 3), "3.0 GB")
  assert.strictEqual(Model.formatCpu(-1), "—")
  assert.strictEqual(Model.formatCpu(2.345), "2.3%")
  assert.strictEqual(Model.formatCpu(42.6), "43%")
  assert.deepStrictEqual(Model.splitUnit("4.2 MB/s"), ["4.2", "MB/s"])
  assert.deepStrictEqual(Model.splitUnit("12%"), ["12%", ""])
})
