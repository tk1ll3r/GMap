import NavCore
import SwiftUI

/// What a camera on the map looks for, and who says that it is there.
/// A sheet, so that a ride or the choice of a route goes on behind it.
struct CameraCard: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let camera: Place

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .top, spacing: 12) {
                    Badge(symbol: "camera.fill", colour: .red)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title).font(.title3.bold())
                        if !camera.name.isEmpty { Text(camera.name).font(.subheadline).foregroundStyle(.secondary) }
                    }
                    Spacer(minLength: 0)
                    CloseButton { dismiss() }
                }
                if camera.camera == .ai { Text("Nhận ra nhiều lỗi: vượt đèn đỏ, sai làn, ngược chiều, không đội mũ bảo hiểm.") }
                Text(camera.heading == nil ? "GNavi báo khi bạn tới gần từ bất kỳ hướng nào." : "GNavi chỉ báo khi bạn đi theo chiều camera này theo dõi.")
                VStack(alignment: .leading, spacing: 4) {
                    Text("Nguồn").font(.footnote).foregroundStyle(.secondary)
                    Text(origin)
                    if camera.source?.isOld() == true { Text("Tin đã hơn hai năm, camera có thể đã thay đổi.").foregroundStyle(Color.warning) }
                    if let source = camera.source, let link = URL(string: source.link) { Link("Mở bài gốc", destination: link).frame(minHeight: 44) }
                }
            }
            .padding(20).frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollBounceBehavior(.basedOnSize)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
    private var title: String {
        if let limit = Int(camera.detail) { return "Camera tốc độ, tối đa \(limit)" }
        return camera.camera == .other && camera.source != nil ? "Camera phạt nguội" : camera.camera.title
    }
    private var origin: String {
        if let source = camera.source { return "\(source.name), ngày \(source.day)" }
        // Numbers of the list are "osm…", the rider's own have an id of their own.
        guard camera.id.hasPrefix("osm") else { return "Bạn đã lưu trên máy này. Muốn xoá thì vào Cài đặt, mục Camera của tôi." }
        return "OpenStreetMap, bản ngày \(PlaceSource.day(model.places.date))"
    }
}
