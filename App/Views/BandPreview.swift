import BandLink
import BandMap
import NavCore
import SwiftUI

/// The Band's glass as it will look. Map, words and places come from the same code that feeds the real one;
/// only colours and letters are repeated here, from watch/src/pages/index/index.ux.
struct BandPreview: View {
    let look: BandLook
    /// nil: the one the rider has chosen.
    var face: BandLook.Face?
    var scale: CGFloat = 0.5
    /// Turned so that its words are level, the way the rider reads them across the wrist.
    var isLevel = false
    /// The piece whose size is being changed, and what a screen reader says about it.
    var marked: BandLayout.Part?
    var note = ""
    /// Takes a finger's way over a level picture, in pixels as the rider sees the glass: where it started, how far it is now,
    /// and whether it has let go.
    var onDrag: ((SIMD2<Double>, SIMD2<Double>, Bool) -> Void)?
    /// What was drawn last stands in until the map for these choices is ready.
    @State private var sample = BandSample.last

    var body: some View {
        let face = face ?? (look.map ? .map : .text), words = BandSample.words(look, on: face), layout = BandLayout(words, look, on: face)
        let turned = isLevel && layout.tilt != 0
        // Only this empty field is touched and read out. The pictures of the map reach far beyond the glass that cuts them,
        // and would stand in the way of the buttons around it.
        Color.clear.contentShape(Rectangle())
            .frame(width: (turned ? 536 : 228) * scale, height: (turned ? 228 : 536) * scale)
            .accessibilityElement()
            .accessibilityLabel(face == .map ? "Hình mặt vòng có bản đồ" : face == .hud ? "Hình mặt vòng HUD" : "Hình mặt vòng với chữ lớn")
            .accessibilityValue(note)
            .overlay {
                glass(words, layout).rotationEffect(.degrees(turned ? -Double(layout.tilt) : 0)).scaleEffect(scale)
                    .allowsHitTesting(false).accessibilityHidden(true)
            }
            .overlay { if let onDrag { hand(layout, onDrag) } }
            .task(id: face == .map ? BandSample.choices(look) : nil) {
                guard face == .map else { return }
                let next = await BandSample.draw(look)
                if !Task.isCancelled { sample = next }
            }
    }
    private func hand(_ layout: BandLayout, _ tell: @escaping (SIMD2<Double>, SIMD2<Double>, Bool) -> Void) -> some View {
        Finger { start, size, way, isOver in
            let scale = Double(scale), from = SIMD2(Double(start.x - size.width / 2), Double(start.y - size.height / 2))
            tell(from / scale + layout.size / 2, SIMD2(Double(way.x), Double(way.y)) / scale, isOver)
        }
    }

    // MARK: The glass, 212 × 520

    private static let panel = Color(red: 0.07, green: 0.07, blue: 0.07), soft = Color(red: 0.77, green: 0.81, blue: 0.84)
    private static let pale = Color(red: 0.61, green: 0.76, blue: 1), yellow = Color(red: 1, green: 0.83, blue: 0.24)
    private static let amber = Color(red: 1, green: 0.72, blue: 0.3), ink = Color(red: 0.07, green: 0.07, blue: 0.07)
    private static let red = Color(red: 0.89, green: 0.15, blue: 0.11)

    private func glass(_ words: BandWords, _ layout: BandLayout) -> some View {
        ZStack(alignment: .topLeading) {
            Color.black
            if let window = layout.window { map(window) }
            shapes(layout)
            pictures(words, layout)
            letters(words, layout)
            if let marked, let box = layout.area(of: marked) {
                RoundedRectangle(cornerRadius: 10).strokeBorder(Self.yellow, style: StrokeStyle(lineWidth: 3, dash: [9, 6]))
                    .frame(width: box.width + 10, height: box.height + 10).offset(x: box.x - 5, y: box.y - 5)
            }
        }
        .frame(width: 212, height: 520, alignment: .topLeading)
        .clipShape(Capsule())
        .background { Capsule().inset(by: -8).fill(Color(white: 0.16)).overlay(Capsule().inset(by: -8).strokeBorder(Color(white: 0.36), lineWidth: 1.5)) }
    }
    /// Every picture has one pixel of its neighbours all around. The glass turns those that are not turned already.
    private func map(_ window: MapWindow) -> some View {
        ZStack(alignment: .topLeading) {
            ZStack(alignment: .topLeading) {
                ForEach(sample.cells) { cell in
                    Image(uiImage: cell.image).resizable().frame(width: 258, height: 258).offset(x: cell.x - 1, y: cell.y - 1)
                }
            }
            .frame(width: 212, height: 520, alignment: .topLeading)
            .rotationEffect(.degrees(Double(window.tilt) - sample.heading), anchor: UnitPoint(x: window.rider.x / 212, y: window.rider.y / 520))
            .mask(alignment: .topLeading) {
                Rectangle().frame(width: window.size.x, height: window.size.y).offset(x: window.origin.x, y: window.origin.y)
            }
            Self.icon(look.mark.rawValue, "mark").frame(width: 52, height: 52).rotationEffect(.degrees(Double(window.tilt)))
                .offset(x: window.rider.x - 26, y: window.rider.y - 26)
        }
    }
    /// A picture of the Band's own app.
    static func icon(_ name: String, _ folder: String) -> some View {
        Image(uiImage: Bundle.main.path(forResource: name, ofType: "png", inDirectory: folder).flatMap(UIImage.init) ?? UIImage()).resizable()
    }

