import SwiftUI
import StrandAnalytics
import WhoopProtocol
import WhoopStore

// MARK: - Quiet · Workout detail
//
// One session, read the way the rest of the shell reads: one number (its strain), one sentence (where
// the time went), one drawing (heart rate through it), then the time in each zone and the few figures
// worth keeping. Editing, splits and deletion stay one push away in the full detail.
//
// Zones are binned from the heart rate stored over the session's own window, with the wearer's zone
// set, so a session saved from a suggestion reads the same as one started by hand.

struct QuietWorkoutDetailView: View {
    let row: WorkoutRow

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var repo: Repository
    @EnvironmentObject private var profile: ProfileStore

    @AppStorage(UnitPrefs.systemKey) private var unitSystemRaw = UnitSystem.metric.rawValue
    @AppStorage(UnitPrefs.distanceSystemKey) private var distanceRaw = ""

    @State private var samples: [HRSample] = []
    @State private var zoneSeconds: [Double]?
    @State private var estimatedKcal: Double?

    private var distanceSystem: UnitSystem {
        UnitPrefs.resolveDistance(system: UnitSystem(rawValue: unitSystemRaw) ?? .metric, override: distanceRaw)
    }

    private var start: Date { Date(timeIntervalSince1970: TimeInterval(row.startTs)) }
    private var minutes: Double { (row.durationS ?? Double(row.endTs - row.startTs)) / 60 }

    private var peak: Int? {
        let measured = samples.map(\.bpm).max()
        return [measured, row.maxHr].compactMap { $0 }.max()
    }

    private var average: Int? {
        if let stored = row.avgHr, stored > 0 { return stored }
        guard !samples.isEmpty else { return nil }
        return Int((Double(samples.reduce(0) { $0 + $1.bpm }) / Double(samples.count)).rounded())
    }

    private var kcal: Double? {
        if let stored = row.energyKcal, stored > 0 { return stored }
        return estimatedKcal
    }

    /// The session's heart rate, thinned to at most 160 points.
    private var trace: [Double?] {
        guard samples.count > 160 else { return samples.map { Double($0.bpm) } }
        let stride = Double(samples.count) / 160
        return (0..<160).map { Double(samples[min(samples.count - 1, Int(Double($0) * stride))].bpm) }
    }

    private var sentence: String {
        let length = QuietVoice.duration(minutes)
        guard let zoneSeconds else { return String(localized: "\(length). No heart rate was stored for it.") }
        return "\(length). \(QuietVoice.zones(seconds: zoneSeconds))"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            QuietHeaderBar {
                Text(start.formatted(.dateTime.weekday(.wide).day().month(.abbreviated).hour().minute()))
            } trailing: {
                QuietTextButton(title: String(localized: "Done")) { dismiss() }
            }
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 0) {
                    if let strain = QuietData.strainText(row.strain) {
                        QuietHero(label: WorkoutSource.displaySport(row.sport), accent: Quiet.amber,
                                  value: strain, unit: String(localized: "strain"))
                            .padding(.top, 20)
                    } else {
                        QuietHero(label: WorkoutSource.displaySport(row.sport), accent: Quiet.amber,
                                  value: QuietVoice.duration(minutes))
                            .padding(.top, 20)
                    }
                    QuietSentence(text: sentence)
                        .padding(.top, 16)
                    if trace.count >= 2 {
                        VStack(alignment: .leading, spacing: 8) {
                            QuietLineChart(values: trace, accent: Quiet.amber, height: 84,
                                           description: String(localized: "Heart rate through this session."))
                            QuietChartCaption(left: start.formatted(.dateTime.hour().minute()),
                                              right: peak.map { String(localized: "Peak \($0) bpm") })
                        }
                        .padding(.top, Quiet.blockGap)
                    }
                    if let zoneSeconds {
                        QuietSectionLabel(text: String(localized: "Time in zones"))
                            .padding(.top, Quiet.blockGap)
                        QuietZoneBars(seconds: zoneSeconds, zoneSet: profile.hrZoneSet)
                    }
                    QuietStrip(items: [
                        QuietStripItem(value: QuietVoice.duration(minutes), label: String(localized: "Time")),
                        QuietStripItem(value: average.map { "\($0)" } ?? "\u{2013}",
                                       label: String(localized: "Average bpm")),
                        QuietStripItem(value: kcal.map { QuietData.whole($0) } ?? "\u{2013}",
                                       label: String(localized: "kcal")),
                    ])
                    .padding(.top, 22)
                    VStack(spacing: 0) {
                        if let metres = row.distanceM, metres > 0 {
                            fact(String(localized: "Distance"),
                                 UnitFormatter.distanceFromMeters(metres, system: distanceSystem), first: true)
                        }
                        if let steps = row.steps, steps > 0 {
                            fact(String(localized: "Steps"), steps.formatted(),
                                 first: (row.distanceM ?? 0) <= 0)
                        }
                    }
                    if let notes = row.notes, !notes.isEmpty {
                        Text(notes)
                            .font(QuietType.body)
                            .foregroundStyle(Quiet.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, 16)
                    }
                    NavigationLink {
                        WorkoutDetailView(row: row)
                            .environmentObject(repo)
                            .environmentObject(profile)
                    } label: {
                        QuietRow(title: String(localized: "All details and edit"), showsRule: false) {
                            Text("\u{203A}").font(QuietType.body).foregroundStyle(Quiet.textSecondary)
                        }
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 12)
                }
                .padding(.bottom, 28)
            }
        }
        .padding(.horizontal, Quiet.margin)
        .background(Quiet.ground.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .toolbar(.hidden, for: .navigationBar)
        .task(id: row.startTs) { await load() }
    }

    private func fact(_ title: String, _ value: String, first: Bool) -> some View {
        QuietRow(title: title, showsRule: !first) {
            QuietRowValue(text: value, secondary: true)
        }
    }

    private func load() async {
        guard row.endTs > row.startTs else { return }
        let raw = await repo.hrSamples(from: row.startTs, to: row.endTs, limit: 20_000)
        samples = raw
        if !raw.isEmpty {
            let time = HRZones.timeInZone(raw, zoneSet: profile.hrZoneSet)
            zoneSeconds = time.seconds
            let user = UserProfile(weightKg: profile.weightKg, heightCm: profile.heightCm,
                                   age: Double(profile.age), sex: profile.sex)
            let resting = repo.days.last(where: { $0.restingHr != nil })?.restingHr.map(Double.init)
            let energy = Calories.estimateBoutCalories(raw, profile: user, hrmax: Double(profile.hrMax),
                                                       restingHR: resting).0
            estimatedKcal = energy >= 1 ? energy : nil
        } else if let summary = WorkoutZones.summary(from: [row]) {
            // An imported session carries its own split rather than raw heart rate.
            zoneSeconds = summary.minutes.map { $0 * 60 }
        }
    }
}
