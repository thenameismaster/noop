import SwiftUI
import StrandAnalytics
import WhoopStore

// MARK: - Quiet · Trends
//
// No number leads here. The sentence does: the metric that has moved the same way for the most
// consecutive weeks, drawn against its earlier normal. Under it, each metric's average for the range
// with its change against the range before, the body age the data supports, and what Apple Health
// adds that the strap cannot measure. Settings sit quietly at the very end.

/// One metric's row.
private struct QuietTrendRow: Identifiable {
    let id: String
    let title: String
    let value: String
    let change: String
    let points: [Double?]
    let accent: Color
}

private enum QuietTrendRange: Int, CaseIterable {
    case week = 7, month = 30, quarter = 90

    var short: String { "\(rawValue)d" }

    var caption: String {
        switch self {
        case .week: return String(localized: "Last 7 days")
        case .month: return String(localized: "Last 30 days")
        case .quarter: return String(localized: "Last 90 days")
        }
    }
}

struct QuietTrendsView: View {
    @EnvironmentObject private var repo: Repository
    @EnvironmentObject private var profile: ProfileStore
    @Environment(\.scrollToTopSignal) private var scrollToTopSignal
    @Environment(\.quietMoreContent) private var moreContent

    @State private var range: QuietTrendRange = .month
    @State private var headline = ""
    @State private var leadTitle = String(localized: "HRV")
    @State private var leadAccent = Quiet.mint
    @State private var leadPoints: [Double?] = []
    @State private var leadBand: ClosedRange<Double>?
    @State private var leadEndLabel: String?
    @State private var leadBandCaption: String?
    @State private var rows: [QuietTrendRow] = []
    @State private var bodyAge: VitalityEngine.Result?
    @State private var vo2max: (value: Double, day: String)?
    @State private var weight: (value: Double, change: Double?)?
    @State private var showMore = false

    var body: some View {
        QuietScreen(scrollToTopSignal: scrollToTopSignal, onRefresh: {
            await repo.refresh()
            await load()
        }) {
            QuietHeaderBar {
                Text(range.caption)
            } trailing: {
                HStack(spacing: 0) {
                    ForEach(QuietTrendRange.allCases, id: \.rawValue) { option in
                        Button { range = option } label: {
                            Text(option.short)
                                .font(QuietType.secondary.weight(option == range ? .semibold : .regular))
                                .foregroundStyle(option == range ? Quiet.textPrimary : Quiet.textSecondary)
                                .frame(minWidth: Quiet.minTap, minHeight: Quiet.minTap)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(option == range ? [.isSelected] : [])
                    }
                }
            }
            Text(leadTitle)
                .font(QuietType.label)
                .tracking(QuietType.labelTracking)
                .textCase(.uppercase)
                .foregroundStyle(leadAccent)
                .padding(.top, 18)
            QuietSentence(text: headline, font: QuietType.sentenceLarge)
                .padding(.top, 10)
            if leadPoints.contains(where: { $0 != nil }) {
                VStack(alignment: .leading, spacing: 8) {
                    QuietLineChart(values: leadPoints, band: leadBand, accent: leadAccent, height: 132,
                                   endLabel: leadEndLabel,
                                   description: String(localized: "\(leadTitle) over \(range.caption.lowercased())."))
                    QuietChartCaption(left: range.caption, right: leadBandCaption)
                }
                .padding(.top, 22)
            }
            VStack(spacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                    trendRow(row, first: index == 0)
                }
            }
            .padding(.top, Quiet.blockGap)
            if bodyAge != nil || vo2max != nil || weight != nil {
                bodySection
                    .padding(.top, Quiet.blockGap)
            }
            Spacer(minLength: 24)
            Button { showMore = true } label: {
                QuietRow(title: String(localized: "Settings, devices and more")) {
                    Text("\u{203A}").font(QuietType.body).foregroundStyle(Quiet.textSecondary)
                }
            }
            .buttonStyle(.plain)
            .padding(.bottom, 8)
        }
        .task(id: "\(repo.refreshSeq)-\(range.rawValue)") { await load() }
        .sheet(isPresented: $showMore) {
            if let moreContent {
                moreContent
            } else {
                NavigationStack { SettingsView() }
            }
        }
    }

