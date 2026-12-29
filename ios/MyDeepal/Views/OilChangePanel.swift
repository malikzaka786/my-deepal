import DeepalKit
import SwiftUI

/// Distance to the next oil change on a deep teal panel. The colours are fixed, so it looks the same in light and dark.
struct OilChangePanel: View {
    let service: OilService?
    @Environment(\.dynamicTypeSize) private var size
    @ScaledMetric(relativeTo: .largeTitle) private var figureSize = 50.0

    private static let mint = Color(red: 0.66, green: 0.97, blue: 0.85)

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Next oil change").font(.title3.bold())
                figure
                Text(footnote).font(.headline).foregroundStyle(Self.mint).fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            // Large text needs the width more than the picture does.
            if !size.isAccessibilitySize { OilDrop().frame(width: 84, height: 132) }
        }
        .foregroundStyle(.white)
        .padding(.leading, 22).padding(.trailing, 26).padding(.vertical, 20)
        .frame(minHeight: 176)
        .background {
            LinearGradient(colors: [Color(red: 0, green: 0.45, blue: 0.43), Color(red: 0, green: 0.33, blue: 0.33), Color(red: 0, green: 0.18, blue: 0.19)],
                           startPoint: .topLeading, endPoint: .trailing)
        }
        .clipShape(shape)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Next oil change")
        .accessibilityValue(spoken)
    }

    private var parts: (value: String, unit: String?) {
        switch service?.status {
        case let .left(km)?: (Format.tenths(km), "km left")
        case .due?: ("Due now", nil)
        case let .overdue(km)?: (Format.tenths(km), "km overdue")
        case nil: ("—", nil)
        }
    }

    private var footnote: String { service.map { "Due at " + Format.groupedKm($0.dueKm) } ?? "Odometer reading unavailable" }

    private var figure: some View {
        let layout = size.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 7))
        return layout {
            Text(parts.value).font(.system(size: parts.unit == nil ? figureSize * 0.8 : figureSize, weight: .bold)).tracking(-1).minimumScaleFactor(0.5)
            if let unit = parts.unit { Text(unit).font(.title3).minimumScaleFactor(0.7).layoutPriority(1) }
        }
        .monospacedDigit().lineLimit(1)
    }

    private var spoken: String {
        guard service != nil else { return "Unavailable, no odometer reading" }
        return [parts.value, parts.unit?.replacingOccurrences(of: "km", with: "kilometers")].compactMap { $0 }.joined(separator: " ") + ", " + footnote
    }
}

/// Decorative glass drop, drawn in code so it stays sharp at any size.
private struct OilDrop: View {
    private let light = Color(red: 0.72, green: 1, blue: 0.86)
    private let green = Color(red: 0.25, green: 0.78, blue: 0.58)

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            ZStack {
                // Light pooled on the floor.
                Ellipse().fill(RadialGradient(colors: [green.opacity(0.75), .clear], center: .center, startRadius: 0, endRadius: w * 0.75))
                    .frame(width: w * 1.5, height: h * 0.2).blur(radius: 5).position(x: w / 2, y: h * 1.03)
                DropShape().fill(LinearGradient(colors: [light.opacity(0.12), green.opacity(0.16), green.opacity(0.42)], startPoint: .top, endPoint: .bottom))
                // Glow inside the lower right.
                DropShape().fill(RadialGradient(colors: [light.opacity(0.6), green.opacity(0.45), .clear],
                                                center: UnitPoint(x: 0.64, y: 0.93), startRadius: 0, endRadius: w * 0.62))
                // Thick glass rim, blurred inward, then a crisp edge.
                DropShape().stroke(LinearGradient(colors: [light.opacity(0.5), green, light], startPoint: .top, endPoint: .bottom), lineWidth: 9)
                    .blur(radius: 3).clipShape(DropShape())
                DropShape().stroke(LinearGradient(colors: [.white.opacity(0.9), light.opacity(0.55), light], startPoint: .top, endPoint: .bottom), lineWidth: 1.2)
                // Window reflection on the left.
                Capsule().fill(LinearGradient(colors: [.white.opacity(0.75), .white.opacity(0.03)], startPoint: .top, endPoint: .bottom))
                    .frame(width: w * 0.12, height: h * 0.34).rotationEffect(.degrees(19)).blur(radius: 1.6)
                    .position(x: w * 0.27, y: h * 0.53)
            }
        }
        .accessibilityHidden(true)
    }
}

private struct DropShape: Shape {
    func path(in rect: CGRect) -> Path {
        let w = rect.width, h = rect.height, r = w / 2
        let middle = h - r
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: rect.minX + x, y: rect.minY + y) }
        var path = Path()
        path.move(to: p(r, 0))
        path.addCurve(to: p(w, middle), control1: p(r + w * 0.07, h * 0.2), control2: p(w, middle - h * 0.2))
        path.addArc(center: p(r, middle), radius: r, startAngle: .degrees(0), endAngle: .degrees(180), clockwise: false)
        path.addCurve(to: p(r, 0), control1: p(0, middle - h * 0.2), control2: p(r - w * 0.07, h * 0.2))
        path.closeSubpath()
        return path
    }
}
