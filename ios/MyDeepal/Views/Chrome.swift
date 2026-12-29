import DeepalKit
import SwiftUI

/// Where the app is. One instance per dashboard, so any summary can link to its detail.
@MainActor @Observable
final class AppNavigation {
    enum Section: Hashable, CaseIterable { case home, controls, energy, health }
    enum ControlsPage: String { case vehicle = "Vehicle", climate = "Climate", seats = "Seats" }
    enum EnergyPage: String, CaseIterable { case overview = "Overview", drives = "Drives", charging = "Charging" }
    enum DriveFilter: String, CaseIterable { case all = "All drives", electric = "EV only", petrol = "Petrol only" }
    enum HealthPage: String { case overview = "Overview", alerts = "Alerts", diagnostics = "Diagnostics" }

    var section = Section.home { didSet { if section != oldValue { previous = oldValue } } }
    /// Where the tab bar's pill slides from on a page's first visit.
    private(set) var previous = Section.home
    var controls = ControlsPage.vehicle
    var energy = EnergyPage.overview
    var drives = DriveFilter.all
    var health = HealthPage.overview
    var showSettings = false

    func openDrives(_ filter: DriveFilter = .all) {
        drives = filter
        energy = .drives
        section = .energy
    }

    func openCharging() {
        energy = .charging
        section = .energy
    }

    func openHealth(_ page: HealthPage) {
        health = page
        section = .health
    }

    init() {
        #if DEBUG
        // Screenshots: -fixtureTab controls -fixturePage seats opens on that page.
        let args = ProcessInfo.processInfo.arguments
        func value(_ key: String) -> String? {
            args.firstIndex(of: key).flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil }
        }
        switch value("-fixtureTab") {
        case "controls": section = .controls
        case "energy": section = .energy
        case "health": section = .health
        case "diagnostics": section = .health; health = .diagnostics
        default: break
        }
        switch value("-fixturePage") {
        case "climate": controls = .climate
        case "seats": controls = .seats
        case "drives": energy = .drives
        case "ev": energy = .drives; drives = .electric
        case "petrol": energy = .drives; drives = .petrol
        case "charging": energy = .charging
        case "alerts": health = .alerts
        default: break
        }
        if args.contains("-fixtureCharges") { energy = .charging }
        if args.contains("-fixtureEV") { energy = .drives; drives = .electric }
        #endif
    }
}

/// Header, a pinned row, scrolling content and the four tabs. The header scrolls away with the page and the row stays. Pushed screens cover all of it.
struct RootScreen<Title: View, Tabs: View, Content: View>: View {
    let model: CarModel
    @Bindable var nav: AppNavigation
    let name: String
    /// The open subtab. Changing it while the header is away starts the new one at its beginning.
    var subpage = ""
    let refresh: () async -> Void
    @ViewBuilder var title: Title
    /// The row that stays at the top: subtabs, or Home's range.
    @ViewBuilder var pinned: Tabs
    @ViewBuilder var content: Content
    @AppStorage("alertsSeenAt") private var seenAt = 0
    @State private var safeArea = EdgeInsets(top: 59, leading: 0, bottom: 34, trailing: 0)
    @State private var screen = CGSize(width: 402, height: 874)
    @State private var headerHeight: CGFloat = 54
    @State private var pinnedHeight: CGFloat = 46
    @State private var viewport: CGFloat = 0
    @State private var position = ScrollPosition()
    @Environment(\.accessibilityReduceTransparency) private var solidBars
    @State private var scroll = ScrollStage.top

