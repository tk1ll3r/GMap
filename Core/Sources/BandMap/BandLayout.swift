import BandLink
import Foundation

/// What one face of the Band has to say at this moment. Empty words take no room.
public struct BandWords: Equatable, Sendable {
    public var turn = "", distance = "", action = "", street = "", then = "", gap = "", clock = "", trip = "", camera = ""
    /// What lies ahead: the picture of its sign, and how far it is. On the faces for a route only the next camera.
    public struct Sign: Equatable, Sendable {
        public var picture: String, distance: String
        public init(_ picture: String, _ distance: String) { self.picture = picture; self.distance = distance }
    }
    public var signs: [Sign] = []
    /// The street line holds a warning instead of a name.
    public var isNote = false
    /// The street line holds something to be read at a glance: rather smaller letters than letters that move.
    public var isStill = false
    public var cameraLimit = 0
    public var kph: Int?, limit: Int?
    public var over = false
    /// Percent of the way; nil without a bar.
    public var done: Int?
    public init() {}
}

/// The part of the glass that shows the map, and the rider's place on the glass.
public struct MapWindow: Equatable, Sendable {
    public var origin: SIMD2<Double>, size: SIMD2<Double>, rider: SIMD2<Double>
    /// Degrees by which everything is turned for a reader whose hand is on the handlebar.
    public var tilt = 0
    public static let standard = BandLayout.window(BandLook(), isRoute: true)
}

/// Where everything on the Band's face goes. The phone works it out from the rider's choices and from what there is to show;
/// the page on the Band and its picture in the app only draw it.
///
/// Boxes are in pixels of the glass as its reader sees it: 212 × 520, or 520 × 212 across the wrist.
public struct BandLayout: Equatable, Sendable {
    public static let glass = SIMD2(212.0, 520.0)

    /// From the back to the front.
    public enum Piece: String, CaseIterable, Sendable {
        case panel, tab, clock, ring, limit, disc, speed, unit, pill, sign, number, camera
        case arrow, distance, action, street, trip, track, chip, then, gap, flash
        /// Signs ahead, and the distances beside them.
        case p1, p2, p3, d1, d2, d3
        public static let rows: [(sign: Piece, distance: Piece)] = [(.p1, .d1), (.p2, .d2), (.p3, .d3)]
        /// Letters and pictures are turned with the reader. Plain shapes only change places.
        var turns: Bool { ![.panel, .tab, .ring, .disc, .pill, .sign, .track, .chip].contains(self) }
    }
    /// What the rider can move and resize.
    public enum Part: String, CaseIterable, Sendable { case arrow, distance, action, street, speed, limit, camera, clock, trip, bar, then, ahead }

    public struct Box: Equatable, Sendable {
        public var x: Double, y: Double, width: Double, height: Double
        /// Size of the letters, of round corners, and of an edge.
        public var font = 0.0, radius = 0.0, border = 0.0
        init(_ x: Double, _ y: Double, _ width: Double, _ height: Double, font: Double = 0, radius: Double = 0, border: Double = 0) {
            self.x = x; self.y = y; self.width = width; self.height = height
            self.font = font; self.radius = radius; self.border = border
        }
    }

    public private(set) var boxes: [Piece: Box] = [:]
    public private(set) var parts: [Part: [Piece]] = [:]
    /// How far the rider's own places really are from the usual ones: nothing leaves the glass.
    public private(set) var moved: [Part: SIMD2<Double>] = [:]
    /// The map behind it all; nil on the face without one.
    public private(set) var window: MapWindow?
    public let tilt: Int
    /// The street's name is too long and runs through its line, or takes two lines.
    public private(set) var runs = false, isDouble = false
    private let look: BandLook, face: BandLook.Face
    var isHud: Bool { face == .hud }
    /// The glass as the reader sees it.
    public var size: SIMD2<Double> { tilt == 0 ? Self.glass : SIMD2(Self.glass.y, Self.glass.x) }

    public init(_ words: BandWords, _ look: BandLook = BandLook(), on face: BandLook.Face) {
        self.look = look
        self.face = face
        tilt = look.wrist.tilt
        let isRoute = !words.turn.isEmpty
        if face == .map { window = Self.window(look, isRoute: isRoute) }
        switch (face, tilt == 0) {
        case (.map, true): map(words, isRoute)
        case (.map, false): wideMap(words, isRoute)
        case (.text, true): if isRoute { text(words) } else { roam(words) }
        case (.text, false): if isRoute { wideText(words) } else { wideRoam(words) }
        case (.hud, true): hud(words)
        case (.hud, false): wideHud(words)
        }
    }

    // MARK: The map with a panel

