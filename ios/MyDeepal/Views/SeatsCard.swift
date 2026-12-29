import DeepalKit
import SwiftUI

/// The two front seats on the cabin artwork, and the timer that turns them off.
struct SeatsPanel: View {
    let model: CarModel
    let nav: AppNavigation
    let state: ServiceState
    @Environment(\.screenSize) private var screen
    @Environment(\.scenePhase) private var scenePhase
    @ScaledMetric(relativeTo: .title2) private var heading = 23.0
    @State private var picking = false

    private var panel: CGSize {
        let limit = screen.width * (screen.width <= 370 ? 1.15 : 1.19)
        return CGSize(width: screen.width, height: min(limit, min(max(385, screen.height - 390), 560)))
    }

    var body: some View {
        VStack(spacing: 0) {
            Text("Cabin " + (state.climate?.insideC.map(Format.degrees) ?? "—"))
                .font(.system(size: heading, weight: .bold)).tracking(-0.5)
                .accessibilityAddTraits(.isHeader)
                .frame(minHeight: 28)
                .padding(.top, 8)
            seats
            VStack(spacing: 0) {
                timerRow
                if state.supports(.steeringHeat) { steeringRow }
            }
            .padding(.top, 10).padding(.horizontal, screen.width * 0.05 - 18)
        }
        .fullScreenCover(isPresented: $picking) {
            SeatTimerDialog(model: model).presentationBackground(.clear)
        }
    }

    private var seats: some View {
        let space = CabinSpace(panel: panel)
        return ZStack(alignment: .topLeading) {
            ZStack(alignment: .topLeading) {
                Image("CabinSeats").resizable()
                    .frame(width: CabinSpace.source.width * space.scale, height: CabinSpace.source.height * space.scale)
                    .offset(x: space.origin.x, y: space.origin.y)
                SeatGlow(space: space, levels: Seat.allCases.map { seat in
                    SeatGlow.Levels(heat: model.seats.level(seat, .heat) ?? 0, vent: model.seats.level(seat, .vent) ?? 0)
                }, visible: nav.section == .controls && scenePhase == .active)
            }
            .frame(width: panel.width, height: panel.height, alignment: .topLeading)
            .clipped()
            .mask {
                LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.11),
                                       .init(color: .black, location: 0.88), .init(color: .clear, location: 1)],
                               startPoint: .top, endPoint: .bottom)
            }
            .accessibilityHidden(true)
            ForEach([Seat.passenger, .driver], id: \.self) { seat in
                ForEach(SeatMode.allCases, id: \.self) { mode in
                    SeatButton(seat: seat, mode: mode, level: model.seats.level(seat, mode), supported: state.supports(seat, mode),
                               diameter: space.button) { model.seats.tap(seat, mode) }
                        .position(space.point(CabinSpace.button(seat, mode)))
                }
            }
        }
        .frame(width: panel.width, height: panel.height)
        .padding(.horizontal, -18) // Edge to edge, outside the page's margin.
    }

    private var timerRow: some View {
        Button { withoutAnimation { picking = true } } label: {
            HStack(spacing: 10) {
                ClockFace().stroke(style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round)).frame(width: 24, height: 24)
                Text("Seat timer")
                Spacer(minLength: 8)
                TimelineView(.periodic(from: .now, by: 1)) { timeline in
                    Text(remaining(at: timeline.date) ?? "Set timer").monospacedDigit().foregroundStyle(Color.accentColor)
                }
                Image(systemName: "chevron.right").font(.system(size: 14, weight: .medium))
            }
            .font(.callout.weight(.semibold))
            .frame(minHeight: 66)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .overlay(alignment: .top) { HairlineDivider() }
        .overlay(alignment: .bottom) { HairlineDivider() }
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel("Seat timer")
        .accessibilityValue(model.seats.timerEnd.map { "Seats turn off at " + $0.formatted(date: .omitted, time: .shortened) } ?? "Not set")
        .accessibilityHint("Turns both seats off after a time you choose.")
    }

    private var steeringRow: some View {
        Toggle(isOn: Binding(
            get: { model.optimistic["steering"].map { $0 == 1 } ?? (state.comfort?.steeringWheelHeat ?? false) },
            set: { on in Task { await model.setSteeringHeat(on: on) } }
        )) {
            Label("Steering wheel heat", systemImage: "steeringwheel.and.heat.waves").font(.callout.weight(.semibold))
        }
        .tint(Theme.heat)
        .frame(minHeight: 66)
        .disabled(model.isBusy("steering"))
        .overlay(alignment: .bottom) { HairlineDivider() }
    }

    private func remaining(at now: Date) -> String? {
        guard let end = model.seats.timerEnd else { return nil }
        let seconds = max(0, Int(end.timeIntervalSince(now).rounded(.up)))
        return "\(seconds / 60):" + String(format: "%02d", seconds % 60)
    }
}

