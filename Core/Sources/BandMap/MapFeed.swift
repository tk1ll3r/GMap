import BandLink
import Foundation
import NavCore

/// Keeps the Band's map going: which picture to draw, what to send next, and when to switch over.
///
/// The page on the Band keeps files, hangs them up where it is told and turns them the way the ride goes.
/// It never sees a half-finished map: another zoom is shown once all of its visible pictures have arrived.
public struct MapFeed: Sendable {
    /// A page that cannot store a picture must not be sent it forever.
    static let tries = 2
    /// Seconds for the page to report a picture that was sent in full.
    static let receiptTime = 8.0
    /// Rather a map with holes than an old one for longer than this.
    static let patience = 6.0
    /// Pictures the page can hang up at once.
    static let slots = 12
    /// Pictures the page may still be storing when the next one is sent. A Band that has fallen behind must not get more and more.
    static let window = 2
    /// Seconds between two pictures that can wait: the Band moves the map in between. One that draws slowly takes as much longer
    /// to store a picture and to unpack it.
    static let pause = 1.0
    static let longestPause = 6.0
    /// The map turns when its direction changes by more than this many degrees within the next seconds.
    static let turn = 15.0
    /// The names of pictures begin with how the route runs on them, in so many letters, zeros where it does not: `MapPainter.name`.
    static let way = 4

    private struct Picture { let pieces: [[String: WireValue]]; var sent = 0; var tries = 0; var doneAt = Date.distantPast }
    private var names: [MapCell: String] = [:]
    /// All pictures of a place the page may have, the latest last.
    private var versions: [MapCell: [String]] = [:]
    private var pictures: [String: Picture] = [:]
    /// Sent in full, and when. The page has not reported them yet.
    private var underway: [String: Date] = [:]
    /// When the last piece of a picture that could wait was sent.
    private var spareAt = Date.distantPast
    /// The pictures the page has, by its own account.
    private var have: Set<String> = []
    private var plan: MapPlan?
    private var frame: MapFrame?
    /// The route on the shown map.
    private var led: UUID?
    /// Goes up with every frame, so that the page and the phone know which one they are talking about.
    private var number = 0
    private var origin = SIMD2<Int>(0, 0)
    /// What the page was last told to show.
    private var shown: [Tile] = []
    private struct Tile: Hashable { let cell: MapCell; let name: String }
    private var told: [String: WireValue] = [:]
    private var waitingSince: Date?
    /// The direction that points up the glass.
    private var angle = 0.0
    /// How pictures are packed; not every page and perhaps not every Band takes the quicker way.
    private var isWide = true
    /// See `MapWindow.tilt`.
    public var tilt = 0
    /// Milliseconds the Band needs to draw the map once, by its own account.
    public var draw = 0
    /// A square of the glass without a map, or with a route that nobody follows any more, gets a sketch first:
    /// a coarse picture that is there in a quarter of the time.
    public var sketches = false
    public static func sketch(_ name: String) -> String { name + "-" }
    public static func isSketch(_ name: String) -> Bool { name.hasSuffix("-") }

    public init() {}

    /// The page shows something else for a while. It keeps its pictures.
    public mutating func hide() {
        frame = nil
        led = nil
        shown = []
        told = [:]
        waitingSince = nil
    }

    /// True once the page shows a map.
    public var isShowing: Bool { frame != nil }
    /// Ten times the zoom of the shown map.
    public var zoom: Int? { frame?.zoom }
    /// The Band hangs the pictures up as they are, without turning them.
    public var isStraight: Bool { told["a"] == .int(0) }

    /// The page has just opened; it still has these pictures. `wide`: it can read `Parcel.wide`.
    public mutating func restart(have: [String], wide: Bool = true) {
        self.have = Set(have)
        pack(wide: wide)
        frame = nil
        led = nil
        shown = []
        told = [:]
        waitingSince = nil
        underway = [:]
        for name in pictures.keys { pictures[name]?.sent = 0; pictures[name]?.tries = 0 }
    }
    public mutating func receipt(_ have: [String], plain: Bool = false) {
        self.have = Set(have)
        underway = underway.filter { !self.have.contains($0.key) }
        if plain { pack(wide: false) }
    }
    private mutating func pack(wide: Bool) {
        guard wide != isWide else { return }
        isWide = wide
        pictures = [:]
        underway = [:]
    }