    /// Top of the panel below the map. Only the rider's choices move it: the map must not jump when a street has no name.
    private static func top(_ look: BandLook, isRoute: Bool) -> Double {
        guard isRoute else { return 424 }
        let shown = look.onMap
        var top = 391.0
        if !shown.isDisjoint(with: BandLook.tripItems) { top -= 14 }
        if shown.isDisjoint(with: [.street, .action]) { return top + 18 }
        return look.scroll ? top : top - 14
    }
    /// The same for every moment of a ride, so that the pictures can be planned.
    public static func window(_ look: BandLook, isRoute: Bool) -> MapWindow {
        let camera = look.onMap.contains(.camera)
        guard look.wrist.tilt != 0 else {
            let top = top(look, isRoute: isRoute)
            // Under the round corners of the panel the map has to go on.
            return MapWindow(origin: SIMD2(0, 0), size: SIMD2(glass.x, top + 22), rider: SIMD2(106, top - (camera ? 62 : 34)))
        }
        let rider = SIMD2(338, camera ? 150.0 : 170), left = 174.0, wide = glass.y - left
        return look.wrist.tilt > 0
            ? MapWindow(origin: SIMD2(0, left), size: SIMD2(glass.x, wide), rider: SIMD2(glass.x - rider.y, rider.x), tilt: 90)
            : MapWindow(origin: SIMD2(0, 0), size: SIMD2(glass.x, wide), rider: SIMD2(rider.y, glass.y - rider.x), tilt: -90)
    }

    private mutating func map(_ w: BandWords, _ isRoute: Bool) {
        let top = Self.top(look, isRoute: isRoute)
        boxes[.panel] = Box(0, top, 212, 520 - top + 22, radius: 22)
        if !w.clock.isEmpty {
            put(.clock, [(.tab, Box(52, -18, 108, 56, radius: 18)), (.clock, Box(52, 1, 108, 31, font: 26))])
        }
        limit(w, SIMD2(42, 77), 60)
        if w.kph ?? 0 > 0 { speed(w, SIMD2(42, 144), 56) }
        // Beside the limit: what stands there belongs together, and only streets far ahead are behind it.
        camera(w, Box(74, 50, 120, 52), old: Box(61, top - 30, 142, 26))
        if !w.then.isEmpty { then(w, Box(9, top - 33, 44, 32), withGap: false) }

        let hasLine = !w.street.isEmpty, hasTrip = !w.trip.isEmpty || w.done != nil && !look.onMap.isDisjoint(with: BandLook.tripItems)
        guard isRoute else { return line(w, look.scroll ? Box(20, 436, 172, 38) : Box(22, 432, 168, 46)) }
        // A warning needs a line even when the rider wants none for the street.
        if w.isNote, look.onMap.isDisjoint(with: [.street, .action]) { return line(w, Box(14, top + 9, 184, 38)) }
        let isSmall = !w.action.isEmpty && hasLine
        put(.arrow, [(.arrow, Box(19, top + 5, 50, 50))])
        put(.distance, [(.distance, Box(74, top + (isSmall ? 3 : 15), 128, isSmall ? 36 : 44, font: fit(w.distance, .distance, 126, isSmall ? 33 : 37.5, 20)))])
        if isSmall { put(.action, [(.action, Box(74, top + 38, 128, 20, font: fit(w.action, .action, 126, 16, 11)))]) }
        if hasLine { line(w, look.scroll ? Box(22, top + 57, 168, 38) : Box(24, top + 55, 164, 46)) }
        if !w.trip.isEmpty { put(.trip, [(.trip, Box(30, 474, 152, 24, font: fit(w.trip, .trip, 150, 18, 13)))]) }
        if w.done != nil { put(.bar, [(.track, hasTrip ? Box(71, 501, 70, 4, radius: 2) : Box(61, 496, 90, 4, radius: 2))]) }
    }

    private mutating func wideMap(_ w: BandWords, _ isRoute: Bool) {
        boxes[.panel] = Box(-22, 0, 218, 212, radius: 22)
        if !w.clock.isEmpty {
            put(.clock, [(.tab, Box(284, -18, 108, 54, radius: 18)), (.clock, Box(284, 1, 108, 30, font: 25))])
        }
        limit(w, SIMD2(460, 68), 58)
        if w.kph ?? 0 > 0 { speed(w, SIMD2(460, 136), 56) }
        camera(w, Box(203, 157, 108, 50), old: Box(267, 180, 142, 26))
        if !w.then.isEmpty { then(w, Box(206, 8, 44, 32), withGap: false) }
        guard isRoute else { return line(w, look.scroll ? Box(24, 87, 164, 38) : Box(24, 83, 164, 46)) }
        let isSmall = !w.action.isEmpty && !w.street.isEmpty, hasTrip = !w.trip.isEmpty || w.done != nil, top = hasTrip ? 34.0 : 46
        put(.arrow, [(.arrow, Box(32, top, 50, 50))])
        put(.distance, [(.distance, Box(84, top + (isSmall ? -3 : 4), 106, isSmall ? 36 : 44, font: fit(w.distance, .distance, 104, isSmall ? 31 : 35, 20)))])
        if isSmall { put(.action, [(.action, Box(84, top + 32, 106, 20, font: fit(w.action, .action, 104, 15, 10)))]) }
        if !w.street.isEmpty { line(w, Box(22, top + 58, 168, look.scroll ? 36 : 46)) }
        if !w.trip.isEmpty { put(.trip, [(.trip, Box(36, 142, 150, 24, font: fit(w.trip, .trip, 148, 17, 12)))]) }
        if w.done != nil { put(.bar, [(.track, Box(66, 172, 100, 4, radius: 2))]) }
    }

