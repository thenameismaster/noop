import SwiftUI
import StrandAnalytics

// MARK: - Quiet · Heart rate zones
//
// Five rows, hardest on top: the zone, its range in beats per minute, a bar for the time spent there
// and that time in words. One accent, deeper as the zone gets harder, so the eye finds the hard
// minutes without a rainbow. Bars are scaled to the longest zone, since the question is where the
// time went, not how long the session was.

struct QuietZoneBars: View {
    /// Seconds in zones 1 to 5.
    let seconds: [Double]
    let zoneSet: HRZoneSet
    var accent: Color = Quiet.amber
    /// The zone the wearer is in right now, marked with a dot. `nil` outside a live session.
    var current: Int? = nil

    private var longest: Double { max(seconds.max() ?? 0, 1) }

    private func range(_ zone: HRZone) -> String {
        zone.number == 5 ? "\(Int(zone.lower.rounded()))+"
                         : "\(Int(zone.lower.rounded()))\u{2013}\(Int(zone.upper.rounded()) - 1)"
    }

    var body: some View {
        VStack(spacing: 0) {
            ForEach(zoneSet.zones.reversed(), id: \.number) { zone in
                let time = zone.number <= seconds.count ? seconds[zone.number - 1] : 0
                HStack(spacing: 12) {
                    HStack(spacing: 6) {
                        Text(String(localized: "Zone \(zone.number)"))
                            .font(QuietType.body)
                            .foregroundStyle(Quiet.textPrimary)
                        if current == zone.number {
                            Circle().fill(accent).frame(width: 5, height: 5)
                        }
                    }
                    .frame(width: 64, alignment: .leading)
                    Text(range(zone))
                        .font(QuietType.caption)
                        .foregroundStyle(Quiet.textSecondary)
                        .monospacedDigit()
                        .frame(width: 58, alignment: .leading)
                    GeometryReader { proxy in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Quiet.track)
                            Capsule()
                                .fill(accent.opacity(0.4 + 0.15 * Double(zone.number - 1)))
                                .frame(width: time > 0 ? max(4, proxy.size.width * time / longest) : 0)
                        }
                    }
                    .frame(height: 6)
                    Text(QuietVoice.zoneTime(time))
                        .font(QuietType.secondary)
                        .foregroundStyle(time > 0 ? Quiet.textPrimary : Quiet.textSecondary)
                        .monospacedDigit()
                        .frame(width: 76, alignment: .trailing)
                }
                .frame(height: 34)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(String(localized: "Zone \(zone.number), \(range(zone)) beats per minute, \(QuietVoice.zoneTime(time))"))
            }
        }
    }
}
