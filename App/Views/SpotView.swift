import MapLibre
import NavCore
import SwiftUI

/// Home and work in the Settings: where they are, and the way to change that.
struct SpotsPage: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        Form {
            Section {
                ForEach(Library.Spot.allCases) { spot in
                    NavigationLink { SpotEditor(spot: spot) } label: {
                        PlaceRow(symbol: spot.symbol, colour: .blue, name: spot.title, note: model.library.note(spot), coord: model.library.spots[spot]?.coord)
                    }
                }
            } footer: { Text("Dùng cho nút Nhà và Cơ quan trong tab Dẫn đường, và khi lắc cổ tay để về nhà. Chỉ lưu trên iPhone này.") }
        }
        .navigationTitle("Nhà và cơ quan").navigationBarTitleDisplayMode(.inline)
    }
}

/// The same over another screen.
struct SpotSheet: View {
    @Environment(\.dismiss) private var dismiss
    let spot: Library.Spot
    var done: () -> Void = {}
    var body: some View {
        NavigationStack {
            SpotEditor(spot: spot, done: done).toolbar { ToolbarItem(placement: .cancellationAction) { Button("Đóng") { dismiss() } } }
        }
    }
}

/// Where home or work is: the map is pulled along under a pin that stands still.
struct SpotEditor: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var moment: RideMoment
    @EnvironmentObject var settings: Settings
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dismiss) private var dismiss
    @Environment(\.verticalSizeClass) private var height
    let spot: Library.Spot
    var done: () -> Void = {}

    /// Where the map is sent, until a hand moves it, and where the pin stands by now.
    @State private var target: Coord?
    @State private var pin: Coord?
    /// A name and an address, with the place they belong to.
    @State private var words: SavedPlace?
    @State private var searching = false
    @State private var removing = false

    var body: some View {
        let layout = height == .compact ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
        layout {
            ZStack {
                PinMap(target: target, choice: MapChoice(style: settings.style(scheme), buildings: false, terrain: false)) { (pin, target) = ($0, nil) }
                    .accessibilityLabel("Bản đồ, kéo để dời ghim")
                Image(systemName: "mappin").font(.system(size: 44, weight: .bold)).foregroundStyle(.red).shadow(radius: 3)
                    // Its tip is on the spot, not its middle.
                    .alignmentGuide(VerticalAlignment.center) { $0[.bottom] }
                    .allowsHitTesting(false).accessibilityHidden(true)
            }
            .overlay(alignment: .bottomLeading) { Text("© OpenStreetMap").font(.caption2).foregroundStyle(.secondary).padding(6).allowsHitTesting(false) }
            .clipped()
            card.frame(maxWidth: height == .compact ? 340 : .infinity)
        }
        .background(Color.ground)
        .navigationTitle("Vị trí \(spot.title)").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                if model.library.spots[spot] != nil { Button("Xoá", role: .destructive) { removing = true } }
            }
        }
        .confirmationDialog("Xoá vị trí \(spot.title)?", isPresented: $removing, titleVisibility: .visible) {
            Button("Xoá vị trí", role: .destructive) { model.library.set(spot, nil); leave() }
        }
        .sheet(isPresented: $searching) {
            SearchView(purpose: .init(title: "Tìm \(spot.title)") { place in
                guard let place else { return }
                words = place
                go(place.coord)
            })
        }
        .onAppear {
            guard target == nil else { return }
            words = model.library.spots[spot]
            if let start = words?.coord ?? moment.fix?.coord { go(start) }
        }
        .task(id: pin) { await name() }
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline).lineLimit(2)
                Text(detail).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
            }
            .accessibilityElement(children: .combine)
            SideRow {
                Chip(title: "Tìm địa chỉ", symbol: "magnifyingglass") { searching = true }
                if let fix = moment.fix { Chip(title: "Chỗ đang đứng", symbol: "location.fill") { go(fix.coord) } }
            }
            Button("Lưu vị trí \(spot.title)") { save() }.buttonStyle(MainButton()).disabled(pin == nil)
        }
        .padding(18).frame(maxWidth: .infinity, alignment: .leading)
    }
    private var title: String { pin == nil ? "Chưa có vị trí" : known?.name ?? "Đang tìm tên nơi này…" }
    private var detail: String {
        guard pin != nil else { return "Tìm địa chỉ, hoặc kéo bản đồ để ghim đứng đúng chỗ." }
        if let address = known?.address, !address.isEmpty { return address }
        return "Kéo bản đồ để ghim đứng đúng cửa nhà."
    }

    /// The words, as long as they are about the place under the pin.
    private var known: SavedPlace? { pin.flatMap { words?.moved(to: $0) } }
    private func go(_ c: Coord) {
        target = c
        pin = c
    }
    /// Starts again with every move, so that only a map that has come to rest sends a question.
    private func name() async {
        guard let pin, known == nil else { return }
        try? await Task.sleep(nanoseconds: 600_000_000)
        guard !Task.isCancelled else { return }
        let found = await Services.name(of: pin)
        guard !Task.isCancelled else { return }
        words = SavedPlace(name: found.flatMap { $0.name.nonEmpty } ?? "Điểm đã chọn", address: found?.address ?? "", coord: pin, isLookedUp: true)
    }
    private func save() {
        guard let pin else { return }
        model.library.set(spot, known ?? SavedPlace(name: "Điểm đã chọn", address: String(format: "%.5f, %.5f", pin.lat, pin.lon), coord: pin, isLookedUp: true))
        leave()
    }
    private func leave() {
        done()
        dismiss()
    }
}