/// The dialog fades itself, so the cover must not slide.
@MainActor func withoutAnimation(_ change: () -> Void) {
    var transaction = Transaction()
    transaction.disablesAnimations = true
    withTransaction(transaction, change)
}

// MARK: Artwork

/// The one mapping from the artwork's pixels to the panel, for the image, the effects and the buttons.
private struct CabinSpace: Equatable {
    static let source = CGSize(width: 1672, height: 941)
    let scale: CGFloat
    let origin: CGPoint

    init(panel: CGSize) {
        scale = max(panel.width / Self.source.width, panel.height / Self.source.height)
        origin = CGPoint(x: (panel.width - Self.source.width * scale) * 0.77, y: (panel.height - Self.source.height * scale) / 2)
    }

    var button: CGFloat { max(48, 0.0715 * Self.source.width * scale) }
    func point(_ p: CGPoint) -> CGPoint { CGPoint(x: origin.x + scale * p.x, y: origin.y + scale * p.y) }

    // This cabin is right-hand drive: the passenger is the upper seat.
    static func button(_ seat: Seat, _ mode: SeatMode) -> CGPoint {
        let fan = seat == .passenger ? CGPoint(x: 865, y: 169) : CGPoint(x: 922, y: 526)
        return CGPoint(x: fan.x + (mode == .heat ? 192 : 0), y: fan.y)
    }
    static func glow(_ seat: Seat) -> CGPoint { seat == .passenger ? CGPoint(x: 949, y: 288) : CGPoint(x: 1005, y: 653) }
}

/// Amber dots pulsing outwards for heat and rising sparkles for ventilation, drawn in the artwork's pixels.
private struct SeatGlow: View {
    struct Levels: Equatable { var heat: Int, vent: Int }

    let space: CabinSpace
    let levels: [Levels] // In the order of Seat.allCases.
    let visible: Bool
    @State private var strength = Strength()
    @State private var moving = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Eases toward the levels, one step for each frame drawn.
    private final class Strength {
        private(set) var values: [[Double]] = []
        private var last: Date?

        func step(to goals: [[Double]], at now: Date, jump: Bool) {
            guard !jump, let last, values.count == goals.count else {
                (values, self.last) = (goals, now)
                return
            }
            let share = 1 - pow(1 - 0.095, 60 * min(max(now.timeIntervalSince(last), 0), 1))
            values = zip(values, goals).map { zip($0, $1).map { $0 + ($1 - $0) * share } }
            self.last = now
        }
    }

