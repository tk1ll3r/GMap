import assert from 'node:assert/strict'
import { readdirSync } from 'node:fs'
import { test } from 'node:test'
import { DIM, Light } from '../src/common/light.js'
import { Slips, accept, apply, blank, choices, open, place, places, pulses, faint } from '../src/common/ride.js'

const say = (t, p) => apply(open(JSON.stringify(p ? { t, n: 1, p } : { t, n: 1 })))

test('reads text and objects, ignores the rest', () => {
  assert.deepEqual(open('{"t":"PING","n":3}'), { type: 'PING', body: {} })
  assert.deepEqual(open({ t: 'PING', p: { a: 1 } }), { type: 'PING', body: { a: 1 } })
  assert.equal(open('nonsense'), null)
  assert.equal(open('{"n":1}'), null)
  assert.equal(open(null), null)
})
const fresh = () => ({ session: null, sequence: 0, sequences: {}, delay: 0, missed: false })
test('accepts a new session and rejects duplicates', () => {
  const state = fresh()
  assert.equal(accept(open({ v: 2, s: 'a', n: 2, ts: 1000, t: 'PING' }), state, 1200), true)
  assert.equal(state.sequence, 2)
  assert.equal(accept(open({ v: 2, s: 'a', n: 2, ts: 1000, t: 'PING' }), state, 1200), false)
  assert.equal(accept(open({ v: 2, s: 'a', n: 3, ts: 1000, t: 'PING' }), state, 1200), true)
  assert.equal(accept(open({ v: 2, s: 'b', n: 1, ts: 1200, t: 'PING' }), state, 1200), true)
  assert.equal(state.sequence, 1)
})
test("the Band's clock need not agree with the phone's", () => {
  for (const skew of [-20000, 0, 20000]) {
    const state = fresh()
    // The first two messages take 150 and 80 ms, the third is held up.
    for (const [n, sent, trip] of [[1, 1000, 150], [2, 2000, 80], [3, 3000, 980]]) {
      // An older phone app may still say when a message expires.
      assert.equal(accept(open({ v: 2, s: 'a', n, ts: sent, e: sent + 900, t: 'NAVIGATION_UPDATE', p: { kph: n } }), state, sent + trip + skew), true)
    }
    assert.equal(state.delay, 900)
  }
})
test('an update that builds on a missing one is noticed', () => {
  const state = fresh(), update = (n, b) => accept(open({ s: 'a', n, b, t: 'NAVIGATION_UPDATE', p: { kph: n } }), state)
  update(1)
  update(4, 1)
  assert.equal(state.missed, false)
  assert.equal(update(9, 7), true)
  assert.equal(state.missed, true)
  // The page asks; what comes next is complete.
  state.missed = false
  update(12)
  update(13, 12)
  assert.equal(state.missed, false)
})
test('map pieces can overtake a newer control message', () => {
  const state = fresh()
  assert.equal(accept(open({ s: 'a', n: 2, t: 'NAVIGATION_UPDATE', p: {} }), state), true)
  assert.equal(accept(open({ s: 'a', n: 1, t: 'MAP_TILE', p: { k: 'tile', id: 'x', i: 0 } }), state), true)
})
test('the phone hears how the page has lost it', () => {
  const slips = new Slips()
  assert.deepEqual(slips.tell(0), [])
  slips.add('c', 1006, 1000)
  for (const at of [2000, 4000, 6000]) slips.add('s', 1006, at)
  slips.add('e', undefined, 7000)
  assert.deepEqual(slips.tell(18000), ['c1006@17', 's1006x3@12', 'e@11'])
  // The latest eight are enough, and an answered greeting ends the story.
  for (let i = 0; i < 20; i++) slips.add('s', i, 8000)
  assert.deepEqual(slips.tell(8000).length, 8)
  assert.equal(slips.tell(8000)[7], 's19@0')
  slips.clear()
  assert.deepEqual(slips.tell(9000), [])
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
  assert.deepEqual(again, { phase: 'ride', ride: '7', shake: 0 })
  const other = apply(open({ t: 'SESSION_STARTED', p: { id: '8' } }), '7')
  assert.deepEqual(other.set.b, {})
  assert.equal(other.spot, null)
})
test('choices outlast the ride', () => {
  const state = Object.assign(blank(), choices())
  const settled = say('SETTINGS_UPDATE', { mark: 'bike', light: 60, rest: 1 })
  assert.equal(settled.answer, 'SETTINGS_ACK')
  Object.assign(state, settled.set)
  Object.assign(state, say('SESSION_STARTED', { id: '9' }).set)
  assert.equal(state.mark, 'bike')
  assert.equal(state.light, 60)
})
test('turns the numbers of the phone into styles', () => {
  assert.deepEqual(place([12, 47, 60, 60, 0, 30, 7]), {
    left: '12px', top: '47px', width: '60px', height: '60px', transform: '{"rotate":"0deg"}', borderRadius: '30px', borderWidth: '7px'
  })
  const word = place([188, 86, 128, 44, 37, 0, 0, 90])
  assert.equal(word.fontSize, '37px')
  assert.equal(word.lineHeight, '44px')
  assert.equal(word.transform, '{"rotate":"90deg"}')
  assert.equal(place([0, 0, 164, 46, 20], true).lineHeight, '23px')
  assert.equal(place([136, 60, 232, 40, 27, 0, 0, 90]).minWidth, '232px')
})
test('each face comes with its words and places at once', () => {
  const box = { clock: [52, 1, 108, 31, 26], street: [24, 432, 164, 46, 20], win: [0, 0, 212, 413], at: [106, 329], two: 1 }
  const { set, spot } = say('NAVIGATION_UPDATE', { clock: '00:39', box, fill: [61, 496, 36, 4, 0, 2] })
  assert.equal(set.clock, '00:39')
  assert.equal(set.box, undefined)
  assert.deepEqual(Object.keys(set.b), ['clock', 'street', 'win'])
  assert.equal(set.b.street.lineHeight, '23px')
  assert.equal(set.b.clock.lineHeight, '31px')
  assert.equal(set.fill.width, '36px')
  assert.deepEqual(spot, { x: 106, y: 329, left: 0, top: 0, tilt: 0 })
  const text = say('NAVIGATION_UPDATE', { box: { distance: [6, 180, 200, 58, 54] }, fill: [] })
  assert.equal(text.spot, null)
  assert.equal(text.set.fill, null)
  // A message without places leaves everything where it is.
  assert.ok(!('spot' in say('NAVIGATION_UPDATE', { kph: 31 })))
  assert.deepEqual(places({ win: [0, 174, 212, 346], at: [62, 338], tilt: 90 }).spot, { x: 62, y: 338, left: 0, top: 174, tilt: 90 })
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
  assert.deepEqual(say('HELLO_ACK', { idle: 1 }).set, { phase: 'wait', idle: 1, shake: 0, hint: '', busy: '' })
  const wanted = { idle: 1, shake: 13, hint: 'Lắc hai cái để về nhà', busy: 'Đang tìm đường…' }
  assert.deepEqual(say('HELLO_ACK', wanted).set, { phase: 'wait', ...wanted })
  assert.deepEqual(say('HELLO_ACK', { idle: 0 }).set, { idle: 0 })
})
test('answers a ping', () => assert.equal(say('PING').answer, 'PONG'))
test('a camera is faint three times and all there at the end', () => {
  const steps = Array.from({ length: 36 }, (_, i) => faint(i * 75))
  assert.equal(steps.filter((s) => s === ' f6').length, 3)
  assert.equal(steps[0], ' f0')
  for (let i = 1; i < 36; i++) assert.equal(Math.abs(steps[i][2] - steps[i - 1][2]), 1)
  assert.equal(faint(2700), null)
})
test('a camera fades out and in, without a card', () => {
  const camera = say('ALERT', { buzz: 'short', times: 2, pop: 1 })
  assert.equal(camera.pop, 1)
  assert.equal(camera.flash, undefined)
  assert.equal(say('ALERT', { buzz: 'long', times: 2 }).pop, 0)
})
test('alerts buzz, and show text only when there is some', () => {
  const turn = say('ALERT', { buzz: 'long', times: 2 })
  assert.deepEqual(turn.buzz, { long: true, times: 2 })
  assert.equal(turn.flash, undefined)
  assert.deepEqual(say('ALERT', { title: 'Camera', text: 'Còn 200 m', buzz: 'short', times: 1 }).flash, { title: 'Camera', text: 'Còn 200 m', calm: 0 })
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
test('the phone may say why the ride ends', () => {
  assert.equal(say('SESSION_ENDED').set.title, 'Đã dừng')
  const rest = say('SESSION_ENDED', { title: 'HUD đang nghỉ', text: 'Tự bật lại khi xe chạy' })
  assert.equal(rest.set.title, 'HUD đang nghỉ')
  assert.ok(rest.quit > say('SESSION_ENDED').quit)
})
test('every sign the phone may name has its picture', () => {
  const there = readdirSync(new URL('../src/common/sign', import.meta.url)).map((f) => f.replace('.png', ''))
  const signs = ['noLeft', 'noRight', 'noStraight', 'noUTurn', 'onlyLeft', 'onlyRight', 'onlyStraight', 'rail', 'bump', 'camera', 'cameraRed', 'cameraAI']
  assert.deepEqual(signs.filter((s) => !there.includes(s)), [])
  assert.equal(there.filter((f) => f.startsWith('limit')).length, 20)
  assert.equal(there.length, signs.length + 20)
})
test('signs ahead come and go with their distances', () => {
  const state = Object.assign(blank(), say('SESSION_STARTED', { id: 'a' }).set)
  Object.assign(state, say('NAVIGATION_UPDATE', { hud: 1, p1: 'noLeft', d1: '150 m', box: { p1: [30, 250, 60, 60], d1: [98, 250, 90, 60, 31] } }).set)
  assert.equal(state.p1, 'noLeft')
  assert.equal(state.b.d1.fontSize, '31px')
  Object.assign(state, say('NAVIGATION_UPDATE', { box: {} }).set)
  assert.equal(state.b.p1, undefined)
  // Another ride starts without any.
  Object.assign(state, say('SESSION_STARTED', { id: 'b' }).set)
  assert.equal(state.hud, 0)
  assert.equal(state.p1, '')
})
test('unknown messages change nothing', () => assert.deepEqual(say('NEW_THING', { a: 1 }), {}))
