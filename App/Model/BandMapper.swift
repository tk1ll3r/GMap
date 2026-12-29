import BandLink
import BandMap
import Foundation
import NavCore

/// Draws the Band's map while the app is in the background and hands it to the link piece by piece.
/// Everything but the drawing runs on the main queue.
final class BandMapper {
    /// `urgent` messages overtake pictures that are still waiting.
    var send: (_ payload: [String: WireValue], _ urgent: Bool) -> Void = { _, _ in }
    var hasRoom: () -> Bool = { false }
    /// The map has just come onto the glass or left it: time for the words of the other face.
    var onFace: () -> Void = {}

    /// Straight stretches of the road get pictures that are turned already.
    var isTurned = true {
        didSet {
            guard isTurned != oldValue, let route else { return }
            lay(route.route)
            replan()
        }
    }

    private let store = TileStore.shared
    private var look = BandLook()
    private var painter = MapPainter()
    private let queue = DispatchQueue(label: "vn.duongdi.map", qos: .userInitiated)
    private var planner = MapPlanner()
    private var feed = MapFeed()
    private var watch = FaceWatch()
    private var route: MapRoute?
    private var rider: MapRider?
    /// Where a finger on the Band has pulled the map to.
    private var looking: (spot: MapSpot, at: Date)?
    private var isOpen = false
    private var painting = false
    private var openedAt = Date()
    private var notedAt = Date.distantPast
    private var isPlain = false
    /// The longest wait between two moves since the last note.
    private var longest = 0

    /// Tiles in memory, and when others could not be had.
    private var tiles: [VectorTile.Place: VectorTile] = [:]
    private var loading: Set<VectorTile.Place> = []
    private var failedAt: [VectorTile.Place: Date] = [:]
    private var names: [MapCell: (tiles: Set<VectorTile.Place>, name: String)] = [:]
    private var fetching: Task<Void, Never>?
    /// Tiles are on disk up to here, in metres along the route.
    private var fetchedTo = 0.0

    var isShowing: Bool { isOpen && feed.isShowing }
    private var window: MapWindow { BandLayout.window(look, isRoute: route != nil) }

    /// `route` nil: riding without one, or it is still being looked for.
    func start(_ route: Route?) {
        stop()
        feed = MapFeed()
        feed.tilt = look.wrist.tilt
        feed.sketches = painter.sketches
        watch = FaceWatch()
        if let route { self.route(route) }
        planner = MapPlanner(look, window: window)
    }
    /// Other colours, sizes or zoom: the pictures get new names and are drawn again.
    func change(_ new: BandLook) {
        guard new != look else { return }
        let mapIsNew = new.map && !look.map
        look = new
        painter = MapPainter(new)
        planner = MapPlanner(new, window: window)
        feed.tilt = new.wrist.tilt
        feed.sketches = painter.sketches
        names = [:]
        if mapIsNew { fetch(from: rider?.along ?? 0) }
        replan()
    }
    func stop() {
        fetching?.cancel()
        isOpen = false
        rider = nil
        looking = nil
        route = nil
        tiles = [:]
        names = [:]
    }
    func route(_ new: Route) {
        // The next fix says where on this one the rider is. By the old place it would be planned from the wrong end.
        rider = nil
        let isFirst = route == nil
        lay(new)
        if isFirst { planner = MapPlanner(look, window: window) }
    }
    private func lay(_ new: Route) {
        route = MapRoute(new, isTurned: isTurned, after: route)
        names = [:]
        fetchedTo = 0
        fetch(from: 0)
    }
    /// The page is there and has these pictures. `version`: of the app on the Band.
    func opened(_ have: [String], version: Int) {
        isOpen = true
        looking = nil
        openedAt = Date()
        notedAt = openedAt
        Journal.add(.band, "Bắt đầu gửi bản đồ, vòng đang giữ \(have.count) ảnh\(rider == nil ? ", chưa có vị trí" : "")")
        feed.restart(have: have, wide: version >= 4)
        replan()
    }
    func closed() { isOpen = false }
    func receipt(_ word: RideWire.Receipt) {
        if word.plain, !isPlain { Journal.add(.band, "Ảnh tới vòng bị sai ký tự, chuyển sang base64") }
        isPlain = word.plain
        feed.receipt(word.have, plain: word.plain)
        feed.draw = word.draw
        looking = feed.spot(word.look).map { ($0, Date()) }
        longest = max(longest, word.most)
        if notedAt.timeIntervalSinceNow < -10 {
            notedAt = Date()
            Journal.add(.band, "Bản đồ trên vòng: \(word.have.count) ảnh, đã nhận \(word.load) KB trong \(Int(-openedAt.timeIntervalSinceNow)) s, "
                + "mỗi bước \(word.ms) ms, lâu nhất \(longest) ms, vẽ \(word.draw) ms\(feed.isStraight ? " (ảnh thẳng)" : ""), xoay hết \(word.hang) ms, "
                + "mỗi ảnh đọc \(word.read / max(word.got, 1)) ms, ghi \(word.write / max(word.got, 1)) ms\(looking == nil ? "" : ", đang kéo bằng tay")")
            longest = 0
        }
        replan()
    }
    func move(_ rider: MapRider) {
        self.rider = rider
        if let along = rider.along, along + 10_000 > fetchedTo { fetch(from: fetchedTo) }
        replan()
    }

