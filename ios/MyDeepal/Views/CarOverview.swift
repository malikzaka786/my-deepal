import DeepalKit
import SwiftUI

/// Transparent panels from the S05 asset set are aligned on the same 750 x 500 canvas.
struct VehicleArtwork: View {
    let openings: ServiceState.Openings?
    /// Doors are reported as driver and passenger; windows and rear doors as left and right.
    var driverOnRight = false
    /// Shown on the front door nearest the viewer.
    var lock: LockBadge?

    private var layers: [String] {
        var parts: [String] = []
        var outlines: [String] = []
        func door(_ side: String, _ open: Bool?, _ window: Bool?) {
            if window != true { parts.append((open == true ? "openDoor-" : "") + "windows" + side + "0") }
            parts.append(side + (open == true ? "1" : "0"))
            if open == true { outlines.append(side + "0-outline") }
        }
        let d = openings?.doors
        let w = openings?.windows
        door("RB", d?.rearRight, w?.rearRight)
        door("RF", driverOnRight ? d?.driver : d?.passenger, w?.frontRight)
        if openings?.trunk != true { parts.append("trunk0") }
        parts.append("car1")
        if openings?.trunk == true { parts.append("trunk1") }
        parts.append(openings?.hood == true ? "hood1" : "hood0")
        door("LB", d?.rearLeft, w?.rearLeft)
        door("LF", driverOnRight ? d?.passenger : d?.driver, w?.frontLeft)
        return parts + outlines
    }

