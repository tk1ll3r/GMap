// What the page shows and how messages from the phone change it.
// Nothing here calls the Band's system, so the tests run it in Node.

export const VERSION = 15

export function blank() {
  return {
    phase: 'wait', turn: '', dist: '', act: '', street: '', then: '', gap: '', clock: '', trip: '', cam: '', sign: 0,
    kph: 0, limit: 0, over: 0, warn: 0, run: 0, dark: 0, title: '', text: '', idle: 0, shake: 0, hint: '', busy: '', ride: '', b: {}, fill: null,
    // Without a route: signs on the road ahead, nearest first, and how far they are.
    hud: 0, p1: '', p2: '', p3: '', d1: '', d2: '', d3: ''
  }
}

// What the rider has chosen on the phone. Lasts from one ride to the next.
export const choices = () => ({ mark: 'arrow', light: 0, rest: 0 })

// The phone says where every piece goes: left, top, width, height, letters, corners, edge and angle. Zeros at the end are left out.
// Two lines of letters share the height of their box.
export function place(n, isDouble) {
  const s = { left: n[0] + 'px', top: n[1] + 'px', width: n[2] + 'px', height: n[3] + 'px', transform: JSON.stringify({ rotate: (n[7] || 0) + 'deg' }) }
  // Along the forearm a line may be longer than the glass is wide; without this it is squeezed to that width, and the words are cut off.
  if (n[2] > 212) s.minWidth = s.width
  if (n[4]) {
    s.fontSize = n[4] + 'px'
    s.lineHeight = (isDouble ? n[3] >> 1 : n[3]) + 'px'
  }
  if (n[5]) s.borderRadius = n[5] + 'px'
  if (n[6]) s.borderWidth = n[6] + 'px'
  return s
}
const PLAIN = ['win', 'at', 'tilt', 'two']
// Where a warning stands without a ride.
export const CARD = place([8, 336, 196, 134, 0, 30])
// The styles of all pieces, and the map's window with the rider's place in the glass: null on the face without a map.
export function places(box) {
  const b = {}
  for (const key in box) if (!PLAIN.includes(key)) b[key] = place(box[key], box.two && key === 'street')
  if (!box.win) return { b, spot: null }
  const [left, top] = box.win, [x, y] = box.at
  b.win = place(box.win)
  return { b, spot: { x, y, left, top, tilt: box.tilt || 0 } }
}

// The phone sends JSON; some systems hand it over as text, others already opened.
export function open(raw) {
  try {
    const m = typeof raw === 'string' ? JSON.parse(raw) : raw
    if (!m || typeof m.t !== 'string') return null
    const out = { type: m.t, body: m.p || {} }
    // Keep metadata non-enumerable so old demo consumers that compare the small
    // `{type, body}` object continue to work.
    if (Number.isFinite(m.n)) Object.defineProperty(out, 'sequence', { value: m.n })
    if (typeof m.s === 'string') Object.defineProperty(out, 'session', { value: m.s })
    if (Number.isFinite(m.ts)) Object.defineProperty(out, 'timestamp', { value: m.ts })
    if (Number.isFinite(m.b)) Object.defineProperty(out, 'base', { value: m.b })
    return out
  } catch (e) {
    return null
  }
}

// Accepts one phone envelope and rejects duplicates and old sequence numbers. The clocks of the phone and the Band need not agree, so a
// time stamp never decides. `state.delay`: how long this message has been under way, more than the quickest one of the ride.
// `state.missed`: the update builds on one that never came.
// `state` is intentionally plain so the page and Node benchmark share the same rule.
export function accept(message, state, now = Date.now()) {
  if (!message.session) return true
  if (message.session !== state.session) {
    state.session = message.session
    state.sequence = 0
    state.sequences = {}
    state.missed = false
    state.quickest = undefined
  }
  // Map pieces are independently addressed and may legitimately overtake a
  // position update. The tile gatherer already ignores duplicate pieces. All
  // other streams keep only their latest sequence.
  const tile = message.type === 'MAP_TILE' && message.body && message.body.k === 'tile'
  const stream = tile ? null : message.type
  const last = state.sequences[stream] || 0
  if (stream && message.sequence !== undefined && message.sequence <= last) return false
  if (message.base && message.base !== last) state.missed = true
  if (message.sequence !== undefined) {
    state.sequence = Math.max(state.sequence, message.sequence)
    if (stream) state.sequences[stream] = message.sequence
  }
  if (message.timestamp) {
    const trip = now - message.timestamp
    if (state.quickest === undefined || trip < state.quickest) state.quickest = trip
    state.delay = trip - state.quickest
  }
  return true
}