    /// Puts something into the box of a piece.
    @ViewBuilder private func piece<V: View>(_ piece: BandLayout.Piece, _ layout: BandLayout, @ViewBuilder _ content: (BandLayout.Box) -> V) -> some View {
        if let (box, angle) = layout.onGlass(piece) {
            content(box).frame(width: box.width, height: box.height)
                .rotationEffect(.degrees(Double(angle)), anchor: .topLeading).offset(x: box.x, y: box.y)
        }
    }
    private func shapes(_ layout: BandLayout) -> some View {
        ZStack(alignment: .topLeading) {
            ForEach([BandLayout.Piece.panel, .tab, .chip], id: \.self) { name in
                piece(name, layout) { RoundedRectangle(cornerRadius: $0.radius).fill(Self.panel) }
            }
            piece(.ring, layout) { sign($0) }
            piece(.disc, layout) { _ in Circle().fill(Color(red: 0.13, green: 0.42, blue: 0.9)) }
            piece(.pill, layout) { box in Capsule().fill(Self.panel).overlay(Capsule().strokeBorder(Self.yellow, lineWidth: box.border)) }
            piece(.track, layout) { box in RoundedRectangle(cornerRadius: box.radius).fill(Color(red: 0.23, green: 0.25, blue: 0.27)) }
            piece(.sign, layout) { sign($0) }
        }
    }
    private func sign(_ box: BandLayout.Box) -> some View { Circle().fill(.white).overlay(Circle().strokeBorder(Self.red, lineWidth: box.border)) }
    private func pictures(_ words: BandWords, _ layout: BandLayout) -> some View {
        ZStack(alignment: .topLeading) {
            if let done = words.done, let box = layout.fill(done) {
                RoundedRectangle(cornerRadius: box.radius).fill(Color(red: 0.24, green: 0.55, blue: 1)).frame(width: box.width, height: box.height).offset(x: box.x, y: box.y)
            }
            piece(.arrow, layout) { _ in Self.icon(words.turn, layout.window == nil ? "large" : "turn") }
            piece(.then, layout) { _ in Self.icon(words.then, "turn") }
            ForEach(words.signs.indices, id: \.self) { i in piece(BandLayout.Piece.rows[i].sign, layout) { _ in Self.icon(words.signs[i].picture, "sign") } }
        }
    }
    private func letters(_ words: BandWords, _ layout: BandLayout) -> some View {
        ZStack(alignment: .topLeading) {
            Group {
                piece(.clock, layout) { text(words.clock, $0) }
                piece(.limit, layout) { text(words.limit.map(String.init) ?? "", $0, Self.ink) }
                piece(.speed, layout) { text(words.kph.map(String.init) ?? "", $0) }
                piece(.unit, layout) { text("km/h", $0, layout.boxes[.disc] == nil ? Self.soft : .white) }
                piece(.number, layout) { text("\(words.cameraLimit)", $0, Self.ink) }
                piece(.camera, layout) { text(words.camera, $0) }
            }
            piece(.distance, layout) { text(words.distance, $0) }
            piece(.action, layout) { text(words.action, $0, Self.pale) }
            piece(.street, layout) { box in
                // A name that is too long runs through its line; here it stands at its beginning.
                if layout.runs {
                    text(words.street, box).fixedSize().frame(width: box.width, height: box.height, alignment: .leading).clipped()
                } else { text(words.street, box, words.isNote ? Self.amber : .white, lines: layout.isDouble ? 2 : 1) }
            }
            ForEach(words.signs.indices, id: \.self) { i in piece(BandLayout.Piece.rows[i].distance, layout) { text(words.signs[i].distance, $0) } }
            piece(.trip, layout) { text(words.trip, $0, Self.soft, heavy: false) }
            piece(.gap, layout) { text(words.gap, $0, Self.soft, heavy: false) }
        }
    }
    private func text(_ words: String, _ box: BandLayout.Box, _ colour: Color = .white, heavy: Bool = true, lines: Int = 1) -> some View {
        Text(words).font(.custom(heavy ? "Roboto-Bold" : "Roboto-Medium", fixedSize: box.font)).foregroundStyle(colour)
            .lineLimit(lines).multilineTextAlignment(.center).allowsTightening(true)
    }
}

/// A finger on the picture, from the first touch on: before iOS 26 can take a drag to the right for the way back to the page
/// before. It is followed in the window, because the picture may move when the controls next to it change.
private struct Finger: UIViewRepresentable {
    /// Where it came down in this view, the view's size, how far it is from there, and whether it has let go.
    typealias Tell = (CGPoint, CGSize, CGPoint, Bool) -> Void
    let tell: Tell

