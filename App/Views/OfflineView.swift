import BandMap
import MapLibre
import NavCore
import SwiftUI

private let vietnamese = Locale(identifier: "vi_VN")
private func count(_ n: Int) -> String { n.formatted(.number.locale(vietnamese)) }
private func size(_ bytes: Int) -> String { bytes < 1_000_000 ? "dưới 1 MB" : count(bytes / 1_000_000) + " MB" }

/// What the app needs to work without a network, and signs of the rider's own.
struct OfflineView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var offline: OfflineMaps
    @EnvironmentObject var roads: RoadFiles
    @EnvironmentObject var settings: Settings
    @State private var choosing = false
    @State private var picking = false

    var body: some View {
        Form {
            Section {
                ForEach(offline.areas) { AreaRow(area: $0) }
                Button { choosing = true } label: { Label("Thêm vùng", systemImage: "plus") }.disabled(offline.download != nil)
                if let problem = offline.problem { Text(problem).font(.footnote).foregroundStyle(.red) }
            } header: { Text("Bản đồ") } footer: {
                Text("Vùng đã tải dùng cho bản đồ trên iPhone, bản đồ trên vòng và ô tìm kiếm. Để tải dọc theo một chuyến, tìm đường rồi bấm “Tải bản đồ dọc tuyến”.")
            }
            Section {
                ForEach(roads.files) { file in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(file.roads?.name ?? file.url.lastPathComponent)
                        Text(file.problem ?? "Bản đồ ngày \(file.roads?.date ?? "") · \(size(file.bytes))").font(.footnote)
                            .foregroundStyle(file.problem == nil ? Color.secondary : .red)
                    }
                    .swipeActions { Button("Xoá", role: .destructive) { roads.delete(file) } }
                }
                Button { picking = true } label: {
                    if roads.copying { HStack(spacing: 10) { ProgressView(); Text("Đang chép…") } } else { Label("Chọn tệp dữ liệu đường", systemImage: "folder") }
                }
                .disabled(roads.copying)
                if let problem = roads.problem { Text(problem).font(.footnote).foregroundStyle(.red) }
                if roads.files.contains(where: { $0.roads != nil }) { Toggle("Luôn tìm đường trên máy", isOn: $settings.ownRoads) }
            } header: { Text("Tìm đường") } footer: {
                Text("Khi mất mạng hoặc máy chủ không trả lời, GNavi tìm đường bằng các tệp này, tên dạng GNavi-mien-nam-….tar. "
                     + "Cắm iPhone vào máy tính rồi chép tệp vào thư mục GNavi, hoặc chọn tệp đã có trong ứng dụng Tệp.")
            }
            Section {
                ForEach(signs.files) { file in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(file.signs?.source ?? file.url.lastPathComponent)
                        Text(file.signs.map { "\(count($0.count)) biển" } ?? SignFiles.notSigns).font(.footnote)
                            .foregroundStyle(file.signs == nil ? Color.red : .secondary)
                    }
                    .swipeActions { if file.url != SignFiles.builtIn { Button("Xoá", role: .destructive) { signs.delete(file) } } }
                }
                Button { picking = true } label: { Label("Chọn tệp biển báo", systemImage: "folder") }
                if let problem = signs.problem { Text(problem).font(.footnote).foregroundStyle(.red) }
            } header: { Text("Biển báo của bạn") } footer: {
                Text("GNavi vẽ thêm các biển trong tệp này khi bạn bật Biển báo trên bản đồ. Tệp có đuôi .json, cách làm có trong trang GitHub của GNavi.")
            }
        }
        .navigationTitle("Bản đồ offline").navigationBarTitleDisplayMode(.inline)
        .task {
            await roads.scan()
            await signs.scan()
            await offline.measure()
        }
        .sheet(isPresented: $choosing) { AreaPicker() }
        // One for both kinds: a second one on the same screen would not open.
        .fileImporter(isPresented: $picking, allowedContentTypes: [RoadFiles.type, SignFiles.type]) {
            guard case .success(let url) = $0 else { return }
            if url.pathExtension.lowercased() == "json" { signs.copy(url) } else { roads.copy(url) }
        }
    }
    private var signs: SignFiles { model.signFiles }
}

private struct AreaRow: View {
    @EnvironmentObject var offline: OfflineMaps
    let area: OfflineArea
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(area.name)
                Spacer()
                if running != nil {
                    Button("Dừng") { offline.stop() }
                } else if area.finishedAt == nil {
                    Button("Tải tiếp") { offline.start(area.id) }.disabled(offline.download != nil)
                } else if isOld {
                    Button("Cập nhật") { offline.renew(area.id) }.disabled(offline.download != nil)
                }
            }
            .buttonStyle(.borderless)
            if let running {
                ProgressView(value: Double(running.done), total: Double(max(running.total, 1)))
                Text(running.total == 0 ? "Đang chuẩn bị…" : "\(count(running.done)) / \(count(running.total)) ô").font(.footnote).foregroundStyle(.secondary)
            } else {
                Text(state).font(.footnote).foregroundStyle(.secondary)
            }
        }
        .swipeActions {
            Button("Xoá", role: .destructive) { offline.delete(area.id) }
            if area.finishedAt != nil { Button("Cập nhật") { offline.renew(area.id) }.disabled(offline.download != nil) }
        }
    }
    private var running: OfflineMaps.Download? { offline.download.flatMap { $0.area == area.id ? $0 : nil } }
    /// After this the map asks the network first again.
    private var isOld: Bool { (area.finishedAt?.timeIntervalSinceNow ?? 0) < -30 * 86400 }
    private var state: String {
        let bytes = offline.sizes[area.id].map { " · " + size($0) } ?? ""
        guard let done = area.finishedAt else { return "Chưa tải xong" + bytes }
        return "Tải ngày " + done.formatted(.dateTime.day().month().year().locale(vietnamese)) + bytes
    }
}

