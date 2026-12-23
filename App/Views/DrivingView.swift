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

/// Solid and dark by day too: it has to be read at a glance, in the sun.
private struct Board: ViewModifier {
    func body(content: Content) -> some View {
        content.foregroundStyle(.white).padding(16).frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(white: 0.11), in: RoundedRectangle(cornerRadius: 26, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).strokeBorder(Color(white: 0.24), lineWidth: 1))
            .accessibilityElement(children: .combine)
    }
}

/// What is wrong, or that this ride is only a trial.
private struct Notes: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        if let problem = model.problem, !model.rerouting { Label(problem, systemImage: "exclamationmark.triangle.fill").font(.subheadline.bold()).foregroundStyle(.yellow) }
        if model.isTrial { Label("Đang chạy thử 30 km/h", systemImage: "play.circle.fill").font(.subheadline.bold()).foregroundStyle(.yellow) }
    }
}

struct DrivingTop: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 14) {
                if model.rerouting {
                    ProgressView().tint(.white)
                    Text("Đang tìm lại đường…").font(.title3.bold())
                } else if let p = model.progress {
                    Image(systemName: p.next.turn.symbol).font(.system(size: 44, weight: .bold)).frame(width: 58)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(Say.short(p.toNext)).font(.system(size: 38, weight: .heavy)).monospacedDigit()
                        Text(p.next.text).font(.headline).lineLimit(2).minimumScaleFactor(0.8)
                    }
                } else {
                    Text("Đang định vị…").font(.title3.bold())
                }
                Spacer(minLength: 0)
            }
            if let p = model.progress, let then = p.then, then.at - p.next.at < 300 {
                Label("Rồi \(then.text.prefix(1).lowercased() + then.text.dropFirst())", systemImage: then.turn.symbol).font(.subheadline).lineLimit(1)
                    .foregroundStyle(Color(white: 0.8))
            }
            Notes()
        }
        .modifier(Board())
    }
}

/// Riding without a route: the street under the wheels.
struct RoamingTop: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(model.street ?? "Đang tìm tên đường…").font(.title3.bold()).lineLimit(2)
            Notes()
        }
        .modifier(Board())
    }
}

struct CameraBadge: View {
    let alert: CameraAlert
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "camera.fill")
            Text(Say.short(alert.meters)).monospacedDigit()
            if let limit = alert.limit { Text("tối đa \(limit)") } else if alert.camera.camera != .other { Text(kind) }
        }
        .font(.headline).foregroundStyle(.white).padding(.horizontal, 14).padding(.vertical, 10)
        .background(Color(red: 0.8, green: 0.13, blue: 0.1), in: Capsule())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(alert.camera.camera.title) sau \(Say.distance(alert.meters))")
    }
    private var kind: String {
        switch alert.camera.camera {
        case .speed: return "tốc độ"
        case .red: return "đèn đỏ"
        case .ai: return "AI"
        case .other: return ""
        }
    }
}

/// Speed and limit as on the Band: a blue disc that turns red, and the sign beside it.
struct SpeedDial: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        let kph = Int(model.kph.rounded())
        let over = model.limit.map { kph > $0.limit } ?? false
        HStack(spacing: 8) {
            VStack(spacing: -2) {
                Text("\(kph)").font(.system(size: 25, weight: .heavy)).monospacedDigit()
                Text("km/h").font(.system(size: 11, weight: .bold))
            }
            .foregroundStyle(.white).frame(width: 58, height: 58)
            .background(over ? Color(red: 0.8, green: 0.13, blue: 0.1) : .action, in: Circle())
            if let limit = model.limit {
                VStack(spacing: 1) {
                    Text("\(limit.limit)").font(.system(size: limit.posted ? 23 : 18, weight: .heavy)).foregroundStyle(.black)
                        .frame(width: limit.posted ? 58 : 46, height: limit.posted ? 58 : 46).background(.white, in: Circle())
                        .overlay(Circle().strokeBorder(.red.opacity(limit.posted ? 1 : 0.5), lineWidth: 6))
                    // Worked out from the kind of road, not from a sign.
                    if !limit.posted { Text("ước tính").font(.system(size: 10)).foregroundStyle(.secondary) }
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Tốc độ \(kph)" + (model.limit.map { ", giới hạn \($0.limit)" } ?? ""))
    }
}

struct DrivingBottom: View {
    @EnvironmentObject var model: AppModel
    @State private var marking = false
    @State private var stopping = false
    @State private var adding = false

    var body: some View {
        VStack(spacing: 14) {
            HStack(spacing: 10) {
                SpeedDial()
                Spacer(minLength: 0)
                if let p = model.progress {
                    VStack(alignment: .trailing, spacing: 0) {
                        Text(Date().addingTimeInterval(p.secondsLeft), format: .dateTime.hour().minute()).font(.title2.bold()).monospacedDigit()
                        Text("\(Say.duration(p.secondsLeft)) · \(Say.short(p.left))").font(.subheadline).foregroundStyle(.secondary)
                    }
                    .lineLimit(1).minimumScaleFactor(0.7)
                }
            }
            HStack(spacing: 10) {
                if !model.isTrial { button("camera.badge.ellipsis", "Đánh dấu camera") { marking = true } }
                if model.isDriving { button("plus", "Thêm điểm dừng") { adding = true } }
                Button("Kết thúc") { stopping = true }.buttonStyle(MainButton(colour: Color(red: 0.8, green: 0.13, blue: 0.1)))
            }
        }
        .sheet(isPresented: $adding) {
            SearchView(purpose: .init(title: "Thêm điểm dừng") { if let place = $0 { model.addStop(place) } })
        }
        .confirmationDialog("Có camera ở đây?", isPresented: $marking, titleVisibility: .visible) {
            ForEach([50, 60, 80], id: \.self) { v in Button("Camera tốc độ \(v)") { model.markCamera(.speed, limit: v) } }
            Button("Camera đèn đỏ") { model.markCamera(.red) }
            Button("Camera khác") { model.markCamera(.other) }
        } message: { Text("Lưu vị trí hiện tại trên máy này để lần sau báo trước.") }
        .confirmationDialog(model.isDriving ? "Kết thúc chuyến đi?" : "Thôi không chạy nữa?", isPresented: $stopping, titleVisibility: .visible) {
            Button("Kết thúc", role: .destructive) { model.stopDriving() }
        }
    }
    private func button(_ symbol: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.title3.weight(.semibold)).foregroundStyle(Color.primary).frame(width: 58, height: 48).background(Color(.tertiarySystemFill), in: Capsule())
        }
        .buttonStyle(Pressable()).accessibilityLabel(label)
    }
}