    var body: some View {
        TimelineView(.animation(paused: reduceMotion || !visible || !moving)) { timeline in
            Canvas { context, _ in
                strength.step(to: levels.map { [Double($0.heat) / 3, Double($0.vent) / 3] }, at: timeline.date, jump: reduceMotion)
                context.translateBy(x: space.origin.x, y: space.origin.y)
                context.scaleBy(x: space.scale, y: space.scale)
                let time = reduceMotion ? 1 : timeline.date.timeIntervalSinceReferenceDate
                for (seat, values) in zip(Seat.allCases, strength.values) {
                    var c = context
                    let centre = CabinSpace.glow(seat)
                    c.translateBy(x: centre.x, y: centre.y)
                    c.rotate(by: .radians(-0.19))
                    c.scaleBy(x: 1, y: seat == .passenger ? 0.65 : 1)
                    if values[0] >= 0.005 { heat(c, values[0], time) }
                    if values[1] >= 0.005 { vent(c, values[1], time) }
                }
            }
        }
        .task(id: levels) {
            moving = true
            guard levels.allSatisfy({ $0.heat == 0 && $0.vent == 0 }) else { return }
            try? await Task.sleep(for: .seconds(2)) // Until the last glow has faded.
            if !Task.isCancelled { moving = false }
        }
    }

    private func light(_ c: GraphicsContext, _ strength: Double, _ gradient: Gradient) {
        var c = c
        c.opacity = strength * 0.73
        c.fill(Path(CGRect(x: -190, y: -190, width: 380, height: 380)),
               with: .radialGradient(gradient, center: .zero, startRadius: 0, endRadius: 185))
    }

    private func heat(_ c: GraphicsContext, _ strength: Double, _ time: Double) {
        light(c, strength, Self.amber)
        var c = c
        for ring in Self.dots {
            c.opacity = strength * (1 - ring.radius / 155) * (0.65 + 0.35 * cos(time * 4 + ring.radius * 0.047))
            c.fill(ring.path, with: .color(Color(red: 1, green: 146 / 255, blue: 21 / 255)))
        }
        waves(c, strength, time)
    }

    /// Five soft waves that sway as they rise, each fading in low on the cushion and out near the top.
    private func waves(_ c: GraphicsContext, _ strength: Double, _ time: Double) {
        var c = c
        c.opacity = 1
        c.addFilter(.shadow(color: Color(red: 1, green: 0.55, blue: 0.1), radius: 5 * space.scale))
        c.drawLayer { layer in
            for i in 0..<5 {
                let f = (time * 0.32 + Double(i) * 0.618).truncatingRemainder(dividingBy: 1)
                let x = Double(i - 2) * 38, bottom = 95 - f * 100
                var wave = Path()
                for step in 0...16 {
                    let up = Double(step) * 5
                    let point = CGPoint(x: x + sin(up * 0.11 + time * 1.6 + Double(i)) * 6, y: bottom - up)
                    if step == 0 { wave.move(to: point) } else { wave.addLine(to: point) }
                }
                layer.opacity = sin(f * .pi) * strength * 0.85
                layer.stroke(wave, with: .color(Color(red: 1, green: 0.96, blue: 0.84)),
                             style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
            }
        }
    }

    private func vent(_ c: GraphicsContext, _ strength: Double, _ time: Double) {
        light(c, strength, Self.violet)
        var c = c
        c.addFilter(.shadow(color: .white, radius: 3 * space.scale))
        c.drawLayer { layer in
            for i in 0..<48 {
                let f = (time * 0.42 + Double(i) * 0.618).truncatingRemainder(dividingBy: 1)
                let radius = 1.3 + Double(i % 3) * 0.63
                let centre = CGPoint(x: sin(Double(i * 145)) * 104, y: Double((i * 77) % 145) - 30 - f * 83)
                layer.opacity = sin(f * .pi) * strength
                layer.fill(Path(ellipseIn: CGRect(x: centre.x - radius, y: centre.y - radius, width: 2 * radius, height: 2 * radius)), with: .color(.white))
            }
        }
    }

    private static let amber = fade((255, 174, 50), (255, 179, 68), 2.0 / 3)
    private static let violet = fade((136, 115, 255), (134, 117, 246), 187.0 / 255)

    /// The reference fades to transparent black without premultiplying, so the rim darkens as it thins.
    private static func fade(_ inner: (Double, Double, Double), _ outer: (Double, Double, Double), _ alpha: Double) -> Gradient {
        func color(_ c: (Double, Double, Double), _ share: Double, _ opacity: Double) -> Color {
            Color(red: c.0 / 255 * share, green: c.1 / 255 * share, blue: c.2 / 255 * share, opacity: opacity)
        }
        return Gradient(stops: [.init(color: color(inner, 1, 1), location: 0)] + (0...8).map { i in
            let left = 1 - Double(i) / 8
            return .init(color: color(outer, left, alpha * left), location: 1 - 0.4 * left)
        })
    }

    /// The 10 px grid grouped by distance, because every dot at one distance has the same brightness.
    private static let dots: [(radius: Double, path: Path)] = {
        var rings: [Int: Path] = [:]
        for x in stride(from: -120, through: 120, by: 10) {
            for y in stride(from: -110, through: 110, by: 10) where x * x + y * y < 155 * 155 {
                rings[x * x + y * y, default: Path()].addEllipse(in: CGRect(x: Double(x) - 2.7, y: Double(y) - 2.7, width: 5.4, height: 5.4))
            }
        }
        return rings.map { (Double($0.key).squareRoot(), $0.value) }
    }()
}

// MARK: Buttons

private struct SeatButton: View {
    let seat: Seat
    let mode: SeatMode
    let level: Int?
    let supported: Bool
    let diameter: CGFloat
    let action: () -> Void

