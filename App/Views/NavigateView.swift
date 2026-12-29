import NavCore
import SwiftUI

/// The map over the whole screen, round buttons at its right, and a panel at the bottom for what is to be done next.
struct NavigateView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var band: BandManager
    @EnvironmentObject var settings: Settings
    @Environment(\.verticalSizeClass) private var height
    let openWatch: () -> Void
    @State private var searching = false
    @State private var styling = false
    @State private var editing = false
    /// The panel is pulled up and shows the user's places.
    @State private var isOpen = false
    /// Heights of what covers the map: the compass stands below the one, the rider above the other.
    @State private var top = 0.0
    @State private var bottom = 0.0
    /// The phone lies on its side: cards on the left, the map stays free on the right.
    private var wide: Bool { height == .compact }
    private static let column = 340.0

    var body: some View {
        GeometryReader { screen in
            ZStack {
                MapView(covered: UIEdgeInsets(top: 0, left: wide ? Self.column + 12 : 0, bottom: wide ? 0 : bottom + screen.safeAreaInsets.bottom, right: 0),
                        compass: wide ? 12 : top + 12).ignoresSafeArea()
                if wide { side(screen.size.height) } else { upright(screen.size.height) }
            }
        }
        .sheet(isPresented: $searching) { SearchView() }
        .sheet(isPresented: $styling) { MapOptionsView() }
        .sheet(item: $model.cameraShown) { CameraCard(camera: $0) }
        .sheet(item: $model.signsShown) { SignCard(shown: $0) }
        .sheet(isPresented: $editing) { if case .choosing(let trip) = model.stage { TripEditor(trip: trip) } }
        .onChange(of: settings.vehicle) { _ in if case .choosing(let trip) = model.stage { model.findRoutes(trip) } }
        .onChange(of: settings.avoidFerries) { _ in if case .choosing(let trip) = model.stage { model.findRoutes(trip) } }
        .onChange(of: settings.roadStyle) { _ in model.restyle() }
        .onChange(of: model.searchFor) { if $0 != nil { searching = true } }
        .onChange(of: model.stage) {
            guard $0 != .browse else { return }
            isOpen = false
            // A place shared from another app must not end up behind the sheet it was looked for in.
            searching = false
            if case .choosing = $0 {} else { editing = false }
        }
    }

    private func upright(_ height: CGFloat) -> some View {
        VStack(spacing: 10) {
            VStack(spacing: 10) { head }.padding(.horizontal, 12).measured { top = $0 }
            Spacer(minLength: 0)
            HStack(alignment: .bottom, spacing: 10) {
                corner
                Spacer(minLength: 0)
                if !isOpen { buttons }
            }
            .padding(.horizontal, 14)
            Panel { panel(height) }.measured { if !isOpen { bottom = $0 } }.layoutPriority(1)
        }
        .padding(.top, 6)
    }
    private func side(_ height: CGFloat) -> some View {
        HStack(spacing: 12) {
            VStack(spacing: 10) {
                head
                Spacer(minLength: 0)
                Panel { panel(height) }.layoutPriority(1)
            }
            .frame(width: Self.column)
            Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: 8) {
                Spacer(minLength: 0)
                buttons
                corner
            }
        }
        .padding(.vertical, 8)
    }

    @ViewBuilder private var head: some View {
        switch model.stage {
        case .driving: DrivingTop()
        case .roaming: RoamingTop()
        default:
            if model.isReadingLink {
                HStack(spacing: 10) { ProgressView(); Text("Đang tìm nơi được chia sẻ…").font(.subheadline.weight(.semibold)) }
                    .padding(.horizontal, 16).padding(.vertical, 12).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 22))
            }
            if model.locationDenied {
                notice("Bật quyền vị trí để chỉ đường", "location.slash.fill") { PhoneSettings.open() }
            } else if model.isRough {
                notice("Bật vị trí chính xác. Vị trí gần đúng lệch vài cây số, không chỉ đường được", "scope") { model.askPrecise() }
            }
        }
    }
    private func notice(_ words: String, _ symbol: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(words, systemImage: symbol).font(.subheadline.weight(.semibold)).multilineTextAlignment(.leading)
                .foregroundStyle(.black).padding(.horizontal, 16).padding(.vertical, 12).background(.orange, in: RoundedRectangle(cornerRadius: 22))
        }
        .buttonStyle(Pressable())
    }
    @ViewBuilder private func panel(_ height: CGFloat) -> some View {
        switch model.stage {
        case .browse: BrowsePanel(isOpen: $isOpen, room: height * 0.42) { searching = true }
        case .place(let p): Capped(height: height * 0.6) { PlaceCard(place: p) }
        // Over a short map the way itself is worth more than the last line of the panel.
        case .choosing(let trip): Capped(height: wide ? height : height * 0.6) { RouteCard(trip: trip) { editing = true } }
        case .driving, .roaming:
            if let offers = model.offers { Capped(height: height * (wide ? 0.62 : 0.55)) { OfferList(offers: offers) } } else { DrivingBottom() }
        }
    }
    /// The credit always stands where no card can hide it.
    private var corner: some View {
        VStack(alignment: .leading, spacing: 8) {
            CameraNotice()
            Link("OpenFreeMap © OpenMapTiles Data from OpenStreetMap", destination: URL(string: "https://www.openstreetmap.org/copyright")!)
                .font(.system(size: 10)).foregroundStyle(Color.secondary).lineLimit(1).minimumScaleFactor(0.7)
                .padding(.horizontal, 6).padding(.vertical, 2).background(.thinMaterial, in: Capsule())
        }
    }
    private var isChoosing: Bool { if case .choosing = model.stage { return true } else { return false } }
    private var buttons: some View {
        VStack(spacing: 10) {
            if !model.isRiding, !isChoosing {
                RoundButton(symbol: "applewatch", label: band.state == .ready ? "Đồng hồ, đã kết nối" : "Đồng hồ", isOn: band.state == .ready, action: openWatch)
            }
            if !isChoosing {
                RoundButton(symbol: model.following ? "location.fill" : "location", label: "Về vị trí của tôi", isOn: model.following) { model.following = true }
            }
            if !model.isRiding, !isChoosing { RoundButton(symbol: "square.2.layers.3d.fill", label: "Kiểu bản đồ") { styling = true } }
            RoundButton(text: "3D", label: "Nhìn nghiêng", isOn: isTilted) {
                if model.isRiding { settings.tiltedRide.toggle() } else { settings.tiltedMap.toggle() }
            }
            RoundButton(symbol: model.isSpoken ? "speaker.wave.2.fill" : "speaker.slash.fill", label: "Đọc chỉ dẫn", isOn: model.isSpoken) { model.isSpoken.toggle() }
        }
    }
    private var isTilted: Bool { model.isRiding ? settings.tiltedRide : settings.tiltedMap }
}

