import NavCore
import SwiftUI

struct SearchView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var results: [SavedPlace] = []
    @State private var searching = false
    @State private var problem: String?
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            List {
                if SharedLink.read(text) != nil {
                    Button { model.open(text: text); dismiss() } label: { Label("Mở địa điểm này", systemImage: "mappin") }
                } else if text.isEmpty {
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
                        Button { text = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }.accessibilityLabel("Xoá")
                    }
                }
                .padding(12).background(.quaternary, in: RoundedRectangle(cornerRadius: 12)).padding(.horizontal).padding(.vertical, 6).background(.bar)
            }
            .navigationTitle("Tìm nơi đến").navigationBarTitleDisplayMode(.inline)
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
            let found = try await Services.search(query, near: model.fix?.coord)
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

    @ViewBuilder private func section(_ title: String, _ places: [SavedPlace], _ symbol: String) -> some View {
        if !places.isEmpty { Section(title) { ForEach(places) { row($0, symbol) } } }
    }
    private func row(_ p: SavedPlace, _ symbol: String) -> some View {
        Button { model.show(p); dismiss() } label: {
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
            NearbyView(kind: kind, title: title, symbol: symbol) { model.show($0); dismiss() }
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
