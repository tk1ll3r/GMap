import test from 'node:test'
import assert from 'node:assert/strict'
import { Gatherer, Glide, assign, corner, decode, facing, surplus, FILES, SHEET } from '../src/common/map.js'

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
test('every angle has a picture of the mark', () => {
  assert.deepEqual([0, 5, 10, -10, -180, 180, 355, 350, 725].map(facing), [0, 0, 15, 345, 180, 180, 0, 345, 0])
})
test('the sheet stays put until the ride leaves it', () => {
  const at = corner(null, [['a', 0, 0], ['b', 256, -256]])
  assert.deepEqual(at, { x: -768, y: -1024 })
  assert.equal(corner(at, [['c', -512, -1024], ['d', at.x + SHEET - 256, 0]]), at)
  assert.deepEqual(corner(at, [['c', 0, -1280]]), { x: -768, y: -2048 })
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
  // Far off: another place.
  g.set({ x: 900, y: 494, a: 0 }, 2300, false)
  assert.equal(g.at(2300).x, 900)
  assert.equal(g.at(2300).done, false)
  assert.equal(g.at(3300).done, true)
})
