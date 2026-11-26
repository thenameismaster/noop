import Foundation

// MARK: - Quiet shell logic
//
// The pure half of the Quiet shell: the small statistics its charts need, the one-line sentences it
// speaks, and the Today nudge. Nothing here touches a view or a store, so every rule is pinned by a
// test. The sentences obey one rule: each is chosen from what the data shows, and none asserts more
// than its inputs can support. When the inputs are missing the wording says so instead of guessing.

/// Small statistics shared by the Quiet screens.
enum QuietStats {

    /// The wearer's usual range for a daily value: the 25th to 75th percentile of the last `window`
    /// readings. `nil` until `minimum` readings exist; the band widens and settles as nights accumulate.
    static func normalRange(_ values: [Double], window: Int = 30, minimum: Int = 3) -> ClosedRange<Double>? {
        let recent = values.suffix(window).sorted()
        guard recent.count >= minimum else { return nil }
        let low = percentile(recent, 0.25), high = percentile(recent, 0.75)
        return low <= high ? low...high : high...low
    }

    /// Linear-interpolated percentile of an ascending array. `p` is 0…1.
    static func percentile(_ sorted: [Double], _ p: Double) -> Double {
        guard let first = sorted.first else { return 0 }
        guard sorted.count > 1 else { return first }
        let position = min(1, max(0, p)) * Double(sorted.count - 1)
        let lower = Int(position.rounded(.down)), upper = Int(position.rounded(.up))
        let fraction = position - Double(lower)
        return sorted[lower] + (sorted[upper] - sorted[lower]) * fraction
    }

    /// A run of week-over-week moves in one direction, counted back from the latest week.
    struct WeeklyRun: Equatable {
        /// How many consecutive week-over-week changes went the same way (2 or more).
        let weeks: Int
        let rising: Bool
    }

    /// Whether a daily series has moved the same way for consecutive weeks.
    ///
    /// `values` is one entry per calendar day, oldest to newest, ending today; `nil` is a day with no
    /// reading. The series is cut into 7-day blocks from the end. A block needs 4 readings to count,
    /// and a week-over-week change smaller than `minChange` (a fraction of the latest week's mean)
    /// is treated as flat and ends the run. Fewer than two same-way changes is no run.
    static func weeklyRun(_ values: [Double?], minChange: Double = 0.02) -> WeeklyRun? {
        var means: [Double] = []           // latest week first
        var end = values.count
        while end >= 7, means.count < 6 {
            let block = values[(end - 7)..<end].compactMap { $0 }
            guard block.count >= 4 else { break }
            means.append(block.reduce(0, +) / Double(block.count))
            end -= 7
        }
        guard means.count >= 3, abs(means[0]) > 1e-9 else { return nil }
        let threshold = abs(means[0]) * minChange
        var weeks = 0
        var rising: Bool?
        for index in 0..<(means.count - 1) {
            let change = means[index] - means[index + 1]
            guard abs(change) >= threshold else { break }
            let up = change > 0
            if let rising, rising != up { break }
            rising = up
            weeks += 1
        }
        guard weeks >= 2, let rising else { return nil }
        return WeeklyRun(weeks: weeks, rising: rising)
    }

    /// A sleep onset as minutes after local noon, so 11 pm (660) and 1 am (780) sit on one axis and
    /// can be averaged without the midnight wrap splitting them.
    static func onsetMinutes(_ date: Date, calendar: Calendar = .current) -> Double {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        let minutes = Double((parts.hour ?? 0) * 60 + (parts.minute ?? 0))
        return minutes >= 720 ? minutes - 720 : minutes + 720
    }

    /// The wearer's usual sleep onset (minutes after noon) across earlier nights. `nil` until
    /// `minimum` nights exist.
    static func usualOnsetMinutes(_ onsets: [Date], calendar: Calendar = .current, minimum: Int = 5) -> Double? {
        guard onsets.count >= minimum else { return nil }
        let recent = onsets.suffix(14).map { onsetMinutes($0, calendar: calendar) }
        return recent.reduce(0, +) / Double(recent.count)
    }

