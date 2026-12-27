import BandLink
import BandMap
import Foundation
import NavCore

// MapPreview <tiles folder> <route.json> <out folder> [from metres] [to metres] [speed m/s] [link bytes/s] [options as JSON]
//
// Rides along the route and does what the phone does: plans, draws and sends the map. Writes
// - NN.png and frames.json: the pictures the Band would hold and what it shows each second,
// - script.js: the messages, for the demo build of the Band's app (scripts/band-demo.sh).
//
// MapPreview ride <tiles folder> <route.json> <fixes.json> <options as JSON> [link bytes/s] [seconds to store a picture]
//
// Goes along a recorded ride and prints what the Band has to take in: Replay.swift.
//
// MapPreview styles <out folder>
//
// Writes the iPhone's map styles as the app uses them, with everything switched on.
//
// MapPreview roam <options as JSON> <street> [metres to a camera]
//
// Prints what the page is told on a ride without a route: with the map, and without.
//
// MapPreview hud <options as JSON> <street> [version of the page]
//
// The same for the face with the signs ahead.
let arguments = CommandLine.arguments
if arguments.count == 3, arguments[1] == "styles" {
    for style in MapStyle.allCases {
        guard let json = style.bundled else { fatalError("no \(style.rawValue)") }
        let to = URL(fileURLWithPath: arguments[2]).appendingPathComponent(style.rawValue + ".json")
        try Data(style.adapted(json, buildings: true, terrain: true).utf8).write(to: to)
    }
    exit(0)
}
if arguments.count >= 6, arguments[1] == "ride" {
    try replay(Array(arguments[2...]))
    exit(0)
}
if arguments.count >= 4, arguments[1] == "roam" {
    let look = try JSONDecoder().decode(BandLook.self, from: Data(arguments[2].utf8))
    var face = BandFace()
    face.road = arguments[3]
    face.kph = 34
    face.limit = 50
    if arguments.count > 4 { (face.camera, face.cameraLimit) = (Double(arguments[4]), 60) }
    for side in [BandLook.Face.map, .text] {
        var wire = RideWire(metadata: true)
        if let message = wire.update(face.fields(look, on: side)) { print(String(decoding: message, as: UTF8.self)) }
    }
    exit(0)
}
if arguments.count >= 4, arguments[1] == "hud" {
    let look = try JSONDecoder().decode(BandLook.self, from: Data(arguments[2].utf8))
    var face = BandFace(), wire = RideWire()
    face.road = arguments[3]
    face.kph = 52
    face.limit = 60
    face.ahead = BandFace.sampleAhead
    if let message = wire.update(face.fields(look, on: .hud, pictures: arguments.count < 5 || arguments[4] != "5")) { print(String(decoding: message, as: UTF8.self)) }
    exit(0)
}
let folder = URL(fileURLWithPath: arguments[1]), out = URL(fileURLWithPath: arguments[3])
func number(_ i: Int, _ fallback: Double) -> Double { arguments.count > i ? Double(arguments[i]) ?? fallback : fallback }
let route = try Route.parse(Data(contentsOf: URL(fileURLWithPath: arguments[2])))[0]
/// `NORTH_UP=1`: no pictures that are turned already, for comparison.
let isTurned = ProcessInfo.processInfo.environment["NORTH_UP"] == nil
let mapRoute = MapRoute(route, isTurned: isTurned)
let from = number(4, 0), to = min(number(5, route.length), route.length), speed = number(6, 9)
/// Bytes a second that the link is taken to carry.
let link = number(7, 15000)