    var body: some View {
        let level = level ?? 0
        Button(action: action) {
            ZStack {
                ForEach(0..<3, id: \.self) { i in
                    SeatGlyph(mode: mode, index: i).opacity(level > 0 && i >= level ? 0.26 : 1)
                }
            }
            .foregroundStyle(level > 0 ? .white : Color(red: 0.6, green: 0.6, blue: 0.62))
            .frame(width: diameter * 0.54, height: diameter * 0.54)
            .frame(width: diameter, height: diameter)
            .background {
                ZStack {
                    if level == 0 { Blur().clipShape(Circle()) }
                    Circle().fill(LinearGradient(colors: fill(level), startPoint: .top, endPoint: .bottom))
                }
            }
            .overlay { Circle().strokeBorder(.white.opacity(0.67), lineWidth: 1) }
            .background {
                // Only outside the disc, so it does not grey the frosted one.
                Circle().fill(.black).shadow(color: Color(red: 0.1, green: 0.1, blue: 0.21).opacity(0.12), radius: 4.5, y: 2)
                    .mask { Rectangle().padding(-20).overlay { Circle().blendMode(.destinationOut) }.compositingGroup() }
            }
            .contentShape(Circle())
            .animation(.easeInOut(duration: 0.24), value: level)
        }
        .buttonStyle(SeatButtonStyle())
        .opacity(supported ? 1 : 0.45)
        .sensoryFeedback(.selection, trigger: level)
        .accessibilityLabel("\(seat.title) seat \(mode.title)")
        .accessibilityValue(!supported ? "Not supported by your car" : self.level == nil ? "Not reported" : ["Off", "Low", "Medium", "High"][min(max(level, 0), 3)])
        .accessibilityHint(supported ? "Changes the level: high, medium, low, off." : "")
    }

    private func fill(_ level: Int) -> [Color] {
        if level == 0 { return [.white.opacity(0.8), .white.opacity(0.63)] }
        return mode == .heat ? [Color(red: 1, green: 231 / 255, blue: 80 / 255), Color(red: 239 / 255, green: 174 / 255, blue: 12 / 255)]
            : [Color(red: 175 / 255, green: 160 / 255, blue: 250 / 255), Color(red: 121 / 255, green: 105 / 255, blue: 227 / 255)]
    }
}

private struct SeatButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.9 : 1)
            .animation(.easeInOut(duration: 0.16), value: configuration.isPressed)
    }
}

