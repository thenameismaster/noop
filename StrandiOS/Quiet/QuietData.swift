import SwiftUI
import StrandAnalytics
import WhoopProtocol
import WhoopStore

// MARK: - Quiet shell plumbing
//
// The seams between the Quiet screens and their host, and the handful of values more than one screen
// shows. A value two screens show is resolved HERE, once, so the screens cannot disagree about it.

/// The Quiet shell's tab tags.
enum QuietTab {
    static let today = 0
    static let sleep = 1
    static let train = 2
    static let fuel = 3
    static let trends = 4
}

/// Host-injected "switch to this tab". Only the shell owns tab selection.
struct QuietSwitchTabKey: EnvironmentKey {
    static let defaultValue: (@MainActor (Int) -> Void)? = nil
}

/// The height of host chrome over the bottom of a page, which `QuietScreen` keeps clear.
struct QuietBottomInsetKey: EnvironmentKey {
    static let defaultValue: CGFloat = 0
}

/// Host-injected hub for everything outside the five tabs (Settings, Devices, Apple Health, …).
struct QuietMoreContentKey: EnvironmentKey {
    static let defaultValue: AnyView? = nil
}

extension EnvironmentValues {
    var quietSwitchTab: (@MainActor (Int) -> Void)? {
        get { self[QuietSwitchTabKey.self] }
        set { self[QuietSwitchTabKey.self] = newValue }
    }

    var quietBottomInset: CGFloat {
        get { self[QuietBottomInsetKey.self] }
        set { self[QuietBottomInsetKey.self] = newValue }
    }

    var quietMoreContent: AnyView? {
        get { self[QuietMoreContentKey.self] }
        set { self[QuietMoreContentKey.self] = newValue }
    }
}

@MainActor
enum QuietData {

    // MARK: Days

    /// Local noon of a `yyyy-MM-dd` day key: a reference instant safely inside that day.
    static func noon(of dayKey: String) -> Date {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter.date(from: "\(dayKey) 12:00") ?? Date()
    }

    /// The `count` day keys ending at `date`, oldest first.
    static func dayKeys(endingAt date: Date, count: Int) -> [String] {
        let calendar = Calendar.current
        return (0..<count).reversed().compactMap { back in
            calendar.date(byAdding: .day, value: -back, to: date).map(Repository.localDayKey)
        }
    }

    /// Whole calendar days from `earlier` to `later`.
    static func daysBetween(_ earlier: Date, _ later: Date) -> Int {
        let calendar = Calendar.current
        return calendar.dateComponents([.day], from: calendar.startOfDay(for: earlier),
                                       to: calendar.startOfDay(for: later)).day ?? 0
    }

    // MARK: Strain

    /// Today's strain on the stored 0–100 scale, with the heart-rate samples it was scored from.
    ///
    /// The live score from today's heart rate, floored by the stored value: the same never-drop rule
    /// the rest of the app uses. Today's door and the Train screen both call this, so they agree.
    static func strainToday(repo: Repository, profile: ProfileStore,
                            now: Date = Date()) async -> (effort100: Double?, samples: [HRSample]) {
        let dayKey = repo.today?.day ?? Repository.logicalDayKey(now)
        let stored = repo.today ?? repo.days.last(where: { $0.day == dayKey })
        let from = Int(Repository.logicalDayStart(now).timeIntervalSince1970)
        let to = Int(now.timeIntervalSince1970)
        var samples: [HRSample] = []
        if to > from { samples = await repo.hrSamples(from: from, to: to, limit: 120_000) }
        let maxHR: Double? = profile.age > 0 ? StrainScorer.tanakaHRmax(age: Double(profile.age)) : nil
        let restingHR = stored?.restingHr.map(Double.init) ?? StrainScorer.defaultRestingHR
        let live: Double? = samples.isEmpty
            ? nil
            : StrainScorer.strain(samples, maxHR: maxHR, restingHR: restingHR,
                                  method: PuffinExperiment.effortMethod, sex: profile.sex)
        return (StrainScorer.effectiveEffort(live: live, stored: stored?.strain), samples)
    }

    /// A stored 0–100 strain on the 0–21 axis the Quiet shell shows everywhere.
    static func strain21(_ effort100: Double?) -> Double? {
        effort100.map { UnitFormatter.effortValue($0, scale: .whoop) }
    }

    /// One decimal, on the 0–21 axis.
    static func strainText(_ effort100: Double?) -> String? {
        strain21(effort100).map { String(format: "%.1f", locale: AppLanguage.activeLocale, $0) }
    }

    /// The day's strain target on the 0–21 axis, from the recovery it follows.
    static func strainTarget(recovery: Double?) -> ClosedRange<Double>? {
        CoupledView.optimalStrainRange(recovery: recovery).map { Double($0.lowerBound)...Double($0.upperBound) }
    }

    // MARK: Steps

    /// Steps per day over a span, by the app's shared precedence: the strap's count, then the phone's
    /// from Apple Health, then the strap's calibrated estimate.
    static func steps(repo: Repository, from: String, to: String) async -> [(day: String, value: Double)] {
        await repo.resolvedSteps(from: from, to: to).values
    }

    /// Steps for one day, or `nil` when no source has any.
    static func steps(repo: Repository, dayKey: String) async -> Double? {
        await steps(repo: repo, from: dayKey, to: dayKey).last(where: { $0.day == dayKey })?.value
    }

    // MARK: Formatting

    /// A whole number with the locale's grouping: "8,412".
    static func whole(_ value: Double) -> String {
        Int(value.rounded()).formatted()
    }

    /// "7h 42m" for minutes of sleep.
    static func hoursMinutes(_ minutes: Double) -> String {
        QuietVoice.duration(minutes)
    }
}

/// The strap's state in two words, and the door to Devices. Observes `LiveState` on its own so the
/// roughly once-a-second heart-rate publish re-renders this line and nothing else.
struct QuietStrapStatus: View {
    @EnvironmentObject private var live: LiveState
    var action: () -> Void

    private var text: String {
        if !live.connected { return String(localized: "Strap offline") }
        return live.backfilling ? String(localized: "Syncing") : String(localized: "Strap synced")
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Circle()
                    .fill(live.connected ? Quiet.mint : Quiet.textSecondary)
                    .frame(width: 6, height: 6)
                Text(text)
            }
            .font(QuietType.secondary)
            .foregroundStyle(Quiet.textSecondary)
            .frame(minHeight: Quiet.minTap)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(String(localized: "\(text). Open devices"))
    }
}
