import Foundation

/// A square picture drawn on the CPU: iOS keeps apps in the background away from the GPU.
///
/// Shapes of one colour first gather in `cover`, how much of each pixel they hide, and then go down
/// together. So neighbouring shapes of the same colour leave no seams.
struct Raster {
    /// Pixels along each side.
    let side: Int
    /// Shapes are given in units of which `scale` pixels make one.
    private let scale: Float
    private(set) var pixels: [SIMD3<Float>]
    private var cover: [Float]
    /// Signed area of the shapes, summed from the left. Two spare columns catch what lies right of the picture.
    private var area: [Float]
    private var hasArea = false
    private var hasLines = false

    init(side: Int, units: Int? = nil, background: SIMD3<Float>) {
        self.side = side
        scale = Float(side) / Float(units ?? side)
        pixels = Array(repeating: background, count: side * side)
        cover = Array(repeating: 0, count: side * side)
        area = Array(repeating: 0, count: side * (side + 2))
    }

    /// Rings of an area; holes run the other way round.
    mutating func fill(_ ring: [SIMD2<Float>]) {
        guard ring.count >= 3 else { return }
        var a = ring[ring.count - 1] * scale
        for b in ring {
            let b = b * scale
            edge(a, b)
            a = b
        }
    }
    private mutating func edge(_ p: SIMD2<Float>, _ q: SIMD2<Float>) {
        guard p.y != q.y else { return }
        let (a, b, sign): (SIMD2<Float>, SIMD2<Float>, Float) = p.y < q.y ? (p, q, 1) : (q, p, -1)
        let limit = Float(side)
        guard b.y > 0, a.y < limit, min(a.x, b.x) < limit else { return }
        hasArea = true
        let slope = (b.x - a.x) / (b.y - a.y)
        let stride = side + 2
        let first = Int(max(a.y, 0)), last = Int(min(b.y, limit).rounded(.up))
        area.withUnsafeMutableBufferPointer { area in
            var x = a.x + (max(a.y, 0) - a.y) * slope
            for row in first..<last {
                let height = min(Float(row + 1), b.y) - max(Float(row), a.y)
                let next = x + slope * height
                let low = min(x, next), high = max(x, next)
                x = next
                let at = row * stride
                var d = height * sign
                if low >= limit { continue }
                if low < 0 || high > limit {
                    // What lies left of the picture covers the whole row, what lies right of it nothing.
                    let outside = high > low ? min(max(-low, 0) / (high - low), 1) : 1
                    area[at] += d * outside
                    d *= max(1 - outside - (high > limit ? (high - limit) / (high - low) : 0), 0)
                    if high <= 0 { continue }
                }
                let x0 = max(low, 0), x1 = min(high, limit)
                let left = x0.rounded(.down), i = Int(left)
                if x1 <= left + 1 {
                    let part = d * ((x0 + x1) / 2 - left)
                    area[at + i] += d - part
                    area[at + i + 1] += part
                } else {
                    // The edge crosses several pixels of this row.
                    let run = 1 / (x1 - x0)
                    var before: Float = 0, c = i
                    var from = x0
                    while from < x1 {
                        let to = min(Float(c + 1), x1)
                        // Share of the row's height gained in this pixel, and how much of it the pixel sees.
                        let gain = (to - from) * run
                        let seen = gain * (Float(c + 1) - (from + to) / 2)
                        area[at + c] += d * (seen + before)
                        before = gain - seen
                        from = to
                        c += 1
                    }
                    area[at + c] += d * before
                }
            }
        }
    }

    /// A line with round ends.
    mutating func stroke(_ line: [SIMD2<Float>], width: Float) {
        guard var a = line.first else { return }
        for b in line.dropFirst() {
            segment(a, b, width / 2)
            a = b
        }
    }
    mutating func dot(_ center: SIMD2<Float>, radius: Float) { segment(center, center, radius) }

    private mutating func segment(_ a: SIMD2<Float>, _ b: SIMD2<Float>, _ half: Float) {
        let reach = half * scale + 0.5
        let limit = Float(side - 1)
        // Pixel centres sit at whole numbers from here on.
        let a = a * scale - 0.5, b = b * scale - 0.5
        let top = max((min(a.y, b.y) - reach).rounded(.up), 0), bottom = min((max(a.y, b.y) + reach).rounded(.down), limit)
        guard top <= bottom, max(a.x, b.x) + reach >= 0, min(a.x, b.x) - reach <= limit else { return }
        hasLines = true
        let d = b - a
        let square = d.x * d.x + d.y * d.y
        let low = min(a.x, b.x) - reach, high = max(a.x, b.x) + reach
        // On each row only the pixels near the line itself can be touched.
        let slope = d.x / d.y, spread = reach * square.squareRoot() / abs(d.y)
        let steep = abs(d.y) > 0.01
        cover.withUnsafeMutableBufferPointer { cover in
            for row in Int(top)...Int(bottom) {
                let y = Float(row)
                var left = low, right = high
                if steep {
                    let middle = a.x + (y - a.y) * slope
                    left = max(left, middle - spread)
                    right = min(right, middle + spread)
                }
                left = max(left.rounded(.up), 0)
                right = min(right.rounded(.down), limit)
                guard left <= right else { continue }
                let at = row * side
                for column in Int(left)...Int(right) {
                    let p = SIMD2(Float(column), y) - a
                    let t = square > 0 ? min(max((p.x * d.x + p.y * d.y) / square, 0), 1) : 0
                    let away = p - d * t
                    let c = min(reach - (away.x * away.x + away.y * away.y).squareRoot(), 1)
                    if c > cover[at + column] { cover[at + column] = c }
                }
            }
        }
    }

    /// Lays everything gathered so far down in one colour. Edges come out in one shade between the two colours:
    /// the eye sees no more of them on this glass, and every further shade makes the picture larger.
    mutating func paint(_ color: SIMD3<Float>, shades: Float = 2) {
        guard hasArea || hasLines else { return }
        for row in 0..<side {
            var sum: Float = 0
            for column in 0..<side {
                let i = row * side + column
                if hasArea { sum += area[row * (side + 2) + column] }
                let c = (max(min(abs(sum), 1), cover[i]) * shades).rounded() / shades
                if c > 0 { pixels[i] += (color - pixels[i]) * c }
            }
        }
        if hasArea { for i in area.indices { area[i] = 0 } }
        if hasLines { for i in cover.indices { cover[i] = 0 } }
        hasArea = false
        hasLines = false
    }
}