    /// `name`: what a cell is called with its present content; the same content always has the same name.
    public mutating func update(_ plan: MapPlan, name: (MapCell) -> String) {
        self.plan = plan
        names = Dictionary((plan.now + plan.soon).map { ($0, name($0)) }, uniquingKeysWith: { a, _ in a })
        for (cell, name) in names {
            let new = [Self.sketch(name), name]
            versions[cell.place] = (versions[cell.place] ?? []).filter { !new.contains($0) && have.contains($0) } + new
        }
        if versions.count > 200 { versions = versions.filter { $0.value.contains(where: have.contains) } }
        let used = Set(names.values).union((plan.now + plan.soon.prefix(plan.near)).compactMap { names[$0].map(Self.sketch) })
        pictures = pictures.filter { used.contains($0.key) }
        // Pictures of a map that is over must not keep the new ones waiting.
        underway = underway.filter { used.contains($0.key) }
    }
    /// How well a picture stands in for the one that should be there: 0 when only the street names differ, 1 for a sketch, more with another route on it.
    private func fault(_ picture: String, for name: String) -> Int {
        (picture.prefix(Self.way) == name.prefix(Self.way) ? 0 : 2) + (Self.isSketch(picture) ? 1 : 0)
    }
    /// The best picture of a square that the page has. Of two as good the one on the glass stays.
    private func best(_ cell: MapCell) -> (name: String, fault: Int)? {
        guard let name = names[cell] else { return nil }
        if have.contains(name) { return (name, 0) }
        let hung = shown.first { $0.cell.place == cell.place }?.name, there = ((versions[cell.place] ?? []) + [Self.sketch(name)]).filter(have.contains)
        return there.reversed().map { ($0, fault($0, for: name)) }.min { a, b in (a.1, a.0 == hung ? 0 : 1) < (b.1, b.0 == hung ? 0 : 1) }
    }
    private func leads(_ cell: MapCell) -> Bool { names[cell].map { $0.prefix(Self.way).contains { $0 != "0" } } ?? false }
    /// The sketches the glass needs now and within seconds, those with the route first. Not of a picture that is nearly there itself.
    private var drafts: [(cell: MapCell, name: String)] {
        guard sketches, let plan else { return [] }
        return (plan.now.filter(leads) + plan.now.filter { !leads($0) } + plan.soon.prefix(plan.near)).compactMap { cell in
            guard let name = names[cell], best(cell).map({ $0.fault > 1 }) ?? true else { return nil }
            if let picture = pictures[name], picture.sent > 0, picture.pieces.count - picture.sent < 2 { return nil }
            return (cell, Self.sketch(name))
        }
    }

    /// The next picture to draw, most urgent first. `ready`: its tiles are at hand.
    public func missing(where ready: (MapCell) -> Bool = { _ in true }) -> (cell: MapCell, name: String)? {
        guard let plan else { return nil }
        for (cell, name) in drafts + (plan.now + plan.soon).compactMap({ cell in names[cell].map { (cell, $0) } }) {
            if !have.contains(name), pictures[name] == nil, ready(cell) { return (cell, name) }
        }
        return nil
    }
    public mutating func drawn(_ name: String, _ png: Bytes) {
        pictures[name] = Picture(pieces: isWide ? Parcel.wide(png) : Parcel.base64(png))
    }

    /// The next piece of a picture; nil when the page has everything that is drawn, or is busy enough.
    public mutating func next(_ now: Date) -> [String: WireValue]? {
        guard let plan else { return nil }
        underway = underway.filter { now.timeIntervalSince($0.value) <= Self.receiptTime }
        guard underway.count < Self.window else { return nil }
        let drafts = drafts.map(\.name)
        for (place, name) in (drafts + (plan.now + plan.soon).compactMap { names[$0] }).enumerated() {
            guard !have.contains(name), var picture = pictures[name] else { continue }
            if picture.sent == picture.pieces.count {
                guard picture.tries < Self.tries, now.timeIntervalSince(picture.doneAt) > Self.receiptTime else { continue }
                picture.sent = 0
            }
            let canWait = place >= drafts.count + plan.now.count + plan.near
            if canWait, picture.sent == 0, isTurning || now.timeIntervalSince(spareAt) < min(max(Self.pause, Double(draw) / 100), Self.longestPause) { return nil }
            let i = picture.sent
            picture.sent += 1
            if canWait { spareAt = now }
            if picture.sent == picture.pieces.count {
                picture.tries += 1
                picture.doneAt = now
                underway[name] = now
            }
            pictures[name] = picture
            return picture.pieces[i].merging(["k": "tile", "id": .text(name), "i": .int(i), "n": .int(picture.pieces.count)]) { $1 }
        }
        return nil
    }

    /// Within the next seconds the Band has to turn all its pictures again and again: nothing else may come then that can wait.
    private var isTurning: Bool {
        guard case .int(let now)? = told["a"], case .list(let ahead)? = told["to"] else { return false }
        return ahead.contains { if case .list(let p) = $0, case .int(let a) = p[2] { return Geo.headingGap(Double(a), Double(now)) > Self.turn } else { return false } }
    }