    /// Where a page with a pinned row is: at rest, its header sliding under the clock, or the row stuck at the top.
    private enum ScrollStage { case top, leaving, pinned }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var newAlerts: Bool { !model.isSample && (model.events.map(\.t).max() ?? 0) > seenAt }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 0, pinnedViews: .sectionHeaders) {
                    header.padding(.horizontal, 18)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { headerHeight = $0 }
                    Section {
                        // Tall enough that the header can always scroll fully away, however short the page.
                        page.frame(minHeight: max(0, viewport - pinnedHeight), alignment: .top)
                    } header: {
                        pinned.padding(.horizontal, 18)
                            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { pinnedHeight = $0 }
                            .background {
                                // Reaches up behind the clock, so both share one sheet of glass.
                                if scroll == .pinned {
                                    glass
                                        .overlay(alignment: .bottom) { HairlineDivider() }
                                        .padding(.top, -safeArea.top)
                                }
                            }
                    }
                }
            }
            .scrollPosition($position)
            .scrollTargetBehavior(HeaderSnap(height: headerHeight))
            .onChange(of: subpage) { if scroll != .top { position.scrollTo(y: headerHeight) } }
            .refreshable { await refresh() }
            .onScrollGeometryChange(for: CGFloat.self) { $0.containerSize.height } action: { _, height in viewport = height }
            .onScrollGeometryChange(for: ScrollStage.self) { [headerHeight] geometry in
                let y = geometry.contentOffset.y + geometry.contentInsets.top
                return y < 1 ? .top : y < headerHeight - 0.5 ? .leaving : .pinned
            } action: { _, stage in scroll = stage }
            #if DEBUG
            // Screenshots: -fixtureScroll <section id> scrolls to a section after the first load.
            .task {
                let args = ProcessInfo.processInfo.arguments
                guard let i = args.firstIndex(of: "-fixtureScroll"), i + 1 < args.count else { return }
                try? await Task.sleep(for: .seconds(1.5))
                proxy.scrollTo(args[i + 1], anchor: .top)
            }
            #endif
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            // Covers the clock while the header slides under it.
            Color.clear.frame(height: 0).background {
                if scroll == .leaving { glass.ignoresSafeArea(edges: .top) }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            BottomTabs(selection: $nav.section, from: nav.previous)
                .padding(.bottom, max(-12, 14 - safeArea.bottom)) // A little into the Home indicator's space, or 14 from the edge without one.
                .overlay(alignment: .top) {
                    // Floats above the tabs, so a message never moves the controls.
                    Group {
                        if let toast = model.toast {
                            ToastView(toast: toast)
                                .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                                .id(toast.id)
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .alignmentGuide(.top) { $0[.bottom] + 8 }
                }
                .animation(.smooth(duration: 0.28), value: model.toast)
        }
        // The code popup's keyboard must not push the page behind it.
        .ignoresSafeArea(.keyboard, edges: model.controlAction == nil ? [] : .bottom)
        .onGeometryChange(for: EdgeInsets.self) { $0.safeAreaInsets } action: { safeArea = $0 }
        .onGeometryChange(for: CGSize.self) {
            CGSize(width: $0.size.width, height: $0.size.height + $0.safeAreaInsets.top + $0.safeAreaInsets.bottom)
        } action: { screen = $0 }
        .background(AppBackground().ignoresSafeArea())
        .navigationTitle(name)
        .toolbar(.hidden, for: .navigationBar)
    }

    /// The tab bar's glass, tinted with the header's own colour.
    private var glass: some View {
        ZStack {
            if solidBars { Theme.groundTop } else {
                Blur()
                Theme.groundTop.opacity(Blur.tint)
            }
        }
    }

    private var page: some View {
        VStack(spacing: 0) { content }
            .environment(\.screenSize, screen)
            .padding(.horizontal, 18)
            .padding(.bottom, 24)
    }

    private var header: some View {
        HStack(spacing: 6) {
            title.frame(maxWidth: .infinity, alignment: .leading)
            Button { nav.openHealth(.alerts) } label: {
                Image(systemName: "bell")
                    .overlay(alignment: .topTrailing) {
                        if newAlerts { Circle().fill(Theme.heat).frame(width: 9, height: 9).offset(x: 4, y: -3) }
                    }
                    .frame(width: 46, height: 46)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Alerts")
            .accessibilityValue(newAlerts ? "New alerts" : "")
            if !model.isSample {
                Button { nav.showSettings = true } label: {
                    Image(systemName: "gearshape").frame(width: 46, height: 46).contentShape(Rectangle())
                }
                .accessibilityLabel("Settings")
            }
        }
        .font(.title2)
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .buttonStyle(.plain)
        .padding(.trailing, -10)
        .frame(minHeight: 54)
    }
}

/// Lets a scroll end with the header fully shown or fully away, never cut in half.
private struct HeaderSnap: ScrollTargetBehavior {
    let height: CGFloat

    func updateTarget(_ target: inout ScrollTarget, context: TargetContext) {
        let y = target.rect.minY
        if y > 0, y < height { target.rect.origin.y = y < height / 2 ? 0 : height }
    }
}

/// A centred title with a round back button and room for one action. Drawn here because iOS 27 can re-align the system
/// bar's title while the page opens, and the setting that prevents it needs iOS 27.2. In a sheet every page uses it:
/// the system bar would arrive late and push the page down.
private struct PageHeader<Action: View>: ViewModifier {
    let title: String
    let back: Bool
    @ViewBuilder let action: Action
    @Environment(\.dismiss) private var dismiss
    @Environment(\.inSheet) private var inSheet

    func body(content: Content) -> some View {
        content
            .safeAreaInset(edge: .top, spacing: 0) {
                Text(title).font(.headline).lineLimit(1)
                    .accessibilityAddTraits(.isHeader)
                    .padding(.horizontal, 76)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .overlay(alignment: .leading) {
                        if back {
                            Button { dismiss() } label: {
                                Image(systemName: "chevron.backward").font(.title3.weight(.medium))
                                    .frame(width: 44, height: 44).contentShape(Circle())
                            }
                            .buttonStyle(.plain)
                            .glassEffect(.regular.interactive(), in: .circle)
                            .accessibilityLabel("Back")
                        }
                    }
                    .overlay(alignment: .trailing) { action.buttonStyle(HeaderActionStyle()) }
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    .padding(.horizontal, 16).padding(.top, inSheet ? 16 : 0).padding(.bottom, 8)
                    .background(Theme.groundTop.ignoresSafeArea(edges: .top))
            }
            .navigationTitle(title)
            .toolbar(.hidden, for: .navigationBar)
            .background(EdgeSwipeBack())
    }
}

private struct HeaderActionStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.body.weight(.semibold))
            .foregroundStyle(enabled ? Color.accentColor : Theme.muted.opacity(0.6))
            .padding(.horizontal, 16).frame(minHeight: 44).contentShape(Capsule())
            .glassEffect(.regular.interactive(enabled), in: .capsule)
    }
}

