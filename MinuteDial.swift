import SwiftUI

enum TimerDisplayStyle: String, Codable, CaseIterable, Identifiable {
    case disc, bar, blocks

    var id: String { rawValue }
    var title: String { rawValue.capitalized }
}

struct MinuteDial: View {
    private nonisolated static let hourScale = (minutes: 60, tickCount: 60, labelEvery: 5)
    private static let scales: [(minutes: Int, tickCount: Int, labelEvery: Int)] = [
        (5, 20, 4),
        (15, 30, 6),
        (30, 30, 3),
        hourScale,
        (120, 24, 6),
        (240, 24, 6),
        (480, 32, 4),
        (720, 48, 8),
        (maximumTimerMinutes, 48, 6),
    ]

    nonisolated static let defaultScaleMinutes = hourScale.minutes
    static let standardScales = scales.map(\.minutes)
    static let red = Color(red: 0.86, green: 0.09, blue: 0.19)
    private static let fullTurn = 2 * Double.pi

    let remaining: Int
    let scaleMinutes: Int
    var tint = red

    static func scale(for seconds: Int, preferred: Int = defaultScaleMinutes) -> Int {
        standardScales.first { $0 >= preferred && $0 * 60 >= seconds } ?? maximumTimerMinutes
    }

    static func scaleLabel(for minutes: Int) -> String {
        if minutes > defaultScaleMinutes && minutes.isMultiple(of: 60) {
            return "\(minutes / 60) h"
        }
        return "\(minutes) min"
    }

    static func minutes(at point: CGPoint, side: CGFloat, scale: Int) -> Int? {
        let x = point.x - side / 2
        let y = point.y - side / 2
        guard hypot(x, y) > side * 0.06 else { return nil }
        // Measure anticlockwise from twelve o’clock, where a full scale can be selected.
        let angle = atan2(-x, -y)
        let sweep = angle > 0 ? angle : angle + fullTurn
        let minutes = Int((sweep * Double(scale) / fullTurn).rounded())
        return max(1, min(maximumTimerMinutes, minutes))
    }

    var body: some View {
        Canvas { context, size in
            let centre = CGPoint(x: size.width / 2, y: size.height / 2)
            let radius = min(size.width, size.height) / 2
            let secondsPerTurn = scaleMinutes * 60
            let fraction = min(1, max(0, Double(remaining) / Double(secondsPerTurn)))
            let handAngle = -.pi / 2 - Self.fullTurn * fraction
            let discRadius = 0.76 * radius
            let ink = Color(red: 0.12, green: 0.13, blue: 0.15)
            let scale = Self.scales.first { $0.minutes == scaleMinutes } ?? Self.hourScale
            let labelSize = radius * (scaleMinutes > Self.defaultScaleMinutes ? 0.09 : 0.105)

            func point(_ angle: Double, _ distance: CGFloat) -> CGPoint {
                CGPoint(x: centre.x + distance * cos(angle), y: centre.y + distance * sin(angle))
            }
            func circle(_ radius: CGFloat) -> Path {
                Path(ellipseIn: CGRect(x: centre.x - radius, y: centre.y - radius,
                                       width: 2 * radius, height: 2 * radius))
            }
            func line(from start: CGPoint, to end: CGPoint) -> Path {
                Path { path in
                    path.move(to: start)
                    path.addLine(to: end)
                }
            }

            let face = circle(radius * 0.996)
            let disc = circle(discRadius)
            context.fill(face, with: .color(Color(white: 0.98)))
            context.stroke(face, with: .color(.black.opacity(0.14)), lineWidth: 1)
            context.fill(disc, with: .color(Color(white: 0.93)))
            if fraction == 1 {
                context.fill(disc, with: .color(tint))
            } else if fraction > 0 {
                var wedge = Path()
                wedge.move(to: centre)
                wedge.addArc(center: centre, radius: discRadius,
                             startAngle: .radians(handAngle), endAngle: .degrees(-90),
                             clockwise: false)
                wedge.closeSubpath()
                context.fill(wedge, with: .color(tint))
            }

            for mark in 0..<scale.tickCount {
                let angle = -.pi / 2 - Self.fullTurn * Double(mark) / Double(scale.tickCount)
                let showsLabel = mark.isMultiple(of: scale.labelEvery)
                let outerRadius = radius * (showsLabel ? 0.822 : 0.79)
                let tick = line(from: point(angle, discRadius + 1), to: point(angle, outerRadius))
                context.stroke(tick, with: .color(ink), lineWidth: radius * (showsLabel ? 0.012 : 0.006))

                guard showsLabel else { continue }
                let minutes = mark * scaleMinutes / scale.tickCount
                var label = context.resolve(Text(verbatim: markingLabel(for: minutes))
                    .font(.system(size: labelSize, weight: .medium)))
                label.shading = .color(ink)
                context.draw(label, at: point(angle, radius * 0.902))
            }

            let pointer = line(from: centre, to: point(handAngle, radius * 0.28))
            context.stroke(pointer, with: .color(ink),
                           style: StrokeStyle(lineWidth: radius * 0.069, lineCap: .round))
            context.fill(circle(radius * 0.093), with: .color(ink))
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
    }

    private func markingLabel(for minutes: Int) -> String {
        guard scaleMinutes > Self.defaultScaleMinutes, minutes > 0 else { return String(minutes) }
        let (hours, remainder) = minutes.quotientAndRemainder(dividingBy: 60)
        if remainder == 0 { return "\(hours)h" }
        return hours == 0 ? "½h" : "\(hours)½h"
    }
}

struct ProgressDisplay: View {
    let fraction: Double
    let style: TimerDisplayStyle
    let tint: Color

    var body: some View {
        Canvas { context, size in
            let count = style == .blocks ? 10 : 1
            let spacing = count == 1 ? 0 : min(8, size.width / 42)
            let width = (size.width - Double(count - 1) * spacing) / Double(count)
            let height = size.height
            let radius = min(height * 0.24, width / 4)
            let progress = min(1, max(0, fraction)) * Double(count)

            for index in 0..<count {
                let track = CGRect(x: Double(index) * (width + spacing), y: 0, width: width, height: height)
                let outline = Path(roundedRect: track, cornerRadius: radius)
                context.fill(outline, with: .color(.primary.opacity(0.1)))

                let filled = min(1, max(0, progress - Double(index))) * width
                if filled > 0 {
                    let fill = CGRect(x: track.minX, y: 0, width: filled, height: height)
                    var clipped = context
                    clipped.clip(to: outline)
                    clipped.fill(Path(fill), with: .color(tint))
                }
            }
        }
        .accessibilityHidden(true)
    }
}
