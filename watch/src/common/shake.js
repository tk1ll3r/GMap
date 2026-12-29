// Two quick shakes of the wrist, told apart from raising the arm, from walking and from a single knock.
// Nothing here calls the Band's system, so the tests run it in Node.

// One g as the Band writes it. Its papers do not say which of the two it is.
const UNITS = [1, 9.80665]

export class Shake {
  // Every shake goes there and back, and each turning point is a jolt. Two shakes make four; three are enough.
  // jolt: g on top of gravity; below half of it the next one may count. within, rest: milliseconds.
  constructor({ jolt = 0.8, count = 3, within = 1200, rest = 2000 } = {}) {
    Object.assign(this, { jolt, count, within, rest })
    this.reset()
  }
  reset() {
    this.mean = 0
    this.jolts = []
    this.isHigh = false
    this.quietUntil = 0
    this.most = 0
  }
  // `true` for the sample that completes the gesture.
  feed(a, now) {
    const size = a ? Math.sqrt(a.x * a.x + a.y * a.y + a.z * a.z) : NaN
    if (!Number.isFinite(size)) return false
    // Whatever the arm does, over a second or so it is gravity that remains.
    this.mean = this.mean ? this.mean + (size - this.mean) * 0.05 : size
    const force = size / (this.mean > 3.5 ? UNITS[1] : UNITS[0]) - 1
    this.most = Math.max(this.most, force)
    if (force < this.jolt / 2) this.isHigh = false
    if (force < this.jolt || this.isHigh) return false
    this.isHigh = true
    if (now < this.quietUntil) return false
    this.jolts = this.jolts.filter((at) => now - at < this.within).concat(now)
    if (this.jolts.length < this.count) return false
    this.jolts = []
    this.quietUntil = now + this.rest
    return true
  }
  // What the last shake has set off is just coming up, and the arm may still be going.
  hush(now) {
    this.jolts = []
    this.quietUntil = now + this.rest
  }
  // The strongest jolt since the last time, in tenths of a g: goes into the phone's journal, so that the limits can be set by real wrists.
  tell() {
    const most = Math.round(this.most * 10)
    this.most = 0
    return most
  }
}

// How long a hidden page goes on listening, where the Band lets it: every sample costs battery.
export const LISTEN = 20 * 60 * 1000

// Whether a shake counts now. On a ride the phone asks for it only while standing: the road shakes the arm, too.
// `shake`: what counts as a jolt, in tenths of a g, 0 for nothing on this ride, below 0 for nothing just now.
// `hidden`: milliseconds behind another app or the dark glass, 0 while the page is shown.
export const listens = (phase, shake, hidden) => shake > 0 && (phase === 'wait' ? hidden < LISTEN : phase === 'ride' && !hidden)
// Whether the sensor stays on, because a shake may count again.
export const keeps = (phase, shake, hidden) => hidden < LISTEN && (phase === 'wait' || phase === 'ride' && shake !== 0)

// A real Band goes down and starts anew when a page gives its sensor back and asks for it again (version 11 did, 28/12/2026).
// So a page asks once, and after giving it back only a fresh page can listen.
export class Ear {
  constructor() { this.state = 'new' }
  get isOn() { return this.state === 'on' }
  // What to do now: 'on', 'off', 'renew', or nothing.
  turn(wanted, kept) {
    if (this.state === 'new' && wanted) return (this.state = 'on')
    if (this.state === 'on' && !kept) {
      this.state = 'spent'
      return 'off'
    }
    return this.state === 'spent' && wanted ? 'renew' : undefined
  }
}

// A shake that the phone has not answered yet. It is said again: Mi Fitness may have had the link just then.
export class Call {
  constructor() { this.clear() }
  clear() { this.body = null }
  // The number tells the phone that it is still the same shake.
  start(body, now) {
    this.body = Object.assign({ k: now % 1000000 }, body)
    this.at = now
    this.left = 7
    return this.body
  }
  // The phone has done something, or names the shake that it has heard. A mere greeting comes from a phone that is back and has missed it.
  heard({ type, body }) {
    if (['SESSION_STARTED', 'NAVIGATION_UPDATE', 'ALERT'].includes(type)) return this.clear()
    if (!this.body || type !== 'HELLO_ACK') return
    if (body.k === this.body.k) this.clear()
    else this.at = 0
  }
  // What to say now, if anything. `gap`: milliseconds since the last time.
  again(now, gap = 1900) {
    if (!this.body || now - this.at < gap) return null
    if (!this.left) this.clear()
    this.left--
    this.at = now
    return this.body
  }
}

const DAYS = ['Chủ nhật', 'Thứ hai', 'Thứ ba', 'Thứ tư', 'Thứ năm', 'Thứ sáu', 'Thứ bảy']
// The page that waits stands in for the face of the watch.
export const clock = (d) => ({
  time: String(d.getHours()).padStart(2, '0') + ':' + String(d.getMinutes()).padStart(2, '0'),
  day: DAYS[d.getDay()] + ', ' + d.getDate() + '/' + (d.getMonth() + 1)
})
