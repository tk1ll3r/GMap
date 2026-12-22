import test from 'node:test'
import assert from 'node:assert/strict'
import { BACK, FILES, Finger, Gatherer, Glide, HALF, MARK, Pace, RIDER, assign, decode, hang, latest, mark, spin, stale, surplus, swing, turned } from '../src/common/map.js'

// Where a point of a turned picture lands: the Band turns it around its top left corner.
const land = (style, x, y) => {
  const a = -parseInt(JSON.parse(style.transform).rotate), p = turned(x, y, a)
  return { x: parseInt(style.left) + p.x, y: parseInt(style.top) + p.y }
}
const near = (a, b, by = 1) => assert.ok(Math.abs(a.x - b.x) <= by && Math.abs(a.y - b.y) <= by, `${JSON.stringify(a)} is not ${JSON.stringify(b)}`)

test('decodes pictures that came in pieces', () => {
  for (const size of [1, 2, 3, 2400, 2401, 7000]) {
    const bytes = Uint8Array.from({ length: size }, (_, i) => (i * 37 + 11) & 255)
    const text = Buffer.from(bytes).toString('base64')
    const pieces = text.match(/.{1,3200}/g)
    assert.deepEqual(decode(pieces), bytes)
  }
})
test('waits for all pieces, in any order and twice', () => {
  const g = new Gatherer()
  assert.equal(g.add({ id: 'a', i: 1, n: 3, d: 'y' }), null)
  assert.equal(g.add({ id: 'b', i: 0, n: 1, d: 'q' })[0], 'q')
  assert.equal(g.add({ id: 'a', i: 1, n: 3, d: 'y' }), null)
  assert.equal(g.add({ id: 'a', i: 0, n: 3, d: 'x' }), null)
  assert.deepEqual(g.add({ id: 'a', i: 2, n: 3, d: 'z' }), ['x', 'y', 'z'])
  assert.equal(g.add({ id: 'a', i: 0, n: 3, d: 'x' }), null)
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
  assert.deepEqual(mark(ride, ride), spin(RIDER.x - MARK, RIDER.y - MARK, 0))
  // The map pulled away: 100 to the north of the rider, who rides east and is now 100 below.
  const style = mark(ride, { x: 500, y: 400, a: 0 })
  assert.equal(JSON.parse(style.transform).rotate, '90deg')
  near(land(style, MARK, MARK), { x: RIDER.x, y: RIDER.y + 100 })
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
test('a slow Band gets fewer moves', () => {
  const quick = new Pace(), slow = new Pace()
  for (let i = 1; i < 100; i++) assert.ok(!quick.beat(i * 110))
  assert.equal(quick.mean, 110)
  let changes = 0
  for (let i = 1, t = 1; i < 100; i++, t += Math.max(slow.wait, 260)) if (slow.beat(t)) changes++
  assert.equal(changes, 1)
  assert.equal(slow.wait, 200)
  // A pause between two rides is not slowness.
  slow.clear()
  assert.ok(!slow.beat(1e6))
})
test('cells that stay keep their slot', () => {
  const none = [null, null, null]
  const first = assign(none, [['a', 0, 0], ['b', 256, 0]])
  assert.deepEqual(first, [['a', 0, 0], ['b', 256, 0], null])
  const second = assign(first, [['b', 256, 0], ['c', 256, 256], ['d', 0, 256]])
  assert.deepEqual(second, [['c', 256, 256], ['b', 256, 0], ['d', 0, 256]])
  // The same picture at another place is another cell.
  assert.deepEqual(assign([['a', 0, 0]], [['a', 0, 512]]), [['a', 0, 512]])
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
