import NavCore
import SwiftUI

struct RootView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.verticalSizeClass) private var height
    @State private var sheet: Sheet?
    /// Height of the cards at the top. The compass stands below them.
    @State private var topHeight = 0.0
    enum Sheet: String, Identifiable { case search, settings, band, map; var id: String { rawValue } }
    /// The phone lies on its side: cards on the left, the map stays free on the right.
    private var wide: Bool { height == .compact }
    private static let column = 340.0

    var body: some View {
        ZStack {
            MapView(covered: UIEdgeInsets(top: 0, left: wide ? Self.column + 12 : 0, bottom: 0, right: 0), compass: wide ? 12 : topHeight + 18).ignoresSafeArea()
            if wide {
                HStack(spacing: 12) {
                    VStack(spacing: 10) {
                        top
                        Spacer(minLength: 0)
                        ViewThatFits(in: .vertical) {
                            bottom
                            ScrollView { bottom }
                        }
                    }
                    .frame(width: Self.column)
                    Spacer(minLength: 0)
                    VStack(alignment: .trailing, spacing: 8) {
                        Spacer(minLength: 0)
                        sideButtons
                        credit
                    }
                }
                .padding(.vertical, 8)
            } else {
                VStack(spacing: 10) {
                    VStack(spacing: 10) { top }
                        .background(GeometryReader { g in
                            Color.clear.onAppear { topHeight = g.size.height }.onChange(of: g.size.height) { topHeight = $0 }
                        })
                    Spacer()
                    HStack(alignment: .bottom) {
                        credit
                        Spacer()
                        sideButtons
                    }
                    bottom
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
            }
        }
        .sheet(item: $sheet) { which in
            switch which {
            case .search: SearchView()
            case .settings: SettingsView()
            case .map: MapOptionsView()
            case .band:
                NavigationStack {
                    BandView().toolbar { ToolbarItem(placement: .confirmationAction) { Button("Xong") { sheet = nil } } }
                }
            }
        }
        .alert("GNavi", isPresented: Binding(get: { model.message != nil }, set: { if !$0 { model.message = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(model.message ?? "") }
        .alert("Đi tiếp chuyến trước?", isPresented: Binding(get: { model.resumable != nil }, set: { if !$0 { model.resumable = nil } })) {
            Button("Đi tiếp") { model.resume() }
            Button("Thôi", role: .cancel) { model.forgetResume() }
        } message: { Text("Chuyến tới \(model.resumable?.destination.name ?? "") bị ngắt giữa chừng.") }
        .onChange(of: model.searchFor) { if $0 != nil { sheet = .search } }
        // A trial may start from the page of the Band.
        .onChange(of: model.isTrial) { if $0 { sheet = nil } }
    }

    @ViewBuilder private var top: some View {
        switch model.stage {
        case .driving: DrivingTop()
        case .choosing: EmptyView()
        case .roaming:
            searchBar
            RoamingTop()
        default: searchBar
        }
    }
    @ViewBuilder private var bottom: some View {
        switch model.stage {
        case .browse:
            VStack(spacing: 10) {
                Button { model.startRoaming() } label: {
                    Label("Chạy không có tuyến", systemImage: "speedometer").font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity).padding(.vertical, 12).background(.regularMaterial, in: Capsule())
                }
                .foregroundStyle(Color.primary)
                LayerBar()
            }
        case .place(let p): PlaceCard(place: p)
        case .choosing(let trip): RouteCard(trip: trip)
        case .driving, .roaming: DrivingBottom()
        }
    }
    private var credit: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !model.isRiding, let camera = model.camera { CameraBadge(alert: camera) }
            Link("OpenFreeMap © OpenMapTiles Data from OpenStreetMap", destination: URL(string: "https://www.openstreetmap.org/copyright")!)
                .font(.caption2).foregroundStyle(Color.secondary).lineLimit(1).minimumScaleFactor(0.7)
                .padding(.horizontal, 6).padding(.vertical, 2).background(.thinMaterial, in: Capsule())
        }
    }

    private var searchBar: some View {
        HStack(spacing: 8) {
            Button { sheet = .search } label: {
                HStack {
                    Image(systemName: "magnifyingglass")
                    Text("Bạn muốn đi đâu?")
                    Spacer()
                }
                .foregroundStyle(Color.secondary)
                .padding(14)
                .contentShape(Rectangle())
            }
            BandButton { sheet = .band }
            Button { sheet = .settings } label: { Image(systemName: "gearshape.fill").foregroundStyle(Color.secondary).padding(12) }
                .accessibilityLabel("Cài đặt")
        }
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
        .overlay(alignment: .bottom) {
            if model.locationDenied {
                Button("Bật quyền vị trí để chỉ đường") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                }
                .font(.footnote.bold()).padding(8).background(.orange, in: Capsule()).foregroundStyle(.black).offset(y: 40)
            }
        }
    }

    private var sideButtons: some View {
        VStack(spacing: 10) {
            if !model.isRiding { roundButton("square.3.layers.3d", "Kiểu bản đồ") { sheet = .map } }
            roundButton(model.following ? "location.fill" : "location", "Về vị trí của tôi") { model.following = true }
        }
    }
    private func roundButton(_ symbol: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).font(.title3).frame(width: 50, height: 50).background(.regularMaterial, in: Circle()) }
            .accessibilityLabel(label)
    }
}

