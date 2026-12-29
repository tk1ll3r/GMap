import ActivityKit
import Foundation

/// What the lock screen and the Dynamic Island show during a ride. Compiled into the app and the widget.
struct RideAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        /// SF Symbol of the next turn.
        var symbol: String
        /// "250 m"; empty while there is nothing to count down to.
        var distance: String
        var instruction: String
        /// "12 km"
        var left: String
        var arrival: Date?
        var limit: Int?
        /// 0 at the start, 1 at the destination.
        var done: Double
        /// "GPS yếu", "Đang tìm lại đường…"; nil when all is well.
        var problem: String?
        /// "Camera đèn đỏ · 350 m", on the way to a destination. Without one the camera takes the place of the turn.
        var camera: String?
        var arrived = false
    }
    var destination: String
}
