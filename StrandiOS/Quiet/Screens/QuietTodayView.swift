import SwiftUI
import StrandAnalytics
import WhoopStore

// MARK: - Quiet · Today
//
// One number (recovery), one sentence, one line (two weeks of recovery against the wearer's normal),
// then three doors to the other screens and the vitals behind the score. Swipe right for earlier
// days, left to come back. When a habit has been slipping, one short aside says so.

/// One row under "Behind the score".
private struct QuietVital: Identifiable {
    let id: String
    let title: String
    let valueText: String
    let reading: Double
    /// The wearer's normal range for this vital, when enough nights exist.
    let normal: ClosedRange<Double>?
    let tint: Color
    let route: TabRoute
    let spoken: String
}

/// Everything Today shows that is read from the stores, resolved once per load.
private struct QuietTodayModel {
    var isToday = true
    var headerDate = ""
    var label = String(localized: "Recovery")
    var recovery: Double?
    var sentence = ""
    /// Fourteen days ending on the shown day; `nil` where a day has no score.
    var series: [Double?] = []
    var normal: ClosedRange<Double>?
    var sleepText: String?
    var strainText: String?
    var stepsText: String?
    /// Strap-measured workout energy so far today, for the Fuel door.
    var activeKcal: Double = 0
    var vitals: [QuietVital] = []
    var nudge: QuietNudge?
}

struct QuietTodayView: View {
    @EnvironmentObject private var repo: Repository
    @EnvironmentObject private var router: NavRouter
    @EnvironmentObject private var profile: ProfileStore
    @EnvironmentObject private var ble: BLEManager
    @Environment(\.scrollToTopSignal) private var scrollToTopSignal
    @Environment(\.quietSwitchTab) private var switchTab
    @ObservedObject private var plan = WeightPlanStore.shared

    @AppStorage(UnitPrefs.systemKey) private var unitSystemRaw = UnitSystem.metric.rawValue
    @AppStorage(UnitPrefs.temperatureKey) private var temperatureRaw = ""

    /// 0 is today; `n` is `n` days back.
    @State private var dayOffset = 0
    @State private var model = QuietTodayModel()

    private var temperatureUnit: TemperatureUnit {
        UnitPrefs.resolveTemperature(system: UnitSystem(rawValue: unitSystemRaw) ?? .metric,
                                     override: temperatureRaw)
    }

    private var loadKey: String { "\(repo.refreshSeq)-\(dayOffset)-\(temperatureRaw)-\(plan.configured)" }

    // MARK: Day navigation

    private var maxOffset: Int {
        LiquidTodayView.maxDayOffset(earliestDayKey: repo.freshness.earliestDay,
                                     todayKey: Repository.logicalDayKey(Date()))
    }

    private var dayDate: Date {
        let base = Repository.logicalDay(Date())
        return Calendar.current.date(byAdding: .day, value: -dayOffset, to: base) ?? base
    }

    private var dayKey: String {
        if dayOffset == 0, let today = repo.today?.day { return today }
        return Repository.localDayKey(dayDate)
    }

    private func step(_ delta: Int) {
        let next = LiquidTodayView.clampedDayOffset(current: dayOffset, delta: delta, maxOffset: maxOffset)
        guard next != dayOffset else { return }
        withAnimation(.easeInOut(duration: 0.2)) { dayOffset = next }
    }

    /// Swipe right for the day before, left for the day after: the direction the rest of the app uses.
    private var daySwipe: some Gesture {
        DragGesture(minimumDistance: 24)
            .onEnded { value in
                let dx = value.translation.width, dy = value.translation.height
                guard abs(dx) > abs(dy) * 1.5, abs(dx) > 50 else { return }
                step(dx > 0 ? 1 : -1)
            }
    }

    // MARK: Body

    var body: some View {
        QuietScreen(scrollToTopSignal: scrollToTopSignal, onRefresh: {
            ble.syncNow()
            await repo.refresh()
            await load()
        }) {
            header
            QuietHero(label: model.label,
                      accent: Quiet.recoveryAccent(model.recovery),
                      value: model.recovery.map { "\(Int($0.rounded()))" } ?? "\u{2013}",
                      unit: model.recovery == nil ? nil : "%")
                .padding(.top, 20)
            QuietSentence(text: model.sentence)
                .padding(.top, 16)
            if let nudge = model.nudge {
                nudgeRow(nudge)
                    .padding(.top, 8)
            }
            if model.series.contains(where: { $0 != nil }) {
                VStack(alignment: .leading, spacing: 8) {
                    QuietLineChart(values: model.series, band: model.normal,
                                   accent: Quiet.recoveryAccent(model.recovery),
                                   description: chartDescription)
                    QuietChartCaption(left: String(localized: "Last two weeks"),
                                      right: model.normal.map {
                                          String(localized: "Your normal, \(Int($0.lowerBound.rounded())) to \(Int($0.upperBound.rounded()))")
                                      })
                }
                .padding(.top, Quiet.blockGap)
            }
            QuietStrip(items: doors)
                .padding(.top, 22)
            Spacer(minLength: 24)
            if !model.vitals.isEmpty {
                vitalsSection
            }
        }
        .simultaneousGesture(daySwipe)
        .task(id: loadKey) { await load() }
    }