extension View {
    /// Tells its height whenever that changes.
    func measured(_ tell: @escaping (Double) -> Void) -> some View {
        background(GeometryReader { g in Color.clear.onAppear { tell(g.size.height) }.onChange(of: g.size.height) { tell($0) } })
    }
}

/// Lets its content be as tall as it likes up to a limit. What does not fit can be scrolled.
/// The content is made anew when that changes, so it must not keep anything in mind.
struct Capped<Content: View>: View {
    let height: CGFloat
    @ViewBuilder let content: Content
    var body: some View {
        Limit(height: height) {
            ViewThatFits(in: .vertical) {
                content
                ScrollView { content }.scrollBounceBehavior(.basedOnSize)
            }
        }
    }
    private struct Limit: Layout {
        let height: CGFloat
        func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
            subviews.first?.sizeThatFits(ProposedViewSize(width: proposal.width, height: min(proposal.height ?? height, height))) ?? .zero
        }
        func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
            subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
        }
    }
}

/// Before anything has been chosen: the search, a row of quick ways, and pulled up the user's own places.
private struct BrowsePanel: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var moment: RideMoment
    @EnvironmentObject var settings: Settings
    @Binding var isOpen: Bool
    /// The most height for the list.
    let room: CGFloat
    let search: () -> Void
    /// Stations are listed instead of the user's places.
    @State private var nearby: PlaceKind?
    @State private var setting: Library.Spot?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(spacing: 10) {
                Capsule().fill(Color.secondary.opacity(0.5)).frame(width: 36, height: 5).frame(maxWidth: .infinity).accessibilityHidden(true)
                HStack(spacing: 10) {
                    Button(action: search) {
                        HStack(spacing: 10) {
                            Image(systemName: "magnifyingglass")
                            Text("Tìm địa điểm hoặc địa chỉ").lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        .foregroundStyle(Color.secondary).padding(.horizontal, 14).frame(minHeight: 52)
                        .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 18, style: .continuous)).contentShape(Rectangle())
                    }
                    .accessibilityLabel("Tìm địa điểm hoặc địa chỉ")
                    Button { pull(!isOpen) } label: {
                        Image(systemName: isOpen ? "chevron.down" : "chevron.up").font(.body.weight(.bold)).foregroundStyle(Color.primary)
                            .frame(width: 52, height: 52).background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    }
                    .accessibilityLabel(isOpen ? "Thu gọn" : "Nơi đã lưu và gần đây")
                }
                .buttonStyle(Pressable())
            }
            .contentShape(Rectangle())
            .simultaneousGesture(DragGesture(minimumDistance: 14).onEnded { if abs($0.translation.height) > 24 { pull($0.translation.height < 0) } })
            SideRow {
                ForEach(Library.Spot.allCases) { spot in Chip(title: spot.title, symbol: spot.symbol) { go(spot) } }
                Chip(title: "Trạm xăng", symbol: "fuelpump.fill", colour: .orange, isOn: nearby == .fuel) { list(.fuel) }
                Chip(title: "Trạm sạc", symbol: "bolt.car.fill", colour: .green, isOn: nearby == .charging) { list(.charging) }
                Chip(title: "Camera", symbol: "camera.fill", isOn: model.layers.contains(.camera)) { flip(.camera) }
                Chip(title: "Biển báo", symbol: "octagon.fill", colour: .red, isOn: settings.mapSigns) { settings.mapSigns.toggle() }
                Chip(title: "Chạy không có tuyến", symbol: "speedometer") { model.startRoaming() }
            }
            if isOpen { Capped(height: room) { VStack(alignment: .leading, spacing: 4) { if let nearby { stations(nearby) } else { places } } } }
        }
        .sheet(item: $setting) { SpotPicker(spot: $0) }
    }
    private func pull(_ open: Bool) {
        glide {
            isOpen = open
            if !open, let kind = nearby { nearby = nil; model.layers.remove(kind) }
        }
    }
    private func flip(_ kind: PlaceKind) { if model.layers.contains(kind) { model.layers.remove(kind) } else { model.layers.insert(kind) } }
    /// Stations show on the map and in the list together.
    private func list(_ kind: PlaceKind) {
        if let nearby { model.layers.remove(nearby) }
        if nearby == kind { return pull(false) }
        model.layers.insert(kind)
        glide {
            nearby = kind
            isOpen = true
        }
    }
    private func go(_ spot: Library.Spot) { if let place = model.library.place(spot) { model.show(place) } else { setting = spot } }

    @ViewBuilder private var places: some View {
        ForEach(Library.Spot.allCases) { spot in
            Button { go(spot) } label: { PlaceRow(symbol: spot.symbol, colour: .blue, name: spot.title, note: model.library.note(spot), coord: model.library.spots[spot]?.coord) }
        }
        ForEach(model.library.favourites) { row($0, "star.fill", .yellow) }
        ForEach(model.library.recents.filter { !model.library.isFavourite($0) }) { row($0, "clock.fill", .gray) }
        if model.library.recents.isEmpty, model.library.favourites.isEmpty {
            Text("Nơi bạn lưu và nơi vừa đi sẽ nằm ở đây.").font(.subheadline).foregroundStyle(.secondary).padding(.vertical, 8)
        }
    }
    private func row(_ place: SavedPlace, _ symbol: String, _ colour: Color) -> some View {
        Button { model.show(place) } label: { PlaceRow(symbol: symbol, colour: colour, name: place.name, note: place.address, coord: place.coord) }
    }
    @ViewBuilder private func stations(_ kind: PlaceKind) -> some View {
        let found = moment.fix.map { Array(model.places.near($0.coord, meters: 20_000, kinds: [kind]).prefix(20)) } ?? []
        ForEach(found, id: \.place.id) { row(SavedPlace($0.place), kind == .fuel ? "fuelpump.fill" : "bolt.car.fill", kind == .fuel ? .orange : .green) }
        if found.isEmpty { Text(moment.fix == nil ? "Đang chờ GPS…" : "Không có điểm nào trong 20 km.").foregroundStyle(.secondary).padding(.vertical, 8) }
    }
}

