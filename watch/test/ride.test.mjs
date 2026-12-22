import assert from 'node:assert/strict'
import { test } from 'node:test'
import { DIM, Light } from '../src/common/light.js'
import { apply, blank, choices, heights, open, pulses } from '../src/common/ride.js'

const say = (t, p) => apply(open(JSON.stringify(p ? { t, n: 1, p } : { t, n: 1 })))

test('reads text and objects, ignores the rest', () => {
  assert.deepEqual(open('{"t":"PING","n":3}'), { type: 'PING', body: {} })
  assert.deepEqual(open({ t: 'PING', p: { a: 1 } }), { type: 'PING', body: { a: 1 } })
  assert.equal(open('nonsense'), null)
  assert.equal(open('{"n":1}'), null)
  assert.equal(open(null), null)
})
test('a ride starts clean and takes only the fields that changed', () => {
  const state = Object.assign(blank(), { street: 'Cũ' })
  Object.assign(state, say('SESSION_STARTED').set)
  assert.equal(state.phase, 'ride')
  assert.equal(state.street, '')
  Object.assign(state, say('NAVIGATION_UPDATE', { street: 'Lê Lợi', kph: 30 }).set)
  Object.assign(state, say('NAVIGATION_UPDATE', { kph: 31 }).set)
  assert.equal(state.street, 'Lê Lợi')
  assert.equal(state.kph, 31)
})
test('the same ride goes on where it was, another one starts clean', () => {
  const again = apply(open({ t: 'SESSION_STARTED', p: { id: '7' } }), '7').set
  assert.deepEqual(again, { phase: 'ride', ride: '7' })
  assert.equal(apply(open({ t: 'SESSION_STARTED', p: { id: '8' } }), '7').set.mapped, false)
})
test('choices outlast the ride', () => {
  const state = Object.assign(blank(), choices())
  Object.assign(state, say('SETTINGS_UPDATE', { mark: 'bike', scroll: 0, light: 60, rest: 1 }).set)
  Object.assign(state, say('SESSION_STARTED', { id: '9' }).set)
  assert.equal(state.mark, 'bike')
  assert.equal(state.light, 60)
})
test('what is left out takes no room', () => {
  const full = { turn: 'left', street: 'Lê Lợi', act: 'Rẽ trái', then: 'right', kph: 30, limit: 50, foot: '14:32', done: 40 }
  const most = heights(full)
  assert.ok(most.above + most.below < 330, 'some map must remain')
  assert.ok(520 - most.below >= 395, 'the rider stays free')
  assert.equal(heights({ ...full, then: '', act: '' }).above, 136)
  assert.equal(heights({ ...full, foot: '', kph: -1, limit: 0, done: 40 }).below, 0)
  assert.ok(heights({ ...full, kph: -1, limit: 0 }).below < 70)
})
test('the light goes back to what it was', () => {
  const band = { mode: 1, value: 180, awake: null }
  const system = {
    getMode: ({ success }) => success({ mode: band.mode }),
    getValue: ({ success }) => success({ value: band.value }),
    setMode: ({ mode, complete }) => { band.mode = mode; if (complete) complete() },
    setValue: ({ value, complete }) => { band.value = value; if (complete) complete() },
    setKeepScreenOn: ({ keepScreenOn }) => { band.awake = keepScreenOn }
  }
  const light = new Light(system)
  light.set(0, true)
  assert.deepEqual(band, { mode: 1, value: 180, awake: true })
  light.set(60, true)
  assert.deepEqual(band, { mode: 0, value: 153, awake: true })
  light.set(DIM, true)
  assert.equal(band.value, 31)
  light.release()
  assert.deepEqual(band, { mode: 1, value: 180, awake: false })
  // Opened again after the glass went out.
  light.set(60, true)
  assert.deepEqual(band, { mode: 0, value: 153, awake: true })
  assert.doesNotThrow(() => new Light(null).set(50, true))
})
test('without a ride the page waits', () => {
  assert.deepEqual(say('HELLO_ACK', { idle: 1 }).set, { phase: 'wait', idle: 1 })
  assert.deepEqual(say('HELLO_ACK', { idle: 0 }).set, { idle: 0 })
})
test('answers a ping', () => assert.equal(say('PING').answer, 'PONG'))
test('alerts buzz, and show text only when there is some', () => {
  const turn = say('ALERT', { buzz: 'long', times: 2 })
  assert.deepEqual(turn.buzz, { long: true, times: 2 })
  assert.equal(turn.flash, undefined)
  assert.deepEqual(say('ALERT', { title: 'Camera', text: 'Còn 200 m', buzz: 'short', times: 1 }).flash, { title: 'Camera', text: 'Còn 200 m' })
})
test('pulses do not run into each other', () => {
  assert.deepEqual(pulses({ long: false, times: 3 }), [[0, 'short'], [260, 'short'], [520, 'short']])
  assert.deepEqual(pulses({ long: true, times: 2 }), [[0, 'long'], [900, 'long']])
})
test('the end of a ride closes the app', () => {
  assert.ok(say('RESTART').quit < 100)
  assert.equal(say('ARRIVED', { text: 'Chợ Bến Thành' }).quit, 8000)
  assert.equal(say('SESSION_ENDED').set.phase, 'end')
})
test('unknown messages change nothing', () => assert.deepEqual(say('NEW_THING', { a: 1 }), {}))
