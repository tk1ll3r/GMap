// The map: which pictures the page holds, how they hang and turn, and how they glide between two messages.
// Nothing here calls the Band's system, so the tests run it in Node.
//
// The pictures have north up. The page turns them so that the ride points up the glass.

// The rider's place on the glass.
export const RIDER = { x: 106, y: 371 }
// Pictures on the glass at once, and files kept in store.
export const SLOTS = 12
export const FILES = 36

const CODES = {}
'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/'.split('').forEach((c, i) => { CODES[c.charCodeAt(0)] = i })

// Every piece but the last holds a multiple of four characters, so each can be decoded by itself.
export function decode(pieces) {
  let size = 0
  for (const p of pieces) size += (p.length * 3) / 4 - (p.endsWith('==') ? 2 : p.endsWith('=') ? 1 : 0)
  const out = new Uint8Array(size)
  let at = 0
  for (const p of pieces) {
    for (let i = 0; i < p.length; i += 4) {
      const v = (CODES[p.charCodeAt(i)] << 18) | (CODES[p.charCodeAt(i + 1)] << 12) | ((CODES[p.charCodeAt(i + 2)] || 0) << 6) | (CODES[p.charCodeAt(i + 3)] || 0)
      if (at < size) out[at++] = v >> 16
      if (at < size) out[at++] = (v >> 8) & 255
      if (at < size) out[at++] = v & 255
    }
  }
  return out
}

// Gathers the pieces of pictures. Returns the pieces of a finished one, otherwise null.
export class Gatherer {
  constructor() { this.parts = {} }
  add(p) {
    const got = this.parts[p.id] || (this.parts[p.id] = { list: [], count: 0 })
    if (got.list[p.i] === undefined) got.count++
    got.list[p.i] = p.d
    if (got.count < p.n) return null
    delete this.parts[p.id]
    return got.list
  }
}

// `ids` have just come or been hung up: they go to the end of the list.
export const latest = (have, ids) => have.filter((id) => !ids.includes(id)).concat(ids)

// Which files to delete: those unused for longest, but never one that is on the glass.
export function surplus(have, shown) {
  const out = []
  for (const id of have) {
    if (have.length - out.length <= FILES) break
    if (!shown.includes(id)) out.push(id)
  }
  return out
}

// From one direction to another, the short way round: -180 to 180.
export const swing = (from, to) => ((((to - from) % 360) + 540) % 360) - 180

// A step on the map as it looks on the glass when direction `a` points up. With `-a`: from the glass back to the map.
export function turned(x, y, a) {
  const r = (a * Math.PI) / 180, c = Math.cos(r), s = Math.sin(r)
  return { x: x * c + y * s, y: y * c - x * s }
}

// The Band turns a picture around its top left corner, and only takes the angle from a style that is bound as a whole.
export const spin = (x, y, a) => ({ left: Math.round(x) + 'px', top: Math.round(y) + 'px', transform: JSON.stringify({ rotate: a + 'deg' }) })

// The pictures hang on a sheet, turned around `at`, which lies in its middle: a place on the map and the direction that points up.
// Between two turns only the sheet moves. It cuts off what sticks out on the left and on top.
export const HALF = 1280
// Each picture shows one pixel of its neighbours: no gap opens between them.
export function hang(cell, at) {
  const p = turned(cell[1] - 1 - at.x, cell[2] - 1 - at.y, at.a)
  return spin(HALF + p.x, HALF + p.y, -at.a)
}
// Time to hang everything anew: the direction has changed, or the ride has come near the edge of the sheet.
export const stale = (at, view) => !at || Math.abs(swing(at.a, view.a)) >= 2 || Math.max(Math.abs(at.x - view.x), Math.abs(at.y - view.y)) > 500

// The rider's mark, a picture of 52 pixels, when the glass looks at `view` instead of the rider.
export const MARK = 26
export function mark(ride, view) {
  const p = turned(ride.x - view.x, ride.y - view.y, view.a), a = Math.round(swing(view.a, ride.a)), c = turned(-MARK, -MARK, -a)
  return spin(RIDER.x + p.x + c.x, RIDER.y + p.y + c.y, a)
}

