import BandMap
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
    @EnvironmentObject var moment: RideMoment
    var body: some View {
        // Without a turn to show, the note in its place says it already.
        if let problem = moment.problem, moment.progress != nil || !model.isDriving {
            Label(problem, systemImage: "exclamationmark.triangle.fill").font(.subheadline.bold()).foregroundStyle(.yellow)
        }
        if model.changingTrip { Label("Đang thêm điểm dừng…", systemImage: "mappin.and.ellipse").font(.subheadline.bold()).foregroundStyle(.yellow) }
        if model.choice?.isDoubtful == true {
            Label("Có thể có đoạn cấm xe máy, để ý biển báo", systemImage: "exclamationmark.triangle.fill").font(.subheadline.bold()).foregroundStyle(.yellow)
        }
        if model.isTrial { Label("Đang chạy thử 30 km/h", systemImage: "play.circle.fill").font(.subheadline.bold()).foregroundStyle(.yellow) }
        BandNote()
    }
}

/// The Band was there on this ride and is not any more. It comes back by itself; the rider is told, and can hurry it up.
private struct BandNote: View {
    @EnvironmentObject var band: BandManager
    var body: some View {
        switch band.rideTrouble {
        case .crowded: note("Mi Fitness đang giành vòng. Vuốt đóng hẳn Mi Fitness.")
        case .away where band.state == .failed(.radio(.bluetoothOff)): note("Bluetooth đang tắt nên vòng mất nối")
        case .away:
            HStack {
                note("Vòng mất nối, đang nối lại")
                Spacer(minLength: 0)
                Button("Nối lại") { band.retryNow() }.font(.subheadline.bold()).buttonStyle(.borderedProminent)
            }
        case nil: EmptyView()
        }
    }
    private func note(_ text: String) -> some View {
        Label(text, systemImage: "applewatch.slash").font(.subheadline.bold()).foregroundStyle(.yellow)
    }
}

struct DrivingTop: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var moment: RideMoment
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 14) {
                if let note = moment.note {
                    if note == .searching { ProgressView().tint(.white).frame(width: 40) } else {
                        Image(systemName: note.symbol).font(.system(size: 32, weight: .bold)).frame(width: 40).accessibilityHidden(true)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text(note.title).font(.title3.bold()).lineLimit(2)
                        if !note.detail.isEmpty { Text(note.detail).font(.subheadline).foregroundStyle(Color(white: 0.8)) }
                    }
                } else if let p = moment.progress {
                    Image(systemName: p.next.turn.symbol).font(.system(size: 44, weight: .bold)).frame(width: 58)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(Say.short(p.toNext)).font(.system(size: 38, weight: .heavy)).monospacedDigit()
                        Text(p.next.text).font(.headline).lineLimit(2).minimumScaleFactor(0.8)
                    }
                }
                Spacer(minLength: 0)
            }
            if moment.note == .rough { Button("Bật vị trí chính xác") { model.askPrecise() }.font(.headline).buttonStyle(.borderedProminent) }
            if moment.note == nil, let house = moment.house {
                Label(house, systemImage: "signpost.right.fill").font(.title3.bold()).lineLimit(1).minimumScaleFactor(0.7).foregroundStyle(Color(red: 0.55, green: 0.8, blue: 1))
            }
            if moment.note == nil, let p = moment.progress, let then = p.then, then.at - p.next.at < 300 {
                Label("Rồi \(then.text.prefix(1).lowercased() + then.text.dropFirst())", systemImage: then.turn.symbol).font(.subheadline).lineLimit(1)
                    .foregroundStyle(Color(white: 0.8))
            }
            Notes()
        }
        .modifier(Board())
    }
}

extension RideNote {
    var symbol: String {
        switch self {
        case .gps: return "location.slash.fill"
        case .rough: return "scope"
        case .away: return "arrow.triangle.turn.up.right.diamond.fill"
        case .searching, .asking: return "arrow.triangle.2.circlepath"
        case .failed: return "wifi.exclamationmark"
        }
    }
}

