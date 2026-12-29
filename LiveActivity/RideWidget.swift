import ActivityKit
import SwiftUI
import WidgetKit

@main
struct RideWidgets: WidgetBundle {
    var body: some Widget { RideWidget() }
}

/// The blue of the route on the map, light enough for a black ground.
private let accent = Color(red: 0.30, green: 0.66, blue: 1)
/// Cameras, here as on the app's own screen.
private let warning = Color(red: 1, green: 0.83, blue: 0.24)
/// Without a route a camera ahead takes the place of the turn.
private func signColor(_ s: RideAttributes.ContentState) -> Color { s.symbol == "camera.fill" ? warning : accent }

struct RideWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: RideAttributes.self) { context in
            LockScreen(destination: context.attributes.destination, state: context.state, stale: context.isStale)
                .activityBackgroundTint(Color(white: 0.09))
                .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            let s = context.state
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Image(systemName: s.symbol).font(.system(size: 38, weight: .bold)).foregroundStyle(signColor(s)).padding(.leading, 6)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    VStack(alignment: .trailing, spacing: 2) {
                        if let arrival = s.arrival { Text(arrival, style: .time).font(.headline).monospacedDigit() }
                        Text(s.left).font(.caption).foregroundStyle(.secondary)
                    }
                    .padding(.trailing, 6)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 4) {
                        if !s.distance.isEmpty { Text(s.distance).font(.title2.bold()).monospacedDigit() }
                        Text(line(s, stale: context.isStale)).font(.subheadline).lineLimit(2)
                        if let camera = s.camera, !s.arrived { CameraLine(words: camera) }
                        if !s.left.isEmpty { ProgressView(value: s.done).tint(accent) }
                    }
                    .padding(.horizontal, 6)
                }
            } compactLeading: {
                Image(systemName: s.symbol).foregroundStyle(signColor(s)).fontWeight(.bold)
            } compactTrailing: {
                // Without a route or a camera ahead there is still the limit.
                Text(s.distance.isEmpty ? s.limit.map(String.init) ?? "" : s.distance).monospacedDigit().font(.caption.bold()).minimumScaleFactor(0.7).frame(maxWidth: 60)
            } minimal: {
                Image(systemName: s.symbol).foregroundStyle(signColor(s)).fontWeight(.bold)
            }
            .keylineTint(accent)
        }
    }
}

private func line(_ s: RideAttributes.ContentState, stale: Bool) -> String {
    if s.arrived { return s.instruction }
    if stale { return "Chưa có vị trí mới · \(s.instruction)" }
    return s.problem.map { "\($0) · \(s.instruction)" } ?? s.instruction
}

/// The next camera on the way to a destination: black on yellow.
private struct CameraLine: View {
    let words: String
    var body: some View {
        Label(words, systemImage: "camera.fill").font(.headline).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7).foregroundStyle(.black)
            .padding(.horizontal, 12).padding(.vertical, 6).frame(maxWidth: .infinity, alignment: .leading)
            .background(warning, in: Capsule())
    }
}

private struct LockScreen: View {
    let destination: String
    let state: RideAttributes.ContentState
    let stale: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 14) {
                Image(systemName: state.symbol).font(.system(size: 40, weight: .bold)).foregroundStyle(signColor(state)).frame(width: 52)
                VStack(alignment: .leading, spacing: 2) {
                    if !state.distance.isEmpty { Text(state.distance).font(.system(size: 30, weight: .heavy)).monospacedDigit() }
                    Text(state.instruction).font(.headline).lineLimit(2)
                    if let problem = stale && !state.arrived ? "Chưa có vị trí mới" : state.problem {
                        Text(problem).font(.subheadline).foregroundStyle(.yellow)
                    }
                }
                Spacer(minLength: 0)
                if let limit = state.limit, !state.arrived {
                    Text("\(limit)").font(.system(size: 17, weight: .heavy)).foregroundStyle(.black).frame(width: 38, height: 38)
                        .background(.white, in: Circle()).overlay(Circle().strokeBorder(.red, lineWidth: 4))
                        .accessibilityLabel("Giới hạn \(limit)")
                }
            }
            if let camera = state.camera, !state.arrived, !stale { CameraLine(words: camera) }
            if !state.left.isEmpty { ProgressView(value: state.done).tint(accent) }
            HStack {
                Text(destination).lineLimit(1)
                Spacer()
                if !state.arrived {
                    Text(state.left).monospacedDigit()
                    if let arrival = state.arrival { Text("đến \(arrival, style: .time)").monospacedDigit() }
                }
            }
            .font(.footnote).foregroundStyle(.white.opacity(0.75))
        }
        .foregroundStyle(.white)
        .opacity(stale && !state.arrived ? 0.7 : 1)
        .padding(16)
    }
}
