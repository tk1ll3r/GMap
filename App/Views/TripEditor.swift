import NavCore
import SwiftUI

/// Where the trip starts, what it passes and where it ends.
struct TripEditor: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State var trip: Trip
    @State private var choosing: Choice?

    private enum Choice: Identifiable {
        case start, stop, destination
        var id: Self { self }
        var title: String {
            switch self {
            case .start: return "Chọn điểm đi"
            case .stop: return "Thêm điểm dừng"
            case .destination: return "Chọn nơi đến"
            }
        }
    }

    var body: some View {
        NavigationStack {
            List {
                Section("Điểm đi") { row(trip.start?.name ?? "Vị trí của tôi", trip.start?.address ?? "", "location.fill", .blue) { choosing = .start } }
                Section {
                    ForEach(trip.stops) { stop in
                        label(stop.name, stop.address, "mappin.circle.fill", .orange)
                    }
                    .onMove { trip.stops.move(fromOffsets: $0, toOffset: $1) }
                    .onDelete { trip.stops.remove(atOffsets: $0) }
                    if trip.stops.count < Trip.maxStops {
                        Button { choosing = .stop } label: { Label("Thêm điểm dừng", systemImage: "plus") }
                    }
                } header: { Text("Điểm dừng") } footer: {
                    Text(trip.stops.isEmpty ? "Tối đa \(Trip.maxStops) điểm. Tuyến đi qua từng điểm theo thứ tự." : "Kéo để đổi thứ tự.")
                }
                Section("Nơi đến") { row(trip.destination.name, trip.destination.address, "flag.checkered", .green) { choosing = .destination } }
            }
            .environment(\.editMode, .constant(trip.stops.isEmpty ? .inactive : .active))
            .navigationTitle("Điểm đi và điểm dừng").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Huỷ") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Tìm đường") { model.findRoutes(trip); dismiss() }.bold() }
            }
            .sheet(item: $choosing) { choice in
                SearchView(purpose: .init(title: choice.title, here: choice == .start) { place in
                    switch choice {
                    case .start: trip.start = place
                    // A new identity: the same place may be passed twice.
                    case .stop: if let p = place { trip.stops.append(SavedPlace(name: p.name, address: p.address, coord: p.coord)) }
                    case .destination: if let place { trip.destination = place }
                    }
                })
            }
        }
    }
    private func row(_ name: String, _ address: String, _ symbol: String, _ colour: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) { label(name, address, symbol, colour) }
    }
    private func label(_ name: String, _ address: String, _ symbol: String, _ colour: Color) -> some View {
        HStack {
            Image(systemName: symbol).foregroundStyle(colour).frame(width: 28)
            VStack(alignment: .leading) {
                Text(name).foregroundStyle(Color.primary).lineLimit(1)
                if !address.isEmpty { Text(address).font(.footnote).foregroundStyle(.secondary).lineLimit(1) }
            }
        }
    }
}
