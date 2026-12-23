import assert from "node:assert/strict"
import path from "node:path"
import { pathToFileURL } from "node:url"
const { createCache } = await import(pathToFileURL(path.join(process.argv[2], "lib/cache.js")).href)
let t = 1000
const now = () => t
const make = (o) => createCache({ now, ...o })
const failures = []
const check = async (name, fn) => { t = 1000; try { await fn() } catch (e) { failures.push(`${name}: ${e.message.split("\n").slice(0, 6).join(" ")}`) } }

await check("expiry is exact", () => {
  const c = make({ max: 3, ttl: 100 })
  c.set("a", 1); t += 99; assert.equal(c.get("a"), 1); assert.equal(c.has("a"), true)
  t += 1; assert.equal(c.get("a"), undefined); assert.equal(c.has("a"), false); assert.equal(c.size, 0)
})
await check("own ttl, and none at all", () => {
  const c = make({ max: 3, ttl: 100 })
  c.set("a", 1, 10); t += 10; assert.equal(c.has("a"), false)
  const d = make({ max: 3 }); d.set("a", 1); t += 1e12; assert.equal(d.get("a"), 1)
})
await check("get does not make an entry live longer, set does", () => {
  const c = make({ max: 3, ttl: 100 })
  c.set("a", 1); t += 60; c.get("a"); t += 60; assert.equal(c.get("a"), undefined)
  c.set("b", 1); t += 60; c.set("b", 2); t += 60; assert.equal(c.get("b"), 2)
})
await check("least recently used goes", () => {
  const c = make({ max: 2 })
  c.set("a", 1); c.set("b", 2); c.get("a"); c.set("c", 3)
  assert.deepEqual(c.keys(), ["a", "c"])
})
await check("has and peek are no use", () => {
  const c = make({ max: 2 })
  c.set("a", 1); c.set("b", 2); c.has("a"); assert.equal(c.peek("a"), 1); c.set("c", 3)
  assert.deepEqual(c.keys(), ["b", "c"])
})
await check("replacing a key removes nothing", () => {
  const c = make({ max: 2 })
  c.set("a", 1); c.set("b", 2); c.set("a", 3)
  assert.deepEqual(c.keys(), ["b", "a"]); assert.equal(c.get("b"), 2)
})
await check("expired entries go before live ones", () => {
  const c = make({ max: 3 })
  c.set("old", 1); c.set("short", 2, 10); c.set("x", 3); t += 10
  c.set("new", 4)
  assert.deepEqual(c.keys(), ["old", "x", "new"])
})
await check("size and delete count live entries only", () => {
  const c = make({ max: 5 })
  c.set("a", 1, 10); c.set("b", 2); t += 10
  assert.equal(c.size, 1); assert.equal(c.delete("a"), false); assert.equal(c.delete("b"), true); assert.equal(c.delete("b"), false)
})
await check("undefined is a value", async () => {
  const c = make({ max: 5 })
  c.set("u", undefined); assert.equal(c.has("u"), true); assert.equal(c.size, 1)
  let calls = 0
  assert.equal(await c.load("u", () => { calls++; return 1 }), undefined)
  await c.load("n", () => { calls++ }); await c.load("n", () => { calls++ })
  assert.equal(calls, 1)
})
await check("keys as in a Map", () => {
  const c = make({ max: 5 }); const k = {}
  c.set(k, 1); c.set("1", 2); c.set(1, 3); c.set(NaN, 4); c.set("__proto__", 5)
  assert.equal(c.get({}), undefined); assert.equal(c.get(k), 1); assert.equal(c.get(1), 3); assert.equal(c.get("1"), 2); assert.equal(c.get(NaN), 4); assert.equal(c.get("__proto__"), 5)
})
const later = () => { let done, fail; const p = new Promise((a, b) => { done = a; fail = b }); return { p, done, fail } }
await check("one load for all callers", async () => {
  const c = make({ max: 5, ttl: 50 }); const d = later(); let calls = 0
  const all = [c.load("k", (k) => { calls++; assert.equal(k, "k"); return d.p }), c.load("k", () => { calls++; return 9 })]
  d.done(7); assert.deepEqual(await Promise.all(all), [7, 7]); assert.equal(calls, 1); assert.equal(c.get("k"), 7)
  t += 50; assert.equal(await c.load("k", () => 8), 8)
})
await check("the ttl of a load starts when it is stored", async () => {
  const c = make({ max: 5, ttl: 50 }); const d = later()
  const p = c.load("k", () => d.p); t += 40; d.done(1); await p; t += 40; assert.equal(c.get("k"), 1)
  await c.load("own", () => 2, 5); t += 5; assert.equal(c.has("own"), false)
})
await check("errors reach everyone and are not kept", async () => {
  const c = make({ max: 5 }); const d = later()
  const all = Promise.allSettled([c.load("k", () => d.p), c.load("k", () => 1)])
  d.fail(new Error("no")); const r = await all
  assert.deepEqual(r.map((x) => x.reason?.message), ["no", "no"]); assert.equal(c.has("k"), false)
  assert.equal(await c.load("k", () => 5), 5)
  let threw; const p = c.load("s", () => { throw new Error("sync") })
  await p.catch((e) => { threw = e.message }); assert.equal(threw, "sync")
  assert.equal(await c.load("s", () => 6), 6)
})
for (const [what, act, after] of [["set", (c) => c.set("k", "newer"), "newer"], ["delete", (c) => c.delete("k"), undefined], ["clear", (c) => c.clear(), undefined]]) {
  await check(`${what} while loading`, async () => {
    const c = make({ max: 5 }); const d = later(); const p = c.load("k", () => d.p)
    act(c); d.done("late"); assert.equal(await p, "late"); assert.equal(c.get("k"), after)
  })
}
await check("an old load does not disturb the one after a delete", async () => {
  const c = make({ max: 5 }); const a = later(), b = later()
  const first = c.load("k", () => a.p); c.delete("k"); const second = c.load("k", () => b.p)
  a.done("old"); assert.equal(await first, "old"); assert.equal(c.has("k"), false)
  let calls = 0; const third = c.load("k", () => { calls++; return "third" })
  b.done("new"); assert.equal(await second, "new"); assert.equal(await third, "new"); assert.equal(calls, 0); assert.equal(c.get("k"), "new")
})
await check("a load respects the size limit and counts as a use", async () => {
  const c = make({ max: 2 }); c.set("a", 1); c.set("b", 2); await c.load("a", () => 0); await c.load("c", () => 3)
  assert.deepEqual(c.keys(), ["a", "c"])
})
if (failures.length) { console.error(failures.join("\n")); process.exit(1) }
console.log("ok")