/// One fan blade or one heat arrow, from the reference's 60 x 60 drawing.
private struct SeatGlyph: Shape {
    let mode: SeatMode
    let index: Int

    func path(in rect: CGRect) -> Path {
        var p = Path()
        func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
        let place: CGAffineTransform
        if mode == .heat {
            p.move(to: at(10, 54))
            p.addCurve(to: at(17, 20), control1: at(21, 42), control2: at(8, 39))
            p.addLines([at(17, 20), at(22, 20), at(14, 6), at(4, 20), at(9, 20)])
            p.addCurve(to: at(7, 51), control1: at(1, 37), control2: at(15, 40))
            p.addQuadCurve(to: at(10, 54), control: at(6, 55))
            place = CGAffineTransform(translationX: CGFloat(index) * 17, y: 0)
        } else {
            p.move(to: at(29, 28))
            p.addCurve(to: at(29, 4), control1: at(24, 21), control2: at(23, 7))
            p.addQuadCurve(to: at(48, 12), control: at(38, 0))
            p.addQuadCurve(to: at(43, 22), control: at(53, 19))
            p.addLine(to: at(32, 29))
            place = CGAffineTransform(translationX: 30, y: 30).rotated(by: CGFloat(index) * 2 * .pi / 3).translatedBy(x: -30, y: -30)
        }
        p.closeSubpath()
        return p.applying(place).applying(CGAffineTransform(scaleX: rect.width / 60, y: rect.height / 60))
    }
}

// MARK: Timer

/// The system clock symbol shows another hour.
private struct ClockFace: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path(ellipseIn: CGRect(x: 2, y: 2, width: 20, height: 20))
        p.move(to: CGPoint(x: 12, y: 6))
        p.addLines([CGPoint(x: 12, y: 6), CGPoint(x: 12, y: 12), CGPoint(x: 16, y: 14)])
        return p.applying(CGAffineTransform(scaleX: rect.width / 24, y: rect.height / 24))
    }
}

private struct SeatTimerDialog: View {
    let model: CarModel
    @State private var shown = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack {
            Color(red: 20 / 255, green: 37 / 255, blue: 52 / 255).opacity(0.4).ignoresSafeArea()
                .onTapGesture { close() }
                .accessibilityHidden(true)
            VStack(spacing: 0) {
                Text("Turn seats off after").font(.title2.bold()).tracking(-0.5).accessibilityAddTraits(.isHeader)
                Text("Keep the app open. If it is closed, the seats may stay on until you open it again.")
                    .font(.footnote).foregroundStyle(Theme.muted).padding(.top, 6)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 0) { times }
                    VStack(spacing: 0) { times }
                }
                .padding(.top, 6)
                HStack(spacing: 0) {
                    option("Clear timer") { model.seats.clearTimer() }
                    option("Cancel") {}
                }
            }
            .multilineTextAlignment(.center)
            .padding(20)
            .frame(maxWidth: 360)
            .background(Theme.surface, in: .rect(cornerRadius: 22, style: .continuous))
            .padding(.horizontal, 20)
            .accessibilityAddTraits(.isModal)
            .accessibilityAction(.escape) { close() }
        }
        .opacity(shown ? 1 : 0)
        .onAppear { withAnimation(.easeOut(duration: 0.18)) { shown = true } }
        .appAppearance()
    }

    @ViewBuilder private var times: some View {
        option("15 min") { model.seats.setTimer(minutes: 15) }
        option("30 min") { model.seats.setTimer(minutes: 30) }
        option("1 hour") { model.seats.setTimer(minutes: 60) }
    }

    private func option(_ title: String, _ action: @escaping () -> Void) -> some View {
        Button {
            action()
            close()
        } label: {
            Text(title).font(.callout.weight(.semibold)).padding(14).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(Color.accentColor)
    }

    private func close() {
        withAnimation(.easeOut(duration: 0.18)) { shown = false } completion: { withoutAnimation { dismiss() } }
    }
}
