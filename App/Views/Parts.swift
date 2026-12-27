import SwiftUI

// What all screens are made of: black ground, dark cards with round corners, white symbols on coloured circles, blue for what can be tapped.
// Sizes of letters follow the phone's text size, so nothing here counts on a line being short.

extension Color {
    /// Behind everything, and the cards on it. Light grey and white by day.
    static let ground = Color(.systemGroupedBackground), card = Color(.secondarySystemGroupedBackground)
    /// Filled buttons. Darker than the system's blue, so that white letters on it are easy to read.
    static let action = Color(red: 0.08, green: 0.37, blue: 0.93)
    /// Words about something that is wrong. The system's orange cannot be read on white.
    static let warning = Color(UIColor { $0.userInterfaceStyle == .dark ? .systemOrange : UIColor(red: 0.72, green: 0.3, blue: 0, alpha: 1) })
}

/// Something slides or grows, at once for those who have turned movement off.
@MainActor func glide(_ change: () -> Void) {
    withAnimation(UIAccessibility.isReduceMotionEnabled ? nil : .spring(response: 0.35, dampingFraction: 0.86), change)
}

extension View {
    func card(padding: CGFloat = 16) -> some View {
        self.padding(padding).frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.card, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
    }
    /// A line to write in.
    func field() -> some View { padding(12).frame(minHeight: 48).background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 14, style: .continuous)) }
    /// Frosted glass, as the controls of iOS 26 have it.
    @ViewBuilder func glass<S: Shape>(in shape: S) -> some View {
        if #available(iOS 26.0, *) { glassEffect(.regular.interactive(), in: shape) } else { background(.regularMaterial, in: shape) }
    }
}

/// A white symbol on a coloured circle.
struct Badge: View {
    let symbol: String
    let colour: Color
    var size: CGFloat = 44
    var body: some View {
        Image(systemName: symbol).font(.system(size: size * 0.47, weight: .semibold)).foregroundStyle(.white)
            .frame(width: size, height: size).background(colour.gradient, in: Circle())
            .accessibilityHidden(true)
    }
}

struct Chevron: View {
    var body: some View { Image(systemName: "chevron.right").font(.body.weight(.semibold)).foregroundStyle(.tertiary).accessibilityHidden(true) }
}

/// One fact on a card: what it is, and how it stands.
struct FactCard: View {
    let symbol: String
    let colour: Color
    let label: String
    let value: String
    /// Leads to a page of its own.
    var opens = false
    /// Something is waiting to be done there.
    var calls = false
    var body: some View {
        HStack(spacing: 14) {
            Badge(symbol: symbol, colour: colour)
            VStack(alignment: .leading, spacing: 2) {
                Text(label).font(.subheadline).foregroundStyle(.secondary)
                Text(value).font(.title3.weight(.semibold)).foregroundStyle(.primary)
            }
            .minimumScaleFactor(0.75)
            Spacer(minLength: 0)
            if calls { Image(systemName: "circle.fill").font(.system(size: 10)).foregroundStyle(.orange).accessibilityLabel("Có việc cần làm") }
            if opens { Chevron() }
        }
        .card()
        .accessibilityElement(children: .combine)
    }
}

/// Cards that can be tapped answer the finger at once.
struct Pressable: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.6 : 1).animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// The one thing to do on a screen.
struct MainButton: ButtonStyle {
    var colour = Color.action
    var isWide = true
    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration, colour: colour, isWide: isWide) }
    private struct Face: View {
        let configuration: Configuration
        let colour: Color
        let isWide: Bool
        @Environment(\.isEnabled) private var isEnabled
        var body: some View {
            configuration.label.font(.headline).foregroundStyle(.white).multilineTextAlignment(.center)
                .padding(.horizontal, 22).padding(.vertical, 10).frame(maxWidth: isWide ? .infinity : nil, minHeight: 48)
                .background(colour, in: Capsule()).contentShape(Capsule())
                .opacity(!isEnabled ? 0.4 : configuration.isPressed ? 0.7 : 1)
        }
    }
}
/// Something else that could be done there.
struct QuietButton: ButtonStyle {
    var isWide = true
    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration, isWide: isWide) }
    private struct Face: View {
        let configuration: Configuration
        let isWide: Bool
        @Environment(\.isEnabled) private var isEnabled
        var body: some View {
            configuration.label.font(.headline).multilineTextAlignment(.center)
                .padding(.horizontal, 22).padding(.vertical, 10).frame(maxWidth: isWide ? .infinity : nil, minHeight: 48)
                .background(Color(.tertiarySystemFill), in: Capsule()).contentShape(Capsule())
                .opacity(!isEnabled ? 0.4 : configuration.isPressed ? 0.6 : 1)
        }
    }
}

