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

const raw = (ticks) =>
  "mem\t50.0\t1000\t2000\nclk\t100\t4\n" +
  `p\t10\t${ticks}\t5000\t0\tfirefox\n` +
  "p\t11\t0\t9000\t1\tquickshell\n" +
  "p\t12\t0\t100\t0\tname\twith\ttabs\n"

test("parseList has no CPU on the first sample", () => {
  const s = Model.parseList(raw(100), null, 1000)
  assert.strictEqual(s.processes.length, 3)
  assert.ok(s.processes.every((p) => p.cpu === -1))
  assert.strictEqual(s.processes[1].protected, true)
  assert.strictEqual(s.processes[2].name, "name with tabs")
})

test("parseList gives CPU as a share of all cores", () => {
  const first = Model.parseList(raw(100), null, 1000)
  // 200 ticks at 100/s over 2 s on 4 cores = one full core = 25%.
  const second = Model.parseList(raw(300), first, 3000)
  assert.strictEqual(second.processes[0].cpu, 25)
  assert.strictEqual(second.processes[1].cpu, 0)
})

test("sortProcesses sorts by RAM or CPU and keeps the input", () => {
  const list = [
    { pid: 1, rssKb: 10, cpu: 5 },
    { pid: 2, rssKb: 30, cpu: 1 },
    { pid: 3, rssKb: 20, cpu: 9 }
  ]
  assert.deepStrictEqual(Model.sortProcesses(list, "ram").map((p) => p.pid), [2, 3, 1])
  assert.deepStrictEqual(Model.sortProcesses(list, "cpu").map((p) => p.pid), [3, 1, 2])
  assert.deepStrictEqual(list.map((p) => p.pid), [1, 2, 3])
})

test("formatters", () => {
  assert.strictEqual(Model.formatKb(512 * 1024), "512 MB")
  assert.strictEqual(Model.formatKb(3 * 1024 * 1024), "3.0 GB")
  assert.strictEqual(Model.formatCpu(-1), "—")
  assert.strictEqual(Model.formatCpu(2.345), "2.3%")
  assert.strictEqual(Model.formatCpu(42.6), "43%")
})
