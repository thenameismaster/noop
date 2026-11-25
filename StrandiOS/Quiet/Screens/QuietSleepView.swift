import SwiftUI
import StrandAnalytics
import StrandDesign
import WhoopStore

// MARK: - Quiet · Sleep
//
// One number (time asleep), one sentence, one drawing (the night in four labelled lanes), then the
// stage totals and two facts: when sleep started against the wearer's usual, and the night against
// its need. Swipe right for earlier nights, left to come back.

struct QuietSleepView: View {
    @EnvironmentObject private var repo: Repository
    @EnvironmentObject private var ble: BLEManager
    @Environment(\.scrollToTopSignal) private var scrollToTopSignal

    /// 0 is last night; `n` is `n` nights back.
    @State private var nightOffset = 0
    @State private var night: Night?
    @State private var nightCount = 0
    @State private var allSessions: [CachedSleepSession] = []
    @State private var habitualMidsleepSec: Int?
    @State private var motionByStart: [Int: [Double]] = [:]
    @State private var loaded = false

    private var loadKey: String { "\(repo.refreshSeq)" }

    // MARK: Night navigation

    private func groups() -> [[CachedSleepSession]] {
        SleepModel.navDays(navSessions: allSessions.isEmpty ? repo.sleeps : allSessions)
    }

    private func show(offset: Int) {
        let all = groups()
        nightCount = all.count
        let clamped = min(max(0, offset), max(0, all.count - 1))
        nightOffset = clamped
        night = all.isEmpty ? nil : SleepModel.decodedNight(at: clamped, navDays: all,
                                                           habitualMidsleepSec: habitualMidsleepSec,
                                                           motionByStart: motionByStart)
    }

    private func step(_ delta: Int) {
        let next = min(max(0, nightOffset + delta), max(0, nightCount - 1))
        guard next != nightOffset else { return }
        withAnimation(.easeInOut(duration: 0.2)) { show(offset: next) }
    }

    /// Swipe right for the night before, left for the night after: the same way Today moves by day.
    private var nightSwipe: some Gesture {
        DragGesture(minimumDistance: 24)
            .onEnded { value in
                let dx = value.translation.width, dy = value.translation.height
                guard abs(dx) > abs(dy) * 1.5, abs(dx) > 50 else { return }
                step(dx > 0 ? 1 : -1)
            }
    }

    // MARK: Derived

    /// The night's need in minutes: the imported figure for its wake day, else the wearer's own.
    private func needMin(_ night: Night) -> Double {
        let wakeDay = Repository.localDayKey(Date(timeIntervalSince1970: TimeInterval(night.session.endTs)))
        return repo.importedSleep[wakeDay]?.needMin ?? SleepModel.sleepNeedMin(days: repo.days)
    }

    /// Minutes this night's onset was later (positive) or earlier than the wearer's usual, from the
    /// nights before it. `nil` until five earlier nights exist.
    private func onsetVersusUsual(_ night: Night) -> Double? {
        let start = night.session.effectiveStartTs
        let earlier = repo.sleeps
            .filter { $0.effectiveStartTs < start && $0.endTs - $0.effectiveStartTs >= 3 * 3600 }
            .map { Date(timeIntervalSince1970: TimeInterval($0.effectiveStartTs)) }
        guard let usual = QuietStats.usualOnsetMinutes(earlier) else { return nil }
        return QuietStats.onsetMinutes(night.onsetDate) - usual
    }

    private func segments(_ night: Night) -> [QuietSleepSegment] {
        night.intervals.enumerated().map { index, interval in
            let stage: QuietSleepStage
            switch interval.stage {
            case .awake: stage = .awake
            case .light: stage = .light
            case .deep: stage = .deep
            case .rem: stage = .rem
            }
            return QuietSleepSegment(id: index, stage: stage, start: interval.start, end: interval.end)
        }
    }

    private func sentence(_ night: Night) -> String {
        let early = QuietStats.deepShareInFirstHalf(
            night.intervals.map { (start: $0.start, end: $0.end, deep: $0.stage == .deep) })
        return QuietVoice.sleep(.init(asleepMin: night.stages.asleep, needMin: needMin(night),
                                      awakeMin: night.stages.awake, deepMin: night.stages.deep,
                                      deepInFirstHalf: early))
    }

    // MARK: Body

    var body: some View {
        QuietScreen(scrollToTopSignal: scrollToTopSignal, onRefresh: {
            ble.syncNow()
            await repo.refresh()
            await load()
        }) {
            if let night {
                content(night)
            } else {
                empty
            }
        }
        .simultaneousGesture(nightSwipe)
        .task(id: loadKey) { await load() }
    }