/// A round control over the map.
struct RoundButton: View {
    var symbol: String?
    var text: String?
    let label: String
    var isOn = false
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Group {
                if let symbol { Image(systemName: symbol).font(.system(size: 18, weight: .semibold)) } else { Text(text ?? "").font(.system(size: 17, weight: .semibold)) }
            }
            .foregroundStyle(isOn ? Color.blue : .primary)
            .frame(width: 46, height: 46).contentShape(Circle()).glass(in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// A line of the settings: what it is about, and how it stands now.
struct SettingRow: View {
    let symbol: String
    let title: String
    var value = ""
    /// Something is missing before this can work.
    var calls = false
    @ScaledMetric(relativeTo: .body) private var icon = 28.0
    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: symbol).font(.title3).foregroundStyle(.blue).frame(width: icon).accessibilityHidden(true)
            // With large letters the value moves below.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    Text(title).lineLimit(1)
                    Spacer(minLength: 0)
                    Text(value).foregroundStyle(.secondary).lineLimit(1)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                    if !value.isEmpty { Text(value).foregroundStyle(.secondary) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            if calls { Image(systemName: "circle.fill").font(.system(size: 10)).foregroundStyle(.orange).accessibilityLabel("Có việc cần làm") }
        }
        .padding(.vertical, 6)
        .accessibilityElement(children: .combine)
    }
}

/// The sheet at the bottom of the map. Its ground goes on behind the tab bar.
struct Panel<Content: View>: View {
    @Environment(\.verticalSizeClass) private var height
    @ViewBuilder let content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 12) { content }
            .padding(.horizontal, 16).padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                // On a phone lying on its side it is a card at the left.
                if height == .compact { RoundedRectangle(cornerRadius: 26, style: .continuous).fill(.regularMaterial) } else {
                    UnevenRoundedRectangle(topLeadingRadius: 30, topTrailingRadius: 30, style: .continuous).fill(.regularMaterial)
                        .shadow(color: .black.opacity(0.2), radius: 12).ignoresSafeArea(edges: .bottom)
                }
            }
    }
}

struct CloseButton: View {
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark").font(.system(size: 15, weight: .bold)).foregroundStyle(Color.secondary)
                .frame(width: 34, height: 34).background(Color(.tertiarySystemFill), in: Circle()).frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Đóng")
    }
}

/// A small choice in a row of others.
struct Chip: View {
    let title: String
    var symbol: String?
    var colour: Color?
    var isOn = false
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Group {
                if let symbol { Label { Text(title).lineLimit(1) } icon: { Image(systemName: symbol) } } else { Text(title).lineLimit(1) }
            }
                .font(.subheadline.weight(.semibold)).foregroundStyle(isOn ? Color.white : .primary)
                .padding(.horizontal, 14).frame(minHeight: 44)
                .background(isOn ? AnyShapeStyle(colour ?? .action) : AnyShapeStyle(Color(.tertiarySystemFill)), in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(Pressable())
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// A row that goes sideways to both edges of the panel around it.
struct SideRow<Content: View>: View {
    var edge: CGFloat = 16
    @ViewBuilder let content: Content
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) { HStack(spacing: 10) { content }.padding(.horizontal, edge) }.padding(.horizontal, -edge)
    }
}
