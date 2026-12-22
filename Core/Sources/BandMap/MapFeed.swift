import BandLink
import Foundation
import NavCore

/// Keeps the Band's map going: which picture to draw, what to send next, and when to switch over.
///
/// The page on the Band only keeps files and shows what it is told. It never sees a half-finished map:
/// a new frame is shown once all of its visible pictures have arrived.
public struct MapFeed: Sendable {
    /// Characters of one message; the page puts the pieces together.
    static let piece = 3200
    /// A page that cannot store a picture must not be sent it forever.
    static let tries = 2
    /// Seconds for the page to report a picture that was sent in full.
    static let receiptTime = 8.0
    /// Rather a map with holes than one that points the wrong way for longer than this.
    static let patience = 6.0

    private struct Picture { let pieces: [String]; var sent = 0; var tries = 0; var doneAt = Date.distantPast }
    private var names: [MapCell: String] = [:]
    private var pictures: [String: Picture] = [:]
    /// The pictures the page has, by its own account.
    private var have: Set<String> = []
    private var plan: MapPlan?
    private var frame: MapFrame?
    private var origin = SIMD2<Int>(0, 0)
    /// What the page was last told to show.
    private var shown: [Tile] = []
    private struct Tile: Equatable { let cell: MapCell; let name: String }
    private var told: [String: WireValue] = [:]
    private var waitingSince: Date?

    public init() {}

    /// True once the page shows a map.
    public var isShowing: Bool { frame != nil }

    /// The page has just opened; it still has these pictures.
    public mutating func restart(have: [String]) {
        self.have = Set(have)
        frame = nil
        shown = []
        told = [:]
        waitingSince = nil
        for name in pictures.keys { pictures[name]?.sent = 0; pictures[name]?.tries = 0 }
    }
    public mutating func receipt(_ have: [String]) { self.have = Set(have) }

    /// `name`: what a cell is called with its present content; the same content always has the same name.
    public mutating func update(_ plan: MapPlan, name: (MapCell) -> String) {
        self.plan = plan
        names = Dictionary((plan.now + plan.soon).map { ($0, name($0)) }, uniquingKeysWith: { a, _ in a })
        let used = Set(names.values)
        pictures = pictures.filter { used.contains($0.key) }
    }

    /// The next picture to draw, most urgent first. `ready`: its tiles are at hand.
    public func missing(where ready: (MapCell) -> Bool = { _ in true }) -> (cell: MapCell, name: String)? {
        guard let plan else { return nil }
        for cell in plan.now + plan.soon {
            if let name = names[cell], !have.contains(name), pictures[name] == nil, ready(cell) { return (cell, name) }
        }
        return nil
    }
    public mutating func drawn(_ name: String, _ png: Bytes) {
        let text = Array(Data(png).base64EncodedString().utf8)
        pictures[name] = Picture(pieces: stride(from: 0, to: text.count, by: Self.piece).map {
            String(decoding: text[$0..<min($0 + Self.piece, text.count)], as: UTF8.self)
        })
    }

    /// The next piece of a picture; nil when the page has everything that is drawn.
    public mutating func next(_ now: Date) -> [String: WireValue]? {
        guard let plan else { return nil }
        for cell in plan.now + plan.soon {
            guard let name = names[cell], !have.contains(name), var picture = pictures[name] else { continue }
            if picture.sent == picture.pieces.count {
                guard picture.tries < Self.tries, now.timeIntervalSince(picture.doneAt) > Self.receiptTime else { continue }
                picture.sent = 0
            }
            let i = picture.sent
            picture.sent += 1
            if picture.sent == picture.pieces.count { picture.tries += 1; picture.doneAt = now }
            pictures[name] = picture
            return ["k": "tile", "id": .text(name), "i": .int(i), "n": .int(picture.pieces.count), "d": .text(picture.pieces[i])]
        }
        return nil
    }

    /// What the page should show from now on, or nil when only the position changes.
    public mutating func show(_ rider: MapRider, route: MapRoute?, now: Date) -> [String: WireValue]? {
        guard let plan else { return nil }
        func held(_ cell: MapCell) -> Bool { names[cell].map(have.contains) ?? false }
        let isNew = frame != plan.frame
        if isNew {
            if !plan.now.allSatisfy(held) {
                if waitingSince == nil { waitingSince = now }
                guard now.timeIntervalSince(waitingSince ?? now) > Self.patience, plan.now.contains(where: held) else { return nil }
            }
            frame = plan.frame
            origin = SIMD2(plan.now[0].column, plan.now[0].row)
            shown = []
        }
        waitingSince = nil
        let tiles = (plan.now + plan.soon).filter { $0.frame == frame }.compactMap { cell -> Tile? in
            if held(cell), let name = names[cell] { return Tile(cell: cell, name: name) }
            // After a new route the old picture stays until the new one is there.
            return shown.first { $0.cell == cell && have.contains($0.name) }
        }
        guard tiles != shown else { return nil }
        shown = tiles
        told = position(rider, route)
        // `new`: positions do not compare with those of the last set.
        return ["k": "set", "new": .int(isNew ? 1 : 0), "pos": .table(told), "cells": .list(tiles.map { tile in
            .list([.text(tile.name), .int((tile.cell.column - origin.x) * MapCell.side), .int((tile.cell.row - origin.y) * MapCell.side)])
        })]
    }

    /// Where the rider is on the shown map, and where the next seconds will take them. nil when that is no news.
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
    private func position(_ rider: MapRider, _ route: MapRoute?) -> [String: WireValue] {
        guard let frame else { return [:] }
        func place(_ seconds: Double) -> [WireValue] {
            let meters = rider.speed >= 2 ? rider.speed * (seconds + Self.lag) : 0
            var coord = rider.coord, heading = rider.heading
            if let along = rider.along, let route = route?.route {
                coord = route.position(at: along + meters).0
                heading = MapPlanner.heading(route, along + meters)
            } else if meters > 0 { coord = Geo.move(coord, bearing: heading, meters: meters) }
            let p = frame.point(coord) - SIMD2(Double(origin.x), Double(origin.y)) * Double(MapCell.side)
            let angle = Geo.normalize(heading - Double(frame.turn) * 45 + 180) - 180
            return [.int(Int(p.x.rounded())), .int(Int(p.y.rounded())), .int(Int((angle / 5).rounded()) * 5)]
        }
        let here = place(0)
        var out: [String: WireValue] = ["x": here[0], "y": here[1], "a": here[2]]
        if rider.speed >= 2 { out["to"] = .list(Self.leads.map { .list(place($0)) }) }
        return out
    }
}