    /// Gets the next stretch before it is needed: the network may be gone by then.
    private func fetch(from: Double) {
        guard look.map, let route, from < route.route.length else { return }
        fetchedTo = from + 20_000
        let places = route.tiles(from: from, to: fetchedTo)
        fetching?.cancel()
        fetching = Task { [store] in await store.fetch(places) }
    }
    private func load(_ place: VectorTile.Place) {
        guard tiles[place] == nil, !loading.contains(place), failedAt[place].map({ $0.timeIntervalSinceNow < -30 }) ?? true else { return }
        loading.insert(place)
        Task { [store] in
            let tile = await store.tile(place)
            await MainActor.run { self.arrived(place, tile) }
        }
    }
    private func arrived(_ place: VectorTile.Place, _ tile: VectorTile?) {
        loading.remove(place)
        if let tile {
            tiles[place] = tile
            failedAt[place] = nil
        } else {
            if failedAt[place] == nil { Journal.add(.band, "Thiếu ô bản đồ \(place.x)/\(place.y)") }
            failedAt[place] = Date()
        }
        replan()
    }

    private func replan() {
        guard isOpen, let rider else { return }
        watch.update(toNext: rider.toNext)
        guard watch.wantsPictures(look) else { return hide() }
        // The page lets go by itself after 13 s and says so; that word may get lost.
        if let looking, looking.at.timeIntervalSinceNow < -15 { self.looking = nil }
        let plan = planner.plan(rider, route: route, looking: looking?.spot)
        let places = Set((plan.now + plan.soon).flatMap(\.tiles))
        if tiles.count > 16 { tiles = tiles.filter { places.contains($0.key) } }
        places.forEach(load)
        feed.update(plan) { name($0) }
        if watch.wantsMap(look) { show() } else { hide() }
        pump()
    }
    /// Large letters take over. They go first, so that the glass is never empty.
    private func hide() {
        guard feed.isShowing else { return }
        feed.hide()
        onFace()
        send(["k": "off"], true)
    }
    /// Working out a name walks the whole route, so remember it.
    private func name(_ cell: MapCell) -> String {
        let there = tiles.filter { cell.tiles.contains($0.key) }, places = Set(there.keys)
        if let known = names[cell], known.tiles == places { return known.name }
        if names.count > 300 { names = [:] }
        let name = painter.name(cell, tiles: there, route: route)
        names[cell] = (places, name)
        return name
    }
    private func show() {
        guard let rider else { return }
        let wasShowing = feed.isShowing
        if let set = feed.show(rider, route: route, now: Date()) {
            if set["new"] == .int(1), let zoom = feed.zoom { Journal.add(.band, "Vòng hiện bản đồ mới, mức phóng \(zoom / 10),\(zoom % 10)") }
            send(set, true)
            if !wasShowing { onFace() }
        } else if let pos = feed.pos(rider, route: route) { send(pos, true) }
    }

    /// Draws ahead, and sends as much as the link takes.
    func pump() {
        guard isOpen, watch.wantsPictures(look) else { return }
        paint()
        while hasRoom(), let piece = feed.next(Date()) { send(piece, false) }
    }
    private func paint() {
        guard !painting, let (cell, name) = feed.missing(where: { $0.tiles.allSatisfy { tiles[$0] != nil || failedAt[$0] != nil } }) else { return }
        painting = true
        let there = tiles.filter { cell.tiles.contains($0.key) }, route = route
        queue.async { [painter] in
            let png = painter.paint(cell, tiles: there, route: route, isSketch: MapFeed.isSketch(name))
            DispatchQueue.main.async { [weak self] in
                // A picture that cannot be packed would be tried for ever: go on without a map instead.
                guard let self else { return }
                guard let png else { return Journal.add(.band, "Không vẽ được ảnh bản đồ") }
                self.painting = false
                self.feed.drawn(name, png)
                self.pump()
            }
        }
    }
}