    // MARK: Large letters

    /// Rows one below the other, spread over the glass.
    private mutating func text(_ w: BandWords) {
        let top = w.clock.isEmpty ? 30.0 : 58, room = 520 - top - 40
        let hasSpeed = w.kph != nil || look.onText.contains(.limit)
        var rows: [(height: Double, place: (inout BandLayout, Double) -> Void)] = []
        func add(_ height: Double, _ place: @escaping (inout BandLayout, Double) -> Void) { rows.append((height, place)) }
        add(58) { me, y in me.put(.distance, [(.distance, Box(6, y, 200, 58, font: me.fit(w.distance, .distance, 198, 54, 30)))]) }
        if !w.action.isEmpty { add(27) { me, y in me.put(.action, [(.action, Box(11, y, 190, 27, font: me.fit(w.action, .action, 188, 22, 14)))]) } }
        if !w.street.isEmpty {
            let height = look.scroll ? 36.0 : 52
            add(height) { me, y in me.line(w, Box(10, y, 192, height)) }
        }
        if hasSpeed {
            add(62) { me, y in
                let both = me.look.onText.contains(.limit) && w.kph != nil
                me.limit(w, SIMD2(both ? 67 : 106, y + 31), 62)
                if w.kph != nil { me.speed(w, SIMD2(both ? 145 : 106, y + 31), 62) }
            }
        }
        if !w.then.isEmpty { add(30) { me, y in me.then(w, Box(36, y, 140, 30), withGap: true) } }
        // A camera comes and goes. It takes the line about the trip for that time, so that nothing else has to move.
        if look.onText.contains(.camera) || !w.trip.isEmpty {
            let high = look.onText.contains(.camera) ? 48.0 : 30
            add(high) { me, y in
                guard w.camera.isEmpty, w.signs.isEmpty else { return me.camera(w, Box(22, y, 168, high), old: Box(28, y + high / 2 - 15, 156, 30)) }
                if !w.trip.isEmpty { me.put(.trip, [(.trip, Box(20, y + high / 2 - 13, 172, 26, font: me.fit(w.trip, .trip, 170, 20, 14)))]) }
            }
        }
        if w.done != nil { add(5) { me, y in me.put(.bar, [(.track, Box(46, y, 120, 5, radius: 2.5))]) } }

        let others = rows.reduce(0) { $0 + $1.height }, arrow = min(max(room - others - 3 * Double(rows.count), 60), 112)
        rows.insert((arrow, { me, y in me.put(.arrow, [(.arrow, Box((212 - arrow) / 2, y, arrow, arrow))]) }), at: 0)
        let gap = min(max((room - others - arrow) / Double(rows.count - 1), 1), 10)
        var y = top + max(room - others - arrow - gap * Double(rows.count - 1), 0) / 2
        for row in rows {
            row.place(&self, y)
            y += row.height + gap
        }
        if !w.clock.isEmpty { put(.clock, [(.clock, Box(56, 18, 100, 32, font: 26))]) }
    }
    /// Without a route: the street and the speed.
    private mutating func roam(_ w: BandWords) {
        if !w.clock.isEmpty { put(.clock, [(.clock, Box(56, 18, 100, 32, font: 26))]) }
        line(w, Box(10, 74, 192, look.scroll ? 38 : 54))
        if let kph = w.kph {
            let size = fit("\(kph)", .speed, 196, 124, 60)
            put(.speed, [(.speed, Box(6, 130, 200, 122, font: size)), (.unit, Box(56, 246, 100, 28, font: 21))])
        }
        limit(w, SIMD2(106, 338), 92)
        camera(w, Box(18, 394, 176, 54), old: Box(28, 404, 156, 32))
    }
    private mutating func wideText(_ w: BandWords) {
        if !w.clock.isEmpty { put(.clock, [(.clock, Box(46, 14, 100, 30, font: 24))]) }
        put(.arrow, [(.arrow, Box(42, 50, 108, 108))])
        if !w.then.isEmpty { then(w, Box(52, 164, 110, 28), withGap: true) }
        let hasLine = !w.street.isEmpty, hasAction = !w.action.isEmpty, hasTrip = !w.trip.isEmpty
        let street = look.scroll ? 40.0 : 48
        // As upright: a camera takes the line about the trip.
        let hasCamera = look.onText.contains(.camera), last = hasCamera ? 46.0 : hasTrip ? 25 : 0
        let high = 58.0 + (hasLine ? street : 0) + (hasAction ? 28 : 0) + last + (w.done != nil ? 9 : 0)
        var y = max((212 - high) / 2, 4)
        put(.distance, [(.distance, Box(160, y, 232, 58, font: fit(w.distance, .distance, 230, 54, 30)))])
        y += 58
        if hasLine { line(w, Box(160, y, 232, street)); y += street }
        if hasAction { put(.action, [(.action, Box(160, y, 232, 28, font: fit(w.action, .action, 230, 21, 14)))]); y += 28 }
        if !w.camera.isEmpty || !w.signs.isEmpty { camera(w, Box(182, y, 188, last), old: Box(205, y + last / 2 - 13, 142, 26)) }
        else if hasTrip { put(.trip, [(.trip, Box(160, y + (last - 25) / 2, 232, 25, font: fit(w.trip, .trip, 230, 19, 13)))]) }
        y += last
        if w.done != nil { put(.bar, [(.track, Box(196, y + 3, 160, 5, radius: 2.5))]) }
        let both = w.limit != nil && w.kph != nil
        limit(w, SIMD2(446, both ? 70 : 106), 62)
        if w.kph != nil { speed(w, SIMD2(446, both ? 142 : 106), 62) }
    }
    private mutating func wideRoam(_ w: BandWords) {
        if !w.clock.isEmpty { put(.clock, [(.clock, Box(210, 4, 100, 30, font: 24))]) }
        line(w, look.scroll ? Box(60, 38, 400, 38) : Box(60, 32, 400, 46))
        if let kph = w.kph {
            put(.speed, [(.speed, Box(110, 70, 180, 100, font: fit("\(kph)", .speed, 178, 98, 50))), (.unit, Box(150, 158, 100, 24, font: 19))])
        }
        limit(w, SIMD2(364, 128), 84)
        camera(w, Box(294, 172, 140, 38), old: Box(189, 185, 142, 25))
    }