// What has gone wrong on the way to the phone since it last answered a greeting: c closed, e error, s not sent, a no sensor for shakes, each with the Band's code.
// Goes along with the next greeting, and the phone writes it into its journal.
export class Slips {
  constructor() { this.list = [] }
  add(kind, code, now) {
    const name = kind + (code === undefined || code === null ? '' : code), last = this.list[this.list.length - 1]
    if (last && last.name === name) {
      last.count++
      last.at = now
      return
    }
    this.list.push({ name, count: 1, at: now })
    if (this.list.length > 8) this.list.shift()
  }
  clear() { this.list = [] }
  // "s1006x3@12": three messages in a row could not be sent, the last one 12 seconds ago.
  tell(now) { return this.list.map((s) => s.name + (s.count > 1 ? 'x' + s.count : '') + '@' + Math.round((now - s.at) / 1000)) }
}

// Returns only what follows from one message:
// set: fields to change, spot: where the map goes, when that has changed, buzz: {long, times}, answer: a message type for the phone,
// quit: ms until the app closes.
// `ride`: the ride the page is showing.
export function apply(message, ride) {
  const p = message.body
  switch (message.type) {
    case 'HELLO_ACK':
      // idle: the phone is there, but no ride is on. shake: how strong a jolt of the wrist has to be, in tenths of a g, 0 when none is waited for.
      // hint, busy: what two of them do, before and after.
      return { set: p.idle ? { phase: 'wait', idle: 1, shake: p.shake || 0, hint: p.hint || '', busy: p.busy || '' } : { idle: 0 } }
    case 'PING':
      return { answer: 'PONG' }
    case 'SESSION_STARTED':
      // The same ride goes on after the glass was dark: keep what is there. shake: said at once, so that the page knows whether to keep its sensor.
      return p.id && p.id === ride ? { set: { phase: 'ride', ride, shake: p.shake || 0 } }
        : { set: Object.assign(blank(), { phase: 'ride', ride: p.id || '', shake: p.shake || 0 }), spot: null }
    case 'SETTINGS_UPDATE':
      return { set: p, answer: 'SETTINGS_ACK' }
    case 'NAVIGATION_UPDATE': {
      const set = Object.assign({ phase: 'ride' }, p), out = { set }
      if (p.fill) set.fill = p.fill.length ? place(p.fill) : null
      if (p.box) {
        delete set.box
        const { b, spot } = places(p.box)
        set.b = b
        out.spot = spot
      }
      return out
    }
    case 'ALERT':
      return {
        buzz: p.times ? { long: p.buzz === 'long', times: Math.min(p.times, 6) } : undefined,
        // The camera on the glass fades out and in a few times.
        pop: p.pop ? 1 : 0,
        flash: p.title ? { title: p.title, text: p.text || '', calm: p.calm || 0 } : undefined
      }
    case 'ARRIVED':
      return { set: { phase: 'end', title: 'Đã đến nơi', text: p.text || '' }, buzz: { long: true, times: 2 }, quit: 8000 }
    // Pictures use up memory that only closing the page gives back. The phone opens it again at once.
    case 'RESTART':
      return { quit: 20 }
    case 'SESSION_ENDED':
      return { set: { phase: 'end', title: p.title || 'Đã dừng', text: p.text || '' }, quit: p.text ? 4000 : 1500 }
    default:
      return {}
  }
}

// How a camera draws the eye: it fades out and in three times, as long as on the iPhone. The style for so many ms after the beginning, from ' f0',
// all there, to ' f6', faint; null when it is over. By the clock: a slow Band leaves steps out instead of taking longer.
export function faint(ms) {
  if (ms >= 2700) return null
  const step = Math.floor(ms / 75) % 12
  return ' f' + (step > 6 ? 12 - step : step)
}

// The Band can only do one short or one long buzz at a time: a list of [delay in ms, mode].
export function pulses(buzz) {
  const gap = buzz.long ? 900 : 260
  const list = []
  for (let i = 0; i < buzz.times; i++) list.push([i * gap, buzz.long ? 'long' : 'short'])
  return list
}
