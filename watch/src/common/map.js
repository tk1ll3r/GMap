// The map: which pictures the page holds, where they hang, and how they glide between two messages.
// Nothing here calls the Band's system, so the tests run it in Node.

// The rider's place on the glass.
export const RIDER = { x: 106, y: 371 }
// Pictures on the glass at once, and files kept in store.
export const SLOTS = 12
export const FILES = 24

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

// The mark is drawn for every 15 degrees.
export const facing = (angle) => (((Math.round(angle / 15) * 15) % 360) + 360) % 360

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

// Which files to delete: the oldest that are not on the glass.
export function surplus(have, shown) {
  const out = []
  for (const id of have) {
    if (have.length - out.length <= FILES) break
    if (!shown.includes(id)) out.push(id)
  }
  return out
}

// The pictures hang on a sheet that cuts off what sticks out. It is much larger than the glass;
// when a ride leaves it, all pictures move to a new corner. Returns that corner, or the old one.
export const SHEET = 2560
export function corner(old, cells) {
  const xs = cells.map((c) => c[1]), ys = cells.map((c) => c[2])
  const fits = old && xs.every((x) => x >= old.x && x + 256 <= old.x + SHEET) && ys.every((y) => y >= old.y && y + 256 <= old.y + SHEET)
  return fits ? old : { x: Math.min(...xs) - 768, y: Math.min(...ys) - 768 }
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
  clear() { this.path = null; this.off = { x: 0, y: 0 } }
  // `jump`: another map, positions do not compare.
  set(pos, now, jump) {
    const before = this.path && !jump ? this.at(now) : null
    this.path = [[pos.x, pos.y, pos.a]].concat(pos.to || [])
    this.since = now
    this.off = { x: 0, y: 0 }
    if (before) {
      const x = before.x - pos.x, y = before.y - pos.y
      // Slide into the new course; a jump of the GPS is shown as what it is.
      if (Math.abs(x) < 60 && Math.abs(y) < 60) this.off = { x, y }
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
      a: f < 0.5 ? a[2] : b[2],
      done: step >= last && fade === 0
    }
  }
}