/// Riding without a route: the street under the wheels, and what stands beside it further on.
struct RoamingTop: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var moment: RideMoment
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(model.streetLine).font(.title3.bold()).lineLimit(2)
            // The next camera has a card of its own below.
            ForEach(Array(moment.ahead.filter { $0.id != moment.camera?.camera.id }.prefix(3).enumerated()), id: \.offset) { line($0.element) }
            Notes()
        }
        .modifier(Board())
    }
    private func line(_ thing: Ahead) -> some View {
        HStack(spacing: 12) {
            if let picture = thing.what.picture { BandPreview.icon(picture, "sign").frame(width: 34, height: 34).accessibilityHidden(true) } else {
                Image(systemName: thing.what.symbol).font(.title3).frame(width: 34).accessibilityHidden(true)
            }
            Text(thing.what.title).font(.headline).lineLimit(1).minimumScaleFactor(0.7)
            Spacer(minLength: 0)
            Text(Say.short(thing.meters)).font(.headline).monospacedDigit()
        }
    }
}

extension Ahead.What {
    var symbol: String {
        switch self {
        case .camera: return "camera.fill"
        case .limit: return "gauge.with.needle"
        case .sign(.onlyLeft): return "arrow.turn.up.left"
        case .sign(.onlyRight): return "arrow.turn.up.right"
        case .sign(.onlyStraight): return "arrow.up"
        case .sign(.rail): return "tram.fill"
        case .sign(.bump): return "exclamationmark.triangle.fill"
        case .sign: return "nosign"
        }
    }
}

/// The next camera, while there is one. It slides in below whatever is at the top.
struct CameraNotice: View {
    @EnvironmentObject var moment: RideMoment
    @Environment(\.accessibilityReduceMotion) private var isStill
    var body: some View {
        VStack(spacing: 0) {
            if let camera = moment.camera {
                CameraCardAhead(alert: camera, isFast: isFast(camera)).id(camera.camera.id)
                    .transition(way)
            }
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.86), value: moment.camera?.camera.id)
    }
    private var way: AnyTransition { isStill ? .opacity : .move(edge: .top).combined(with: .opacity) }
    /// Faster than the camera allows, or the street when nobody knows more. With the margin of the voice, or the colour would come and go at the limit.
    private func isFast(_ camera: CameraAlert) -> Bool { (camera.limit ?? moment.limit?.limit).map { moment.kph > Double($0) + 3 } ?? false }
}

/// To be read at a glance from the handlebar: its sign, what it is and how far.
/// As dark as the card with the turn; red for those who are too fast.
/// A new one fades out and in a few times to be noticed, and then stays with the metres counting down.
private struct CameraCardAhead: View {
    let alert: CameraAlert
    let isFast: Bool
    @Environment(\.accessibilityReduceMotion) private var isStill
    @State private var isFaint = false
    private static let blinks = 3, half = 0.45
    var body: some View {
        HStack(spacing: 14) {
            BandPreview.icon(alert.camera.camera.picture, "sign").frame(width: 54, height: 54)
            VStack(alignment: .leading, spacing: 0) {
                Text(isFast ? "Giảm tốc, " + Say.lower(alert.camera.camera.title) : alert.camera.camera.title).font(.headline)
                Text(Say.short(alert.meters)).font(.system(size: 34, weight: .heavy)).monospacedDigit()
            }
            .lineLimit(1).minimumScaleFactor(0.7)
            Spacer(minLength: 0)
            if let limit = alert.limit {
                Text("\(limit)").font(.system(size: 22, weight: .heavy)).foregroundStyle(.black).frame(width: 54, height: 54)
                    .background(.white, in: Circle()).overlay(Circle().strokeBorder(.red, lineWidth: 6))
            }
        }
        .foregroundStyle(.white).padding(.horizontal, 16).padding(.vertical, 12).frame(maxWidth: .infinity, alignment: .leading)
        .background(isFast ? Color(red: 0.8, green: 0.13, blue: 0.1) : Color(white: 0.11), in: RoundedRectangle(cornerRadius: 26, style: .continuous))
        // As one picture: the letters and the ground fade together.
        .compositingGroup().opacity(isFaint ? 0.35 : 1)
        .task { await blink() }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(alert.camera.camera.title) sau \(Say.distance(alert.meters))" + (alert.limit.map { ", tối đa \($0)" } ?? "") + (isFast ? ", đang quá tốc độ" : ""))
    }
    private func blink() async {
        guard !isStill else { return }
        // First it slides in.
        try? await Task.sleep(for: .seconds(0.35))
        for step in 0..<Self.blinks * 2 where !Task.isCancelled {
            withAnimation(.easeInOut(duration: Self.half)) { isFaint = step % 2 == 0 }
            try? await Task.sleep(for: .seconds(Self.half))
        }
        isFaint = false
    }
}

