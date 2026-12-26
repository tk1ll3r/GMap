import assert from 'node:assert/strict'
import { test } from 'node:test'
import { ShakeDetector } from '../src/common/shake.js'

const sample = (g) => ({ x: g, y: 0, z: 0 })

test('detects two peaks within the gesture window', () => {
  const found = []
  const detector = new ShakeDetector({ onShake: (at) => found.push(at) })
  detector.feed(sample(1), 0)
  detector.feed(sample(2), 100)
  detector.feed(sample(1), 250)
  detector.feed(sample(2), 500)
  assert.deepEqual(found, [500])
})

test('accepts a first peak at the start of a sample stream', () => {
  const found = []
  const detector = new ShakeDetector({ onShake: (at) => found.push(at) })
  detector.feed(sample(2), 0)
  detector.feed(sample(1), 100)
  detector.feed(sample(2), 300)
  assert.deepEqual(found, [300])
})

test('ignores one peak and peaks that are too far apart', () => {
  const found = []
  const detector = new ShakeDetector({ onShake: () => found.push(true) })
  detector.feed(sample(2), 0)
  detector.feed(sample(1), 100)
  detector.feed(sample(2), 1200)
  assert.deepEqual(found, [])
})

test('enforces the cooldown', () => {
  let count = 0
  const detector = new ShakeDetector({ onShake: () => count++ })
  for (const [at, g] of [[0, 2], [200, 1], [400, 2], [600, 1], [800, 2], [1000, 1]]) detector.feed(sample(g), at)
  assert.equal(count, 1)
})

test('accepts m/s² samples and rejects malformed samples', () => {
  const found = []
  const detector = new ShakeDetector({ onShake: () => found.push(true) })
  assert.equal(detector.feed({ x: 'bad', y: 0, z: 0 }, 0), false)
  detector.feed({ x: 9.80665, y: 0, z: 0 }, 0)
  detector.feed({ x: 19.6133, y: 0, z: 0 }, 200)
  detector.feed({ x: 9.80665, y: 0, z: 0 }, 400)
  detector.feed({ x: 19.6133, y: 0, z: 0 }, 600)
  assert.equal(found.length, 1)
})