    // MARK: Without a route: the limit, the speed, and the signs ahead

    /// Only the rider's choices decide where everything stands. What comes and goes on the road leaves its place empty.
    private func hudHas(_ item: BandLook.Item) -> Bool { look.onHud.contains(item) }
    /// The size at which the signs have been drawn: other sizes blur them, and are left to the rider.
    static let sign = 60.0
    private var hudCount: Int { look.topics.isEmpty ? 0 : min(max(look.hudRows, 1), BandLook.mostRows) }

    private mutating func hud(_ w: BandWords) {
        enum Block { case limit, speed, sign }
        // Everything has a least height, and grows as far as there is room.
        var blocks: [(what: Block, least: Double, most: Double)] = []
        let isFirst = look.hudStyle == .sign
        if hudHas(.limit), isFirst { blocks.append((.limit, 113, 136)) }
        if hudHas(.speed) { blocks.append(isFirst ? (.speed, 70, 104) : (.speed, 118, 142)) }
        if hudHas(.limit), !isFirst { blocks.append((.limit, 72, 104)) }
        blocks += Array(repeating: (.sign, Self.sign, Self.sign), count: hudCount)

        let top = hudHas(.clock) ? 44.0 : 26, room = (hudHas(.street) || w.isNote ? 434.0 : 476) - top, gaps = Double(max(blocks.count - 1, 1))
        let least = blocks.reduce(0) { $0 + $1.least }, more = blocks.reduce(0) { $0 + $1.most - $1.least }
        let grown = min(max(room - least - 5 * gaps, 0) / max(more, 1), 1), gap = min(max((room - least - more * grown) / gaps, 3), 14)
        var y = top + max(room - least - more * grown - gap * Double(blocks.count - 1), 0) / 2, signs: [SIMD2<Double>] = []
        for block in blocks {
            let high = block.least + (block.most - block.least) * grown
            switch block.what {
            case .limit: limit(w, SIMD2(106, y + high / 2), high)
            case .speed: bare(w, Box(6, y, 200, high))
            case .sign: signs.append(SIMD2(106, y + high / 2))
            }
            y += high + gap
        }
        rows(w, signs)
        line(w, look.scroll || w.isNote ? Box(22, 438, 168, 36) : Box(26, 435, 160, 44), most: 23)
        if !w.clock.isEmpty { put(.clock, [(.clock, Box(66, 10, 80, 28, font: 22))]) }
    }
    /// Left: what the rider wants large. Right: the signs. The other one stands between them, with the street below it.
    private mutating func wideHud(_ w: BandWords) {
        let isFirst = look.hudStyle == .sign, count = hudCount, hasRows = count > 0, isBoth = hudHas(.limit) && hudHas(.speed)
        let x = isBoth ? (hasRows ? 226.0 : 340) : hasRows ? 154 : 260, y = hudHas(.street) || w.isNote ? 88.0 : 106, wide = hasRows ? 152.0 : 240
        if isBoth {
            if isFirst { limit(w, SIMD2(84, 106), 112) } else { bare(w, Box(24, 34, 126, 144)) }
        }
        if hudHas(.speed), isFirst || !isBoth { bare(w, Box(x - wide / 2, y - (isBoth ? 46 : 52), wide, isBoth ? 92 : 104)) }
        if hudHas(.limit), !isFirst || !isBoth { limit(w, SIMD2(x, y), isBoth ? 88 : 104) }
        line(w, Box(x - wide / 2, 144, wide, 44), most: 23)
        let step = count > 2 ? 62.0 : 78
        rows(w, (0..<count).map { SIMD2(386, 106 + (Double($0) - Double(count - 1) / 2) * step) })
        if !w.clock.isEmpty { put(.clock, [(.clock, Box(x - 40, 8, 80, 26, font: 21))]) }
    }
    /// A speed without a disc behind it: the number, and its unit below.
    private mutating func bare(_ w: BandWords, _ box: Box) {
        guard let kph = w.kph else { return }
        let unit = min(max(box.height * 0.2, 17), 24), high = box.height - unit - 2
        // Between the round corners at the top there is less room for a third digit.
        let end = Self.glass.x / 2, deep = tilt == 0 ? max(end - box.y - high * 0.1, 0) : 0, room = 2 * (end * end - deep * deep).squareRoot()
        put(.speed, [(.speed, Box(box.x, box.y, box.width, high, font: fit("\(kph)", .speed, min(box.width, room) - 8, high * 1.16, 30))),
                     (.unit, Box(box.x + box.width / 2 - 50, box.y + high + 2, 100, unit, font: unit * 0.86))])
    }
    /// Signs with their distances, in one column. `at`: the middle of every row there may be.
    private mutating func rows(_ w: BandWords, _ at: [SIMD2<Double>]) {
        guard let first = at.first else { return }
        let high = Self.sign
        // Pages that cannot draw signs get words.
        pill(w, Box(first.x - 95, first.y - 15, 190, 30))
        // Hundreds of metres, whichever they are.
        let font = high * 0.51, wide = high + 14 + (["400 m", "650 m", "950 m"].map(Letters.width).max() ?? 0) * font
        let places = at.map { Box($0.x - wide / 2, $0.y - high / 2, wide, high) }
        let pieces = zip(zip(w.signs, places), Piece.rows).flatMap { row, piece -> [(Piece, Box)] in
            let (sign, box) = row
            return [(piece.sign, Box(box.x, box.y, high, high)),
                    (piece.distance, Box(box.x + high + 8, box.y, Letters.width(sign.distance) * font + 6, high, font: font))]
        }
        if !pieces.isEmpty { put(.ahead, pieces, within: Self.around(places)) }
    }