var tiles: [VectorTile.Place: VectorTile] = [:], missing: Set<VectorTile.Place> = []
let look = arguments.count > 8 ? try JSONDecoder().decode(BandLook.self, from: Data(arguments[8].utf8)) : BandLook()
let painter = MapPainter(look)
let window = BandLayout.window(look, isRoute: true)
var planner = MapPlanner(look, window: window), feed = MapFeed(), guide = Guide(route), wire = RideWire(metadata: true)
var have: [String] = [], hung: Set<String> = []
var script: [[Any]] = [], frames: [[String: Any]] = []
var painted = 0, bytes = 0, budget = 0.0, switches = 0, late = 0
var painting = 0.0
/// Places and pictures that were on the glass at some time, against all that were sent.
var places: Set<MapCell> = [], wanted: Set<String> = []
/// Seconds with pictures that need no turning, and how many were on the glass, second by second.
var straight = 0, under = 0
/// The longest time it took to find out the names of the pictures of one plan.
var naming = 0.0
let start = Date(timeIntervalSince1970: 1_800_000_000)
feed.tilt = window.tilt
/// `SKETCHES=0`: no coarse pictures first, for comparison.
feed.sketches = painter.sketches && ProcessInfo.processInfo.environment["SKETCHES"] != "0"
/// `DRAW=600`: a Band that needs so many milliseconds to draw the map.
feed.draw = Int(ProcessInfo.processInfo.environment["DRAW"] ?? "") ?? 0
/// `TO="391/31 Trần Hưng Đạo" HOUSES=App/Resources/numbers.bin`: the ride ends at that house, with the numbers beside the road before.
let door = ProcessInfo.processInfo.environment["TO"].flatMap { HouseAddress($0) }
let houses = try ProcessInfo.processInfo.environment["HOUSES"].flatMap { HouseNumbers(try Data(contentsOf: URL(fileURLWithPath: $0))) }
var said: String?
/// Seconds in which a place under the glass had no picture yet, or an old one.
var behind = 0

func note(_ at: Double, _ message: Bytes) {
    if let m = try? JSONSerialization.jsonObject(with: Data(message)) { script.append([Int(at * 1000), m]) }
}
func plain(_ v: WireValue) -> Any {
    switch v {
    case .text(let s): return s
    case .int(let i): return i
    case .list(let l): return l.map(plain)
    case .table(let t): return t.mapValues(plain)
    }
}

