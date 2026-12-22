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
    @State private var searching = false
    @State private var problem: String?
    @FocusState private var focused: Bool
    @State private var setting: Library.Spot?

    var body: some View {
        NavigationStack {
            List {
                if SharedLink.read(text) != nil {
                    Button { openLink() } label: { Label("Mở địa điểm này", systemImage: "mappin") }
                } else if text.isEmpty {
                    if purpose?.here == true {
                        Button { purpose?.done(nil); dismiss() } label: { Label("Vị trí của tôi", systemImage: "location.fill") }
                    }
                    ForEach(Library.Spot.allCases, id: \.self) { spotRow($0) }
                    nearby(.fuel, "Trạm xăng gần đây", "fuelpump.fill")
                    nearby(.charging, "Trạm sạc gần đây", "bolt.fill")
                    section("Đã lưu", model.library.favourites, "star.fill")
                    section("Gần đây", model.library.recents, "clock")
                    if !model.library.recents.isEmpty { Button("Xoá lịch sử", role: .destructive) { model.library.clearRecents() } }
                } else {
                    if searching { HStack { ProgressView(); Text("Đang tìm…") } }
                    if let problem { Text(problem).foregroundStyle(.secondary) }
                    ForEach(results) { row($0, "mappin.circle.fill") }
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
                .padding(12).background(.quaternary, in: RoundedRectangle(cornerRadius: 12)).padding(.horizontal).padding(.vertical, 6).background(.bar)
            }
            .navigationTitle(purpose?.title ?? "Tìm nơi đến").navigationBarTitleDisplayMode(.inline)
            .sheet(item: $setting) { spot in
                SearchView(purpose: Purpose(title: "Đặt \(spot.title)", here: true) { place in
                    let here = model.fix.map { SavedPlace(name: spot.title, address: "", coord: $0.coord) }
                    if let place = place ?? here { model.library.set(spot, place) }
                })
            }
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Đóng") { dismiss() } } }
            .onAppear {
                // A shared link that only has a name lands here with its words filled in.
                if let words = model.searchFor { text = words; model.searchFor = nil } else { focused = true }
            }
            // Restarts on every keystroke, so only a pause in typing sends a request.
            .task(id: text) { await search() }
        }
    }

    private func search() async {
        let query = text.trimmingCharacters(in: .whitespacesAndNewlines)
        problem = nil
        guard query.count >= 2, SharedLink.read(query) == nil else { results = []; searching = false; return }
        do {
            try await Task.sleep(nanoseconds: 400_000_000)
            searching = true
            let here = model.fix?.coord
            let found: [SavedPlace]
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
            results = found
            if found.isEmpty { problem = "Không tìm thấy. Thử tên khác hoặc nhấn giữ trên bản đồ." }
            searching = false
        } catch {
            guard !Task.isCancelled else { return }
            searching = false
            problem = error.localizedDescription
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
        let place = model.library.spots[spot]
        return Button { if let place { choose(SavedPlace(name: spot.title, address: place.address.isEmpty ? place.name : place.address, coord: place.coord)) } else { setting = spot } } label: {
            HStack {
                Image(systemName: spot.symbol).foregroundStyle(.green).frame(width: 28)
                VStack(alignment: .leading) {
                    Text(spot.title).foregroundStyle(.primary)
                    Text(place.map { $0.name == spot.title ? "Đã lưu" : $0.name } ?? "Chưa đặt").font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                if let fix = model.fix, let place { Text(Say.short(Geo.distance(fix.coord, place.coord))).font(.footnote).foregroundStyle(.secondary) }
            }
        }
        .swipeActions {
            if place != nil {
                Button("Xoá", role: .destructive) { model.library.set(spot, nil) }
                Button("Đổi") { setting = spot }
            }
        }
    }
    @ViewBuilder private func section(_ title: String, _ places: [SavedPlace], _ symbol: String) -> some View {
        if !places.isEmpty { Section(title) { ForEach(places) { row($0, symbol) } } }
    }
    private func row(_ p: SavedPlace, _ symbol: String) -> some View {
        Button { choose(p) } label: {
            HStack {
                Image(systemName: symbol).foregroundStyle(.green).frame(width: 28)
                VStack(alignment: .leading) {
                    Text(p.name).foregroundStyle(.primary)
                    if !p.address.isEmpty { Text(p.address).font(.footnote).foregroundStyle(.secondary).lineLimit(2) }
                }
                Spacer()
                if let fix = model.fix { Text(Say.short(Geo.distance(fix.coord, p.coord))).font(.footnote).foregroundStyle(.secondary) }
            }
        }
    }
    private func nearby(_ kind: PlaceKind, _ title: String, _ symbol: String) -> some View {
        NavigationLink {
            NearbyView(kind: kind, title: title, symbol: symbol) { choose($0) }
        } label: { Label(title, systemImage: symbol) }
    }
}

struct NearbyView: View {
    @EnvironmentObject var model: AppModel
    let kind: PlaceKind
    let title: String
    let symbol: String
    let choose: (SavedPlace) -> Void
    var body: some View {
        let found = model.fix.map { Array(model.places.near($0.coord, meters: 20_000, kinds: [kind]).prefix(50)) } ?? []
        List {
            ForEach(found, id: \.place.id) { item in
                let p = SavedPlace(item.place)
                Button { choose(p) } label: {
                    HStack {
                        Image(systemName: symbol).foregroundStyle(.green).frame(width: 28)
                        VStack(alignment: .leading) { Text(p.name).foregroundStyle(.primary); Text(p.address).font(.footnote).foregroundStyle(.secondary) }
                        Spacer()
                        Text(Say.short(item.meters)).font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
            if found.isEmpty { Text(model.fix == nil ? "Đang chờ GPS…" : "Không có điểm nào trong 20 km.").foregroundStyle(.secondary) }
        }
        .navigationTitle(title)
    }
}