    // MARK: Pieces that look the same everywhere

    private mutating func line(_ w: BandWords, _ box: Box, most: Double = 29) {
        guard !w.street.isEmpty else { return }
        var box = box
        let scale = self.scale(.street), width = min(box.width * scale, size.x - 8) / scale - 2, isTall = box.height > 40
        let tall = most, most = min(box.height * 0.78, most), least = min(22, most - 3)
        if let size = Self.fit(w.street, width, isTall ? tall : most, w.isNote || w.isStill ? 15 : least) { box.font = size } else if look.scroll, !w.isNote {
            box.font = min(most, 27)
            runs = true
        } else {
            // Vietnamese letters carry up to two marks: a lower line would cut them off.
            box.font = min(20.5, box.height / 2 / 1.1)
            isDouble = true
        }
        put(.street, [(.street, box)])
    }
    private mutating func limit(_ w: BandWords, _ at: SIMD2<Double>, _ size: Double) {
        guard let limit = w.limit else { return }
        put(.limit, [(.ring, Self.round(at, size, border: (size * 0.117).rounded())),
                     (.limit, Box(at.x - size / 2, at.y - size / 2, size, size, font: size * (limit > 99 ? 0.33 : 0.4)))])
    }
    private mutating func speed(_ w: BandWords, _ at: SIMD2<Double>, _ size: Double) {
        let x = at.x - size / 2, y = at.y - size / 2
        put(.speed, [(.disc, Self.round(at, size)),
                     (.speed, Box(x, y + size * 0.13, size, size * 0.5, font: size * (w.kph ?? 0 > 99 ? 0.4 : 0.45))),
                     (.unit, Box(x, y + size * 0.57, size, size * 0.27, font: size * 0.22))])
    }
    private static func round(_ at: SIMD2<Double>, _ size: Double, border: Double = 0) -> Box {
        Box(at.x - size / 2, at.y - size / 2, size, size, radius: size / 2, border: border)
    }
    /// The next camera, large enough to be seen without looking for it: its picture and how far it is, and the limit it watches over when
    /// that is known and there is room. `old`: where pages that cannot draw pictures have their pill.
    private mutating func camera(_ w: BandWords, _ box: Box, old: Box) {
        guard let next = w.signs.first else { return pill(w, old) }
        let high = box.height, icon = high - 14, sign = high - 14, gap = 5.0
        // The same room for "90 m" and "950 m": nothing moves on the way to the camera.
        let wide = max(Letters.width(next.distance), Letters.width("950 m"))
        let hasLimit = w.cameraLimit > 0 && box.width > 160
        let room = box.width - 14 - icon - gap - (hasLimit ? sign + gap : 0), font = min((high * 0.62).rounded(.down), (room / max(wide, 0.1)).rounded(.down))
        let all = icon + gap + wide * font + (hasLimit ? gap + sign : 0), y = box.y + high / 2
        var x = box.x + (box.width - all) / 2
        var pieces: [(Piece, Box)] = [(.pill, Box(box.x, box.y, box.width, high, radius: high / 2, border: 3)), (.p1, Box(x, y - icon / 2, icon, icon))]
        x += icon + gap
        // Two pixels of air on either side: a box as narrow as its letters loses the last one.
        pieces.append((.d1, Box(x - 2, box.y, wide * font + 4, high, font: font)))
        x += wide * font + gap
        if hasLimit {
            pieces.append((.sign, Self.round(SIMD2(x + sign / 2, y), sign, border: 4)))
            pieces.append((.number, Box(x, y - sign / 2, sign, sign, font: sign * (w.cameraLimit > 99 ? 0.36 : 0.46))))
        }
        put(.camera, pieces)
    }
    private mutating func pill(_ w: BandWords, _ box: Box) {
        guard !w.camera.isEmpty else { return }
        let font = box.height * 0.62, high = box.height, sign = high - 6
        var pieces: [(Piece, Box)] = [(.pill, Box(box.x, box.y, box.width, high, radius: high / 2, border: 2))]
        let wide = Letters.width(w.camera) * font
        if w.cameraLimit > 0 {
            let x = box.x + (box.width - sign - 7 - wide) / 2
            pieces.append((.sign, Self.round(SIMD2(x + sign / 2, box.y + high / 2), sign, border: 3)))
            pieces.append((.number, Box(x, box.y + 3, sign, sign, font: sign * (w.cameraLimit > 99 ? 0.36 : 0.46))))
            pieces.append((.camera, Box(x + sign + 7, box.y, wide + 6, high, font: font)))
        } else { pieces.append((.camera, Box(box.x, box.y, box.width, high, font: font))) }
        put(.camera, pieces)
    }
    /// The turn after the next one.
    private mutating func then(_ w: BandWords, _ box: Box, withGap: Bool) {
        let icon = box.height - 8
        guard withGap else {
            return put(.then, [(.chip, Box(box.x, box.y, box.width, box.height, radius: box.height / 2)),
                               (.then, Box(box.x + (box.width - icon) / 2, box.y + 4, icon, icon))])
        }
        let font = 20.0, wide = Letters.width(w.gap) * font + 4, x = box.x + (box.width - icon - 6 - wide) / 2
        put(.then, [(.then, Box(x, box.y + 4, icon, icon)), (.gap, Box(x + icon + 6, box.y, wide, box.height, font: font))])
    }

