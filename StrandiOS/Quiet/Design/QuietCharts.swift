import SwiftUI

// MARK: - Quiet charts
//
// One grammar for every drawing in the shell: a grey line is history, a soft band is the wearer's
// normal (or a zone, or a target), and the coloured dot is the wearer right now. Nothing here invents
// a value: a missing reading breaks the line, and the dot is drawn only when the latest point exists.

/// A line of daily (or per-sample) values with an optional reference band and a dot on the last point.
struct QuietLineChart: View {
    /// Oldest to newest. `nil` is a day with no reading: the line breaks there.
    let values: [Double?]
    /// The reference range drawn behind the line.
    var band: ClosedRange<Double>? = nil
    /// The vertical domain. `nil` fits it to the values and the band.
    var domain: ClosedRange<Double>? = nil
    var accent: Color
    var height: CGFloat = 72
    /// Text set beside the dot (the current value).
    var endLabel: String? = nil
    /// What a screen reader says in place of the drawing.
    var description: String

    private var resolvedDomain: ClosedRange<Double> {
        if let domain, domain.upperBound > domain.lowerBound { return domain }
        var low = Double.infinity, high = -Double.infinity
        for case let value? in values {
            low = min(low, value)
            high = max(high, value)
        }
        if let band {
            low = min(low, band.lowerBound)
            high = max(high, band.upperBound)
        }
        guard low.isFinite, high.isFinite else { return 0...1 }
        if high - low < 1e-9 { return (low - 1)...(high + 1) }
        let pad = (high - low) * 0.12
        return (low - pad)...(high + pad)
    }

    private func point(_ index: Int, _ value: Double, _ d: ClosedRange<Double>, _ size: CGSize) -> CGPoint {
        let count = values.count
        let x = count > 1 ? CGFloat(index) / CGFloat(count - 1) * (size.width - 4) : size.width - 4
        let unit = (value - d.lowerBound) / (d.upperBound - d.lowerBound)
        let y = (1 - CGFloat(min(1, max(0, unit)))) * (size.height - 8) + 4
        return CGPoint(x: x, y: y)
    }

    private func linePath(_ d: ClosedRange<Double>, _ size: CGSize) -> Path {
        var path = Path()
        var penDown = false
        for (index, value) in values.enumerated() {
            guard let value else { penDown = false; continue }
            let p = point(index, value, d, size)
            if penDown {
                path.addLine(to: p)
            } else {
                // The zero-length segment makes a lone reading render as a round cap.
                path.move(to: p)
                path.addLine(to: p)
                penDown = true
            }
        }
        return path
    }

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            let d = resolvedDomain
            ZStack(alignment: .topLeading) {
                if let band {
                    let top = point(0, band.upperBound, d, size).y
                    let bottom = point(0, band.lowerBound, d, size).y
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(Quiet.band)
                        .frame(width: size.width, height: max(4, bottom - top))
                        .offset(y: top)
                }
                linePath(d, size)
                    .stroke(Quiet.line, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
                if let last = values.indices.last, let value = values[last] {
                    let p = point(last, value, d, size)
                    Circle().fill(accent).frame(width: 8, height: 8).offset(x: p.x - 4, y: p.y - 4)
                    if let endLabel {
                        Text(endLabel)
                            .font(QuietType.axis)
                            .foregroundStyle(Quiet.textPrimary)
                            .frame(width: size.width, alignment: .trailing)
                            .offset(y: p.y >= 22 ? p.y - 22 : p.y + 10)
                    }
                }
            }
        }
        .frame(height: height)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(description)
    }
}

/// A row-scale line: the same grammar at 150 by 40, decorative beside a value that is already text.
struct QuietSparkline: View {
    let values: [Double?]
    var accent: Color

    var body: some View {
        QuietLineChart(values: values, accent: accent, height: 40, description: "")
            .frame(width: 150)
            .accessibilityHidden(true)
    }
}

/// Today's value on its scale, with the target marked: the track is the scale, the band is the
/// target, the dot is now. The gap between the dot and the band is the room left.
struct QuietGauge: View {
    let value: Double
    let maximum: Double
    var target: ClosedRange<Double>? = nil
    var accent: Color
    var maxLabel: String
    var targetLabel: String? = nil
    var description: String

    private func x(_ v: Double, _ width: CGFloat) -> CGFloat {
        width * CGFloat(min(1, max(0, v / max(maximum, 1e-9))))
    }

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width
            let now = x(value, width)
            ZStack(alignment: .topLeading) {
                Capsule().fill(Quiet.track).frame(width: width, height: 2).offset(y: 11)
                if let target {
                    let low = x(target.lowerBound, width), high = x(target.upperBound, width)
                    Capsule().fill(Quiet.bandStrong)
                        .frame(width: max(10, high - low), height: 12)
                        .offset(x: low, y: 6)
                }
                Capsule().fill(Quiet.line).frame(width: now, height: 2).offset(y: 11)
                Circle().fill(accent).frame(width: 12, height: 12)
                    .offset(x: min(width - 12, max(0, now - 6)), y: 6)
                Text("0")
                    .font(QuietType.axis).foregroundStyle(Quiet.textSecondary)
                    .offset(y: 28)
                Text(maxLabel)
                    .font(QuietType.axis).foregroundStyle(Quiet.textSecondary)
                    .frame(width: width, alignment: .trailing)
                    .offset(y: 28)
                if let target, let targetLabel {
                    let mid = (x(target.lowerBound, width) + x(target.upperBound, width)) / 2
                    Text(targetLabel)
                        .font(QuietType.axis).foregroundStyle(Quiet.textSecondary)
                        .fixedSize()
                        .position(x: min(width - 56, max(56, mid)), y: 35)
                }
            }
        }
        .frame(height: 44)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(description)
    }
}