// Hands the cells of a set to picture slots. A cell that stays keeps its slot, so nothing flickers.
export function assign(slots, cells) {
  const next = slots.map((s) => (s && cells.find((c) => c[0] === s[0] && c[1] === s[1] && c[2] === s[2])) || null)
  for (const c of cells) {
    if (next.some((s) => s && s[0] === c[0] && s[1] === c[1] && s[2] === c[2])) continue
    const free = next.indexOf(null)
    if (free < 0) break
    next[free] = c
  }
  return next
}

// Moves the map between two messages. The phone says where the ride is now and will be in 1.2, 2.4 and 3.6 s.
export class Glide {
  constructor() { this.clear() }
  clear() { this.path = null; this.off = { x: 0, y: 0, a: 0 } }
  // `jump`: another map, positions do not compare.
  set(pos, now, jump) {
    const before = this.path && !jump ? this.at(now) : null
    this.path = [[pos.x, pos.y, pos.a]].concat(pos.to || [])
    this.since = now
    this.off = { x: 0, y: 0, a: 0 }
    if (before) {
      const x = before.x - pos.x, y = before.y - pos.y
      // Slide into the new course; a jump of the GPS is shown as what it is.
      if (Math.abs(x) < 60 && Math.abs(y) < 60) this.off = { x, y, a: swing(pos.a, before.a) }
    }
  }
  at(now) {
    const t = Math.max(now - this.since, 0)
    const last = this.path.length - 1
    const step = Math.min(t / 1200, last)
    const i = Math.min(Math.floor(step), Math.max(last - 1, 0))
    const a = this.path[i], b = this.path[Math.min(i + 1, last)]
    const f = step - i
    const fade = Math.max(1 - t / 900, 0)
    return {
      x: a[0] + (b[0] - a[0]) * f + this.off.x * fade,
      y: a[1] + (b[1] - a[1]) * f + this.off.y * fade,
      a: (Math.round(a[2] + swing(a[2], b[2]) * f + this.off.a * fade) + 360) % 360,
      done: step >= last && fade === 0
    }
  }
}

// A finger pulls the map away from the ride. Some seconds after it has let go, the map comes back by itself.
export const BACK = 13000
export class Finger {
  constructor() { this.view = null; this.release() }
  release() { this.view = null; this.from = null; this.moved = false; this.until = 0 }
  // A swipe that starts at the left edge is the Band's own way out of the app.
  down(x, y) {
    this.moved = false
    this.from = x < 20 ? null : { x, y }
  }
  // `ride`: what the glass shows without a finger. True when the map has moved.
  drag(x, y, ride, now) {
    if (!this.from) return false
    const dx = x - this.from.x, dy = y - this.from.y
    // A tap is never quite still.
    if (!this.moved && Math.abs(dx) + Math.abs(dy) < 12) return false
    this.moved = true
    const view = this.view || ride, p = turned(-dx, -dy, -view.a)
    this.view = { x: view.x + p.x, y: view.y + p.y, a: view.a }
    this.from = { x, y }
    this.until = now + BACK
    return true
  }
  // What the finger has pulled the map to, null when the glass follows the ride. `late`: the time is up.
  late(now) { return !!this.view && now > this.until }
}

// How fast the Band can draw. Moves come every 100 ms; a Band that needs longer gets fewer of them.
export class Pace {
  constructor() { this.wait = 100; this.mean = 0; this.clear() }
  clear() { this.last = 0; this.count = 0; this.sum = 0 }
  // Call at every move. True when the wait has changed.
  beat(now) {
    const took = now - this.last
    const first = !this.last
    this.last = now
    if (first) return false
    this.sum += took
    if (++this.count < 20) return false
    this.mean = Math.round(this.sum / this.count)
    this.count = 0
    this.sum = 0
    if (this.mean < this.wait * 1.5 || this.wait >= 400) return false
    this.wait *= 2
    return true
  }
}