note(0, wire.message(.helloAck))
note(0, wire.message(.settings, look.fields))
note(0, wire.message(.started, ["to": "Chợ Bến Thành"]))
var second = 0.0, meters = from
while meters <= to {
    let now = start + second
    let coord = route.position(at: meters).0
    let ahead = Geo.bearing(route.position(at: max(meters - 5, 0)).0, route.position(at: min(meters + 5, route.length)).0)
    let (state, _) = guide.update(Fix(coord: coord, accuracy: 5, speed: speed, course: ahead, time: now))
    guard case .onRoute(let p) = state else { print("state", state); break }
    let rider = MapRider(coord: p.coord, heading: ahead, speed: speed, along: p.along, toNext: p.toNext)
    let plan = planner.plan(rider, route: mapRoute)
    for place in Set((plan.now + plan.soon).flatMap(\.tiles)) where tiles[place] == nil && !missing.contains(place) {
        if let data = try? Data(contentsOf: folder.appendingPathComponent("\(place.zoom)-\(place.x)-\(place.y).pbf")) {
            tiles[place] = VectorTile(Bytes(data))
        } else {
            // The app, too, goes on without a tile that it cannot get.
            missing.insert(place)
            print("missing", place.zoom, place.x, place.y)
        }
    }
    let asked = DispatchTime.now().uptimeNanoseconds
    feed.update(plan) { painter.name($0, tiles: tiles, route: mapRoute) }
    naming = max(naming, Double(DispatchTime.now().uptimeNanoseconds - asked) / 1e6)
    for cell in plan.now {
        places.insert(MapCell(frame: cell.frame, column: cell.column, row: cell.row))
        wanted.insert(painter.name(cell, tiles: tiles, route: mapRoute))
    }
    // What came in the last second has been written to file and reported by now.
    feed.receipt(have)
    // The link carries a second's worth of pictures.
    budget = min(budget + link, link)
    while budget > 0 {
        while let (cell, name) = feed.missing() {
            let began = DispatchTime.now().uptimeNanoseconds
            guard let png = painter.paint(cell, tiles: tiles, route: mapRoute, isSketch: MapFeed.isSketch(name)) else { print("cannot pack", cell); exit(1) }
            painting += Double(DispatchTime.now().uptimeNanoseconds - began) / 1e6
            painted += 1
            bytes += png.count
            try Data(png).write(to: out.appendingPathComponent("\(name).png"))
            feed.drawn(name, png)
        }
        guard let piece = feed.next(now) else { break }
        let message = wire.message(.map, piece, envelope: false)
        budget -= Double(message.count)
        note(second, message)
        if case .text(let id)? = piece["id"], piece["i"] == .int((plain(piece["n"]!) as! Int) - 1) {
            have.append(id)
            // As watch/src/common/map.js does it: the oldest goes, but never one that is on the glass.
            if have.count > 36, let i = have.firstIndex(where: { !hung.contains($0) }) { have.remove(at: i) }
        }
    }
    var shown: [String: WireValue]?
    if look.map, let set = feed.show(rider, route: mapRoute, now: now) {
        note(second, wire.message(.map, set, envelope: true))
        if case .table(let pos)? = set["pos"] { shown = set.merging(pos) { $1 } }
        if case .list(let cells)? = set["cells"] {
            hung = Set(cells.compactMap { if case .list(let cell) = $0, case .text(let id) = cell[0] { return id } else { return nil } })
        }
        switches += 1
    }
    if let pos = feed.pos(rider, route: mapRoute) { note(second, wire.message(.map, pos, envelope: true)); shown = pos.merging(shown ?? [:]) { $1 } }
    if !feed.isShowing { late += 1 }
    if feed.isStraight { straight += 1 }
    under += plan.now.count
    if feed.isShowing, plan.now.map({ painter.name($0, tiles: tiles, route: mapRoute) }).contains(where: { !hung.contains($0) && !hung.contains(MapFeed.sketch($0)) }) { behind += 1 }
    var face = BandFace()
    face.progress = p
    face.kph = Int(speed * 3.6)
    face.limit = 50
    face.length = route.length
    // Two cameras on the way. Nobody knows the limit at the second one.
    let way = meters - from
    if (100..<250).contains(way) { (face.camera, face.cameraLimit) = (250 - way, 40) } else if (250...450).contains(way) { face.camera = 450 - way }
    if let door, let end = route.points.last, p.left < 400 {
        face.beside = houses?.passing(p.coord, heading: p.heading, to: door, at: end, ahead: route.rest(from: p.along))?.text(for: door, isShort: true)
        face.door = door.brief
        if face.beside != said { print(Int(p.left), "m:", face.beside ?? "-") }
        said = face.beside
    }
    if let update = wire.update(face.fields(look, on: feed.isShowing ? .map : .text, now: now)) { note(second, update) }
    var frame = shown.map { plain(.table($0)) as! [String: Any] } ?? [:]
    frame["zoom"] = plan.frame.zoom
    frame["up"] = plan.frame.up
    frame["meters"] = meters
    frame["cells"] = frame["cells"] ?? NSNull()
    frames.append(frame)
    second += 1
    meters += speed
}
print("\(Int(second)) s, \(painted) pictures, \(bytes / 1024) KB, \(bytes / max(painted, 1)) bytes each, \(painting / Double(max(painted, 1))) ms each, \(switches) sets, \(late) s without a map, \(behind) s with an old picture, \(Int(100 * Double(straight) / second)) % of the time straight, \(under * 10 / max(frames.count, 1)) tenths of a picture under the glass, the glass needed \(wanted.count) pictures of \(places.count) places, at most \(naming) ms for the names")
try JSONSerialization.data(withJSONObject: frames, options: .sortedKeys).write(to: out.appendingPathComponent("frames.json"))
if let door { note(second, wire.message(.arrived, ["text": .text((door.brief ?? door.way).replacingOccurrences(of: " · ", with: "\n"))], envelope: true)) }
let lines = try script.map { String(decoding: try JSONSerialization.data(withJSONObject: $0, options: [.sortedKeys, .withoutEscapingSlashes]), as: UTF8.self) }
try ("export const script = [\n" + lines.joined(separator: ",\n") + "\n]\n").write(to: out.appendingPathComponent("script.js"), atomically: true, encoding: .utf8)