struct BandButton: View {
    @EnvironmentObject var band: BandManager
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: band.state == .ready ? "applewatch.radiowaves.left.and.right" : "applewatch")
                .foregroundStyle(band.state == .ready ? Color.green : .secondary)
        }
        .accessibilityLabel(band.state == .ready ? "Vòng tay đã kết nối" : "Kết nối vòng tay")
    }
}

struct LayerBar: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        HStack {
            chip(.fuel, "Trạm xăng", "fuelpump.fill", .orange)
            chip(.charging, "Trạm sạc", "bolt.fill", .green)
            chip(.camera, "Camera", "camera.fill", .red)
        }
    }
    private func chip(_ kind: PlaceKind, _ title: String, _ symbol: String, _ colour: Color) -> some View {
        let on = model.layers.contains(kind)
        return Button {
            if on { model.layers.remove(kind) } else { model.layers.insert(kind) }
        } label: {
            Label(title, systemImage: symbol).font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity).padding(.vertical, 12)
                .background(on ? AnyShapeStyle(colour) : AnyShapeStyle(.regularMaterial), in: Capsule())
                .foregroundStyle(on ? .white : .primary)
        }
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

struct Card<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 12) { content }
            .padding(16).frame(maxWidth: .infinity, alignment: .leading)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20))
    }
}

struct PlaceCard: View {
    @EnvironmentObject var model: AppModel
    let place: SavedPlace
    var body: some View {
        Card {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(place.name).font(.title3.bold())
                    if !place.address.isEmpty { Text(place.address).font(.subheadline).foregroundStyle(.secondary) }
                    if let fix = model.fix { Text("Cách \(Say.short(Geo.distance(fix.coord, place.coord)))").font(.subheadline) }
                }
                Spacer()
                Button { model.library.toggleFavourite(place) } label: {
                    Image(systemName: model.library.isFavourite(place) ? "star.fill" : "star").font(.title3).foregroundStyle(.yellow)
                }
                .accessibilityLabel("Lưu địa điểm")
                Button { model.back() } label: { Image(systemName: "xmark.circle.fill").font(.title2).foregroundStyle(Color.secondary) }
                    .accessibilityLabel("Đóng")
            }
            Button { model.findRoutes(Trip(to: place)) } label: {
                Label("Chỉ đường", systemImage: "arrow.triangle.turn.up.right.diamond.fill").frame(maxWidth: .infinity).padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent)
        }
    }
}

struct RouteCard: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var settings: Settings
    let trip: Trip
    @State private var editing = false
    var body: some View {
        Card {
            HStack {
                Button { editing = true } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(trip.destination.name).font(.headline).foregroundStyle(Color.primary).lineLimit(1)
                        Text(way).font(.subheadline).lineLimit(1)
                    }
                }
                .accessibilityLabel("Sửa điểm đi và điểm dừng")
                .sheet(isPresented: $editing) { TripEditor(trip: trip) }
                Spacer()
                Button { model.back() } label: { Image(systemName: "xmark.circle.fill").font(.title2).foregroundStyle(Color.secondary) }
                    .accessibilityLabel("Đóng")
            }
            Picker("Phương tiện", selection: $settings.vehicle) {
                Text("Xe máy").tag(Vehicle.motorbike)
                Text("Ô tô").tag(Vehicle.car)
                Text("Xe điện, 50cc").tag(Vehicle.moped)
            }
            .pickerStyle(.segmented)
            .onChange(of: settings.vehicle) { _ in model.findRoutes(trip) }
            if model.loading {
                HStack { ProgressView(); Text(model.fix == nil ? "Đang chờ GPS…" : "Đang tìm đường…") }.frame(maxWidth: .infinity).padding()
            }
            ForEach(Array(model.routes.enumerated()), id: \.offset) { i, r in
                Button { model.chosen = i } label: {
                    HStack {
                        VStack(alignment: .leading) {
                            Text(Say.duration(r.seconds)).font(.title3.bold())
                            Text(notes(r)).font(.footnote).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(Say.short(r.length)).font(.headline)
                    }
                    .padding(10)
                    .background(i == model.chosen ? Color.blue.opacity(0.2) : .clear, in: RoundedRectangle(cornerRadius: 12))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            if let route = model.route {
                if model.ownRoutes { Label("Tìm trên máy, không dùng mạng", systemImage: "iphone").font(.subheadline).foregroundStyle(.secondary) }
                Button { model.startDriving() } label: {
                    Label("Bắt đầu", systemImage: "location.north.fill").font(.headline).frame(maxWidth: .infinity).padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                Button { model.tryRide() } label: { Label("Chạy thử 30 km/h, không cần di chuyển", systemImage: "play.circle").font(.subheadline) }
                RouteDownload(name: trip.destination.name, route: route).id(route.length)
            }
        }
    }
    private var way: String {
        let from = trip.start.map { "Từ \($0.name)" } ?? "Từ vị trí của tôi"
        return trip.stops.isEmpty ? from + " · Thêm điểm dừng" : from + " · \(trip.stops.count) điểm dừng"
    }
    private func notes(_ r: Route) -> String {
        let n = [r.hasToll ? "Có trạm thu phí" : nil, r.hasHighway ? "Có cao tốc" : nil, r.hasFerry ? "Có phà" : nil].compactMap { $0 }
        return n.isEmpty ? "Không thu phí" : n.joined(separator: " · ")
    }
}
