import BandLink
import BandMap
import NavCore
import SwiftUI

/// The Band's glass as it will look. Map and words come from the same code that feeds the real one;
/// only the layout is repeated here, from watch/src/pages/index/index.ux.
struct BandPreview: View {
    let look: BandLook
    var scale = 0.5
    @State private var sample = BandSample()

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.black
            if look.map { mapFace } else { textFace }
        }
        .frame(width: 212, height: 520)
        .clipShape(Capsule())
        .overlay(Capsule().inset(by: -7).stroke(Color(white: 0.35), lineWidth: 7))
        .scaleEffect(scale)
        .frame(width: 226 * scale, height: 534 * scale)
        .task(id: look) {
            let look = look
            sample = await Task.detached(priority: .userInitiated) { BandSample(look) }.value
        }
        .accessibilityElement()
        .accessibilityLabel("Xem trước mặt vòng")
    }

    private func text(_ key: String) -> String { if case .text(let s)? = sample.fields[key] { return s } else { return "" } }
    private func number(_ key: String) -> Int { if case .int(let i)? = sample.fields[key] { return i } else { return 0 } }
    private func font(_ size: CGFloat, heavy: Bool = true) -> Font { .custom(heavy ? "BarlowSemiCondensed-SemiBold" : "BarlowSemiCondensed-Medium", fixedSize: size) }
    private func icon(_ name: String, _ folder: String, _ size: CGFloat) -> some View {
        Image(uiImage: Bundle.main.path(forResource: name, ofType: "png", inDirectory: folder).flatMap(UIImage.init) ?? UIImage())
            .resizable().frame(width: size, height: size)
    }
    private static let panel = Color(red: 0.07, green: 0.07, blue: 0.07)
    private static let soft = Color(red: 0.77, green: 0.81, blue: 0.84), green = Color(red: 0.37, green: 0.88, blue: 0.54)
    private static let yellow = Color(red: 1, green: 0.78, blue: 0.24)

    // MARK: With the map

    private var mapFace: some View {
        ZStack(alignment: .top) {
            ZStack(alignment: .topLeading) {
                // The pictures have north up, with one pixel of their neighbours all around; the Band turns them.
                ZStack(alignment: .topLeading) {
                    ForEach(sample.cells) { cell in
                        Image(uiImage: cell.image).resizable().frame(width: 258, height: 258).offset(x: cell.x - 1, y: cell.y - 1)
                    }
                }
                .frame(width: 212, height: 520, alignment: .topLeading)
                .rotationEffect(.degrees(-sample.heading), anchor: UnitPoint(x: MapPlanner.rider.x / 212, y: MapPlanner.rider.y / 520))
                icon(look.mark.rawValue, "mark", 52).offset(x: MapPlanner.rider.x - 26, y: MapPlanner.rider.y - 26)
            }
            .frame(width: 212, height: 520, alignment: .topLeading)
            VStack(spacing: 8) {
                VStack(spacing: 0) {
                    HStack(spacing: 6) {
                        icon(text("turn"), "turn", 56)
                        Text(text("dist")).font(font(44))
                    }
                    .frame(height: 62)
                    Text(text("street").isEmpty ? text("act") : text("street")).font(font(26)).lineLimit(1).frame(width: 184, height: 36)
                    if !text("street").isEmpty, !text("act").isEmpty { Text(text("act")).font(font(21)).foregroundStyle(Self.green).frame(height: 26) }
                    if !text("then").isEmpty { then }
                }
                .padding(.top, 28).padding(.bottom, 10)
                .frame(width: 212)
                .background(Self.panel, in: RoundedRectangle(cornerRadius: 30))
                if !text("cam").isEmpty {
                    Text("Camera " + text("cam")).font(font(26)).foregroundStyle(Self.yellow).frame(width: 160, height: 36).background(Self.panel, in: Capsule())
                }
                Spacer(minLength: 0)
            }
            VStack {
                Spacer(minLength: 0)
                below
            }
        }
        .foregroundStyle(.white)
        .frame(width: 212, height: 520)
    }
    @ViewBuilder private var below: some View {
        let pace = number("kph") >= 0 || number("limit") > 0
        if pace || !text("foot").isEmpty {
            VStack(spacing: 0) {
                if number("done") >= 0 { bar(212) }
                if !text("foot").isEmpty { Text(text("foot")).font(font(22, heavy: false)).foregroundStyle(Self.soft).frame(height: 32) }
                if pace {
                    HStack(spacing: 14) {
                        if number("kph") >= 0 { Text("\(number("kph"))").font(font(46)) }
                        if number("limit") > 0 { sign(48, 23, 6) }
                    }
                    .frame(height: 60)
                }
            }
            .padding(.bottom, pace ? 14 : 26)
            .frame(width: 212)
            .background(Self.panel)
        }
    }
    private var then: some View {
        HStack(spacing: 6) {
            Text("rồi")
            icon(text("then"), "turn", 28)
            Text(text("gap"))
        }
        .font(font(22)).foregroundStyle(Self.soft).frame(height: 34)
    }
    private func bar(_ width: CGFloat) -> some View {
        ZStack(alignment: .leading) {
            Color(white: 0.2)
            Self.green.frame(width: width * CGFloat(number("done")) / 100)
        }
        .frame(width: width, height: 6)
    }
    private func sign(_ size: CGFloat, _ letters: CGFloat, _ ring: CGFloat) -> some View {
        Text("\(number("limit"))").font(font(letters)).foregroundStyle(.black).frame(width: size, height: size)
            .background(.white, in: Circle()).overlay(Circle().strokeBorder(Color(red: 0.88, green: 0.17, blue: 0.13), lineWidth: ring))
    }

    // MARK: Without it

    private var textFace: some View {
        VStack(spacing: 2) {
            icon(text("turn"), "turn", 108)
            Text(text("dist")).font(font(56))
            if !text("act").isEmpty { Text(text("act")).font(font(27)).foregroundStyle(Self.green) }
            if !text("street").isEmpty { Text(text("street")).font(font(28)).lineLimit(2).multilineTextAlignment(.center).frame(width: 188) }
            if !text("then").isEmpty { then }
            if number("done") >= 0 { bar(140).clipShape(Capsule()) }
            if number("kph") >= 0 || number("limit") > 0 {
                HStack(spacing: 20) {
                    if number("kph") >= 0 {
                        VStack(spacing: 0) {
                            Text("\(number("kph"))").font(font(56))
                            Text("km/h").font(font(20, heavy: false)).foregroundStyle(Self.soft)
                        }
                    }
                    if number("limit") > 0 { sign(62, 30, 7) }
                }
            }
            if !text("cam").isEmpty { Text("Camera " + text("cam")).font(font(26)).foregroundStyle(Self.yellow) }
            Text(text("foot")).font(font(25, heavy: false)).foregroundStyle(Self.soft)
        }
        .foregroundStyle(.white)
        .padding(.top, 26)
        .frame(width: 212, height: 520, alignment: .top)
    }
}

