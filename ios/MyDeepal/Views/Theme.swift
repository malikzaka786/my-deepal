import SwiftUI

/// Adaptive cool-mineral (light) and obsidian-graphite (dark) surface tokens.
enum Theme {
    static let ground = Color("Ground")
    static let groundTop = Color("GroundTop")
    static let ice = Color("Ice")
    /// Teal that stays dark enough for white text in either appearance.
    static let selectedOff = Color("SelectedOff")
    static let mint = Color("Mint")
    static let surface = Color("Surface")
    static let well = Color("Well")
    static let muted = Color("Muted")
    static let charging = Color("Charging")
    static let heat = Color("Heat")
    static let cool = Color("Cool")
    static let warn = Color("Warn")
    static let alarm = Color("Alarm")

    static let cardRadius: CGFloat = 20
    static let tileRadius: CGFloat = 16
    static let controlRadius: CGFloat = 13
}

/// Follows iPhone Light/Dark mode by default; Light or Dark can be pinned in Settings.
enum Appearance: String, CaseIterable, Identifiable {
    case system, light, dark

    static let key = "appearance"
    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: "Match iPhone"
        case .light: "Light"
        case .dark: "Dark"
        }
    }

    var scheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}

/// Soft silver-white in light mode, graphite in dark. The header sits on the same top colour.
struct AppBackground: View {
    var body: some View {
        LinearGradient(stops: [.init(color: Theme.groundTop, location: 0), .init(color: Theme.ground, location: 0.6)],
                       startPoint: .top, endPoint: .bottom)
    }
}

/// Text tabs with a teal underline.
struct SubTabs<Value: Hashable>: View {
    let options: [Value]
    @Binding var selection: Value
    let title: (Value) -> String

    var body: some View {
        HStack(alignment: .bottom, spacing: 0) {
            ForEach(options, id: \.self) { option in
                let selected = selection == option
                Button { selection = option } label: {
                    Text(title(option))
                        .font(.body.weight(.semibold))
                        .foregroundStyle(selected ? Color.accentColor : Theme.muted)
                        .lineLimit(1).minimumScaleFactor(0.6)
                        .frame(maxWidth: .infinity, minHeight: 46)
                        .overlay(alignment: .bottom) {
                            if selected { Capsule().fill(Color.accentColor).frame(height: 4) }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityShowsLargeContentViewer { Text(title(option)) }
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.xLarge) // Three tabs share one row. Press and hold shows a large label.
        .background(alignment: .bottom) { HairlineDivider() }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isTabBar)
    }
}

private struct AppAppearance: ViewModifier {
    @AppStorage(Appearance.key) private var raw = Appearance.system.rawValue

    func body(content: Content) -> some View {
        content.tint(.accentColor)
            .preferredColorScheme((Appearance(rawValue: raw) ?? .system).scheme)
    }
}

private struct CardModifier: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    let padding: CGFloat
    let borderTint: Color?
    let radius: CGFloat

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let dark = colorScheme == .dark
        let stroke: Color = borderTint?.opacity(dark ? 0.42 : 0.32) ?? (dark ? .white.opacity(0.085) : .primary.opacity(0.065))
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.surface, in: shape)
            .overlay { shape.strokeBorder(stroke, lineWidth: dark ? 0.8 : 0.6) }
    }
}

extension View {
    func card(padding: CGFloat = 16, borderTint: Color? = nil, radius: CGFloat = Theme.cardRadius) -> some View {
        modifier(CardModifier(padding: padding, borderTint: borderTint, radius: radius))
    }

    /// Pale ice-teal panel for the summary on each screen.
    func icePanel(padding: CGFloat = 16) -> some View {
        self.padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.ice, in: .rect(cornerRadius: Theme.cardRadius, style: .continuous))
    }

    /// Sheets are their own presentations, so each root applies the chosen appearance itself.
    func appAppearance() -> some View { modifier(AppAppearance()) }
}

struct PressableStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(isEnabled ? (configuration.isPressed ? 0.68 : 1) : 0.45)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.96 : 1)
            .animation(.snappy(duration: 0.14), value: configuration.isPressed)
    }
}

struct HairlineDivider: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Rectangle()
            .fill(colorScheme == .dark ? Color.white.opacity(0.12) : Color.primary.opacity(0.14))
            .frame(height: 0.7)
    }
}

/// A filled capsule bar, 0...1.
struct LevelBar: View {
    let fraction: Double?
    let color: Color
    var height: CGFloat = 7

    var body: some View {
        let value = min(max(fraction ?? 0, 0), 1)
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.09))
                if value > 0 {
                    Capsule()
                        .fill(color)
                        .frame(width: max(height, geo.size.width * value))
                }
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}