extension EnvironmentValues {
    /// Set on a sheet's navigation stack: its headers need space above, where a full screen has the clock.
    @Entry var inSheet = false
    /// The whole screen of a root page, bars included.
    @Entry var screenSize = CGSize(width: 402, height: 874)
}

/// Hiding the system bar also turns off swiping back from the edge. This keeps it on while the page is showing.
private struct EdgeSwipeBack: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> Controller { Controller() }
    func updateUIViewController(_ controller: Controller, context: Context) {}

    final class Controller: UIViewController, UIGestureRecognizerDelegate {
        private weak var gesture: UIGestureRecognizer?
        private weak var original: UIGestureRecognizerDelegate?

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            guard gesture == nil, let pop = navigationController?.interactivePopGestureRecognizer else { return }
            gesture = pop
            original = pop.delegate
            pop.delegate = self
            pop.isEnabled = true
        }

        override func viewDidDisappear(_ animated: Bool) {
            super.viewDidDisappear(animated)
            if gesture?.delegate === self { gesture?.delegate = original }
            gesture = nil
        }

        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let navigation = navigationController else { return false }
            return navigation.viewControllers.count > 1 && navigation.transitionCoordinator == nil
        }
    }
}

extension View {
    func pageHeader(_ title: String, back: Bool = true, @ViewBuilder action: () -> some View = { EmptyView() }) -> some View {
        modifier(PageHeader(title: title, back: back, action: action))
    }
}

/// The large title used on every root screen except Home.
struct ScreenTitle: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(.largeTitle.bold()).lineLimit(1).minimumScaleFactor(0.7)
            .accessibilityAddTraits(.isHeader)
    }
}

/// A floating capsule with the PureApps store and Radar glass. Each root screen draws its own copy, so the pill
/// starts from the tab the owner came from and slides to the new one.
private struct BottomTabs: View {
    @Binding var selection: AppNavigation.Section
    @State private var shown: AppNavigation.Section
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(selection: Binding<AppNavigation.Section>, from previous: AppNavigation.Section) {
        _selection = selection
        _shown = State(initialValue: previous)
    }