    /// Of a warning: over the speed on the map, and never over the turn.
    private var card: Box {
        switch (face, tilt == 0) {
        case (.map, true): return Box(8, 42, 196, 134, radius: 30)
        case (.map, false): return Box(204, 6, 226, 116, radius: 28)
        case (.text, true): return Box(8, 336, 196, 134, radius: 30)
        case (.text, false): return Box(156, 88, 240, 116, radius: 28)
        case (.hud, true): return Box(8, 262, 196, 134, radius: 30)
        case (.hud, false): return Box(290, 48, 206, 116, radius: 28)
        }
    }

    // MARK: The rider's own sizes and places

    private func scale(_ part: Part) -> Double { Double(look.tune(part, on: face).size) / 100 }
    private func fit(_ text: String, _ part: Part, _ width: Double, _ most: Double, _ least: Double) -> Double {
        let scale = scale(part)
        return Self.fit(text, min(width * scale, size.x - 8) / scale, most, least) ?? least
    }
    /// The largest letters between `most` and `least` that let a text into `width`; nil when it does not fit at all.
    private static func fit(_ text: String, _ width: Double, _ most: Double, _ least: Double) -> Double? {
        let wide = Letters.width(text)
        guard wide > 0 else { return most }
        // The Band has whole sizes only: it made 16 out of 15.5, and the last word was gone.
        let size = min(most, (width / wide).rounded(.down))
        return size >= least ? size : nil
    }
    /// `within`: the room of a part of which not all may be there. It stays where it is when more of it comes.
    private mutating func put(_ part: Part, _ pieces: [(Piece, Box)], within: Box? = nil) {
        parts[part, default: []] += pieces.map(\.0)
        let tune = look.tune(part, on: face), scale = Double(tune.size) / 100
        guard tune != BandLook.Tune() else { return pieces.forEach { boxes[$0.0] = $0.1 } }
        let all = within ?? Self.around(pieces.map(\.1)), middle = SIMD2(all.x + all.width / 2, all.y + all.height / 2)
        let to = inSight(part, all, tune)
        moved[part] = to - middle
        for (piece, box) in pieces {
            var b = box
            b.width *= scale; b.height *= scale; b.font *= scale; b.radius *= scale; b.border *= scale
            b.x = to.x + (box.x - middle.x) * scale
            b.y = to.y + (box.y - middle.y) * scale
            if b.width > size.x { b.x = 0; b.width = size.x }
            boxes[piece] = b
        }
    }
    /// The middle of a piece that has been moved and resized. Whatever the finger does, it stays in sight: this is the nearest
    /// place where no more of it is cut off than in its usual one. The ends of the glass are half circles.
    private func inSight(_ part: Part, _ box: Box, _ tune: BandLook.Tune) -> SIMD2<Double> {
        // x along the glass, y across it from its middle line. Sizes go from the middle of the piece to its edges.
        let isTall = tilt == 0, end = Self.glass.x / 2, long = Self.glass.y, line = SIMD2(0, end), scale = Double(tune.size) / 100
        func laid(_ x: Double, _ y: Double) -> SIMD2<Double> { isTall ? SIMD2(y, x) : SIMD2(x, y) }
        let usual = laid(box.x + box.width / 2, box.y + box.height / 2) - line, to = usual + laid(Double(tune.x), Double(tune.y))
        let plain = laid(box.width, box.height) / 2, half = laid(min(box.width * scale, size.x), min(box.height * scale, size.y)) / 2
        let isDisc = [.limit, .speed].contains(part) && box.width == box.height
        /// How far it is into a round end: with its corners, or with the middle of a disc.
        func deep(_ x: Double, _ half: SIMD2<Double>) -> Double {
            let corner = isDisc ? 0 : half.x
            return max(end - x + corner, x + corner - (long - end), 0)
        }
        /// From the middle of that end to the outermost point of the piece.
        func reach(_ x: Double, _ y: Double, _ half: SIMD2<Double>) -> Double {
            isDisc ? hypot(deep(x, half), y) + half.y : hypot(deep(x, half), y + half.y)
        }
        // The clock on the map is a tab that hangs from the edge. Everything else keeps to the inside.
        let side = max(end - half.y, abs(usual.y) + plain.y > end ? abs(usual.y) : 0)
        // Lines are shorter than their boxes: one that only grows stays in its place.
        let isLine = [.distance, .action, .street, .trip, .clock].contains(part)
        let most = max(end, reach(usual.x, min(abs(usual.y), side), isLine ? half : plain)) + 0.01
        /// How far from the middle line it may be there; negative where it cannot be at all.
        func room(_ x: Double) -> Double {
            let far = isDisc ? most - half.y : most, left = far * far - deep(x, half) * deep(x, half)
            return left < 0 ? -1 : min(left.squareRoot() - (isDisc ? 0 : half.y), side)
        }
        var x = min(max(to.x, min(half.x, usual.x)), max(long - half.x, usual.x)), best = usual, far = Double.infinity
        let step = x < long / 2 ? 1.0 : -1
        while abs(x - to.x) < far, (long / 2 - x) * step >= 0 {
            let room = room(x), y = min(max(to.y, -room), room), way = hypot(x - to.x, y - to.y)
            if room >= 0, way < far { (best, far) = (SIMD2(x, y), way) }
            x += step
        }
        return laid(best.x, best.y) + laid(line.x, line.y)
    }
    static func around(_ boxes: [Box]) -> Box {
        let x = boxes.map(\.x).min() ?? 0, y = boxes.map(\.y).min() ?? 0
        return Box(x, y, (boxes.map { $0.x + $0.width }.max() ?? 0) - x, (boxes.map { $0.y + $0.height }.max() ?? 0) - y)
    }

