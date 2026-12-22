import assert from 'node:assert/strict'
import { test } from 'node:test'
import { apply, blank, open, pulses } from '../src/common/ride.js'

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
  assert.equal(say('ARRIVED', { text: 'Chợ Bến Thành' }).quit, 8000)
  assert.equal(say('SESSION_ENDED').set.phase, 'end')
})
test('unknown messages change nothing', () => assert.deepEqual(say('NEW_THING', { a: 1 }), {}))
