import UIKit
import UniformTypeIdentifiers

/// The share button of another map app: hands the link over to GNavi, which reads it.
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
        label.text = "Đang mở GNavi…"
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
        await finish("Đã chép địa điểm. Mở GNavi, chạm ô tìm kiếm rồi dán vào.")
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

    /// A link, words, or both, in one piece or in several: everything is handed over, because the words help when the link does not tell the place.
    private func sharedText() async -> String {
        var parts: [String] = []
        for case let item as NSExtensionItem in extensionContext?.inputItems ?? [] {
            for provider in item.attachments ?? [] {
                for type in [UTType.url, .plainText] where provider.hasItemConformingToTypeIdentifier(type.identifier) {
                    let found = try? await provider.loadItem(forTypeIdentifier: type.identifier)
                    guard let text = (found as? URL)?.absoluteString ?? found as? String ?? (found as? Data).flatMap({ String(data: $0, encoding: .utf8) }) else { continue }
                    parts.append(text)
                    break
                }
            }
            if let text = item.attributedContentText?.string, !parts.contains(where: { $0.contains(text) }) { parts.append(text) }
        }
        return String(parts.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines).prefix(2000))
    }

    /// An extension has no call of its own for this. The application sits at the end of its responder chain,
    /// and its method, which extensions may not name, is found at run time.
    private func open(_ url: URL) async -> Bool {
        typealias Open = @convention(c) (AnyObject, Selector, NSURL, NSDictionary, @escaping @convention(block) (Bool) -> Void) -> Void
        let name = NSSelectorFromString("openURL:options:completionHandler:")
        var responder: UIResponder? = self
        while let current = responder, !(current is UIApplication) { responder = current.next }
        guard let app = responder, app.responds(to: name), let method = app.method(for: name) else { return false }
        let call = unsafeBitCast(method, to: Open.self)
        return await withCheckedContinuation { done in
            var answered = false
            func answer(_ opened: Bool) {
                guard !answered else { return }
                answered = true
                done.resume(returning: opened)
            }
            call(app, name, url as NSURL, NSDictionary()) { opened in DispatchQueue.main.async { answer(opened) } }
            // No answer at all must not leave this screen standing.
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { answer(false) }
        }
    }
}