    // MARK: On the glass itself

    /// A box in the glass's own pixels, and the degrees by which it is turned around its top left corner.
    public func onGlass(_ box: Box, turns: Bool) -> (box: Box, angle: Int) {
        guard tilt != 0 else { return (box, 0) }
        var b = box
        if turns {
            (b.x, b.y) = tilt > 0 ? (Self.glass.x - box.y, box.x) : (box.y, Self.glass.y - box.x)
            return (b, tilt)
        }
        (b.x, b.y) = tilt > 0 ? (Self.glass.x - box.y - box.height, box.x) : (box.y, Self.glass.y - box.x - box.width)
        (b.width, b.height) = (box.height, box.width)
        return (b, 0)
    }
    public func onGlass(_ piece: Piece) -> (box: Box, angle: Int)? { boxes[piece].map { onGlass($0, turns: piece.turns) } }
    /// The place of a part on the glass.
    public func area(of part: Part) -> Box? {
        guard let pieces = parts[part], !pieces.isEmpty else { return nil }
        return onGlass(Self.around(pieces.compactMap { boxes[$0] }), turns: false).box
    }
    /// The part under a finger, which is broader than most of them. The place is meant as the reader sees the glass.
    public func part(at spot: SIMD2<Double>, reach: Double = 10) -> Part? {
        Part.allCases.compactMap { part -> (part: Part, far: Double)? in
            guard let pieces = parts[part], !pieces.isEmpty else { return nil }
            let box = Self.around(pieces.compactMap { boxes[$0] })
            let d = spot - SIMD2(box.x + box.width / 2, box.y + box.height / 2)
            guard abs(d.x) <= box.width / 2 + reach, abs(d.y) <= box.height / 2 + reach else { return nil }
            return (part, (d * d).sum())
        }.min { $0.far < $1.far }?.part
    }
    /// The part of the bar that is behind the rider.
    public func fill(_ done: Int) -> Box? {
        guard var box = boxes[.track] else { return nil }
        box.width *= Double(min(max(done, 0), 100)) / 100
        return onGlass(box, turns: false).box
    }

