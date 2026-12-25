// The map: which pictures the page holds, how they hang and turn, and how they glide between two messages.
// Nothing here calls the Band's system, so the tests run it in Node.
//
// The pictures have north up. The page turns them so that the ride points up the glass.

// Pictures on the glass at once, and files kept in store.
export const SLOTS = 12
export const FILES = 36

const CODES = new Uint8Array(128)
'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/'.split('').forEach((c, i) => { CODES[c.charCodeAt(0)] = i })

// A piece of a picture with two bytes in each of its `s` characters. Only built-in functions touch every character:
// the Band runs a loop so slowly that base64 takes it 25 times longer, and nothing moves meanwhile.
// Values that do not fit come in `x`, place and value in turn. Null when something was changed on the way.
export function wide(d, x, s) {
  if (typeof escape !== 'function') return null
  const list = escape(d).split('%u')
  if (list.length !== s + 1 || d.includes('\ufffd')) return null
  const out = new Uint16Array(list.join(',0x').split(',')).slice(1)
  for (let i = 0; i < x.length; i += 2) out[x.charCodeAt(i) - 256] = x.charCodeAt(i + 1) ^ 0x8000
  return new Uint8Array(out.buffer)
}
// The same in base64, for a Band that does not let every character through.
export function plain(d) {
  const n = d.length, out = new Uint8Array((n / 4) * 3)
  for (let i = 0, at = 0; i < n; i += 4) {
    const v = (CODES[d.charCodeAt(i)] << 18) | (CODES[d.charCodeAt(i + 1)] << 12) | (CODES[d.charCodeAt(i + 2)] << 6) | CODES[d.charCodeAt(i + 3)]
    out[at++] = v >> 16
    out[at++] = v >> 8
    out[at++] = v
  }
  return out.subarray(0, out.length - (d.endsWith('==') ? 2 : d.endsWith('=') ? 1 : 0))
}

// Gathers the pieces of pictures. Each is read as it comes, so no message holds the map up for long.
export class Gatherer {
  constructor() { this.parts = {}; this.plain = false }
  // The bytes of a picture once its last piece is here, otherwise null.
  add(p) {
    const base = p.x === undefined
    if (this.plain && !base) return null
    const got = this.parts[p.id] || (this.parts[p.id] = { list: [], count: 0, size: 0 })
    if (!got.list[p.i]) {
      const piece = base ? plain(p.d) : wide(p.d, p.x, p.s)
      if (!piece) {
        // From now on only base64 will do; the phone hears of it.
        this.plain = true
        this.parts = {}
        return null
      }
      got.list[p.i] = piece
      got.count++
      got.size += piece.length
    }
    if (got.count < p.n) return null
    delete this.parts[p.id]
    const out = new Uint8Array(got.size)
    let at = 0
    for (const piece of got.list) {
      out.set(piece, at)
      at += piece.length
    }
    return out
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
// Whether a picture lies on the glass, or so near that the next moves may bring it there.
export function seen(cell, view, spot) {
  const p = turned(cell[1] + 128 - view.x, cell[2] + 128 - view.y, view.a), r = (view.a * Math.PI) / 180
  const reach = 128 * (Math.abs(Math.cos(r)) + Math.abs(Math.sin(r))) + 40, x = p.x + spot.x, y = p.y + spot.y
  return x > -reach && x < 212 + reach && y > -reach && y < 520 + reach
}
// Time to hang everything anew: the direction has changed, or the ride has come near the edge of the sheet.
export const stale = (at, view) => !at || Math.abs(swing(at.a, view.a)) >= 2 || Math.max(Math.abs(at.x - view.x), Math.abs(at.y - view.y)) > 500

// The rider's mark, a picture of 52 pixels, when the glass looks at `view` instead of the rider.
// `spot`: the rider's place on the glass, and by how much the whole face is turned across the wrist.
export const MARK = 26
export function mark(ride, view, spot) {
  const p = turned(ride.x - view.x, ride.y - view.y, view.a), a = Math.round(swing(view.a, ride.a)) + spot.tilt, c = turned(-MARK, -MARK, -a)
  return spin(spot.x + p.x + c.x, spot.y + p.y + c.y, a)
}

// Hands the cells of a set to picture slots. A cell that stays keeps its slot and stays the very same object: the page hangs up
// every picture whose cell is another one, and that holds a slow Band up for a third of a second.
//
// Another picture of the same place gets the slot of the old one, which can then stay on the glass until its turn comes.
export function assign(slots, cells) {
  const there = (a, b) => a[1] === b[1] && a[2] === b[2], same = (a, b) => a[0] === b[0] && there(a, b)
  const next = slots.map((s) => (s && (cells.find((c) => same(c, s)) ? s : cells.find((c) => there(c, s)))) || null)
  for (const c of cells) {
    if (next.some((s) => s && same(c, s))) continue
    const free = next.indexOf(null)
    if (free < 0) break
    next[free] = c
  }
  return next
}
// What hangs on the sheet. Each new picture on the glass has to be unpacked, and that holds a slow Band up: there is one with every
// move of the map, and until its turn comes the old picture of the place stays. Pictures beside the glass are put away, so that a turn
// of the map does not have to turn them as well.
export class Wall {
  constructor() { this.hung = Array(SLOTS).fill(null); this.gone = Array(SLOTS).fill(false); this.late = false }
  // The slots to change now: [slot, cell, put away?]. `all`: the map has turned. `fresh`: it is another map, no picture of the old one may stay.
  change(cells, view, spot, all, fresh) {
    const list = []
    let room = fresh ? SLOTS : 1
    this.late = false
    cells.forEach((want, k) => {
      const old = this.hung[k], other = want !== old, wait = other && !!want && !room && seen(want, view, spot)
      const cell = wait ? old : want, near = !!cell && seen(cell, view, spot), gone = !!cell && !near
      if (wait) this.late = true
      else if (other && near) room--
      if (cell === old && !(near && (all || this.gone[k])) && !(gone && all && !this.gone[k])) return
      this.hung[k] = cell
      this.gone[k] = gone
      list.push([k, cell, gone])
    })
    return list
  }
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

// How often the Band moves the map: as often as it can draw it. A move that comes late says that a drawing or a message took longer
// than the wait before it: then the next ones come less often, and soon a little more often again.
export const QUICK = 50
export const SLOW = 260
const LATE = 25
export class Pace {
  constructor() { this.wait = 120; this.mean = 0; this.most = 0; this.draw = 0; this.drawn = []; this.clear() }
  clear() { this.last = 0; this.count = 0; this.sum = 0 }
  // Call at every move. True when it is time to measure how long the Band draws.
  // `busy`: pictures are coming in. That says nothing about drawing, only the longest wait is noted.
  beat(now, busy) {
    const took = this.last ? now - this.last : 0
    this.last = now
    if (!took) return false
    this.most = Math.max(this.most, took)
    this.wait = took > this.wait + LATE ? Math.min(this.wait * 1.25, SLOW) : Math.max(this.wait * 0.93, QUICK)
    if (busy) return false
    this.sum += took
    if (++this.count < 8) return false
    this.mean = Math.round(this.sum / this.count)
    this.count = 0
    this.sum = 0
    return true
  }
  // One drawing took so long: the phone keeps a note of it.
  drew(ms) {
    this.drawn = this.drawn.concat(ms).slice(-5)
    this.draw = this.drawn.slice().sort((a, b) => a - b)[this.drawn.length >> 1]
  }
}