    /// The share (0…1) of a night's deep sleep that fell in its first half. `segments` are
    /// (start, end, isDeep) in any consistent time unit. `nil` when the night has no deep sleep.
    static func deepShareInFirstHalf(_ segments: [(start: Double, end: Double, deep: Bool)]) -> Double? {
        guard let first = segments.map(\.start).min(), let last = segments.map(\.end).max(), last > first
        else { return nil }
        let mid = (first + last) / 2
        var early = 0.0, total = 0.0
        for segment in segments where segment.deep {
            total += segment.end - segment.start
            early += max(0, min(segment.end, mid) - segment.start)
        }
        return total > 0 ? early / total : nil
    }
}

/// The Quiet shell's one-line voice.
enum QuietVoice {

    // MARK: Formatting helpers

    /// "two" … "six"; digits beyond that.
    static func count(_ n: Int) -> String {
        switch n {
        case 2: return String(localized: "two")
        case 3: return String(localized: "three")
        case 4: return String(localized: "four")
        case 5: return String(localized: "five")
        case 6: return String(localized: "six")
        default: return "\(n)"
        }
    }

    /// "1h 10m", "45m", "8h".
    static func duration(_ minutes: Double) -> String {
        let total = Int(abs(minutes).rounded())
        let hours = total / 60, mins = total % 60
        if hours == 0 { return "\(mins)m" }
        if mins == 0 { return "\(hours)h" }
        return "\(hours)h \(mins)m"
    }

    /// A weight with no trailing ".0": "75 kg", "74.5 kg".
    /// "32 g protein · 40 g carbs · 12 g fat", leaving out what is not known. Empty when none is.
    static func macros(protein: Double?, carbs: Double?, fat: Double?) -> String {
        var parts: [String] = []
        if let protein, protein > 0 { parts.append(String(localized: "\(Int(protein.rounded())) g protein")) }
        if let carbs, carbs > 0 { parts.append(String(localized: "\(Int(carbs.rounded())) g carbs")) }
        if let fat, fat > 0 { parts.append(String(localized: "\(Int(fat.rounded())) g fat")) }
        return parts.joined(separator: " \u{00B7} ")
    }

    static func kilograms(_ kg: Double) -> String {
        let rounded = (kg * 10).rounded() / 10
        return rounded == rounded.rounded() ? "\(Int(rounded)) kg" : String(format: "%.1f kg", rounded)
    }

    /// A date as a loose part of its month: "early March", "mid February", "late May".
    static func monthPhrase(_ date: Date, calendar: Calendar = .current) -> String {
        let day = calendar.component(.day, from: date)
        let month = date.formatted(.dateTime.month(.wide))
        if day <= 10 { return String(localized: "early \(month)") }
        if day <= 20 { return String(localized: "mid \(month)") }
        return String(localized: "late \(month)")
    }

    // MARK: Today

    struct TodayInputs: Equatable {
        /// Recovery for the shown day, 0–100. `nil` when it is not scored.
        var recovery: Double?
        /// The wearer's usual recovery range, when enough days exist.
        var normal: ClosedRange<Double>?
        /// Minutes the night fell short of need (positive is short). `nil` when unknown.
        var sleepShortMin: Double?
        /// False when the wearer has swiped back to an earlier day.
        var isToday: Bool
        /// True once any day has ever been scored.
        var hasHistory: Bool
        /// The app's own calibration line ("3 more nights…"), when the score is still calibrating.
        var calibrationDetail: String?
    }

