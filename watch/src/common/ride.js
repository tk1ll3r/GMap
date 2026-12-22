// What the page shows and how messages from the phone change it.
// Nothing here calls the Band's system, so the tests run it in Node.

export const VERSION = 1

export function blank() {
  return {
    phase: 'wait', turn: '', dist: '', act: '', street: '', left: '', time: '', eta: '', note: '', cam: '',
    kph: 0, limit: 0, over: 0, done: 0, title: '', text: '', idle: 0, ride: '', mapped: false
  }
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
    case 'NAVIGATION_UPDATE':
      return { set: Object.assign({ phase: 'ride' }, p) }
    case 'ALERT':
      return {
        buzz: p.times ? { long: p.buzz === 'long', times: Math.min(p.times, 6) } : undefined,
        flash: p.title ? { title: p.title, text: p.text || '' } : undefined
      }
    case 'ARRIVED':
      return { set: { phase: 'end', title: 'Đã đến nơi', text: p.text || '' }, buzz: { long: true, times: 2 }, quit: 8000 }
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