/// A map under a frame: what is inside the frame gets stored.
struct AreaPicker: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var offline: OfflineMaps
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var area: OfflineArea?
    private static let margin = 24.0

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                FrameMap(start: model.moment.fix?.coord, margin: Self.margin) { area = OfflineArea(name: "", $0, $1) }
                    .overlay {
                        RoundedRectangle(cornerRadius: 12).strokeBorder(.blue, lineWidth: 3).padding(Self.margin).allowsHitTesting(false)
                    }
                VStack(alignment: .leading, spacing: 12) {
                    Text(about).font(.subheadline).foregroundStyle(fits ? Color.secondary : .red)
                    TextField("Tên vùng, ví dụ Đà Lạt", text: $name).submitLabel(.done).field()
                    Button {
                        guard var area else { return }
                        let words = name.trimmingCharacters(in: .whitespaces)
                        area.name = words.isEmpty ? "Vùng \(offline.areas.count + 1)" : words
                        offline.add(area)
                        dismiss()
                    } label: { Label("Tải vùng này", systemImage: "arrow.down.circle.fill") }
                        .buttonStyle(MainButton()).disabled(!fits)
                }
                .padding(16)
            }
            .navigationTitle("Thêm vùng").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Đóng") { dismiss() } } }
        }
        .interactiveDismissDisabled()
    }
    private var fits: Bool { area.map { $0.count <= OfflineArea.mostEver } ?? false }
    private var about: String {
        guard let area else { return "Kéo bản đồ để chọn vùng." }
        let (width, height) = area.size
        let frame = "\(count(Int(width / 1000))) × \(count(Int(height / 1000))) km, \(count(area.count)) ô bản đồ."
        if !fits { return frame + " Vùng này quá lớn, hãy phóng gần lại." }
        return area.rounds > 1 ? frame + " Mỗi lần tải được \(count(OfflineArea.mostTiles)) ô, nên cần bấm tải \(area.rounds) lần." : frame
    }
}

private struct FrameMap: UIViewRepresentable {
    let start: Coord?
    let margin: Double
    /// Two corners of what the frame shows.
    let changed: (Coord, Coord) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeUIView(context: Context) -> MLNMapView {
        let map = MLNMapView(frame: .zero, styleJSON: StyleStore.style(MapChoice(style: .bright, buildings: false, terrain: false)))
        map.delegate = context.coordinator
        map.logoView.isHidden = true
        map.allowsRotating = false
        map.allowsTilting = false
        let centre = start ?? Coord(10.7767, 106.7032)
        map.setCenter(centre.cl, zoomLevel: 9.5, animated: false)
        return map
    }
    func updateUIView(_ map: MLNMapView, context: Context) { context.coordinator.parent = self }

    @MainActor
    final class Coordinator: NSObject, MLNMapViewDelegate {
        var parent: FrameMap
        init(_ parent: FrameMap) { self.parent = parent }
        private func tell(_ map: MLNMapView) {
            let frame = map.bounds.insetBy(dx: parent.margin, dy: parent.margin)
            guard frame.width > 0, frame.height > 0 else { return }
            let box = map.convert(frame, toCoordinateBoundsFrom: map)
            parent.changed(Coord(box.sw.latitude, box.sw.longitude), Coord(box.ne.latitude, box.ne.longitude))
        }
        nonisolated func mapView(_ map: MLNMapView, regionDidChangeAnimated animated: Bool) { MainActor.assumeIsolated { tell(map) } }
        nonisolated func mapViewDidFinishLoadingMap(_ map: MLNMapView) { MainActor.assumeIsolated { tell(map) } }
    }
}

/// Stores the map along the route on screen.
struct RouteDownload: View {
    @EnvironmentObject var offline: OfflineMaps
    let name: String
    let route: Route
    @State private var area: OfflineArea?
    @State private var missing: Int?

    var body: some View {
        // Never empty: a view without content would not look for what is missing.
        HStack(spacing: 10) {
            if let running = offline.download {
                HStack(spacing: 8) {
                    ProgressView()
                    Text(running.area == area?.id && running.total > 0 ? "Đang tải bản đồ: \(count(running.done)) / \(count(running.total)) ô" : "Đang tải bản đồ…")
                }
                .foregroundStyle(.secondary)
            } else if missing == 0 {
                Label("Bản đồ dọc tuyến đã có trên máy", systemImage: "checkmark.circle").foregroundStyle(.secondary)
            } else {
                Chip(title: "Tải bản đồ dọc tuyến", symbol: "arrow.down.circle") {
                    guard let area else { return }
                    if offline.areas.contains(where: { $0.id == area.id }) { offline.start(area.id) } else { offline.add(area) }
                }
                .disabled(missing == nil)
            }
            if let problem = offline.problem { Text(problem).foregroundStyle(.red) }
        }
        .font(.subheadline).lineLimit(1).frame(minHeight: 44)
        // Looks again after a download.
        .task(id: offline.download == nil) {
            let area = self.area ?? OfflineArea(name: name, along: route)
            let found = await Task.detached(priority: .utility) { OfflineFiles.missing(area).missing.count }.value
            guard !Task.isCancelled else { return }
            self.area = area
            missing = found
        }
    }
}