    /// For the page: left, top, width, height, letters, corners, edge and angle, as far as they are not zero.
    var fields: [String: WireValue] {
        var out: [String: WireValue] = [:]
        for piece in boxes.keys { if let (box, angle) = onGlass(piece) { out[piece.rawValue] = Self.numbers(box, angle) } }
        let (card, angle) = onGlass(card, turns: true)
        out[Piece.flash.rawValue] = Self.numbers(card, angle)
        if let window {
            out["win"] = .list([window.origin.x, window.origin.y, window.size.x, window.size.y].map(Self.whole))
            out["at"] = .list([window.rider.x, window.rider.y].map(Self.whole))
        }
        if tilt != 0 { out["tilt"] = .int(tilt) }
        if isDouble { out["two"] = 1 }
        return out
    }
    private static func whole(_ d: Double) -> WireValue { .int(Int(d.rounded())) }
    static func numbers(_ b: Box, _ angle: Int = 0) -> WireValue {
        var all = [b.x, b.y, b.width, b.height, b.font, b.radius, b.border, Double(angle)].map { Int($0.rounded()) }
        while all.count > 4, all.last == 0 { all.removeLast() }
        return .list(all.map { .int($0) })
    }
}

extension BandWords {
    /// For the page, with the places of everything.
    func fields(_ layout: BandLayout) -> [String: WireValue] {
        var all = common(layout)
        if layout.isHud { all["hud"] = 1 }
        for (sign, piece) in zip(signs, BandLayout.Piece.rows) {
            all[piece.sign.rawValue] = .text(sign.picture)
            all[piece.distance.rawValue] = .text(sign.distance)
        }
        return all
    }
    private func common(_ layout: BandLayout) -> [String: WireValue] {
        ["turn": .text(turn), "dist": .text(distance), "act": .text(action), "street": .text(street), "then": .text(then), "gap": .text(gap),
         "clock": .text(clock), "trip": .text(trip), "cam": .text(camera), "sign": .int(cameraLimit), "warn": .int(isNote ? 1 : 0),
         "kph": .int(kph ?? -1), "limit": .int(limit ?? 0), "over": .int(over ? 1 : 0),
         "run": .int(layout.runs ? 1 : 0),
         "fill": done.flatMap(layout.fill).map { BandLayout.numbers($0) } ?? .list([]), "box": .table(layout.fields)]
    }
}