    var body: some View {
        ZStack {
            ForEach(layers, id: \.self) { part in
                Image("S05-" + part).resizable().scaledToFit()
            }
        }
        .aspectRatio(1.5, contentMode: .fit)
        .overlay {
            // Placed and sized on the 750 x 500 canvas, so it scales with the car.
            GeometryReader { geo in
                lock.frame(width: geo.size.width * 0.056, height: geo.size.width * 0.056)
                    .position(x: geo.size.width * 0.66, y: geo.size.height * 0.5)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Lock status only. The commands live in Controls. The car's paint is the same in light and dark mode,
/// so these colours are fixed.
struct LockBadge: View {
    let locked: Bool?

    var status: String {
        switch locked {
        case true?: "Locked"
        case false?: "Unlocked"
        case nil: "Lock status unknown"
        }
    }

    var body: some View {
        let (symbol, fill): (String, Color) = switch locked {
        case true?: ("lock.fill", Color(red: 0, green: 0.33, blue: 0.34))
        case false?: ("lock.open.fill", Color(red: 0.72, green: 0.39, blue: 0))
        case nil: ("questionmark", Color(red: 0.36, green: 0.4, blue: 0.46))
        }
        GeometryReader { geo in
            Circle().fill(fill)
                .overlay { Circle().strokeBorder(.white, lineWidth: geo.size.width * 0.06) }
                .overlay {
                    Image(systemName: symbol).resizable().scaledToFit().fontWeight(.semibold)
                        .foregroundStyle(.white).frame(height: geo.size.width * 0.46)
                }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(status)
    }
}

/// Overhead S05, nose up. CarTop.png points left with left-hand drive, so it is turned upright and
/// mirrored to put the wheel on the right. The body is symmetrical, so tires stay on their own side.
struct OverheadCar: View {
    let length: CGFloat
    static let aspect: CGFloat = 510.0 / 1072.0

    var body: some View {
        Image("CarTop")
            .resizable()
            .frame(width: length, height: length * Self.aspect)
            .saturation(0).brightness(0.05)
            .rotationEffect(.degrees(90))
            .scaleEffect(x: -1)
            .frame(width: length * Self.aspect, height: length)
            .shadow(color: .black.opacity(0.28), radius: 14, y: 8)
            .accessibilityHidden(true)
    }
}

/// An elbowed teal line ending in a ring on the car.
struct Callout: View {
    let from: CGPoint
    let to: CGPoint
    var tint: Color = .accentColor

    var body: some View {
        let elbow = CGPoint(x: from.x + (to.x - from.x) * 0.42, y: from.y)
        ZStack {
            Path { p in
                p.move(to: from)
                p.addLine(to: elbow)
                p.addLine(to: to)
            }
            .stroke(tint, style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
            Circle().fill(.white).overlay { Circle().strokeBorder(tint, lineWidth: 2) }
                .frame(width: 10, height: 10).position(to)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Four pressures around the overhead car, drawn like the tire page on the car's own screen: blue rings, lit wheels
/// and dashed lines to the figures.
struct TireStage: View {
    let state: ServiceState
    let minBar: Double?
    let height: CGFloat

    private static let ring = Color(red: 0.2, green: 0.52, blue: 0.9)

    var body: some View {
        let length = height * 0.72
        GeometryReader { geo in
            let center = CGPoint(x: geo.size.width / 2, y: height / 2)
            ZStack {
                ForEach([1.28, 1.0, 0.72], id: \.self) { scale in
                    Circle().fill(Self.ring.opacity(0.1)).frame(width: length * scale).position(center)
                }
                .accessibilityHidden(true)
                OverheadCar(length: length).position(center)
                corner(state.tires?.frontLeft, left: true, front: true, length, center)
                corner(state.tires?.frontRight, left: false, front: true, length, center)
                corner(state.tires?.rearLeft, left: true, front: false, length, center)
                corner(state.tires?.rearRight, left: false, front: false, length, center)
            }
        }
        .frame(height: height)
        .dynamicTypeSize(...DynamicTypeSize.xLarge) // The figures sit in a fixed drawing. VoiceOver reads the summary.
    }

    private func corner(_ tire: ServiceState.Tires.Tire?, left: Bool, front: Bool, _ length: CGFloat, _ center: CGPoint) -> some View {
        let alarm = TireCorner.low(tire, minBar: minBar)
        let side: CGFloat = left ? -1 : 1
        let x = center.x + side * length * 0.2
        let column = min(92, center.x - length * 0.2)
        let line = front ? 30 : height - 12
        return ZStack {
            wheel(alarm ? Theme.alarm : tire?.bar == nil ? Theme.muted : nil)
                .frame(width: length * 0.07, height: length * 0.15)
                .position(x: x, y: center.y + length * (front ? -0.265 : 0.31))
            Path { p in
                p.move(to: CGPoint(x: x + side * column, y: line))
                p.addLine(to: CGPoint(x: x, y: line))
                p.addLine(to: CGPoint(x: x, y: center.y + length * (front ? -0.42 : 0.4)))
            }
            .stroke(alarm ? Theme.alarm : Theme.muted.opacity(0.7), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
            .accessibilityHidden(true)
            TireCorner(tire: tire, minBar: minBar, front: front)
                .frame(width: column - 8, height: 56, alignment: front ? .top : .bottom)
                .position(x: x + side * (column + 8) / 2, y: front ? 32 : line - 31)
        }
    }

    /// Lit in the car's green to blue, or in one colour when the tire is low or has no reading.
    private func wheel(_ tint: Color?) -> some View {
        let shape = RoundedRectangle(cornerRadius: 3, style: .continuous)
        let edge = tint ?? Color(red: 0.42, green: 0.86, blue: 0.7)
        let lit = tint.map { [$0.opacity(0.55), $0, $0.opacity(0.55)] }
            ?? [Color(red: 0.55, green: 0.92, blue: 0.72), Color(red: 0.05, green: 0.66, blue: 0.76), Color(red: 0.12, green: 0.5, blue: 0.72)]
        return shape.fill(LinearGradient(colors: lit, startPoint: .top, endPoint: .bottom))
            .overlay { shape.strokeBorder(edge, lineWidth: 1) }
            .shadow(color: edge.opacity(0.8), radius: 4)
            .accessibilityHidden(true)
    }
}

/// One figure in psi, as the car shows it, above its line. A front note goes under the line, a rear one over the figure.
struct TireCorner: View {
    let tire: ServiceState.Tires.Tire?
    let minBar: Double?
    let front: Bool

    private var alarm: Bool { Self.low(tire, minBar: minBar) }

    static func low(_ tire: ServiceState.Tires.Tire?, minBar: Double?) -> Bool {
        if tire?.alarm == true { return true }
        if let bar = tire?.bar, let minBar {
            return Format.psiValue(bar: bar) < Format.psiValue(bar: minBar)
        }
        return false
    }

    /// All four in words, for VoiceOver.
    static func summary(_ tires: ServiceState.Tires?, minBar: Double?) -> String {
        [("Front left", tires?.frontLeft), ("front right", tires?.frontRight), ("rear left", tires?.rearLeft), ("rear right", tires?.rearRight)]
            .map { name, tire in
                name + " " + (tire?.bar.map { Format.psi(bar: $0) } ?? "no reading") + (low(tire, minBar: minBar) ? " low" : "")
            }
            .joined(separator: ", ")
    }

    static func anyLow(_ tires: ServiceState.Tires?, minBar: Double?) -> Bool {
        [tires?.frontLeft, tires?.frontRight, tires?.rearLeft, tires?.rearRight].contains { low($0, minBar: minBar) }
    }

    var body: some View {
        VStack(spacing: front ? 8 : 0) {
            if !front { note }
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Text(tire?.bar.map { "\(Format.psiValue(bar: $0))" } ?? "—").fontWeight(.bold)
                if tire?.bar != nil { Text("psi") }
            }
            if front { note }
        }
        .font(.body)
        .monospacedDigit()
        .lineLimit(1).minimumScaleFactor(0.5)
        .foregroundStyle(alarm ? Theme.alarm : Color.primary)
    }

    @ViewBuilder private var note: some View {
        if alarm {
            Label("Low", systemImage: "exclamationmark.triangle.fill").font(.caption.bold())
        } else if tire?.bar == nil {
            Text("No reading").font(.caption).foregroundStyle(Theme.muted)
        }
    }
}

/// Doors, windows and lids the car reports open, or readings that disagree.
struct OpeningsNotice: View {
    let state: ServiceState
    /// Also says when the window position is simply not known. Only Controls needs that.
    var showsUnknown = false

    var body: some View {
        let conflict = state.openings?.windowsConflict == true && state.supports(.windows)
        if !state.openItems.isEmpty || conflict {
            let known = state.openItems.isEmpty ? nil : "Open: " + state.openItems.joined(separator: ", ")
            let unknown = conflict ? "Window readings disagree. Check the car." : nil
            Label([known, unknown].compactMap { $0 }.joined(separator: "\n"), systemImage: "exclamationmark.triangle.fill")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Theme.warn)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 14).padding(.vertical, 10)
                .background(Theme.warn.opacity(0.1), in: .rect(cornerRadius: 14, style: .continuous))
                .accessibilityElement(children: .combine)
        }
        if showsUnknown && !conflict && state.windowPositionUncertain && state.supports(.windows) {
            Label("Window position unavailable", systemImage: "questionmark.circle")
                .font(.footnote.weight(.medium)).foregroundStyle(Theme.muted)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
