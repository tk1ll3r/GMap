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
  // The strongest jolt since the last time, in tenths of a g: goes into the phone's journal, so that the limits can be set by real wrists.
  tell() {
    const most = Math.round(this.most * 10)
    this.most = 0
    return most
  }
}

// How long a hidden page goes on listening, where the Band lets it: every sample costs battery.
export const LISTEN = 20 * 60 * 1000

// Whether to listen to the wrist. On a ride the phone asks for it only while standing: the road shakes the arm, too.
// `shake`: what counts as a jolt, in tenths of a g, 0 for nothing. `hidden`: milliseconds behind another app or the dark glass, 0 while the page is shown.
export const listens = (phase, shake, hidden) => !!shake && (phase === 'wait' ? hidden < LISTEN : phase === 'ride' && !hidden)

const DAYS = ['Chủ nhật', 'Thứ hai', 'Thứ ba', 'Thứ tư', 'Thứ năm', 'Thứ sáu', 'Thứ bảy']
// The page that waits stands in for the face of the watch.
export const clock = (d) => ({
  time: String(d.getHours()).padStart(2, '0') + ':' + String(d.getMinutes()).padStart(2, '0'),
  day: DAYS[d.getDay()] + ', ' + d.getDate() + '/' + (d.getMonth() + 1)
})