/// Speed and limit as on the Band: a blue disc that turns red, and the sign beside it.
struct SpeedDial: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var moment: RideMoment
    var body: some View {
        let kph = Int(moment.kph.rounded())
        let over = moment.limit.map { kph > $0.limit } ?? false
        HStack(spacing: 8) {
            VStack(spacing: -2) {
                Text("\(kph)").font(.system(size: 25, weight: .heavy)).monospacedDigit()
                Text("km/h").font(.system(size: 11, weight: .bold))
            }
            .foregroundStyle(.white).frame(width: 58, height: 58)
            .background(over ? Color(red: 0.8, green: 0.13, blue: 0.1) : .action, in: Circle())
            if let limit = moment.limit {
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
        .accessibilityLabel("Tốc độ \(kph)" + (moment.limit.map { ", giới hạn \($0.limit)" } ?? ""))
    }
}

private struct Remaining: View {
    @EnvironmentObject var moment: RideMoment
    var body: some View {
        if let left = moment.remaining {
            VStack(alignment: .trailing, spacing: 0) {
                Text(Date().addingTimeInterval(left.seconds), format: .dateTime.hour().minute()).font(.title2.bold()).monospacedDigit()
                Text("\(Say.duration(left.seconds)) · \(Say.short(left.meters))").font(.subheadline).foregroundStyle(.secondary)
            }
            .lineLimit(1).minimumScaleFactor(0.7)
        }
    }
}

/// Other ways to go on, in place of the buttons. It goes away by itself: the rider has a road to watch.
struct OfferList: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var moment: RideMoment
    let offers: AppModel.Offers
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Text("Đổi tuyến").font(.headline)
                if !offers.isComplete { ProgressView().accessibilityLabel("Đang tìm đường khác") }
                Spacer(minLength: 0)
                CloseButton { model.closeOffers() }
            }
            if let note = offers.note { Text(note).font(.subheadline).foregroundStyle(.secondary).padding(.bottom, 6) }
            if offers.note == nil, let route = model.route, let p = moment.progress {
                Button { model.closeOffers() } label: { row(p.secondsLeft, p.left, "Tuyến đang đi", nil, isOn: true) }.buttonStyle(Pressable())
                ForEach(offers.list, id: \.choice.route.shape) { offer in
                    let next = offer.choice.route, gap = next.seconds - route.secondsLeft(from: offers.fork)
                    Button { model.take(offer) } label: {
                        row(Say.minutes(p.secondsLeft) + Say.minutes(gap), p.left + next.length - (route.length - offers.fork), words(offer.choice), gap, isOn: false)
                    }
                    .buttonStyle(Pressable())
                }
            }
        }
    }
    private func words(_ c: RouteChoice) -> String {
        [c.route.hasFerry ? "Có phà" : nil, c.isDoubtful ? "Có thể có đoạn cấm xe máy" : nil, c.question.isDetour ? "Tránh đoạn trước mặt" : nil,
         c.via.isEmpty ? nil : "qua \(c.via)"].compactMap { $0 }.joined(separator: ", ")
    }
    private func row(_ seconds: Double, _ metres: Double, _ words: String, _ gap: Double?, isOn: Bool) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(Say.duration(seconds)).font(.title3.bold()).foregroundStyle(Color.primary)
                if let gap { Text(Say.gap(gap)).font(.subheadline.weight(.semibold)).foregroundStyle(gap <= -30 ? Color.green : .secondary) }
                Spacer(minLength: 0)
                Text(Say.short(metres)).font(.headline).foregroundStyle(Color.primary).monospacedDigit().fixedSize()
            }
            // The street that tells one way from the other stands last.
            Text(words).font(.subheadline).foregroundStyle(Color.secondary).minimumScaleFactor(0.8)
        }
        .lineLimit(1)
        .padding(.horizontal, 14).padding(.vertical, 8).frame(minHeight: 56)
        .background(isOn ? Color.blue.opacity(0.22) : Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine).accessibilityAddTraits(isOn ? .isSelected : [])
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
                Remaining()
            }
            HStack(spacing: 10) {
                if !model.isTrial { button("camera.badge.ellipsis", "Đánh dấu camera") { marking = true } }
                if model.isDriving {
                    button("plus", "Thêm điểm dừng") { adding = true }
                    button("arrow.triangle.branch", "Đổi tuyến") { model.lookForOffers() }
                }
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
