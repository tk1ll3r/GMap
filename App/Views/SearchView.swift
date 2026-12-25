import NavCore
import SwiftUI

struct SearchView: View {
    /// What the chosen place is for. Without it the place opens on the map.
    struct Purpose {
        let title: String
        /// Offers "my position" as well, passed on as nil.
        var here = false
        let done: (SavedPlace?) -> Void
    }
    var purpose: Purpose?

    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var results: [SavedPlace] = []
    /// What the app knows by itself about a house number: there at once, and without a network.
    @State private var doors: [SavedPlace] = []
    @State private var searching = false
    @State private var problem: String?
    @FocusState private var focused: Bool
    /// What came with a shared link, as long as its words stand in the field.
    @State private var shared: AppModel.SharedWords?
    @State private var guiding = false
    @State private var setting: Library.Spot?

    var body: some View {
        NavigationStack {
            List {
                if SharedLink.read(text) != nil {
                    Button { openLink() } label: { Label("Mở địa điểm này", systemImage: "mappin") }
                } else if text.isEmpty {
                    if purpose?.here == true {
                        Button { purpose?.done(nil); dismiss() } label: { PlaceRow(symbol: "location.fill", colour: .blue, name: "Vị trí của tôi", note: "") }
                    }
                    ForEach(Library.Spot.allCases, id: \.self) { spotRow($0) }
                    nearby(.fuel, "Trạm xăng gần đây", "fuelpump.fill", .orange)
                    nearby(.charging, "Trạm sạc gần đây", "bolt.car.fill", .green)
                    guide
                    section("Đã lưu", model.library.favourites, "star.fill", .yellow)
                    section("Gần đây", model.library.recents, "clock.fill", .gray)
                    if !model.library.recents.isEmpty { Button("Xoá lịch sử", role: .destructive) { model.library.clearRecents() } }
                } else {
                    if shared?.isFromLink == true { Text("Liên kết không cho biết nơi này nằm ở đâu. Chọn trong các kết quả dưới đây.").foregroundStyle(.secondary) }
                    ForEach(doors) { row($0, "signpost.right.fill", .blue) }
                    if searching { HStack { ProgressView(); Text("Đang tìm…") } }
                    if let problem { Text(problem).foregroundStyle(.secondary) }
                    ForEach(results) { row($0, "mappin", .red) }
                    if !searching { guide }
                }
            }
            .listStyle(.plain)
            .safeAreaInset(edge: .top) {
                HStack {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("Tên, địa chỉ hoặc liên kết bản đồ", text: $text).focused($focused).autocorrectionDisabled().submitLabel(.search)
                    if !text.isEmpty {
                        Button { text = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Color.secondary) }.accessibilityLabel("Xoá")
                    }
                }
                .padding(.horizontal, 14).frame(minHeight: 50).background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .padding(.horizontal, 16).padding(.vertical, 6).background(.bar)
            }
            .navigationTitle(purpose?.title ?? "Tìm nơi đến").navigationBarTitleDisplayMode(.inline)
            .sheet(item: $setting) { SpotPicker(spot: $0) }
            .sheet(isPresented: $guiding) { GoogleMapsGuide(words: address ?? text) }
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Đóng") { dismiss() } } }
            .onAppear {
                // A shared link that only has a name lands here with its words filled in.
                if model.searchFor != nil { takeShared() } else { focused = true }
            }
            // It may also come while this page is open.
            .onChange(of: model.searchFor) { if $0 != nil { takeShared() } }
            .onChange(of: text) { if $0 != shared?.words { shared = nil } }
            // Restarts on every keystroke, so only a pause in typing sends a request.
            .task(id: text) { await search() }
        }
    }

    /// The whole line of a shared link, while only the best words of it stand in the field.
    private var address: String? { shared.flatMap { $0.full.isEmpty ? nil : $0.full } }
    private func takeShared() {
        shared = model.searchFor
        text = shared?.words ?? ""
        model.searchFor = nil
        guiding = false
    }
    /// Google knows shops and houses that OpenStreetMap does not. What is shared from there opens on the map, so not while a stop is being chosen.
    @ViewBuilder private var guide: some View {
        if purpose == nil {
            Button { guiding = true } label: {
                PlaceRow(symbol: "square.and.arrow.up", colour: .indigo, name: "Tìm bằng Google Maps", note: "Không thấy nơi cần đến? Tìm bên đó rồi chia sẻ sang GNavi")
            }
        }
    }

    private func search() async {
        let query = text.trimmingCharacters(in: .whitespacesAndNewlines)
        problem = nil
        guard query.count >= 2, SharedLink.read(query) == nil else { results = []; doors = []; searching = false; return }
        let known = await model.doors(address ?? query).map { SavedPlace(name: $0.name, address: $0.note, coord: $0.coord) }
        guard !Task.isCancelled else { return }
        doors = known
        do {
            try await Task.sleep(nanoseconds: 400_000_000)
            searching = true
            let here = model.moment.fix?.coord
            let found: [SearchHit]
            do { found = try await Services.within(model.offline.areas.isEmpty ? 40 : 6) { try await Services.search(query, near: here) } } catch {
                // The stored map knows names as well.
                let own = Task.isCancelled ? [] : await OfflineNames.shared.find(query, near: here)
                guard !own.isEmpty else { throw error }
                guard !Task.isCancelled else { return }
                results = own
                searching = false
                problem = "Không hỏi được máy chủ. Kết quả lấy từ bản đồ đã tải."
                return
            }
            guard !Task.isCancelled else { return }
            (doors, results) = SearchOrder.merge(known, SearchOrder.sort(found, words: query, near: here), words: query)
            if found.isEmpty, doors.isEmpty { problem = "Không tìm thấy. Thử tên khác hoặc nhấn giữ trên bản đồ." }
            searching = false
        } catch {
            guard !Task.isCancelled else { return }
            searching = false
            problem = doors.isEmpty ? error.localizedDescription : "Không hỏi được máy chủ. Số nhà lấy từ dữ liệu trong máy."
        }
    }

    private func choose(_ place: SavedPlace) {
        if let purpose { purpose.done(place) } else { model.show(place) }
        dismiss()
    }
    private func openLink() {
        guard let purpose else { model.open(text: text); return dismiss() }
        Task {
            do {
                purpose.done(try await model.place(from: text))
                dismiss()
            } catch { problem = error.localizedDescription }
        }
    }
    private func spotRow(_ spot: Library.Spot) -> some View {
        let place = model.library.place(spot)
        return Button { if let place { choose(place) } else { setting = spot } } label: {
            PlaceRow(symbol: spot.symbol, colour: .blue, name: spot.title, note: model.library.note(spot), coord: place?.coord)
        }
        .swipeActions {
            if place != nil {
                Button("Xoá", role: .destructive) { model.library.set(spot, nil) }
                Button("Đổi") { setting = spot }
            }
        }
    }
    @ViewBuilder private func section(_ title: String, _ places: [SavedPlace], _ symbol: String, _ colour: Color) -> some View {
        if !places.isEmpty { Section(title) { ForEach(places) { row($0, symbol, colour) } } }
    }
    private func row(_ p: SavedPlace, _ symbol: String, _ colour: Color) -> some View {
        Button { choose(p) } label: { PlaceRow(symbol: symbol, colour: colour, name: p.name, note: p.address, coord: p.coord) }
    }
    private func nearby(_ kind: PlaceKind, _ title: String, _ symbol: String, _ colour: Color) -> some View {
        NavigationLink {
            NearbyView(kind: kind, title: title, symbol: symbol, colour: colour) { choose($0) }
        } label: { PlaceRow(symbol: symbol, colour: colour, name: title, note: "") }
    }
}

struct NearbyView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var moment: RideMoment
    let kind: PlaceKind
    let title: String
    let symbol: String
    let colour: Color
    let choose: (SavedPlace) -> Void
    var body: some View {
        let found = moment.fix.map { Array(model.places.near($0.coord, meters: 20_000, kinds: [kind]).prefix(50)) } ?? []
        List {
            ForEach(found, id: \.place.id) { item in
                let p = SavedPlace(item.place)
                Button { choose(p) } label: { PlaceRow(symbol: symbol, colour: colour, name: p.name, note: p.address, coord: p.coord) }
            }
            if found.isEmpty { Text(moment.fix == nil ? "Đang chờ GPS…" : "Không có điểm nào trong 20 km.").foregroundStyle(.secondary) }
        }
        .listStyle(.plain)
        .navigationTitle(title)
    }
}
