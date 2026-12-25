import test from 'node:test'
import assert from 'node:assert/strict'
import { BACK, FILES, Finger, Gatherer, Glide, HALF, MARK, Pace, QUICK, SLOTS, SLOW, Wall, assign, hang, latest, mark, plain, spin, stale, surplus, swing, turned, wide } from '../src/common/map.js'

// Where a point of a turned picture lands: the Band turns it around its top left corner.
const land = (style, x, y) => {
  const a = -parseInt(JSON.parse(style.transform).rotate), p = turned(x, y, a)
  return { x: parseInt(style.left) + p.x, y: parseInt(style.top) + p.y }
}
const RIDER = { x: 106, y: 329, tilt: 0 }
// From the glass to the sheet: the other way round than `turned`.
const back = (x, y, a) => turned(x, y, -a)
const near = (a, b, by = 1) => assert.ok(Math.abs(a.x - b.x) <= by && Math.abs(a.y - b.y) <= by, `${JSON.stringify(a)} is not ${JSON.stringify(b)}`)

const sample = (size) => Uint8Array.from({ length: size }, (_, i) => (i * i * 37 + (i >> 3)) & 255)
// The way the phone packs a piece: Parcel.swift.
const pack = (bytes) => {
  let d = '', x = ''
  for (let i = 0; i < bytes.length; i += 2) {
    const word = bytes[i] | ((bytes[i + 1] || 0) << 8), fits = word >= 256 && (word < 0xd800 || word > 0xdfff) && word !== 0xfeff && word < 0xfffd
    if (!fits) x += String.fromCharCode(256 + d.length, word ^ 0x8000)
    d += String.fromCharCode(fits ? word : 256)
  }
  return { d, x, s: d.length }
}
test('reads every pair of bytes from one character', () => {
  assert.deepEqual(pack([0x89, 0x50, 5, 0, 0, 0xd9]), { d: '\u5089\u0100\u0100', x: '\u0101\u8005\u0102\u5900', s: 3 })
  const all = new Uint8Array(new Uint16Array(65536).map((_, i) => i).buffer)
  for (let i = 0; i < all.length; i += 2000) {
    const { d, x, s } = JSON.parse(JSON.stringify(pack(all.slice(i, i + 2000))))
    assert.deepEqual(wide(d, x, s), all.slice(i, i + 2000))
  }
  const { d, x, s } = pack(sample(2000))
  for (const other of ['?', '\ufffd', '']) assert.equal(wide(d.slice(0, 500) + other + d.slice(501), x, s), null)
})
test('reads base64', () => {
  for (const size of [1, 2, 3, 2400, 2401]) assert.deepEqual(Buffer.from(plain(Buffer.from(sample(size)).toString('base64'))), Buffer.from(sample(size)))
})
test('puts a picture together from its pieces, in any order and twice', () => {
  const g = new Gatherer(), bytes = sample(5000)
  const piece = (i) => Object.assign({ id: 'a', i, n: 3 }, pack(bytes.slice(i * 2000, i * 2000 + 2000)))
  assert.equal(g.add(piece(1)), null)
  assert.deepEqual(g.add({ id: 'b', i: 0, n: 1, d: 'AQID' }), Uint8Array.of(1, 2, 3))
  assert.equal(g.add(piece(1)), null)
  assert.equal(g.add(piece(0)), null)
  assert.deepEqual(g.add(piece(2)), bytes)
  assert.equal(g.add(piece(0)), null)
  assert.ok(!g.plain)
})
test('asks for base64 when a character was changed on the way', () => {
  const g = new Gatherer(), good = pack(sample(100))
  assert.equal(g.add({ id: 'a', i: 0, n: 2, d: good.d, x: good.x, s: good.s }), null)
  assert.equal(g.add({ id: 'a', i: 1, n: 2, d: '?' + good.d.slice(1), x: good.x, s: good.s }), null)
  assert.ok(g.plain)
  // What was still on its way is not mixed with what comes after.
  assert.equal(g.add({ id: 'a', i: 1, n: 2, d: good.d, x: good.x, s: good.s }), null)
  assert.deepEqual(g.add({ id: 'a', i: 0, n: 1, d: 'AQID' }), Uint8Array.of(1, 2, 3))
})
test('deletes the oldest files, never one on the glass', () => {
  const have = Array.from({ length: FILES + 2 }, (_, i) => 'f' + i)
  assert.deepEqual(surplus(have, ['f0', 'f2']), ['f1', 'f3'])
  assert.deepEqual(surplus(have.slice(0, FILES), []), [])
})
test('what was used last is kept longest', () => {
  assert.deepEqual(latest(['a', 'b', 'c'], ['b', 'd']), ['a', 'c', 'b', 'd'])
  assert.deepEqual(latest([], ['a']), ['a'])
})
test('turns the short way round', () => {
  assert.equal(swing(350, 10), 20)
  assert.equal(swing(10, 350), -20)
  assert.equal(swing(0, 180), -180)
  assert.equal(swing(90, 90), 0)
})
test('the direction of the ride points up', () => {
  // North-east on the map is up and to the right.
  near(turned(100, -100, 45), { x: 0, y: -141.4 }, 0.1)
  near(turned(100, 0, 90), { x: 0, y: -100 }, 0.001)
  const p = turned(30, 70, 200)
  near(turned(p.x, p.y, -200), { x: 30, y: 70 }, 1e-9)
})
test('pictures that touch on the map touch on the glass, at every angle', () => {
  for (let a = 0; a < 360; a += 5) {
    const at = { x: 300, y: -40, a }
    const left = hang(['a', 256, 0], at), right = hang(['b', 512, 0], at), below = hang(['c', 256, 256], at)
    // A picture shows one pixel of its neighbour: 257 of the one is 1 of the other.
    near(land(left, 257, 100), land(right, 1, 100))
    near(land(left, 100, 257), land(below, 100, 1))
    // The place in the middle of the sheet does not move.
    near(land(left, 300 - 256 + 1, -40 + 1), { x: HALF, y: HALF })
  }
})
test('hangs the pictures anew after a turn and before the edge of the sheet', () => {
  const at = { x: 0, y: 0, a: 0 }
  assert.ok(stale(null, at))
  assert.ok(!stale(at, { x: 400, y: -500, a: 359 }))
  assert.ok(stale(at, { x: 0, y: 0, a: 3 }))
  assert.ok(stale(at, { x: 0, y: 501, a: 0 }))
  // Everything that can be on the glass then is still on the sheet.
  for (let a = 0; a < 360; a += 15) {
    const s = hang(['x', 500 - 371 - 256, -500 - 371 - 256], { x: 0, y: 0, a })
    assert.ok(parseInt(s.left) > 0 && parseInt(s.top) > 0 && parseInt(s.left) < 2 * HALF)
  }
})
test('the mark stays under the rider and turns around its middle', () => {
  const ride = { x: 500, y: 500, a: 90 }
  assert.deepEqual(mark(ride, ride, RIDER), spin(RIDER.x - MARK, RIDER.y - MARK, 0))
  // The map pulled away: 100 to the north of the rider, who rides east and is now 100 below.
  const style = mark(ride, { x: 500, y: 400, a: 0 }, RIDER)
  assert.equal(JSON.parse(style.transform).rotate, '90deg')
  near(land(style, MARK, MARK), { x: RIDER.x, y: RIDER.y + 100 })
  // Across the wrist the map is turned already; the mark has to follow.
  const across = mark(ride, ride, { x: 62, y: 338, tilt: 90 })
  assert.equal(JSON.parse(across.transform).rotate, '90deg')
  near(land(across, MARK, MARK), { x: 62, y: 338 })
})
test('a finger pulls the map, and it comes back', () => {
  const f = new Finger(), ride = { x: 100, y: 200, a: 90 }
  f.down(100, 300)
  assert.ok(!f.drag(104, 303, ride, 0), 'only a tap')
  assert.ok(!f.moved)
  assert.ok(f.drag(100, 340, ride, 1000))
  // Riding east, down on the glass is west on the map: the finger brings the east into view.
  near(f.view, { x: 140, y: 200 })
  assert.equal(f.view.a, 90)
  f.drag(110, 340, { x: 999, y: 999, a: 0 }, 1100)
  near(f.view, { x: 140, y: 190 })
  assert.ok(!f.late(1100 + BACK))
  assert.ok(f.late(1101 + BACK))
  f.release()
  assert.equal(f.view, null)
  f.down(5, 300)
  assert.ok(!f.drag(100, 300, ride, 0), 'the way back belongs to the Band')
})
test('moves as often as the Band can draw, slower and quicker', () => {
  const pace = new Pace()
  let measures = 0
  for (let i = 1; i <= 17; i++) if (pace.beat(i * 110)) measures++
  assert.equal(measures, 2)
  assert.equal(pace.mean, 110)
  // Nor are pictures that come in: only the longest wait is noted.
  for (let i = 18; i <= 40; i++) assert.ok(!pace.beat(i * 700, true))
  assert.equal(pace.mean, 110)
  assert.equal(pace.most, 18 * 700 - 17 * 110)
  // A pause between two rides is not slowness.
  pace.clear()
  assert.ok(!pace.beat(1e6))
  for (let i = 0; i < 5; i++) pace.drew(200)
  assert.equal(pace.draw, 200)
  // One slow drawing changes nothing.
  pace.drew(900)
  assert.equal(pace.draw, 200)
})
// A Band that needs `draw` ms for a picture: a move comes when its wait is over and the last picture is drawn.
const drawing = (pace, draw, moves, from = 1e6) => {
  let now = from
  for (let i = 0; i < moves; i++) { now += Math.max(pace.wait, draw); pace.beat(now, i % 3 === 0) }
  return now
}
test('comes back to its pace after one long wait, and never asks for more than the Band can draw', () => {
  const pace = new Pace()
  let now = drawing(pace, 20, 40)
  assert.equal(pace.wait, QUICK)
  pace.beat((now += 700))
  assert.ok(pace.wait < QUICK * 1.3)
  now = drawing(pace, 20, 5, now)
  assert.equal(pace.wait, QUICK)
  now = drawing(pace, 150, 60, now)
  assert.ok(pace.wait > 110 && pace.wait < 160, String(pace.wait))
  now = drawing(pace, 900, 60, now)
  assert.equal(pace.wait, SLOW)
  drawing(pace, 90, 60, now)
  assert.ok(pace.wait > 55 && pace.wait < 95, String(pace.wait))
})
test('cells that stay keep their slot', () => {
  const none = [null, null, null]
  const first = assign(none, [['a', 0, 0], ['b', 256, 0]])
  assert.deepEqual(first, [['a', 0, 0], ['b', 256, 0], null])
  const second = assign(first, [['b', 256, 0], ['c', 256, 256], ['d', 0, 256]])
  assert.deepEqual(second, [['c', 256, 256], ['b', 256, 0], ['d', 0, 256]])
  // The page tells by the object itself what it has to hang up again.
  assert.equal(second[1], first[1])
  // The same picture at another place is another cell.
  assert.deepEqual(assign([['a', 0, 0]], [['a', 0, 512]]), [['a', 0, 512]])
  // Two places get other pictures at once: each of them stays in its slot.
  assert.deepEqual(assign([['a', 0, 0], ['b', 256, 0], null], [['c', 512, 0], ['B', 256, 0], ['A', 0, 0]]), [['A', 0, 0], ['B', 256, 0], ['c', 512, 0]])
})
test('hangs up one picture on the glass with every move', () => {
  const fill = (list) => list.concat(Array(SLOTS - list.length).fill(null)), wall = new Wall(), view = { x: 128, y: 300, a: 0 }
  // A column under the rider and a picture far ahead.
  const first = fill([['a', 0, 0], ['b', 0, 256], ['c', 0, 512], ['far', 0, -1024]])
  assert.deepEqual(wall.change(first, view, RIDER, true, true).map((c) => [c[0], c[2]]), [[0, false], [1, false], [2, false], [3, true]])
  assert.ok(!wall.late)
  assert.deepEqual(wall.change(first, view, RIDER, false, false), [])
  // Other pictures of the same places, and the one far ahead.
  const second = assign(first, [['A', 0, 0], ['B', 0, 256], ['C', 0, 512], ['FAR', 0, -1024]])
  assert.deepEqual(wall.change(second, view, RIDER, false, false).map((c) => c[1][0]), ['A', 'FAR'])
  assert.ok(wall.late)
  // The map turns meanwhile: every picture on the glass is turned, still only one of them is another one.
  assert.deepEqual(wall.change(second, { ...view, a: 5 }, RIDER, true, false).map((c) => c[1][0]), ['A', 'B', 'c'])
  assert.deepEqual(wall.change(second, { ...view, a: 5 }, RIDER, false, false).map((c) => c[1][0]), ['C'])
  assert.ok(!wall.late)
  assert.deepEqual(wall.hung, second)
  // Another map: nothing of the old one stays.
  assert.equal(wall.change(first.slice().reverse(), view, RIDER, true, true).length, 8)
  assert.ok(!wall.late)
})
test('puts pictures beside the glass away and brings them back in time', () => {
  const wall = new Wall(), cells = Array(SLOTS).fill(null)
  for (let k = 0; k < 9; k++) cells[k] = ['p' + k, ((k % 3) - 1) * 256, (Math.floor(k / 3) - 1) * 256]
  let seen = 0, moves = 0
  for (let i = 0; i <= 90; i++) {
    const view = { x: 128, y: 128 - i * 3, a: i }, turned = i % 2 === 0
    const list = wall.change(cells, view, RIDER, turned, i === 0)
    seen += list.filter((c) => !c[2]).length
    if (turned) moves++
    // Whatever has a point on the glass hangs there.
    for (let x = 0; x <= 212; x += 53) for (let y = 0; y <= 520; y += 52) {
      const p = back(x - RIDER.x, y - RIDER.y, view.a), at = [Math.floor((view.x + p.x) / 256) * 256, Math.floor((view.y + p.y) / 256) * 256]
      const k = cells.findIndex((c) => c && c[1] === at[0] && c[2] === at[1])
      if (k >= 0) assert.ok(wall.hung[k] === cells[k] && !wall.gone[k], `${cells[k]} is missing at ${i}°`)
    }
  }
  assert.ok(seen / moves < 7, `${seen / moves} pictures turned with every move`)
})
test('glides along the way ahead and stops at its end', () => {
  const g = new Glide()
  g.set({ x: 100, y: 500, a: 0, to: [[100, 488, 0], [106, 482, 45], [118, 482, 90]] }, 0, true)
  assert.deepEqual([g.at(0).x, g.at(0).y], [100, 500])
  assert.equal(g.at(600).y, 494)
  assert.equal(g.at(1200).y, 488)
  assert.equal(g.at(2400).a, 45)
  assert.equal(g.at(3000).a, 68)
  assert.equal(g.at(3600).x, 118)
  assert.equal(g.at(9000).x, 118)
  assert.ok(g.at(9000).done)
  assert.ok(!g.at(1000).done)
})
test('slides into a corrected position instead of jumping', () => {
  const g = new Glide()
  g.set({ x: 100, y: 500, a: 0, to: [[100, 488, 0], [100, 476, 0], [100, 464, 0]] }, 0, true)
  g.set({ x: 100, y: 494, a: 0, to: [[100, 482, 0]] }, 1000, false)
  assert.equal(g.at(1000).y, 490)
  let last = 490
  for (let t = 1000; t < 2200; t += 100) { assert.ok(Math.abs(g.at(t).y - last) < 2.5); last = g.at(t).y }
  assert.equal(g.at(2200).y, 482)
  // The direction slides too, over north if that is shorter.
  g.set({ x: 100, y: 480, a: 350 }, 2250, false)
  assert.ok(g.at(2300).a < 10 || g.at(2300).a > 350)
  g.set({ x: 100, y: 480, a: 10 }, 9000, false)
  assert.equal(g.at(9000).a, 350)
  assert.equal(g.at(9450).a, 0)
  assert.equal(g.at(9900).a, 10)
  // Far off: another place.
  g.set({ x: 900, y: 494, a: 0 }, 12300, false)
  assert.equal(g.at(12300).x, 900)
  assert.equal(g.at(12300).done, false)
  assert.equal(g.at(13300).done, true)
})
