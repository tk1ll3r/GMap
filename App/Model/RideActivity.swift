import ActivityKit
import Foundation

/// Keeps the lock screen and the Dynamic Island up to date during a ride.
@MainActor
final class RideActivity {
    typealias State = RideAttributes.ContentState
    /// Without news for this long the lock screen says so.
    private static let stale = 15.0

    private var activity: Activity<RideAttributes>?
    private var shown: State?
    private var shownAt = Date.distantPast
    /// A ride that began with the screen off still waits for its card.
    private(set) var isDue = false

    /// The card is there, and nobody has wiped it away.
    var isOn: Bool { activity.map { $0.activityState == .active || $0.activityState == .stale } ?? false }
    /// Only works while the app is on screen. `mayOpen` false: a card that is there goes on under its old name, and the right one has to wait.
    func start(_ destination: String, _ state: State, mayOpen: Bool = true) {
        isDue = !mayOpen
        guard mayOpen else {
            shownAt = .distantPast
            return update(state)
        }
        clear()
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { Journal.add(.app, "Live Activity bị tắt trong Cài đặt"); return }
        do {
            activity = try Activity.request(attributes: RideAttributes(destination: destination), content: content(state))
            shown = state
            shownAt = Date()
        } catch { Journal.add(.app, "Live Activity không chạy: \(error.localizedDescription)") }
    }
    func update(_ state: State) {
        guard let activity else { return }
        let age = Date().timeIntervalSince(shownAt)
        // Once a second when something changed; otherwise only often enough not to look stale.
        guard state != shown && age >= 0.9 || age >= Self.stale * 0.6 else { return }
        shown = state
        shownAt = Date()
        let next = content(state)
        Task { await activity.update(next) }
    }
    /// Nothing new will come for a while, and nothing is wrong with that. The card stays: in the background no other could be opened.
    func rest(_ state: State) {
        guard let activity else { return }
        shown = nil
        Task { await activity.update(ActivityContent(state: state, staleDate: nil)) }
    }
    /// The last state stays for a minute, then the card goes away by itself.
    func arrive(_ state: State) {
        isDue = false
        guard let activity else { return }
        self.activity = nil
        let last = ActivityContent(state: state, staleDate: nil)
        Task { await activity.end(last, dismissalPolicy: .after(Date().addingTimeInterval(60))) }
    }
    func stop() {
        isDue = false
        guard let activity else { return }
        self.activity = nil
        Task { await activity.end(nil, dismissalPolicy: .immediate) }
    }
    /// Cards left behind when iOS ended the app during a ride.
    func clear() {
        activity = nil
        for old in Activity<RideAttributes>.activities { Task { await old.end(nil, dismissalPolicy: .immediate) } }
    }
    private func content(_ state: State) -> ActivityContent<State> {
        ActivityContent(state: state, staleDate: Date().addingTimeInterval(Self.stale))
    }
}