/// A plain map that says what is in its middle.
private struct PinMap: UIViewRepresentable {
    /// A new one moves the map there. nil: it stays where the hand has left it.
    let target: Coord?
    let choice: MapChoice
    let moved: (Coord) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(moved) }
    func makeUIView(context: Context) -> MLNMapView {
        let map = MLNMapView(frame: .zero, styleJSON: StyleStore.style(choice))
        map.delegate = context.coordinator
        map.logoView.isHidden = true
        map.attributionButton.isHidden = true
        map.automaticallyAdjustsContentInset = false
        map.allowsRotating = false
        map.allowsTilting = false
        map.setCenter(CLLocationCoordinate2D(latitude: 16.05, longitude: 107.5), zoomLevel: 4.6, animated: false)
        return map
    }
    func updateUIView(_ map: MLNMapView, context: Context) {
        context.coordinator.moved = moved
        guard context.coordinator.target != target else { return }
        context.coordinator.target = target
        guard let target else { return }
        map.setCenter(target.cl, zoomLevel: max(map.zoomLevel, 17), animated: context.coordinator.isPlaced)
        context.coordinator.isPlaced = true
    }

    @MainActor final class Coordinator: NSObject, MLNMapViewDelegate {
        var moved: (Coord) -> Void
        var target: Coord?
        /// The first place comes without a flight over half the country.
        var isPlaced = false
        init(_ moved: @escaping (Coord) -> Void) { self.moved = moved }
        private nonisolated static let byHand: MLNCameraChangeReason = [.gesturePan, .gesturePinch, .gestureZoomIn, .gestureZoomOut]
        nonisolated func mapView(_ map: MLNMapView, regionIsChangingWith reason: MLNCameraChangeReason) { tell(map, reason) }
        nonisolated func mapView(_ map: MLNMapView, regionDidChangeWith reason: MLNCameraChangeReason, animated: Bool) { tell(map, reason) }
        /// Only the rider's own hand moves the pin: a map on its way to a place passes many others.
        private nonisolated func tell(_ map: MLNMapView, _ reason: MLNCameraChangeReason) {
            guard !reason.isDisjoint(with: Self.byHand) else { return }
            MainActor.assumeIsolated {
                let c = map.centerCoordinate
                isPlaced = true
                // Not inside SwiftUI's own update pass.
                DispatchQueue.main.async { self.moved(Coord(c.latitude, c.longitude)) }
            }
        }
    }
}