    static func today(_ i: TodayInputs) -> String {
        guard let recovery = i.recovery else {
            if let detail = i.calibrationDetail, !detail.isEmpty { return detail }
            if !i.isToday { return String(localized: "No score for this day.") }
            return i.hasHistory
                ? String(localized: "No score yet. It lands after your next sync.")
                : String(localized: "Wear your strap tonight. Your first score lands tomorrow.")
        }
        let shortNight = (i.sleepShortMin ?? 0) >= 45
        if recovery >= 67 {
            let aboveNormal = i.normal.map { recovery > $0.upperBound } ?? false
            if i.isToday {
                return aboveNormal
                    ? String(localized: "Well rested. A good day to push a little.")
                    : String(localized: "Recovered. Train as planned.")
            }
            return aboveNormal
                ? String(localized: "A strong day, above your usual.")
                : String(localized: "A well recovered day.")
        }
        if recovery >= 34 {
            if i.isToday {
                return shortNight
                    ? String(localized: "A short night. Keep it moderate today.")
                    : String(localized: "Steady. Keep it moderate today.")
            }
            return shortNight
                ? String(localized: "A short night held this one back.")
                : String(localized: "A middling day.")
        }
        if i.isToday {
            return shortNight
                ? String(localized: "Rough night. Keep today gentle, and get to bed early.")
                : String(localized: "Running low. Keep today gentle.")
        }
        return shortNight ? String(localized: "A rough night.") : String(localized: "A low day.")
    }

    // MARK: Sleep

    struct SleepInputs: Equatable {
        var asleepMin: Double
        var needMin: Double?
        var awakeMin: Double
        var deepMin: Double
        /// Share of the night's deep sleep in its first half, when stages are known.
        var deepInFirstHalf: Double?
    }

    static func sleep(_ i: SleepInputs) -> String {
        let short = i.needMin.map { $0 - i.asleepMin } ?? 0
        if short >= 60 {
            return String(localized: "A short night, \(duration(short)) under what you needed.")
        }
        if i.awakeMin >= 60 {
            return String(localized: "A restless night, with \(duration(i.awakeMin)) awake.")
        }
        if let early = i.deepInFirstHalf, early >= 0.7, i.deepMin >= 45 {
            return String(localized: "Deep sleep came early and stayed.")
        }
        if let need = i.needMin {
            return i.asleepMin >= need
                ? String(localized: "A full night. You got what you needed.")
                : String(localized: "A fair night, a little under your need.")
        }
        return String(localized: "A steady night.")
    }

    // MARK: Train

    struct TrainInputs: Equatable {
        /// Strain so far on the 0–21 axis.
        var strain: Double
        /// The day's target on the same axis, when recovery is scored.
        var target: ClosedRange<Double>?
        var recovery: Double?
        /// Local hour, 0–23.
        var hour: Int
        var isToday: Bool
    }

    static func train(_ i: TrainInputs) -> String {
        if i.isToday, let target = i.target {
            if i.strain > target.upperBound { return String(localized: "Past your target. Ease off from here.") }
            if i.strain >= target.lowerBound { return String(localized: "Right on target for today.") }
            if let recovery = i.recovery, recovery < 34 {
                return String(localized: "A light day suits a low recovery.")
            }
            if i.hour < 12 { return String(localized: "Room for a solid session today.") }
            if i.hour < 17 { return String(localized: "Room for a solid session this afternoon.") }
            if i.hour < 21 { return String(localized: "Room for a solid session this evening.") }
            return String(localized: "Under target, and the day is nearly done.")
        }
        if i.strain < 7 { return i.isToday ? String(localized: "A light day so far.") : String(localized: "A light day.") }
        if i.strain < 14 { return i.isToday ? String(localized: "A moderate day so far.") : String(localized: "A moderate day.") }
        if i.strain < 18 { return String(localized: "A hard day.") }
        return String(localized: "An all-out day.")
    }

    // MARK: Live workout

    enum LiveTrend: Equatable { case steady, climbing, easing }

    /// Heart rate direction over the last minute of samples: more than 5 bpm either way is a move.
    static func liveTrend(recentBPM: [Int]) -> LiveTrend {
        guard recentBPM.count >= 6 else { return .steady }
        let half = recentBPM.count / 2
        let early = Double(recentBPM.prefix(half).reduce(0, +)) / Double(half)
        let late = Double(recentBPM.suffix(half).reduce(0, +)) / Double(half)
        if late - early > 5 { return .climbing }
        if early - late > 5 { return .easing }
        return .steady
    }

