// What the page shows and how messages from the phone change it.
// Nothing here calls the Band's system, so the tests run it in Node.

export const VERSION = 4

export function blank() {
  return {
    phase: 'wait', turn: '', dist: '', act: '', street: '', then: '', gap: '', foot: '', note: '', cam: '',
    kph: 0, limit: 0, over: 0, done: -1, dark: 0, title: '', text: '', idle: 0, ride: '', mapped: false
  }
}

// What the rider has chosen on the phone. Lasts from one ride to the next.
export const choices = () => ({ mark: 'arrow', scroll: 1, light: 0, rest: 0 })

// The heights of the two cards over the map: what the rider has left out takes no room.
export function heights(s) {
  const above = 28 + (s.turn ? 62 : 0) + 36 + (s.turn && s.act && s.street ? 26 : 0) + (s.then ? 34 : 0) + 10
  const pace = s.kph >= 0 || s.limit > 0
  const below = (s.done >= 0 ? 6 : 0) + (s.foot || s.lost ? 32 : 0) + (pace ? 60 : 0)
  // Near the bottom the glass is narrow: words need more distance from it than the speed does.
  return { above, below: below > 6 ? below + (pace ? 14 : 26) : 0 }
}

// The phone sends JSON; some systems hand it over as text, others already opened.
export function open(raw) {
  try {
    const m = typeof raw === 'string' ? JSON.parse(raw) : raw
    return m && typeof m.t === 'string' ? { type: m.t, body: m.p || {} } : null
  } catch (e) {
    return null
  }
}

// Returns only what follows from one message:
// set: fields to change, buzz: {long, times}, answer: a message type for the phone, quit: ms until the app closes.
// `ride`: the ride the page is showing.
export function apply(message, ride) {
  const p = message.body
  switch (message.type) {
    case 'HELLO_ACK':
      // idle: the phone is there, but no ride is on.
      return { set: p.idle ? { phase: 'wait', idle: 1 } : { idle: 0 } }
    case 'PING':
      return { answer: 'PONG' }
    case 'SESSION_STARTED':
      // The same ride goes on after the glass was dark: keep what is there.
      return { set: Object.assign(p.id && p.id === ride ? {} : blank(), { phase: 'ride', ride: p.id || '' }) }
    case 'SETTINGS_UPDATE':
      return { set: p }
    case 'NAVIGATION_UPDATE':
      return { set: Object.assign({ phase: 'ride' }, p) }
    case 'ALERT':
      return {
        buzz: p.times ? { long: p.buzz === 'long', times: Math.min(p.times, 6) } : undefined,
        flash: p.title ? { title: p.title, text: p.text || '' } : undefined
      }
    case 'ARRIVED':
      return { set: { phase: 'end', title: 'Đã đến nơi', text: p.text || '' }, buzz: { long: true, times: 2 }, quit: 8000 }
    // Pictures use up memory that only closing the page gives back. The phone opens it again at once.
    case 'RESTART':
      return { quit: 20 }
    case 'SESSION_ENDED':
      return { set: { phase: 'end', title: 'Đã dừng', text: '' }, quit: 1500 }
    default:
      return {}
  }
}

// The Band can only do one short or one long buzz at a time: a list of [delay in ms, mode].
export function pulses(buzz) {
  const gap = buzz.long ? 900 : 260
  const list = []
  for (let i = 0; i < buzz.times; i++) list.push([i * gap, buzz.long ? 'long' : 'short'])
  return list
}