    var body: some View {
        HStack(spacing: 0) {
            tab(.home, "Home", "house")
            tab(.controls, "Controls", "slider.horizontal.3")
            tab(.energy, "Energy", "bolt")
            tab(.health, "Health", "heart")
        }
        .background { pill }
        .padding(4)
        .frame(height: 56)
        .background { GlassCapsule() }
        .padding(.horizontal, 20)
        .onChange(of: selection, initial: true) { _, section in shown = section }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isTabBar)
    }

    private func tab(_ section: AppNavigation.Section, _ title: String, _ symbol: String) -> some View {
        let selected = selection == section
        return Button { selection = section } label: {
            VStack(spacing: 2) {
                Image(systemName: symbol)
                    .font(.system(size: 19, weight: .medium))
                    .overlay {
                        if section == .health { Image(systemName: "waveform.path.ecg").font(.system(size: 9, weight: .bold)).offset(y: -1) }
                    }
                    .frame(height: 24)
                Text(title).font(.system(size: 10.5, weight: .semibold)).fixedSize()
            }
            .foregroundStyle(selected ? Color.accentColor : Color.primary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Capsule())
        }
        .buttonStyle(PressableStyle())
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityShowsLargeContentViewer { Label(title, systemImage: symbol) }
    }

    /// Moves on its own behind the labels, so they never shift or fade during the slide. Only the slide is animated:
    /// a page's first visit also lays the bar out, and animating that would fly the pill in from the top.
    private var pill: some View {
        GeometryReader { geo in
            let sections = AppNavigation.Section.allCases
            let index = sections.firstIndex(of: shown) ?? 0
            Capsule().fill(scheme == .dark ? Color.white.opacity(0.15) : Color.black.opacity(0.08))
                .frame(width: geo.size.width / CGFloat(sections.count))
                .animation(reduceMotion ? nil : .snappy(duration: 0.28)) { $0.modifier(PillSlide(steps: CGFloat(index))) }
        }
    }
}

/// Shifts a view sideways by a number of its own widths.
private struct PillSlide: GeometryEffect {
    var steps: CGFloat
    var animatableData: CGFloat {
        get { steps }
        set { steps = newValue }
    }

    func effectValue(size: CGSize) -> ProjectionTransform {
        ProjectionTransform(CGAffineTransform(translationX: size.width * steps, y: 0))
    }
}

/// The PureApps glass: about 20 points of blur with the colours boosted, under a 50% tint. The classic light blur
/// matches that once its white wash is hidden. If a later iOS arranges the view differently, the standard blur shows.
struct Blur: UIViewRepresentable {
    static let tint = 0.5

    final class View: UIVisualEffectView {
        override func layoutSubviews() {
            super.layoutSubviews()
            for wash in subviews.dropFirst() where wash !== contentView { wash.isHidden = true }
        }
    }

    func makeUIView(context: Context) -> View { View(effect: UIBlurEffect(style: .light)) }
    func updateUIView(_ view: View, context: Context) {}
}

/// The tab bar's surface: the glass, a lit inner rim, a hairline edge and a soft shadow outside it.
private struct GlassCapsule: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var solid

    var body: some View {
        let dark = scheme == .dark
        let shape = Capsule()
        let tint = dark ? [Color(red: 0.165, green: 0.188, blue: 0.204), Color(red: 0.11, green: 0.129, blue: 0.141)]
            : [.white, Color(red: 0.976, green: 0.98, blue: 0.984)]
        ZStack {
            if !solid { Blur().clipShape(shape) }
            shape.fill(LinearGradient(colors: tint, startPoint: .topLeading, endPoint: .bottomTrailing)).opacity(solid ? 1 : Blur.tint)
            shape.strokeBorder(.white.opacity(dark ? 0.15 : 1), lineWidth: 2).blur(radius: 1.2).clipShape(shape)
            shape.strokeBorder(dark ? .white.opacity(0.18) : .black.opacity(0.11), lineWidth: 1)
        }
        .background {
            // Drawn only outside the capsule, so it never darkens the glass.
            shape.fill(.black).shadow(color: .black.opacity(0.1), radius: 9, y: 3)
                .mask { Rectangle().padding(-60).overlay { shape.blendMode(.destinationOut) }.compositingGroup() }
        }
        .accessibilityHidden(true)
    }
}

// MARK: Shared pieces

struct SectionHeader: View {
    let title: String
    var action: String?
    var perform: () -> Void = {}

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline) { parts }
            VStack(alignment: .leading, spacing: 0) { parts }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var parts: some View {
        Text(title).font(.title2.bold()).accessibilityAddTraits(.isHeader)
        Spacer(minLength: 8)
        if let action {
            Button(action: perform) {
                HStack(spacing: 5) {
                    Text(action).lineLimit(1)
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold))
                }
                .font(.callout.weight(.medium))
                .foregroundStyle(Color.accentColor)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(action + ", " + title)
        }
    }
}

