import BandLink
import BandMap
import Foundation
import NavCore

/// MapPreview ride <tiles folder> <route.json> <fixes.json> <options as JSON> [link bytes/s] [seconds to store a picture]
///
/// Goes along a ride that was really ridden, one [seconds, latitude, longitude, metres per second, course] for each fix,
/// and prints for every ten seconds what the Band has to take in. The link and the Band are only as quick as told.
func replay(_ a: [String]) throws {
    let folder = URL(fileURLWithPath: a[0]), route = try Route.parse(Data(contentsOf: URL(fileURLWithPath: a[1])))[0], mapRoute = MapRoute(route, isTurned: ProcessInfo.processInfo.environment["NORTH_UP"] == nil)
    let fixes = try JSONDecoder().decode([[Double]].self, from: Data(contentsOf: URL(fileURLWithPath: a[2])))
    let look = try JSONDecoder().decode(BandLook.self, from: Data(a[3].utf8))
    let link = a.count > 4 ? Double(a[4])! : 7000, storing = a.count > 5 ? Double(a[5])! : 0.3
    let painter = MapPainter(look), window = BandLayout.window(look, isRoute: true)
    var planner = MapPlanner(look, window: window), feed = MapFeed(), guide = Guide(route)
    var tiles: [VectorTile.Place: VectorTile] = [:], missing: Set<VectorTile.Place> = []
    /// Pictures on file, those on the glass, and those that are still being written.
    var have: [String] = [], hung: Set<String> = [], writing: [(id: String, done: Double)] = []
    feed.sketches = painter.sketches && ProcessInfo.processInfo.environment["SKETCHES"] != "0"
    var budget = 0.0, zoom = 0, sums = (bytes: 0, pictures: 0, zooms: 0, bare: 0, speed: 0.0, count: 0), straight = 0, total = (bytes: 0, pictures: 0, zooms: 0, bare: 0, most: 0)
    let start = Date(timeIntervalSince1970: 1_800_000_000)
    print("  until   km/h      KB  pictures  zoom changes  seconds with a gap in the map")
    for (i, f) in fixes.enumerated() {
        let t = f[0], now = start + t, coord = Coord(f[1], f[2])
        let (state, _) = guide.update(Fix(coord: coord, accuracy: 5, speed: f[3], course: f[4] >= 0 ? f[4] : nil, time: now))
        var rider = MapRider(coord: coord, heading: max(f[4], 0), speed: f[3])
        if case .onRoute(let p) = state { rider = MapRider(coord: p.coord, heading: max(f[4], 0), speed: f[3], along: p.along, toNext: p.toNext) }
        let plan = planner.plan(rider, route: mapRoute)
        for place in Set((plan.now + plan.soon).flatMap(\.tiles)) where tiles[place] == nil && !missing.contains(place) {
            if let data = try? Data(contentsOf: folder.appendingPathComponent("\(place.zoom)-\(place.x)-\(place.y).pbf")) { tiles[place] = VectorTile(Bytes(data)) } else { missing.insert(place) }
        }
        feed.update(plan) { painter.name($0, tiles: tiles, route: mapRoute) }
        while let (cell, name) = feed.missing() {
            guard let png = painter.paint(cell, tiles: tiles, route: mapRoute, isSketch: MapFeed.isSketch(name)) else { break }
            feed.drawn(name, png)
        }
        // The page reports every picture as soon as it is stored; the app looks at the link four times a second.
        for part in stride(from: t, to: i + 1 < fixes.count ? fixes[i + 1][0] : t + 1, by: 0.25) {
            for done in writing where done.done <= part {
                have.append(done.id)
                if have.count > 36, let i = have.firstIndex(where: { !hung.contains($0) }) { have.remove(at: i) }
            }
            writing.removeAll { $0.done <= part }
            feed.receipt(have)
            if let set = feed.show(rider, route: mapRoute, now: start + part), case .list(let cells)? = set["cells"] {
                hung = Set(cells.compactMap { if case .list(let c) = $0, case .text(let id) = c[0] { return id } else { return nil } })
            }
            budget = min(budget + link / 4, link / 4)
            while budget > 0, let piece = feed.next(start + part), case .text(let id)? = piece["id"], case .int(let n)? = piece["i"], case .int(let of)? = piece["n"],
                  case .text(let d)? = piece["d"] {
                let bytes = d.utf16.count * 2
                budget -= Double(bytes)
                sums.bytes += bytes
                guard n == of - 1 else { continue }
                sums.pictures += 1
                writing.append((id, max(writing.last?.done ?? part, part) + storing))
            }
        }
        _ = feed.pos(rider, route: mapRoute)
        if feed.isStraight { straight += 1 }
        if plan.frame.zoom != zoom { if zoom != 0 { sums.zooms += 1 }; zoom = plan.frame.zoom }
        // `hung` covers the glass only when every picture under it is there.
        if !plan.now.map({ painter.name($0, tiles: tiles, route: mapRoute) }).allSatisfy({ have.contains($0) || have.contains(MapFeed.sketch($0)) }) { sums.bare += 1 }
        sums.speed += f[3] * 3.6
        sums.count += 1
        if i == fixes.count - 1 || Int(fixes[i + 1][0] / 10) != Int(t / 10) {
            print(String(format: "%5.0f s  %5.0f  %6.1f  %8d  %12d  %8d", t, sums.speed / Double(sums.count), Double(sums.bytes) / 1024, sums.pictures, sums.zooms, sums.bare))
            total = (total.bytes + sums.bytes, total.pictures + sums.pictures, total.zooms + sums.zooms, total.bare + sums.bare, max(total.most, sums.bytes))
            sums = (0, 0, 0, 0, 0, 0)
        }
    }
    print(String(format: "together %.0f KB, %d pictures, %d zoom changes, %d s with a gap, %d s straight; most in ten seconds %.0f KB", Double(total.bytes) / 1024, total.pictures, total.zooms, total.bare, straight, Double(total.most) / 1024))
}