    private func trendRow(_ row: QuietTrendRow, first: Bool) -> some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text(row.title).font(QuietType.caption).foregroundStyle(Quiet.textSecondary)
                Text(row.value)
                    .font(QuietType.trendValue)
                    .tracking(-0.8)
                    .foregroundStyle(Quiet.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text(row.change).font(QuietType.caption).foregroundStyle(Quiet.textSecondary)
            }
            Spacer(minLength: 8)
            if row.points.compactMap({ $0 }).count >= 2 {
                QuietSparkline(values: row.points, accent: row.accent)
            }
        }
        .frame(minHeight: 96)
        .overlay(alignment: .top) { QuietRule(soft: !first) }
        .accessibilityElement(children: .combine)
    }

    // MARK: Body age and Apple Health

    private var bodySection: some View {
        VStack(alignment: .leading, spacing: 0) {
            QuietSectionLabel(text: String(localized: "Your body"))
            if let bodyAge {
                QuietRow(title: String(localized: "Body age"),
                         subtitle: String(localized: "From \(bodyAge.factorsUsed) of your signals this week"),
                         showsRule: false) {
                    QuietRowValue(text: bodyAgeText(bodyAge))
                }
            }
            if let vo2max {
                QuietRow(title: String(localized: "VO\u{2082} max"),
                         subtitle: String(localized: "Apple Health, \(QuietData.noon(of: vo2max.day).formatted(.dateTime.day().month(.abbreviated)))"),
                         showsRule: bodyAge != nil) {
                    QuietRowValue(text: String(format: "%.1f", locale: AppLanguage.activeLocale, vo2max.value))
                }
            }
            if let weight {
                QuietRow(title: String(localized: "Weight"),
                         subtitle: weight.change.map { change in
                             abs(change) < 0.1 ? String(localized: "Apple Health, steady over \(range.short)")
                                 : String(localized: "Apple Health, \(change < 0 ? "down" : "up") \(String(format: "%.1f", locale: AppLanguage.activeLocale, abs(change))) kg over \(range.short)")
                         } ?? String(localized: "Apple Health"),
                         showsRule: bodyAge != nil || vo2max != nil) {
                    QuietRowValue(text: QuietVoice.kilograms(weight.value))
                }
            }
        }
    }

    private func bodyAgeText(_ result: VitalityEngine.Result) -> String {
        let age = Int(result.bodyAge.rounded())
        let delta = result.deltaYears
        if abs(delta) < 0.5 { return String(localized: "\(age), your age") }
        let years = String(format: "%.1f", locale: AppLanguage.activeLocale, abs(delta))
        return delta > 0 ? String(localized: "\(age), \(years) younger") : String(localized: "\(age), \(years) older")
    }

    // MARK: Load

    private func load() async {
        let days = repo.days
        let now = Date()
        let calendar = Calendar.current
        let n = range.rawValue

        // Daily values, oldest first, for the range and the equal span before it.
        let keys = QuietData.dayKeys(endingAt: now, count: n)
        let priorKeys = QuietData.dayKeys(endingAt: calendar.date(byAdding: .day, value: -n, to: now) ?? now, count: n)
        let longKeys = QuietData.dayKeys(endingAt: now, count: max(n, 42))
        var byDay: [String: DailyMetric] = [:]
        for row in days { byDay[row.day] = row }

        let stepsFrom = [priorKeys.first, longKeys.first].compactMap { $0 }.min() ?? keys.first ?? ""
        var stepsByDay: [String: Double] = [:]
        for point in await QuietData.steps(repo: repo, from: stepsFrom, to: keys.last ?? "") {
            stepsByDay[point.day] = point.value
        }

        typealias Metric = (metric: QuietVoice.TrendMetric, title: String, accent: Color,
                            value: (String) -> Double?, format: (Double) -> String, unit: String, steadyBelow: Double)
        let metrics: [Metric] = [
            (.recovery, String(localized: "Recovery"), Quiet.mint, { byDay[$0]?.recovery },
             { "\(Int($0.rounded()))%" }, "", 2),
            (.hrv, String(localized: "HRV"), Quiet.mint, { byDay[$0]?.avgHrv },
             { "\(Int($0.rounded())) ms" }, " ms", 1.5),
            (.restingHR, String(localized: "Resting heart rate"), Quiet.mint, { byDay[$0]?.restingHr.map(Double.init) },
             { "\(Int($0.rounded())) bpm" }, " bpm", 1),
            (.sleep, String(localized: "Sleep"), Quiet.lavender, { byDay[$0]?.totalSleepMin },
             { QuietData.hoursMinutes($0) }, "", 10),
            (.steps, String(localized: "Steps"), Quiet.amber, { stepsByDay[$0] },
             { QuietData.whole($0) }, "", 400),
            (.strain, String(localized: "Strain"), Quiet.amber, { QuietData.strain21(byDay[$0]?.strain) },
             { String(format: "%.1f", locale: AppLanguage.activeLocale, $0) }, "", 0.4),
        ]

        var newRows: [QuietTrendRow] = []
        var runs: [QuietVoice.TrendMetric: QuietStats.WeeklyRun] = [:]
        for metric in metrics {
            let points = keys.map(metric.value)
            let present = points.compactMap { $0 }
            if let run = QuietStats.weeklyRun(longKeys.map(metric.value)) { runs[metric.metric] = run }
            guard !present.isEmpty else { continue }
            let mean = present.reduce(0, +) / Double(present.count)
            let prior = priorKeys.compactMap(metric.value)
            var change = String(localized: "No earlier span to compare")
            if prior.count >= max(3, n / 4) {
                let delta = mean - prior.reduce(0, +) / Double(prior.count)
                if abs(delta) < metric.steadyBelow {
                    change = String(localized: "Steady")
                } else {
                    let amount = metric.metric == .sleep ? QuietVoice.duration(abs(delta))
                        : metric.metric == .strain ? String(format: "%.1f", locale: AppLanguage.activeLocale, abs(delta))
                        : metric.metric == .steps ? QuietData.whole(abs(delta))
                        : "\(Int(abs(delta).rounded()))"
                    change = delta > 0 ? String(localized: "Up \(amount)") : String(localized: "Down \(amount)")
                }
            }
            newRows.append(QuietTrendRow(id: metric.metric.rawValue, title: metric.title, value: metric.format(mean),
                                         change: change, points: points, accent: metric.accent))
        }

        // The lead: the longest weekly run, else HRV, else whatever has data.
        let lead = QuietVoice.leadingTrend(runs)
        let leadMetric = lead?.metric ?? (newRows.contains { $0.id == QuietVoice.TrendMetric.hrv.rawValue } ? .hrv
            : QuietVoice.TrendMetric(rawValue: newRows.first?.id ?? "") ?? .hrv)
        let daysOfData = days.filter { $0.recovery != nil || $0.avgHrv != nil }.count
        headline = lead.map { QuietVoice.trend($0.metric, run: $0.run) } ?? QuietVoice.trendFallback(daysOfData: daysOfData)
        if let chosen = metrics.first(where: { $0.metric == leadMetric }) {
            leadTitle = chosen.title
            leadAccent = chosen.accent
            leadPoints = keys.map(chosen.value)
            // The band is the wearer's normal BEFORE this range, so a climb reads as leaving it.
            let earlierKeys = QuietData.dayKeys(endingAt: calendar.date(byAdding: .day, value: -n, to: now) ?? now, count: 30)
            leadBand = QuietStats.normalRange(earlierKeys.compactMap(chosen.value))
            leadEndLabel = leadPoints.last.flatMap { $0 }.map(chosen.format)
            leadBandCaption = leadBand.map {
                String(localized: "Earlier normal, \(chosen.format($0.lowerBound)) to \(chosen.format($0.upperBound))")
            }
        }
        newRows.removeAll { $0.id == leadMetric.rawValue }
        rows = newRows

        bodyAge = computeBodyAge(days: days, steps: stepsByDay, now: now)

        let vo2 = await repo.series(key: "vo2max", source: Repository.appleHealthSource)
        vo2max = vo2.last.map { ($0.value, $0.day) }
        let weights = await repo.series(key: "weight", source: Repository.appleHealthSource)
        if let latest = weights.last {
            let start = keys.first ?? latest.day
            let earlier = weights.first(where: { $0.day >= start && $0.day < latest.day })
            weight = (latest.value, earlier.map { latest.value - $0.value })
        } else {
            weight = nil
        }
    }

    /// Body age from the last seven days, by the app's own Vitality model, with the steps resolved
    /// across strap and phone. A WHOOP 4.0 counts no steps itself, so Apple Health's count fills the
    /// gap the strap-only weekly figure leaves. `nil` until three signals are present.
    private func computeBodyAge(days: [DailyMetric], steps: [String: Double], now: Date) -> VitalityEngine.Result? {
        guard profile.age > 0 else { return nil }
        let week = QuietData.dayKeys(endingAt: now, count: 7)
        let recent = days.filter { week.contains($0.day) }
        func median(_ values: [Double]) -> Double? {
            let sorted = values.sorted()
            guard !sorted.isEmpty else { return nil }
            let mid = sorted.count / 2
            return sorted.count % 2 == 0 ? (sorted[mid - 1] + sorted[mid]) / 2 : sorted[mid]
        }
        let nights = recent.compactMap(\.totalSleepMin).map { $0 / 60 }.filter { $0 > 0 }
        let regularity = days.suffix(28).compactMap(\.totalSleepMin).map { $0 / 60 }.filter { $0 > 0 }
        let stepValues = week.compactMap { steps[$0] }
        let inputs = VitalityEngine.Inputs(
            chronoAge: Double(profile.age),
            restingHR: median(recent.compactMap(\.restingHr).map(Double.init)),
            sleepHours: nights.isEmpty ? nil : nights.reduce(0, +) / Double(nights.count),
            sleepConsistency: VitalityEngine.sleepConsistency(nightlyHours: regularity),
            rmssd: median(recent.compactMap(\.avgHrv)),
            rmssdNorm: VitalityEngine.rmssdNorm(forAge: Double(profile.age)),
            steps: stepValues.isEmpty ? nil : stepValues.reduce(0, +) / Double(stepValues.count))
        return VitalityEngine.compute(inputs)
    }
}