/// Icon, label and value over a thin divider. The value drops below the label when text is large.
struct InfoRow<Value: View>: View {
    let symbol: String
    let title: String
    var tint: Color = Theme.muted
    var titleColor: Color = Theme.muted
    var chevron = false
    /// The value is a control with its own label, so VoiceOver must reach it directly.
    var editable = false
    var divider = true
    @ViewBuilder var value: Value

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: symbol).font(.title3).foregroundStyle(tint).frame(minWidth: 32).accessibilityHidden(true)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    Text(title).foregroundStyle(titleColor).accessibilityHidden(editable).lineLimit(1)
                    Spacer(minLength: 8)
                    value.lineLimit(1)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).foregroundStyle(titleColor).accessibilityHidden(editable)
                    value
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            if chevron { Chevron() }
        }
        .font(.callout)
        .monospacedDigit()
        .padding(.vertical, 12)
        .frame(minHeight: 54)
        .contentShape(Rectangle())
        .overlay(alignment: .bottom) { if divider { HairlineDivider() } }
        .accessibilityElement(children: editable ? .contain : .combine)
    }
}

struct Chevron: View {
    var body: some View {
        Image(systemName: "chevron.right").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.muted).accessibilityHidden(true)
    }
}

/// A big number with its unit set smaller. Splits "34.56 kWh"; leaves "—" alone.
struct Figure: View {
    let text: String
    @ScaledMetric private var size: CGFloat
    private let unitFont: Font

    init(_ text: String, size: CGFloat = 46, unit: Font = .title2) {
        self.text = text
        _size = ScaledMetric(wrappedValue: size, relativeTo: .largeTitle)
        unitFont = unit
    }

    var body: some View {
        let parts = text.split(separator: " ", maxSplits: 1)
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Text(parts.first ?? "—").font(.system(size: size, weight: .bold)).tracking(-0.6)
            if parts.count > 1 { Text(parts[1]).font(unitFont).foregroundStyle(Theme.muted) }
        }
        .monospacedDigit()
        .lineLimit(1)
        .minimumScaleFactor(0.5)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text == "—" ? "Unavailable" : text)
    }
}

/// Reading age plus the button that wakes the car. Pull to refresh only re-reads the service.
struct RefreshStatus: View {
    let model: CarModel
    let state: ServiceState
    /// Set on a dark panel, where the usual grey and amber would not show.
    var tint: Color?
    /// For pushed screens, which have no toast to show the answer.
    var onReply: (((text: String, ok: Bool)?) -> Void)?

    var body: some View {
        TimelineView(.periodic(from: .now, by: 20)) { clock in
            let stale = Format.isStale(state.updatedAt, now: clock.date)
            Button { Task { let reply = await model.run(.refresh); onReply?(reply) } } label: {
                HStack(spacing: 8) {
                    if model.isBusy("refresh") { ProgressView().controlSize(.small).tint(tint) }
                    else { Image(systemName: "arrow.clockwise") }
                    Text(Format.updatedAgo(state.updatedAt, now: clock.date).capitalizedFirst)
                        .multilineTextAlignment(.leading)
                }
                .font(.subheadline.weight(.medium))
                .foregroundStyle(tint ?? (stale ? Theme.warn : Theme.muted))
                .monospacedDigit()
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(model.isBusy("refresh"))
            .accessibilityLabel(Format.updatedAgo(state.updatedAt, now: clock.date).capitalizedFirst + (stale ? ", may be out of date" : ""))
            .accessibilityHint("Wakes the car and reads it now. Allowed once every 5 minutes.")
        }
    }
}

/// Filled teal action across the full width.
struct WideActionStyle: ButtonStyle {
    var tint: Color = .accentColor
    var filled = true
    @Environment(\.isEnabled) private var enabled
    @Environment(\.colorScheme) private var scheme

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.title3.weight(.bold))
            .multilineTextAlignment(.center)
            .foregroundStyle(filled ? (scheme == .dark ? Theme.ground : .white) : tint)
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, minHeight: 56)
            .background(filled ? tint : tint.opacity(0.11), in: .rect(cornerRadius: 16, style: .continuous))
            .opacity(enabled ? (configuration.isPressed ? 0.7 : 1) : 0.5)
    }
}