    static func live(zone: Int, trend: LiveTrend, paused: Bool, hasHeartRate: Bool = true) -> String {
        if paused { return String(localized: "Paused.") }
        // No reading is not the same as an easy one: say which.
        guard hasHeartRate else { return String(localized: "Waiting for your heart rate.") }
        guard zone >= 1 else { return String(localized: "Below zone 1. Warming up.") }
        switch trend {
        case .steady: return String(localized: "Zone \(zone). Holding steady.")
        case .climbing: return String(localized: "Zone \(zone). Climbing.")
        case .easing: return String(localized: "Zone \(zone). Easing off.")
        }
    }

    // MARK: Zones

    /// Where a session's (or a day's) time went, from seconds in zones 1 to 5: the zone most time was
    /// spent in, and the hard minutes when they are worth naming.
    static func zones(seconds: [Double]) -> String {
        guard seconds.count == 5, seconds.reduce(0, +) >= 60,
              let top = seconds.indices.max(by: { seconds[$0] < seconds[$1] }) else {
            return String(localized: "No time in your heart rate zones.")
        }
        let hardMinutes = Int(((seconds[3] + seconds[4]) / 60).rounded())
        if top < 3, hardMinutes >= 1 {
            return String(localized: "Mostly zone \(top + 1), with \(hardMinutes) min in zone 4 and above.")
        }
        return String(localized: "Mostly zone \(top + 1).")
    }

    /// Time for a zone row: "12 min", "under 1 min", or a dash for none.
    static func zoneTime(_ seconds: Double) -> String {
        if seconds < 1 { return "\u{2013}" }
        if seconds < 60 { return String(localized: "under 1 min") }
        let minutes = Int((seconds / 60).rounded())
        return minutes >= 60 ? duration(Double(minutes)) : String(localized: "\(minutes) min")
    }

    // MARK: Fuel

    struct FuelInputs: Equatable {
        /// False on a day with no food logged. Nothing logged is never read as nothing eaten.
        var loggedToday: Bool
        var remainingKcal: Double
        var currentKg: Double
        var goalKg: Double
        /// When the goal lands at the recent pace. `nil` when the wearer is not losing.
        var projected: Date?
        var target: Date
    }

    static func fuel(_ i: FuelInputs, calendar: Calendar = .current) -> String {
        if i.currentKg <= i.goalKg { return String(localized: "You have reached your goal.") }
        if !i.loggedToday { return String(localized: "Nothing logged yet today.") }
        if i.remainingKcal < 0 { return String(localized: "Over for today. Tomorrow starts fresh.") }
        guard let projected = i.projected else {
            return String(localized: "Not losing at your recent pace yet.")
        }
        let grace = calendar.date(byAdding: .day, value: 3, to: i.target) ?? i.target
        if projected <= grace {
            return String(localized: "On pace for \(kilograms(i.goalKg)) by \(monthPhrase(i.target, calendar: calendar)).")
        }
        return String(localized: "At this pace, \(kilograms(i.goalKg)) lands in \(monthPhrase(projected, calendar: calendar)).")
    }

    // MARK: Trends

    /// The metrics Trends can lead with, in the order a tie is broken.
    enum TrendMetric: String, CaseIterable {
        case hrv, restingHR, recovery, sleep, steps, strain
    }

    /// The Trends headline for the metric with the longest weekly run.
    static func trend(_ metric: TrendMetric, run: QuietStats.WeeklyRun) -> String {
        let weeks = count(run.weeks)
        switch (metric, run.rising) {
        case (.hrv, true): return String(localized: "Your HRV has climbed \(weeks) weeks running.")
        case (.hrv, false): return String(localized: "Your HRV has slipped \(weeks) weeks running.")
        case (.restingHR, true): return String(localized: "Resting heart rate has crept up \(weeks) weeks running.")
        case (.restingHR, false): return String(localized: "Resting heart rate has dropped \(weeks) weeks running.")
        case (.recovery, true): return String(localized: "Recovery has climbed \(weeks) weeks running.")
        case (.recovery, false): return String(localized: "Recovery has slid \(weeks) weeks running.")
        case (.sleep, true): return String(localized: "You have slept longer \(weeks) weeks running.")
        case (.sleep, false): return String(localized: "Your sleep has shortened \(weeks) weeks running.")
        case (.steps, true): return String(localized: "Your steps have climbed \(weeks) weeks running.")
        case (.steps, false): return String(localized: "Your steps have dropped \(weeks) weeks running.")
        case (.strain, true): return String(localized: "Training load has built \(weeks) weeks running.")
        case (.strain, false): return String(localized: "Training load has eased \(weeks) weeks running.")
        }
    }