/// The four lanes a night is drawn in, top to bottom.
enum QuietSleepStage: Int, CaseIterable {
    case awake, rem, light, deep

    var title: String {
        switch self {
        case .awake: return String(localized: "Awake")
        case .rem: return String(localized: "REM")
        case .light: return String(localized: "Light")
        case .deep: return String(localized: "Deep")
        }
    }

    var color: Color {
        switch self {
        case .awake: return Quiet.stageAwake
        case .rem: return Quiet.stageREM
        case .light: return Quiet.stageLight
        case .deep: return Quiet.stageDeep
        }
    }
}

/// One stretch of a night spent in one stage. Times are seconds since 1970.
struct QuietSleepSegment: Identifiable {
    let id: Int
    let stage: QuietSleepStage
    let start: TimeInterval
    let end: TimeInterval
}

/// A night as four labelled lanes, so the chart needs no legend.
struct QuietHypnogram: View {
    let segments: [QuietSleepSegment]
    let start: TimeInterval
    let end: TimeInterval
    var description: String

    /// The width of the lane-label gutter; the caption under the chart insets by the same amount.
    static let gutter: CGFloat = 48
    private static let lanePitch: CGFloat = 32
    private static let blockHeight: CGFloat = 14

    var body: some View {
        GeometryReader { geo in
            let plot = max(0, geo.size.width - Self.gutter)
            let span = max(end - start, 1)
            ZStack(alignment: .topLeading) {
                ForEach(QuietSleepStage.allCases, id: \.rawValue) { stage in
                    let y = CGFloat(stage.rawValue) * Self.lanePitch
                    Text(stage.title)
                        .font(QuietType.axis)
                        .foregroundStyle(Quiet.textSecondary)
                        .frame(height: Self.blockHeight)
                        .offset(y: y)
                    Rectangle()
                        .fill(Quiet.hairlineSoft)
                        .frame(width: plot, height: 1)
                        .offset(x: Self.gutter, y: y + Self.blockHeight / 2)
                }
                ForEach(segments) { segment in
                    let x = Self.gutter + plot * CGFloat((segment.start - start) / span)
                    let width = max(2, plot * CGFloat((segment.end - segment.start) / span))
                    RoundedRectangle(cornerRadius: min(3, width / 2), style: .continuous)
                        .fill(segment.stage.color)
                        .frame(width: width, height: Self.blockHeight)
                        .offset(x: x, y: CGFloat(segment.stage.rawValue) * Self.lanePitch)
                }
            }
        }
        .frame(height: Self.lanePitch * 3 + Self.blockHeight)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(description)
    }
}

/// A weight plan as a line: where the weight has been, where it is today, and the dotted path to
/// the goal on its target date.
struct QuietTrajectory: View {
    /// One point of the weight history: `t` is progress through the plan, 0 at its start and 1 on
    /// the target date.
    struct Point {
        let t: Double
        let kg: Double
    }

    /// Start to yesterday, oldest first.
    let history: [Point]
    let now: Point
    let goalKg: Double
    var accent: Color
    var nowLabel: String
    var description: String

    private var domain: ClosedRange<Double> {
        let all = history.map(\.kg) + [now.kg, goalKg]
        let low = all.min() ?? goalKg, high = all.max() ?? now.kg
        if high - low < 1e-9 { return (low - 1)...(high + 1) }
        let pad = (high - low) * 0.12
        return (low - pad)...(high + pad)
    }

    private func place(_ p: Point, _ d: ClosedRange<Double>, _ size: CGSize) -> CGPoint {
        let x = CGFloat(min(1, max(0, p.t))) * (size.width - 4)
        let unit = (p.kg - d.lowerBound) / (d.upperBound - d.lowerBound)
        return CGPoint(x: x, y: (1 - CGFloat(unit)) * (size.height - 8) + 4)
    }

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            let d = domain
            let here = place(now, d, size)
            let goal = place(Point(t: 1, kg: goalKg), d, size)
            ZStack(alignment: .topLeading) {
                Path { path in
                    path.move(to: here)
                    path.addLine(to: goal)
                }
                .stroke(Quiet.projection, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [1, 6]))
                Path { path in
                    let points = (history + [now]).map { place($0, d, size) }
                    guard let first = points.first else { return }
                    path.move(to: first)
                    for p in points.dropFirst() { path.addLine(to: p) }
                }
                .stroke(Quiet.line, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
                Circle().stroke(Quiet.line, lineWidth: 1.5).background(Circle().fill(Quiet.ground))
                    .frame(width: 7, height: 7).offset(x: goal.x - 3.5, y: goal.y - 3.5)
                Circle().fill(accent).frame(width: 8, height: 8).offset(x: here.x - 4, y: here.y - 4)
                if here.x < size.width * 0.6 {
                    Text(nowLabel)
                        .font(QuietType.axis).foregroundStyle(Quiet.textPrimary)
                        .fixedSize()
                        .offset(x: here.x + 10, y: max(0, here.y - 18))
                } else {
                    Text(nowLabel)
                        .font(QuietType.axis).foregroundStyle(Quiet.textPrimary)
                        .frame(width: max(0, here.x - 10), alignment: .trailing)
                        .offset(y: min(size.height - 14, here.y + 8))
                }
            }
        }
        .frame(height: 76)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(description)
    }
}
