import UIKit
import UniformTypeIdentifiers

/// The share button of another map app: hands the link over to Đường Đi, which reads it.
@objc(ShareViewController)
final class ShareViewController: UIViewController {
    private let label = UILabel()
    private var started = false

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        let symbol = UIImageView(image: UIImage(systemName: "location.north.circle.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 56)))
        symbol.tintColor = .systemGreen
        symbol.contentMode = .center
        label.text = "Đang mở Đường Đi…"
        label.font = .preferredFont(forTextStyle: .headline)
        label.adjustsFontForContentSizeCategory = true
        label.textAlignment = .center
        label.numberOfLines = 0
        let stack = UIStackView(arrangedSubviews: [symbol, label])
        stack.axis = .vertical
        stack.spacing = 16
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            stack.leadingAnchor.constraint(equalTo: view.layoutMarginsGuide.leadingAnchor, constant: 12),
            stack.trailingAnchor.constraint(equalTo: view.layoutMarginsGuide.trailingAnchor, constant: -12),
        ])
    }
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard !started else { return }
        started = true
        Task { await handOver() }
    }

    private func handOver() async {
        let text = await sharedText()
        var link = URLComponents(string: "duongdi://share")!
        link.queryItems = [URLQueryItem(name: "text", value: text)]
        // URLComponents leaves "+" alone, which a reader may take for a space.
        link.percentEncodedQuery = link.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        guard !text.isEmpty, let url = link.url else { return await finish("Không thấy địa điểm hay liên kết bản đồ trong nội dung này.") }
        if await open(url) { return await finish(nil) }
        UIPasteboard.general.string = text
        await finish("Đã chép địa điểm. Mở Đường Đi, chạm ô tìm kiếm rồi dán vào.")
    }
    /// Shows `problem` long enough to be read, then goes back to the other app.
    private func finish(_ problem: String?) async {
        if let problem {
            label.text = problem
            UIAccessibility.post(notification: .announcement, argument: problem)
            try? await Task.sleep(nanoseconds: 3_000_000_000)
        }
        extensionContext?.completeRequest(returningItems: nil)
    }

    /// Google Maps shares "name, address, link" as text, Apple Maps a link; take both when both are there.
    private func sharedText() async -> String {
        var parts: [String] = []
        for case let item as NSExtensionItem in extensionContext?.inputItems ?? [] {
            for provider in item.attachments ?? [] {
                for type in [UTType.url, .plainText] where provider.hasItemConformingToTypeIdentifier(type.identifier) {
                    let found = try? await provider.loadItem(forTypeIdentifier: type.identifier)
                    if let url = found as? URL { parts.append(url.absoluteString) } else if let text = found as? String { parts.append(text) }
                    break
                }
            }
            if parts.isEmpty, let text = item.attributedContentText?.string { parts.append(text) }
        }
        return String(parts.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines).prefix(2000))
    }

    /// An extension has no call of its own for this; the application sits at the end of its responder chain.
    private func open(_ url: URL) async -> Bool {
        var responder: UIResponder? = self
        while let current = responder {
            if let app = current as? UIApplication { return await app.open(url) }
            responder = current.next
        }
        return false
    }
}