    /// The headline when no metric has a run.
    static func trendFallback(daysOfData: Int) -> String {
        daysOfData >= 14
            ? String(localized: "Holding steady across the board.")
            : String(localized: "Early days. These sharpen as the nights add up.")
    }

    /// Picks the metric to lead with: the longest run, ties broken by `TrendMetric` order.
    static func leadingTrend(_ runs: [TrendMetric: QuietStats.WeeklyRun]) -> (metric: TrendMetric, run: QuietStats.WeeklyRun)? {
        var best: (metric: TrendMetric, run: QuietStats.WeeklyRun)?
        for metric in TrendMetric.allCases {
            guard let run = runs[metric] else { continue }
            if best == nil || run.weeks > (best?.run.weeks ?? 0) { best = (metric, run) }
        }
        return best
    }
}

/// One habit that has been slipping, said in a few words on Today.
struct QuietNudge: Equatable {
    enum Kind: String, Equatable {
        case shortNights, bedtimeDrift, trainingGap, stepsDown, foodGap, proteinShort
    }

    let kind: Kind
    let text: String
}

/// Chooses the one nudge Today shows, if any. At most one, so the screen never nags.
enum QuietNudges {

    struct Inputs: Equatable {
        /// Of the last five scored nights, how many fell 45 minutes or more short of need.
        var shortNights = 0
        /// Minutes bedtime has moved against the week before (positive is later). Needs two weeks.
        var bedtimeDriftMin: Double?
        /// Whole days since the last recorded workout. `nil` when none is on record.
        var daysSinceWorkout: Int?
        /// Today's recovery, so a rest day is not nagged about training.
        var recovery: Double?
        var stepsWeekAverage: Double?
        var stepsMonthAverage: Double?
        var planConfigured = false
        /// Whole days since food was last logged. `nil` when nothing was ever logged.
        var daysSinceFoodLog: Int?
        /// Consecutive completed logged days under 80% of the protein target.
        var proteinShortDays = 0
    }

    /// The most pressing slipping habit, in priority order: sleep, bedtime, training, steps, then the
    /// food log and protein when a weight plan is in use.
    static func pick(_ i: Inputs) -> QuietNudge? {
        if i.shortNights >= 3 {
            return QuietNudge(kind: .shortNights,
                              text: String(localized: "\(QuietVoice.count(i.shortNights).capitalized) short nights out of the last five."))
        }
        if let drift = i.bedtimeDriftMin, drift >= 45 {
            return QuietNudge(kind: .bedtimeDrift,
                              text: String(localized: "Bedtime has slipped \(Int(drift.rounded())) minutes this week."))
        }
        if let days = i.daysSinceWorkout, days >= 5, (i.recovery ?? 100) >= 34 {
            return QuietNudge(kind: .trainingGap, text: String(localized: "No training in \(days) days."))
        }
        if let week = i.stepsWeekAverage, let month = i.stepsMonthAverage, month >= 2000, week < month * 0.7 {
            let drop = Int(((1 - week / month) * 100).rounded())
            return QuietNudge(kind: .stepsDown, text: String(localized: "Steps are down \(drop)% this week."))
        }
        if i.planConfigured {
            if let days = i.daysSinceFoodLog, days >= 2 {
                return QuietNudge(kind: .foodGap, text: String(localized: "No food logged for \(days) days."))
            }
            if i.proteinShortDays >= 3 {
                return QuietNudge(kind: .proteinShort,
                                  text: String(localized: "Protein short \(i.proteinShortDays) days running."))
            }
        }
        return nil
    }
}

/// Feature flags for the Quiet shell.
enum QuietFlags {
    /// `"noop.quietUIEnabled"`: the Quiet shell is the default experience on this branch; turning it
    /// off in Settings returns to the Ledger shell.
    static let enabledKey = "noop.quietUIEnabled"
}