    @ViewBuilder
    private func content(_ night: Night) -> some View {
        let need = needMin(night)
        let asleep = night.stages.asleep
        let hours = Int(asleep.rounded()) / 60, minutes = Int(asleep.rounded()) % 60
        let chart = segments(night)
        let span = chart.map(\.end).max() ?? night.timeInBed * 60

        QuietHeaderBar {
            HStack(spacing: 0) {
                if nightOffset < nightCount - 1 {
                    chevron("chevron.left", label: String(localized: "Earlier night")) { step(1) }
                }
                Text(isLastNight(night) ? String(localized: "Last night") : night.dateLabel)
                if nightOffset > 0 {
                    chevron("chevron.right", label: String(localized: "Later night")) { step(-1) }
                }
            }
        } trailing: {
            if need > 0 {
                Text(String(localized: "\(Int((asleep / need * 100).rounded()))% of your need"))
            }
        }
        QuietHero(label: String(localized: "Sleep"), accent: Quiet.lavender,
                  parts: [.init(value: "\(hours)", unit: "h"),
                          .init(value: String(format: "%02d", minutes), unit: "m")],
                  size: 104)
            .padding(.top, 20)
        QuietSentence(text: sentence(night))
            .padding(.top, 16)
        if !chart.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                QuietHypnogram(segments: chart, start: 0, end: span,
                               description: String(localized: "Sleep stages from \(night.onsetText) to \(night.wakeText): \(QuietData.hoursMinutes(night.stages.deep)) deep, \(QuietData.hoursMinutes(night.stages.rem)) REM, \(QuietData.hoursMinutes(night.stages.light)) light, \(QuietData.hoursMinutes(night.stages.awake)) awake."))
                QuietChartCaption(left: night.onsetText, right: night.wakeText,
                                  leadingInset: QuietHypnogram.gutter)
            }
            .padding(.top, Quiet.blockGap)
        }
        QuietStrip(items: [
            QuietStripItem(value: QuietData.hoursMinutes(night.stages.deep), label: String(localized: "Deep")),
            QuietStripItem(value: QuietData.hoursMinutes(night.stages.rem), label: String(localized: "REM")),
            QuietStripItem(value: QuietData.hoursMinutes(night.stages.light), label: String(localized: "Light")),
        ])
        .padding(.top, 22)
        Spacer(minLength: 24)
        VStack(spacing: 0) {
            QuietRow(title: String(localized: "Fell asleep"), showsRule: false) {
                QuietRowValue(text: onsetText(night), secondary: true)
            }
            QuietRow(title: String(localized: "You needed")) {
                QuietRowValue(text: needText(asleep: asleep, need: need), secondary: true)
            }
            QuietRow(title: String(localized: "Awake")) {
                QuietRowValue(text: QuietData.hoursMinutes(night.stages.awake), secondary: true)
            }
        }
        .padding(.bottom, 8)
    }

    /// True when the night ended today or yesterday.
    private func isLastNight(_ night: Night) -> Bool {
        let wake = Date(timeIntervalSince1970: TimeInterval(night.session.endTs))
        return QuietData.daysBetween(wake, Date()) <= 1
    }

    private func onsetText(_ night: Night) -> String {
        guard let diff = onsetVersusUsual(night), abs(diff) >= 10 else { return night.onsetText }
        let amount = QuietVoice.duration(abs(diff))
        return diff > 0
            ? String(localized: "\(night.onsetText), \(amount) later than usual")
            : String(localized: "\(night.onsetText), \(amount) earlier than usual")
    }

    private func needText(asleep: Double, need: Double) -> String {
        let gap = need - asleep
        if gap >= 5 { return String(localized: "\(QuietData.hoursMinutes(need)), \(QuietVoice.duration(gap)) short") }
        return String(localized: "\(QuietData.hoursMinutes(need)), met")
    }

    private var empty: some View {
        VStack(alignment: .leading, spacing: 0) {
            QuietHeaderBar { Text(String(localized: "Last night")) } trailing: { EmptyView() }
            QuietHero(label: String(localized: "Sleep"), accent: Quiet.lavender, value: "\u{2013}", size: 104)
                .padding(.top, 20)
            QuietSentence(text: loaded
                          ? String(localized: "No sleep on record yet. Wear your strap tonight.")
                          : String(localized: "Reading your nights."))
                .padding(.top, 16)
        }
    }

    private func chevron(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        QuietChevronButton(symbol: symbol, label: label, action: action)
    }

    // MARK: Load

    private func load() async {
        allSessions = await repo.allSleepSessions()
        habitualMidsleepSec = await repo.habitualMidsleepSec()
        motionByStart = await repo.sessionMotions(sessions: allSessions)
        show(offset: nightOffset)
        loaded = true
    }
}