    /// What the page should show from now on, or nil when only the position changes.
    public mutating func show(_ rider: MapRider, route: MapRoute?, now: Date) -> [String: WireValue]? {
        guard let plan else { return nil }
        let isNew = frame != plan.frame
        if isNew {
            // A map with another route is worse than one with holes: then this one comes as soon as its route is there.
            // Otherwise the old map is still right, and waits for the whole of the next.
            let way = route?.id == led ? [] : plan.now.filter(leads), needed = way.isEmpty ? plan.now : way
            let there = needed.filter { best($0).map { $0.fault < 2 } ?? false }.count
            if there < needed.count {
                if waitingSince == nil { waitingSince = now }
                guard now.timeIntervalSince(waitingSince ?? now) > Self.patience, there > 0 else { return nil }
            }
            frame = plan.frame
            number += 1
            origin = SIMD2(plan.now[0].column, plan.now[0].row)
            shown = []
        }
        waitingSince = nil
        led = route?.id
        // One picture for each place, the soonest needed first.
        var tiles: [Tile] = [], places: Set<MapCell> = []
        for cell in plan.now + plan.soon where cell.frame == frame && tiles.count < Self.slots && !places.contains(cell.place) {
            // Until the new one is there, an old picture serves, with last street's names. One with an old route may stay, but not come.
            guard let (name, fault) = best(cell) else { continue }
            let old = shown.first { $0.cell.place == cell.place && $0.name == name }
            guard fault < 2 || old != nil else { continue }
            tiles.append(old ?? Tile(cell: cell, name: name))
            places.insert(cell.place)
        }
        // In another order they are still the same map.
        guard Set(tiles) != Set(shown) else { return nil }
        shown = tiles
        told = position(rider, route)
        // `new`: positions do not compare with those of the last set.
        return ["k": "set", "new": .int(isNew ? 1 : 0), "f": .int(number), "pos": .table(told), "cells": .list(tiles.map { tile in
            .list([.text(tile.name), .int((tile.cell.column - origin.x) * MapCell.side), .int((tile.cell.row - origin.y) * MapCell.side)])
        })]
    }

    /// Where the rider is on the shown map, which way they face, and where the next seconds will take them. nil when that is no news.
    public mutating func pos(_ rider: MapRider, route: MapRoute?) -> [String: WireValue]? {
        guard frame != nil else { return nil }
        let p = position(rider, route)
        guard p != told else { return nil }
        told = p
        return p.merging(["k": "pos"]) { $1 }
    }
    /// Seconds ahead for which the page gets positions, so that it can glide on by itself.
    static let leads = [1.2, 2.4, 3.6]
    /// A position is this old when the page gets it.
    static let lag = 0.4
    /// Degrees between two directions of the map.
    static let step = 5.0
    private mutating func position(_ rider: MapRider, _ route: MapRoute?) -> [String: WireValue] {
        guard let frame else { return [:] }
        var angle = angle
        func place(_ seconds: Double) -> [WireValue] {
            let meters = rider.speed >= 2 ? rider.speed * (seconds + Self.lag) : 0
            var coord = rider.coord
            if let along = rider.along, let route = route?.route {
                coord = route.position(at: along + meters).0
            } else if meters > 0 { coord = Geo.move(coord, bearing: rider.heading, meters: meters) }
            // Up on the glass, which is not where the ride goes when everything lies across the wrist.
            let heading = Geo.normalize(MapPlanner.heading(rider, route, later: meters) - Double(tilt))
            // Along a straight stretch the way of the pictures themselves. Elsewhere in steps, and
            // a road that runs between two of them must not make the map waver.
            if let along = rider.along, route?.straight(at: along + meters) != nil {
                angle = heading
            } else if Geo.headingGap(heading, angle) > Self.step * 0.7 { angle = (heading / Self.step).rounded() * Self.step }
            let p = frame.point(coord) - SIMD2(Double(origin.x), Double(origin.y)) * Double(MapCell.side)
            return [.int(Int(p.x.rounded())), .int(Int(p.y.rounded())), .int(Int(Geo.normalize(angle - Double(frame.up) / 10).rounded()) % 360)]
        }
        let here = place(0)
        self.angle = angle
        var out: [String: WireValue] = ["x": here[0], "y": here[1], "a": here[2]]
        if rider.speed >= 2 { out["to"] = .list(Self.leads.map { .list(place($0)) }) }
        return out
    }
    /// Where a finger has pulled the map to, by the page's account: frame, place and the way that points up. nil when that map is gone.
    public func spot(_ look: [Int]) -> MapSpot? {
        guard look.count == 4, let frame, look[0] == number, look[1...2].allSatisfy({ abs($0) < 20_000 }) else { return nil }
        let p = SIMD2(Double(look[1] + origin.x * MapCell.side), Double(look[2] + origin.y * MapCell.side))
        return MapSpot(flat: frame.flat(p), heading: Geo.normalize(Double(look[3]) + Double(frame.up) / 10))
    }
}