    private var header: some View {
        QuietHeaderBar {
            HStack(spacing: 0) {
                if dayOffset < maxOffset {
                    chevron("chevron.left", label: String(localized: "Previous day")) { step(1) }
                }
                Text(model.headerDate)
                if dayOffset > 0 {
                    chevron("chevron.right", label: String(localized: "Next day")) { step(-1) }
                }
            }
        } trailing: {
            QuietStrapStatus { router.openDevices() }
        }
    }

    private func chevron(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        QuietChevronButton(symbol: symbol, label: label, action: action)
    }

    private func nudgeRow(_ nudge: QuietNudge) -> some View {
        Button {
            switch nudge.kind {
            case .shortNights, .bedtimeDrift: switchTab?(QuietTab.sleep)
            case .trainingGap, .stepsDown: switchTab?(QuietTab.train)
            case .foodGap, .proteinShort: switchTab?(QuietTab.fuel)
            }
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(nudge.text)
                    .font(QuietType.aside)
                    .foregroundStyle(Quiet.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                Text("\u{203A}")
                    .font(QuietType.secondary)
                    .foregroundStyle(Quiet.textSecondary)
            }
            .frame(maxWidth: .infinity, minHeight: Quiet.minTap, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var chartDescription: String {
        guard let recovery = model.recovery else {
            return String(localized: "Recovery over the last two weeks.")
        }
        guard let normal = model.normal else {
            return String(localized: "Recovery over the last two weeks, ending at \(Int(recovery.rounded())) percent.")
        }
        let place = recovery > normal.upperBound ? String(localized: "above")
            : recovery < normal.lowerBound ? String(localized: "below") : String(localized: "inside")
        return String(localized: "Recovery over the last two weeks. \(Int(recovery.rounded())) percent is \(place) your normal range.")
    }

    // MARK: Doors

    private var doors: [QuietStripItem] {
        [
            QuietStripItem(value: model.sleepText ?? "\u{2013}", label: String(localized: "Sleep"),
                           action: { switchTab?(QuietTab.sleep) }),
            QuietStripItem(value: model.strainText ?? "\u{2013}", label: String(localized: "Strain"),
                           action: { switchTab?(QuietTab.train) }),
            thirdDoor,
        ]
    }

    /// The third door is Fuel once a weight plan exists, and steps until then.
    private var thirdDoor: QuietStripItem {
        guard plan.configured else {
            return QuietStripItem(value: model.stepsText ?? "\u{2013}", label: String(localized: "Steps"),
                                  action: { switchTab?(QuietTab.train) })
        }
        let open: () -> Void = { switchTab?(QuietTab.fuel) }
        guard model.isToday else {
            let logged = plan.logged(day: dayKey)
            return QuietStripItem(value: logged > 0 ? logged.formatted() : "\u{2013}",
                                  label: String(localized: "kcal eaten"), action: open)
        }
        let snapshot = WeightPlanSnapshot.make(plan: plan, profile: profile, activeKcal: model.activeKcal)
        // A day with nothing logged shows the day's allowance. It is not read as a day of no food.
        guard snapshot.loggedToday else {
            return QuietStripItem(value: QuietData.whole(snapshot.budget.allowance),
                                  label: String(localized: "kcal today"), action: open)
        }
        let remaining = snapshot.budget.remaining
        return QuietStripItem(value: QuietData.whole(abs(remaining)),
                              label: remaining < 0 ? String(localized: "kcal over") : String(localized: "kcal left"),
                              action: open)
    }

    // MARK: Vitals

    private var vitalsSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            QuietSectionLabel(text: String(localized: "Behind the score"))
            ForEach(model.vitals) { vital in
                NavigationLink(value: vital.route) {
                    QuietRow(title: vital.title) {
                        HStack(spacing: 12) {
                            if let normal = vital.normal {
                                QuietBandDot(value: vital.reading, normal: normal, tint: vital.tint)
                            }
                            QuietRowValue(text: vital.valueText)
                                .frame(minWidth: 64, alignment: .trailing)
                        }
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(vital.spoken)
            }
        }
        .padding(.bottom, 8)
    }

    // MARK: Load

    private func load() async {
        let days = repo.days
        let isToday = dayOffset == 0
        let key = dayKey
        let date = dayDate
        let day: DailyMetric? = isToday
            ? (repo.today ?? days.last(where: { $0.day == key }))
            : days.last(where: { $0.day == key })

        var next = QuietTodayModel()
        next.isToday = isToday
        next.headerDate = date.formatted(.dateTime.weekday(.wide).day().month(.abbreviated))

        // Recovery: today's own score, else the last scored night carried forward, else calibrating.
        let calibrationNights = isToday
            ? RecoveryScorer.calibrationNights(nightlyHrv: days.map(\.avgHrv), dayKeys: days.map(\.day),
                                               hasRecovery: day?.recovery != nil)
            : nil
        let priorScored = TodayView.lastScoredRecoveryDay(days: days, selectedDayKey: key, isToday: isToday,
                                                          todayScored: day?.recovery != nil,
                                                          isCalibrating: calibrationNights != nil)
        let charge = LiquidTodayView.ChargeDisplay.resolve(todayRecovery: day?.recovery, priorScored: priorScored,
                                                           calibrationNights: calibrationNights, todayKey: key)
        next.recovery = charge.pct
        var stale = false
        if case .carried(_, let caption) = charge {
            // A score carried from more than two days back is not today's: show no number and let the
            // sentence say so, rather than advising on a night long gone.
            if let prior = priorScored,
               QuietData.daysBetween(QuietData.noon(of: prior.day), QuietData.noon(of: key)) > 2 {
                stale = true
                next.recovery = nil
            } else {
                next.label = String(localized: "Recovery · \(caption)")
            }
        }
        // Scores show from the first night. Until the baseline has a few nights behind it, say so.
        let scoredNights = days.filter { $0.day <= key && $0.recovery != nil }.count
        if next.recovery != nil, scoredNights < Baselines.earlyScoringNights, next.label == String(localized: "Recovery") {
            next.label = String(localized: "Recovery · early")
        }

        // Fourteen days ending on the shown day, and the wearer's usual range before it.
        var recoveryByDay: [String: Double] = [:]
        for row in days { if let recovery = row.recovery { recoveryByDay[row.day] = recovery } }
        next.series = QuietData.dayKeys(endingAt: date, count: 14).map { recoveryByDay[$0] }
        next.normal = QuietStats.normalRange(days.filter { $0.day < key }.compactMap(\.recovery))

        // Sleep, against the night's need.
        let needMin = repo.importedSleep[key]?.needMin ?? SleepModel.sleepNeedMin(days: days)
        next.sleepText = day?.totalSleepMin.map(QuietData.hoursMinutes)
        let sleepShort = day?.totalSleepMin.map { needMin - $0 }

        if stale, let prior = priorScored {
            next.sentence = String(localized: "No score since \(QuietData.noon(of: prior.day).formatted(.dateTime.day().month(.wide))). Wear your strap tonight.")
        } else {
            next.sentence = QuietVoice.today(.init(recovery: next.recovery, normal: next.normal,
                                                   sleepShortMin: sleepShort, isToday: isToday,
                                                   hasHistory: days.contains { $0.recovery != nil },
                                                   calibrationDetail: charge.calibrationDetail))
        }

        // Strain: the live value today, the stored one for an earlier day.
        if isToday {
            next.strainText = QuietData.strainText(await QuietData.strainToday(repo: repo, profile: profile).effort100)
        } else {
            next.strainText = QuietData.strainText(day?.strain)
        }

        next.stepsText = await QuietData.steps(repo: repo, dayKey: key).map(QuietData.whole)
        next.vitals = vitals(dayKey: key, days: days)

        if isToday {
            if plan.configured {
                let base = plan.estimatedKg(beforeDay: key, heightCm: profile.heightCm, age: profile.age,
                                            male: profile.sex != "female")
                next.activeKcal = await WeightPlanSnapshot.activeKcalToday(repo: repo, profile: profile,
                                                                          weightKg: base.kg)
            }
            next.nudge = await nudge(days: days, todayKey: key, recovery: charge.pct, needMin: needMin)
        }
        model = next
    }

    /// The vitals that have a real reading for the shown day, each with its normal range when known.
    /// A vital with no reading is left out, so skin temperature appears only once the strap has
    /// produced a baseline for it.
    private func vitals(dayKey: String, days: [DailyMetric]) -> [QuietVital] {
        let rows = repo.vitalMetricRows.filter { $0.metric.day <= dayKey }
        let readings = BodyVitalSigns.readings(sourceRows: rows, temperatureUnit: temperatureUnit,
                                               now: QuietData.noon(of: dayKey), skinTempPreferred: .deviation)
        var byKey: [String: BodyVitalReading] = [:]
        for reading in readings { byKey[reading.key] = reading }

        func band(_ history: [(day: String, value: Double?)], cfg: MetricCfg,
                  population: ClosedRange<Double>) -> ClosedRange<Double>? {
            let state = Baselines.foldHistory(VitalBands.calendarSeries(history), cfg: cfg)
            if state.trusted {
                let sigma = Baselines.sigma(state)
                let low = state.baseline - VitalBands.sigmaK * sigma, high = state.baseline + VitalBands.sigmaK * sigma
                return min(low, high)...max(low, high)
            }
            return state.usable ? population : nil
        }

        var result: [QuietVital] = []

        func add(_ key: String, title: String, route: TabRoute, cfg: MetricCfg, population: ClosedRange<Double>,
                 highIsGood: Bool?, value: (DailyMetric) -> Double?) {
            guard let reading = byKey[key], reading.value != nil, let text = reading.formattedValue else { return }
            let readingDay = reading.day ?? dayKey
            // The band and the dot are both in the stored unit, read from the day rows themselves, so
            // a display unit (°F) never skews one against the other.
            guard let stored = days.last(where: { $0.day == readingDay }).flatMap(value) ?? reading.value
            else { return }
            let history = days.filter { $0.day < readingDay }.map { (day: $0.day, value: value($0)) }
            let normal = band(history, cfg: cfg, population: population)
            var tint = Quiet.textPrimary
            var place = String(localized: "inside your normal range")
            if let normal, stored > normal.upperBound {
                tint = highIsGood.map { $0 ? Quiet.mint : Quiet.rose } ?? Quiet.sand
                place = String(localized: "above your normal range")
            } else if let normal, stored < normal.lowerBound {
                tint = highIsGood.map { $0 ? Quiet.rose : Quiet.mint } ?? Quiet.sand
                place = String(localized: "below your normal range")
            }
            result.append(QuietVital(id: key, title: title, valueText: text, reading: stored, normal: normal,
                                     tint: tint, route: route,
                                     spoken: normal == nil ? "\(title), \(text)" : "\(title), \(text), \(place)"))
        }

        add("hrv", title: String(localized: "HRV"), route: .metric("hrv"), cfg: Baselines.hrvCfg,
            population: 40...120, highIsGood: true) { $0.avgHrv }
        add("rhr", title: String(localized: "Resting heart rate"), route: .metric("rhr"),
            cfg: Baselines.restingHRCfg, population: 40...60, highIsGood: false) { $0.restingHr.map(Double.init) }
        add("resp", title: String(localized: "Respiratory rate"), route: .metric("resp_rate"),
            cfg: Baselines.respCfg, population: 12...20, highIsGood: nil) { $0.respRateBpm }
        add("skin", title: String(localized: "Skin temperature"), route: .metric("skin_temp"),
            cfg: VitalBands.skinTempDeviationCfg, population: -0.6...0.6, highIsGood: nil) { $0.skinTempDevC }
        return result
    }

    /// The one habit worth a word today, from the last few weeks of sleep, training, steps and food.
    private func nudge(days: [DailyMetric], todayKey: String, recovery: Double?, needMin: Double) async -> QuietNudge? {
        var inputs = QuietNudges.Inputs()
        inputs.recovery = recovery
        inputs.shortNights = days.filter { $0.day <= todayKey && $0.totalSleepMin != nil }.suffix(5)
            .filter { row in
                let need = repo.importedSleep[row.day]?.needMin ?? needMin
                return need - (row.totalSleepMin ?? need) >= 45
            }.count
        inputs.bedtimeDriftMin = LedgerSleepSignals.bedtimeDriftMinutes(repo.sleeps)

        let now = Date()
        if let last = await repo.workoutRows(days: 30).map(\.startTs).max() {
            inputs.daysSinceWorkout = QuietData.daysBetween(Date(timeIntervalSince1970: TimeInterval(last)), now)
        }

        let calendar = Calendar.current
        if let monthStart = calendar.date(byAdding: .day, value: -30, to: now),
           let yesterday = calendar.date(byAdding: .day, value: -1, to: now),
           let weekStart = calendar.date(byAdding: .day, value: -7, to: now) {
            let series = await QuietData.steps(repo: repo, from: Repository.localDayKey(monthStart),
                                               to: Repository.localDayKey(yesterday))
            let weekKey = Repository.localDayKey(weekStart)
            let week = series.filter { $0.day >= weekKey }.map(\.value)
            if series.count >= 10, week.count >= 4 {
                inputs.stepsMonthAverage = series.map(\.value).reduce(0, +) / Double(series.count)
                inputs.stepsWeekAverage = week.reduce(0, +) / Double(week.count)
            }
        }

        inputs.planConfigured = plan.configured
        inputs.daysSinceFoodLog = plan.daysSinceFoodLog(today: todayKey)
        inputs.proteinShortDays = plan.proteinShortDays(before: todayKey)
        return QuietNudges.pick(inputs)
    }
}