    func makeUIView(context: Context) -> UIView {
        let view = UIView(), touch = UILongPressGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.moved(_:)))
        // From the first moment, and wherever it goes.
        touch.minimumPressDuration = 0
        touch.allowableMovement = .greatestFiniteMagnitude
        view.addGestureRecognizer(touch)
        return view
    }
    func updateUIView(_ view: UIView, context: Context) { context.coordinator.tell = tell }
    func makeCoordinator() -> Coordinator { Coordinator(tell) }

    @MainActor final class Coordinator: NSObject {
        var tell: Tell
        private var start = CGPoint.zero, first = CGPoint.zero
        init(_ tell: @escaping Tell) { self.tell = tell }

        @objc func moved(_ touch: UILongPressGestureRecognizer) {
            guard let view = touch.view else { return }
            let now = touch.location(in: nil)
            if touch.state == .began { (start, first) = (touch.location(in: view), now) }
            tell(start, view.bounds.size, CGPoint(x: now.x - first.x, y: now.y - first.y), touch.state != .began && touch.state != .changed)
        }
    }
}

/// A moment of a ride through District 3, and its map drawn with the rider's choices.
struct BandSample: @unchecked Sendable {
    struct Cell: Identifiable { let id: Int; let x: CGFloat; let y: CGFloat; let image: UIImage }
    private(set) var cells: [Cell] = []
    private(set) var heading = 0.0
    private var look: BandLook?

    // MARK: The ride

    static let route: Route? = Bundle.main.url(forResource: "sample", withExtension: "json").flatMap { try? Data(contentsOf: $0) }.flatMap { try? Route.parse($0).first }
    private static let tile: VectorTile? = Bundle.main.url(forResource: "sample", withExtension: "pbf").flatMap { try? Data(contentsOf: $0) }.flatMap { VectorTile(Bytes($0)) }
    private static let moment: (rider: MapRider, face: BandFace)? = {
        guard let route else { return nil }
        let here = route.position(at: 640).0
        var guide = Guide(route), face = BandFace()
        guard case .onRoute(let p) = guide.update(Fix(coord: here, accuracy: 5, speed: 8.6, course: nil)).0 else { return nil }
        face.progress = p
        face.kph = 34
        face.limit = 50
        face.camera = 350
        face.length = route.length
        return (MapRider(coord: here, heading: p.heading, speed: 8.6, along: p.along, toNext: p.toNext), face)
    }()
    /// The same for riding without a route.
    private static let hud: BandFace = {
        var face = BandFace()
        face.kph = 52
        face.limit = 60
        face.road = "Nguyễn Huệ"
        face.ahead = BandFace.sampleAhead
        return face
    }()
    /// The time in the picture stands still: 10:24.
    private static let calendar: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(secondsFromGMT: 0) ?? .current; return c }()
    private static let now = Date(timeIntervalSince1970: 10 * 3600 + 24 * 60)
    static func words(_ look: BandLook, on side: BandLook.Face) -> BandWords {
        (side == .hud ? hud : moment?.face ?? BandFace()).words(look, on: side, now: now, calendar: calendar)
    }

    // MARK: Its map

    /// The map drawn last. Pages begin with it instead of with an empty glass.
    @MainActor private(set) static var last = BandSample()
    /// What the map depends on: moving a piece must not draw it again.
    static func choices(_ look: BandLook) -> BandLook {
        var look = look
        look.untune(.map)
        look.untune(.text)
        (look.onHud, look.hudRows) = (BandLook().onHud, BandLook().hudRows)
        for style in BandLook.HudStyle.allCases.reversed() {
            look.hudStyle = style
            look.untune(.hud)
        }
        return look
    }
    @MainActor static func draw(_ look: BandLook, priority: TaskPriority = .userInitiated) async -> BandSample {
        let look = choices(look)
        guard last.look != look else { return last }
        let next = await Task.detached(priority: priority) { BandSample(look) }.value
        if !Task.isCancelled { last = next }
        return next
    }

    private init() {}
    private init(_ look: BandLook) {
        self.look = look
        guard let route = Self.route, let tile = Self.tile, let rider = Self.moment?.rider else { return }
        let window = BandLayout.window(look, isRoute: true), map = MapRoute(route), painter = MapPainter(look), place = VectorTile.Place(at: rider.coord)
        var planner = MapPlanner(look, window: window)
        let plan = planner.plan(rider, route: map), corner = plan.frame.point(rider.coord) - window.rider
        cells = plan.now.enumerated().compactMap { i, cell in
            guard let png = painter.paint(cell, tiles: [place: tile], route: map), let image = UIImage(data: Data(png)) else { return nil }
            return Cell(id: i, x: Double(cell.column * MapCell.side) - corner.x, y: Double(cell.row * MapCell.side) - corner.y, image: image)
        }
        heading = MapPlanner.heading(rider, map) - Double(plan.frame.up) / 10
    }
}