/// A moment of a ride through District 3, drawn with the rider's choices.
struct BandSample: @unchecked Sendable {
    struct Cell: Identifiable { let id: Int; let x: CGFloat; let y: CGFloat; let image: UIImage }
    var cells: [Cell] = []
    var fields: [String: WireValue] = [:]
    var heading = 0.0
    init() {}

    static var route: Route? { ride?.route }
    private static let ride: (route: Route, tile: VectorTile)? = {
        guard let json = Bundle.main.url(forResource: "sample", withExtension: "json"), let pbf = Bundle.main.url(forResource: "sample", withExtension: "pbf"),
              let words = try? Data(contentsOf: json), let bytes = try? Data(contentsOf: pbf),
              let route = try? Route.parse(words).first, let tile = VectorTile(Bytes(bytes)) else { return nil }
        return (route, tile)
    }()

    init(_ look: BandLook) {
        guard let (route, tile) = Self.ride else { return }
        let here = route.position(at: 640).0
        var guide = Guide(route)
        guard case .onRoute(let p) = guide.update(Fix(coord: here, accuracy: 5, speed: 8.6, course: nil)).0 else { return }
        var face = BandFace()
        face.progress = p
        face.kph = 31
        face.limit = 50
        face.camera = 320
        face.length = route.length
        fields = face.fields(look)
        guard look.map else { return }

        var planner = MapPlanner(look)
        let map = MapRoute(route), painter = MapPainter(look), place = VectorTile.Place(at: here)
        let rider = MapRider(coord: here, heading: p.heading, speed: 8.6, along: p.along, toNext: p.toNext)
        let plan = planner.plan(rider, route: map)
        let corner = plan.frame.point(here) - MapPlanner.rider
        cells = plan.now.enumerated().compactMap { i, cell in
            guard let png = painter.paint(cell, tiles: [place: tile], route: map), let image = UIImage(data: Data(png)) else { return nil }
            return Cell(id: i, x: Double(cell.column * MapCell.side) - corner.x, y: Double(cell.row * MapCell.side) - corner.y, image: image)
        }
        heading = MapPlanner.heading(rider, map)
    }
}
