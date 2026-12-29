import assert from 'node:assert/strict'
import { test } from 'node:test'
import { Call, Ear, LISTEN, Shake, clock, keeps, listens } from '../src/common/shake.js'

const G = 9.80665
// An arm that swings `hz` times a second with `peak` g sideways, while gravity pulls down.
const swing = (hz, peak) => (t) => ({ x: peak * Math.sin(2 * Math.PI * hz * t / 1000), y: 0, z: 1 })
const still = () => ({ x: 0, y: 0, z: 1 })
// When the gesture is recognised. `parts`: [milliseconds, movement].
function run(parts, { every = 20, unit = 1, shake = new Shake() } = {}) {
  const found = []
  let now = 1000
  for (const [length, move] of parts) {
    for (let t = 0; t < length; t += every, now += every) {
      const { x, y, z } = move(t)
      if (shake.feed({ x: x * unit, y: y * unit, z: z * unit }, now)) found.push(now)
    }
  }
  return found
}

test('two quick shakes are recognised while they happen', () => {
  for (const hz of [2, 3, 4]) for (const peak of [1.8, 2.5, 4]) {
    const found = run([[1000, still], [2000 / hz, swing(hz, peak)], [1000, still]])
    assert.equal(found.length, 1, `${hz} a second, ${peak} g`)
    assert.ok(found[0] < 2000 + 2000 / hz)
  }
})
test('it does not matter whether the Band counts in g or in m/s²', () => {
  const parts = [[1000, still], [700, swing(3, 2.5)], [1000, still]]
  assert.deepEqual(run(parts, { unit: G }), run(parts))
})
test('fewer samples are enough', () => assert.equal(run([[1000, still], [900, swing(3, 2.5)], [600, still]], { every: 60 }).length, 1))
test('the arm may already be moving when the page opens', () => {
  for (const unit of [1, G]) assert.equal(run([[1500, swing(3, 2.5)]], { unit }).length, 1)
})
test('raising the arm, walking and a single knock are no shakes', () => {
  assert.deepEqual(run([[1000, still], [500, swing(1, 1.2)], [3000, still]]), [])
  assert.deepEqual(run([[10000, swing(1.8, 0.9)]]), [])
  assert.deepEqual(run([[1000, still], [60, () => ({ x: 6, y: 0, z: 1 })], [2000, still]]), [])
  assert.deepEqual(run([[1000, still], [340, swing(3, 2.5)], [3000, still]]), [])
})
test('knocks that are far apart do not add up', () => {
  const knock = [60, () => ({ x: 4, y: 0, z: 1 })]
  assert.deepEqual(run([[1000, still], knock, [900, still], knock, [900, still], knock, [900, still], knock]), [])
})
test('going on shaking counts once', () => assert.equal(run([[1000, still], [2000, swing(3, 2.5)]]).length, 1))
test('damaged samples change nothing', () => {
  const shake = new Shake()
  for (const a of [undefined, null, {}, { x: 'a', y: 0, z: 0 }]) assert.equal(shake.feed(a, 0), false)
  assert.equal(run([[1000, still], [700, swing(3, 2.5)]], { shake }).length, 1)
})
test('the strongest jolt is told once', () => {
  const shake = new Shake()
  run([[1000, still], [500, swing(2, 2)]], { shake })
  assert.equal(shake.tell(), 12)
  assert.equal(shake.tell(), 0)
})
test('the rider chooses how hard to shake', () => {
  const parts = (peak) => [[1000, still], [700, swing(3, peak)], [1000, still]]
  const count = (jolt, peak) => run(parts(peak), { shake: new Shake({ jolt }) }).length
  // A swing of 1.4 g is felt as 0.7 on top of gravity, one of 2 g as 1.2, one of 2.8 g as 2.
  assert.deepEqual([0.6, 0.8, 1.3].map((jolt) => count(jolt, 1.4)), [1, 0, 0])
  assert.deepEqual([0.6, 0.8, 1.3].map((jolt) => count(jolt, 2)), [1, 1, 0])
  assert.deepEqual([0.6, 0.8, 1.3].map((jolt) => count(jolt, 2.8)), [1, 1, 1])
})
test('walking and raising the arm are no shakes, however light they may be', () => {
  const shake = () => new Shake({ jolt: 0.6 })
  assert.deepEqual(run([[10000, swing(1.8, 0.9)]], { shake: shake() }), [])
  assert.deepEqual(run([[1000, still], [500, swing(1, 1.2)], [3000, still]], { shake: shake() }), [])
})
test('the page listens as long as the phone wants it, hidden not for ever', () => {
  assert.equal(listens('wait', 8, 0), true)
  assert.equal(listens('wait', 8, 60000), true)
  assert.equal(listens('wait', 8, LISTEN), false)
  assert.equal(listens('wait', 0, 0), false)
  assert.equal(listens('ride', 8, 0), true)
  assert.equal(listens('ride', 8, 60000), false)
  assert.equal(listens('ride', 0, 0), false)
  assert.equal(listens('ride', -1, 0), false)
  assert.equal(listens('end', 8, 0), false)
})
test('the time stands in for the face of the watch', () => {
  assert.deepEqual(clock(new Date(2026, 11, 28, 7, 5)), { time: '07:05', day: 'Thứ hai, 28/12' })
  assert.deepEqual(clock(new Date(2027, 0, 3, 23, 59)), { time: '23:59', day: 'Chủ nhật, 3/1' })
})