/// A place in a list, with the way there as the crow flies.
struct PlaceRow: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var moment: RideMoment
    let symbol: String
    let colour: Color
    let name: String
    let note: String
    var coord: Coord?
    var body: some View {
        HStack(spacing: 12) {
            Badge(symbol: symbol, colour: colour, size: 36)
            VStack(alignment: .leading, spacing: 1) {
                Text(name).foregroundStyle(Color.primary).lineLimit(2)
                if !note.isEmpty { Text(note).font(.subheadline).foregroundStyle(Color.secondary).lineLimit(2) }
            }
            .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
            if let fix = moment.fix, let coord { Text(Say.short(Geo.distance(fix.coord, coord))).font(.subheadline).foregroundStyle(Color.secondary).fixedSize() }
        }
        .frame(minHeight: 52).contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// Chooses where home or work is.
struct SpotPicker: View {
    @EnvironmentObject var model: AppModel
    let spot: Library.Spot
    var body: some View {
        SearchView(purpose: .init(title: "Đặt \(spot.title)", here: true) { place in
            let here = model.moment.fix.map { SavedPlace(name: spot.title, address: "", coord: $0.coord, isLookedUp: true) }
            if let place = place ?? here { model.library.set(spot, place) }
        })
    }
}

extension Library {
    /// Home or work as a destination.
    func place(_ spot: Spot) -> SavedPlace? {
        // A house number is what the last metres go by.
        spots[spot].map { SavedPlace(name: spot.title, address: $0.address.isEmpty || HouseAddress($0.name) != nil ? $0.name : $0.address, coord: $0.coord) }
    }
    /// Whether a place is home or work.
    func spot(_ place: SavedPlace) -> Spot? { Spot.allCases.first { spots[$0]?.coord == place.coord && $0.title == place.name } }
    func note(_ spot: Spot) -> String { spots[spot].map { $0.name == spot.title ? "Đã lưu" : $0.name } ?? "Chưa đặt" }
}

struct PlaceCard: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var moment: RideMoment
    let place: SavedPlace
    @State private var moving: Library.Spot?
    var body: some View {
        let isSaved = model.library.isFavourite(place)
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 4) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(place.name).font(.title3.bold())
                    if !place.address.isEmpty { Text(place.address).font(.subheadline).foregroundStyle(.secondary) }
                    if let fix = moment.fix { Text("Cách \(Say.short(Geo.distance(fix.coord, place.coord)))").font(.subheadline) }
                }
                Spacer(minLength: 0)
                if let spot = model.library.spot(place) {
                    Button { moving = spot } label: { Label("Sửa vị trí", systemImage: "pencil").font(.subheadline.weight(.semibold)).frame(minHeight: 44) }
                } else {
                    Button { model.library.toggleFavourite(place) } label: {
                        Image(systemName: isSaved ? "star.fill" : "star").font(.title3).foregroundStyle(.yellow).frame(width: 44, height: 44)
                    }
                    .accessibilityLabel(isSaved ? "Bỏ lưu địa điểm" : "Lưu địa điểm")
                }
                CloseButton { model.back() }
            }
            Button { model.findRoutes(Trip(to: place)) } label: { Label("Chỉ đường", systemImage: "arrow.triangle.turn.up.right.diamond.fill") }.buttonStyle(MainButton())
        }
        .sheet(item: $moving) { spot in
            // The card is about the place as it was.
            SpotSheet(spot: spot) { if let new = model.library.place(spot) { model.show(new) } else { model.back() } }
        }
    }
}

