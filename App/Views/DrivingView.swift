import NavCore
import SwiftUI

extension Turn {
    var symbol: String {
        switch self {
        case .depart, .straight: return "arrow.up"
        case .slightLeft, .keepLeft: return "arrow.up.left"
        case .left, .sharpLeft: return "arrow.turn.up.left"
        case .slightRight, .keepRight: return "arrow.up.right"
        case .right, .sharpRight: return "arrow.turn.up.right"
        case .uTurnLeft: return "arrow.uturn.left"
        case .uTurnRight: return "arrow.uturn.right"
        case .merge: return "arrow.triangle.merge"
        case .roundabout: return "arrow.triangle.2.circlepath"
        case .ferry: return "ferry.fill"
        case .stop: return "mappin.and.ellipse"
        case .arrive: return "flag.checkered"
        }
    }
}

struct DrivingTop: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 16) {
                if model.rerouting {
                    ProgressView().tint(.white)
                    Text("Đang tìm lại đường…").font(.title3.bold())
                } else if let p = model.progress {
                    Image(systemName: p.next.turn.symbol).font(.system(size: 44, weight: .bold)).frame(width: 60)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(Say.short(p.toNext)).font(.system(size: 36, weight: .heavy)).monospacedDigit()
                        Text(p.next.text).font(.headline).lineLimit(2)
                    }
                } else {
                    Text("Đang định vị…").font(.title3.bold())
                }
                Spacer(minLength: 0)
            }
            if let then = model.progress?.then, let p = model.progress, then.at - p.next.at < 300 {
                Label("Rồi \(then.text.prefix(1).lowercased() + then.text.dropFirst())", systemImage: then.turn.symbol).font(.subheadline).lineLimit(1).opacity(0.85)
            }
            if let problem = model.problem, !model.rerouting { Label(problem, systemImage: "exclamationmark.triangle.fill").font(.subheadline.bold()).foregroundStyle(.yellow) }
            if model.isTrial { Label("Đang chạy thử 30 km/h", systemImage: "play.circle.fill").font(.subheadline.bold()).foregroundStyle(.yellow) }
        }
        .foregroundStyle(.white)
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(red: 0.02, green: 0.36, blue: 0.24), in: RoundedRectangle(cornerRadius: 20))
        .accessibilityElement(children: .combine)
    }
}

/// Riding without a route: the street under the wheels.
struct RoamingTop: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        VStack(spacing: 4) {
            Text(model.street ?? "Đang tìm tên đường…").font(.title3.bold()).lineLimit(2).multilineTextAlignment(.center)
            if let problem = model.problem { Label(problem, systemImage: "exclamationmark.triangle.fill").font(.subheadline.bold()).foregroundStyle(.yellow) }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 18).padding(.vertical, 12)
        .background(Color(red: 0.02, green: 0.36, blue: 0.24), in: RoundedRectangle(cornerRadius: 18))
        .accessibilityElement(children: .combine)
    }
}

struct CameraBadge: View {
    let alert: CameraAlert
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "camera.fill")
            Text(Say.short(alert.meters)).monospacedDigit()
            if let limit = Int(alert.camera.detail) { Text("tối đa \(limit)") }
        }
        .font(.headline).foregroundStyle(.white).padding(.horizontal, 14).padding(.vertical, 10)
        .background(.red, in: Capsule())
        .accessibilityLabel("Camera sau \(Say.distance(alert.meters))")
    }
}

struct SpeedDial: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        let kph = Int(model.kph.rounded())
        let over = model.limit.map { kph > $0.limit } ?? false
        HStack(spacing: 8) {
            VStack(spacing: 0) {
                Text("\(kph)").font(.system(size: 30, weight: .heavy)).monospacedDigit()
                Text("km/h").font(.caption2)
            }
            .foregroundStyle(over ? .red : .primary)
            if let limit = model.limit {
                VStack(spacing: 1) {
                    Text("\(limit.limit)").font(.system(size: 19, weight: .heavy)).foregroundStyle(.black)
                        .frame(width: 42, height: 42).background(.white, in: Circle())
                        .overlay(Circle().strokeBorder(.red.opacity(limit.posted ? 1 : 0.45), lineWidth: 5))
                    // Worked out from the kind of road, not from a sign.
                    if !limit.posted { Text("ước tính").font(.system(size: 9)) }
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Tốc độ \(kph)" + (model.limit.map { ", giới hạn \($0.limit)" } ?? ""))
    }
}

struct DrivingBottom: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var settings: Settings
    @State private var marking = false
    @State private var stopping = false
    @State private var adding = false

    var body: some View {
        VStack(spacing: 10) {
            if let camera = model.camera { HStack { CameraBadge(alert: camera); Spacer() } }
            Card {
                HStack {
                    SpeedDial()
                    Spacer()
                    if let p = model.progress {
                        VStack(alignment: .trailing, spacing: 2) {
                            Text(Date().addingTimeInterval(p.secondsLeft), format: .dateTime.hour().minute()).font(.title2.bold()).monospacedDigit()
                            Text("\(Say.duration(p.secondsLeft)) · \(Say.short(p.left))").font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                }
                HStack(spacing: 12) {
                    button(settings.voice ? "speaker.wave.2.fill" : "speaker.slash.fill", settings.voice ? "Tắt tiếng" : "Bật tiếng") { settings.voice.toggle() }
                    if !model.isTrial { button("camera.badge.ellipsis", "Đánh dấu camera") { marking = true } }
                    if model.isDriving { button("plus.circle.fill", "Thêm điểm dừng") { adding = true } }
                    Button(role: .destructive) { stopping = true } label: { Text("Kết thúc").bold().frame(maxWidth: .infinity).padding(.vertical, 6) }
                        .buttonStyle(.borderedProminent).tint(.red)
                }
            }
        }
        .sheet(isPresented: $adding) {
            SearchView(purpose: .init(title: "Thêm điểm dừng") { if let place = $0 { model.addStop(place) } })
        }
        .confirmationDialog("Có camera ở đây?", isPresented: $marking, titleVisibility: .visible) {
            ForEach([50, 60, 80], id: \.self) { v in Button("Camera tốc độ \(v)") { model.markCamera(limit: v) } }
            Button("Camera khác") { model.markCamera(limit: nil) }
        } message: { Text("Lưu vị trí hiện tại trên máy này để lần sau báo trước.") }
        .confirmationDialog(model.isDriving ? "Kết thúc chuyến đi?" : "Thôi không chạy nữa?", isPresented: $stopping, titleVisibility: .visible) {
            Button("Kết thúc", role: .destructive) { model.stopDriving() }
        }
    }
    private func button(_ symbol: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).font(.title3).frame(width: 52, height: 44).background(.quaternary, in: RoundedRectangle(cornerRadius: 12)) }
            .accessibilityLabel(label)
    }
}