// Everything a page goes through, as [phase, shake, hidden]. Returns what it asked of the Band's sensor.
const asks = (...life) => {
  const ear = new Ear()
  return life.map(([phase, shake, hidden = 0]) => ear.turn(listens(phase, shake, hidden), keeps(phase, shake, hidden))).filter(Boolean)
}
test('a page asks for the sensor once, whatever happens', () => {
  // The HUD comes up after a shake, and nothing is to be done there.
  assert.deepEqual(asks(['wait', 0], ['wait', 8], ['ride', 0], ['ride', 0], ['end', 0]), ['on', 'off'])
  // What version 11 made of it, and the Band went down.
  assert.deepEqual(asks(['wait', 8], ['ride', 0], ['ride', 8], ['ride', 0]), ['on', 'off', 'renew'])
  // Red lights along the way.
  assert.deepEqual(asks(['wait', 8], ['ride', 8], ['ride', -1], ['ride', 8], ['ride', -1], ['ride', 8], ['end', 8]), ['on', 'off'])
  assert.deepEqual(asks(['ride', -1], ['ride', 8], ['ride', -1], ['ride', 13]), ['on'])
  // The rider switches it off and on while the page waits, or looks at something else.
  assert.deepEqual(asks(['wait', 8], ['wait', 0], ['wait', 8], ['wait', 8, 60000], ['wait', 8]), ['on'])
  assert.deepEqual(asks(['wait', 8], ['wait', 8, LISTEN], ['wait', 8, LISTEN + 1], ['wait', 8]), ['on', 'off', 'renew'])
})
test('the shake that has set something off does not set off the next thing', () => {
  const shake = new Shake()
  shake.hush(1000)
  assert.deepEqual(run([[1900, swing(3, 2.5)]], { shake }), [])
  assert.equal(run([[1000, still], [900, swing(3, 2.5)]], { shake: new Shake() }).length, 1)
})
test('a shake is said again until the phone answers, under the same number', () => {
  const call = new Call()
  assert.equal(call.again(0), null)
  const body = call.start({ do: 'shake', g: 15 }, 5001234)
  assert.deepEqual(body, { k: 1234, do: 'shake', g: 15 })
  const said = []
  for (let t = 5001234; t < 5031234; t += 20) { const b = call.again(t); if (b) said.push([t - 5001234, b.k]) }
  assert.deepEqual(said, [1900, 3800, 5700, 7600, 9500, 11400, 13300].map((t) => [t, 1234]))
  const heard = (type, body) => {
    call.start({ do: 'shake' }, 6000777)
    call.heard({ type, body })
    return call.again(6009000) === null
  }
  assert.ok(heard('SESSION_STARTED', {}) && heard('ALERT', {}) && heard('HELLO_ACK', { idle: 1, k: 777 }))
  // A phone that is back and does not know of it hears it at once.
  call.start({ do: 'shake' }, 6000777)
  call.heard({ type: 'HELLO_ACK', body: { idle: 1 } })
  assert.equal(call.again(6000900).k, 777)
  assert.ok(!heard('HELLO_ACK', { idle: 1, k: 5 }) && !heard('HELLO_ACK', { idle: 1 }) && !heard('PING', undefined))
})