struct RouteCard: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var settings: Settings
    let trip: Trip
    let edit: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 4) {
                Button(action: edit) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(trip.destination.name).font(.headline).foregroundStyle(Color.primary)
                        Text(way).font(.subheadline).foregroundStyle(.blue)
                    }
                    .lineLimit(1).frame(minHeight: 44)
                }
                .buttonStyle(Pressable())
                .accessibilityLabel("Sửa điểm đi và điểm dừng")
                Spacer(minLength: 0)
                CloseButton { model.back() }
            }
            Picker("Phương tiện", selection: $settings.vehicle) {
                Text("Xe máy").tag(Vehicle.motorbike)
                Text("Ô tô").tag(Vehicle.car)
                Text("Xe điện, 50cc").tag(Vehicle.moped)
            }
            .pickerStyle(.segmented)
            SideRow {
                ForEach(RoadStyle.allCases, id: \.self) { style in Chip(title: style.title, isOn: settings.roadStyle == style) { settings.roadStyle = style } }
                Divider().frame(height: 24)
                Chip(title: "Tránh phà", symbol: settings.avoidFerries ? "checkmark" : "ferry.fill", isOn: settings.avoidFerries) { settings.avoidFerries.toggle() }
            }
            if model.loading {
                HStack(spacing: 10) {
                    ProgressView()
                    Text(!model.isWaitingForPlace ? "Đang tìm đường…" : model.isRough ? "Đang chờ vị trí chính xác…" : "Đang chờ GPS…")
                }
                .frame(maxWidth: .infinity, minHeight: 90)
            }
            if !model.choices.isEmpty {
                ScrollViewReader { row in
                    SideRow {
                        ForEach(Array(model.choices.enumerated()), id: \.element.route.shape) { card($0, $1) }
                        if model.isLookingFurther { ProgressView().frame(width: 44).accessibilityLabel("Đang tìm thêm tuyến") }
                    }
                    // It may have been chosen on the map.
                    .onChange(of: model.route?.shape) { if let shape = $0 { glide { row.scrollTo(shape, anchor: .center) } } }
                }
            }
            if model.needsFerry { warning("Không có đường bộ, phải qua phà.", "ferry.fill") }
            if model.choice?.isDoubtful == true { warning("Có thể có đoạn cấm xe máy. Để ý biển báo.", "exclamationmark.triangle.fill") }
            if let route = model.route {
                Button { model.startDriving() } label: { Label("Bắt đầu", systemImage: "location.north.fill") }.buttonStyle(MainButton())
                SideRow {
                    Chip(title: "Chạy thử 30 km/h", symbol: "play.fill") { model.tryRide() }
                    RouteDownload(name: trip.destination.name, route: route).id(route.length)
                }
                if model.choice?.isOwn == true { Label("Tìm trên máy, không dùng mạng", systemImage: "iphone").font(.footnote).foregroundStyle(.secondary) }
                Text("Thời gian chưa tính kẹt xe.").font(.footnote).foregroundStyle(.secondary)
            }
        }
    }
    private func warning(_ words: String, _ symbol: String) -> some View {
        Label(words, systemImage: symbol).font(.subheadline.weight(.semibold)).foregroundStyle(Color.warning)
    }
    private func card(_ i: Int, _ choice: RouteChoice) -> some View {
        let on = i == model.chosen, route = choice.route
        return Button { model.choose(i) } label: {
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(Say.duration(route.seconds)).font(.title3.bold()).foregroundStyle(Color.primary)
                    Text(gap(route)).font(.footnote.weight(.semibold)).foregroundStyle(Color.secondary)
                }
                Text("\(Say.short(route.length)) · \(route.turns) chỗ rẽ").font(.subheadline.weight(.semibold)).foregroundStyle(Color.primary)
                Text(choice.via.isEmpty ? " " : "qua \(choice.via)").font(.footnote).foregroundStyle(Color.secondary)
                Text(notes(choice)).font(.footnote).foregroundStyle(route.hasFerry ? Color.warning : .secondary).minimumScaleFactor(0.8)
            }
            .lineLimit(1).padding(.horizontal, 14).padding(.vertical, 10).frame(minWidth: 150, maxWidth: 290, alignment: .leading)
            .background(on ? Color.blue.opacity(0.22) : Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(on ? Color.blue : .clear, lineWidth: 2))
        }
        .buttonStyle(Pressable())
        .accessibilityElement(children: .combine).accessibilityAddTraits(on ? .isSelected : [])
    }
    private var way: String {
        let from = trip.start.map { "Từ \($0.name)" } ?? "Từ vị trí của tôi"
        return trip.stops.isEmpty ? from + " · Thêm điểm dừng" : from + " · \(trip.stops.count) điểm dừng"
    }
    /// Beside the quickest road. A ferry may be quicker still.
    private func gap(_ r: Route) -> String {
        let all = model.choices.map(\.route), roads = all.filter { !$0.hasFerry }
        let gap = Say.minutes(r.seconds) - Say.minutes((roads.isEmpty ? all : roads).map(\.seconds).min() ?? r.seconds)
        return gap == 0 ? "nhanh nhất" : Say.gap(gap)
    }
    private func notes(_ c: RouteChoice) -> String {
        let r = c.route
        var n = r.hasFerry ? ["Có phà"] : []
        // Two wheels pay no toll, and an expressway in their route is a stretch with a lane for them.
        if settings.vehicle == .car, r.hasToll { n.append("Có thu phí") }
        if r.hasHighway { n.append(settings.vehicle == .car ? "Có cao tốc" : "Có làn xe máy ở cao tốc") }
        if n.isEmpty { n.append(c.style.title) }
        if let facts = model.facts[r.shape] { n.append("\(Int((facts.big * 100).rounded())) % đường lớn") }
        return n.joined(separator: " · ")
    }
}
