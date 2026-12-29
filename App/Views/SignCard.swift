import NavCore
import SwiftUI

extension RoadSign.Kind {
    /// Drawn by scripts/art/make_band_icons.py, like the signs on the Band.
    var image: UIImage? { UIImage(named: "sign-\(rawValue)") }
}

/// What the signs on the map say, and who says that they are there. A sheet, like that of a camera.
struct SignCard: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let shown: AppModel.SignsShown

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 16) { rows }
                    Spacer(minLength: 0)
                    CloseButton { dismiss() }
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("Nguồn").font(.footnote).foregroundStyle(.secondary)
                    switch shown {
                    case .map: Text("OpenStreetMap, bản ngày \(PlaceSource.day(model.roadSigns.date))")
                    case .own(_, let file):
                        Text("\(file.source), từ tệp bạn đưa vào máy")
                        if !file.about.isEmpty { Text(file.about) }
                    }
                    if !isCamera { Text("Nếu biển ngoài đường khác, hãy theo biển ngoài đường.").foregroundStyle(.secondary) }
                }
            }
            .padding(20).frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollBounceBehavior(.basedOnSize)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
    private var isCamera: Bool {
        guard case .own(let post, let file) = shown else { return false }
        return post.signs.allSatisfy { file.kinds[$0.kind].show == .camera }
    }
    @ViewBuilder private var rows: some View {
        switch shown {
        case .map(let post):
            ForEach(post.signs.indices, id: \.self) { i in
                let sign = post.signs[i]
                row(sign.kind.image, sign.kind.title, sign.kind.isTurn ? [sign.who] + (sign.when.isEmpty ? ["Mọi lúc"] : sign.when) : [])
            }
        case .own(let post, let file):
            ForEach(post.signs.indices, id: \.self) { i in
                let kind = file.kinds[post.signs[i].kind]
                row(UIImage(data: kind.picture, scale: 3), kind.title, [kind.note, post.signs[i].seen].compactMap { $0 })
            }
        }
    }
    private func row(_ image: UIImage?, _ title: String, _ lines: [String]) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(uiImage: image ?? UIImage()).resizable().frame(width: 44, height: 44).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.title3.bold())
                ForEach(lines, id: \.self) { Text($0) }
            }
            .foregroundStyle(.primary)
        }
        .accessibilityElement(children: .combine)
    }
}
