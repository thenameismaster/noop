import SwiftUI
import WhoopStore

// MARK: - Quiet · Fuel
//
// One number (calories left today), one sentence, one drawing (the weight line to the goal date),
// then what was eaten and burned, today's food, and the one action: add food.
//
// Swipe right for an earlier day to see or fix what was logged there; earlier days show what was eaten,
// not a budget, since the budget is worked out for today.
//
// A day with nothing logged is never read as a day of no food. Until something is logged the number
// is the day's allowance, the sentence says nothing is logged yet, and the day adds no deficit.

struct QuietFuelView: View {
    @EnvironmentObject private var repo: Repository
    @EnvironmentObject private var profile: ProfileStore
    @Environment(\.scrollToTopSignal) private var scrollToTopSignal
    @ObservedObject private var plan = WeightPlanStore.shared

    @State private var activeKcal: Double = 0
    /// The latest weight Apple Health holds, offered as the starting weight for a new plan.
    @State private var healthKg: Double?
    @State private var sheet: LedgerFuelSheet?
    @State private var chosenEntry: WeightPlanStore.FoodEntry?
    @State private var editing: WeightPlanStore.FoodEntry?
    @State private var dayOffset = 0

    private var snap: WeightPlanSnapshot {
        WeightPlanSnapshot.make(plan: plan, profile: profile, activeKcal: activeKcal)
    }

    // MARK: Days

    /// How far back the swipe goes: the plan's first day.
    private var maxOffset: Int {
        max(0, QuietData.daysBetween(QuietData.noon(of: plan.startDay), Date()))
    }

    /// The day on screen.
    private var dayKey: String {
        Repository.localDayKey(Calendar.current.date(byAdding: .day, value: -dayOffset, to: Date()) ?? Date())
    }

    private func step(_ delta: Int) {
        let next = min(max(dayOffset + delta, 0), maxOffset)
        guard next != dayOffset else { return }
        withAnimation(.easeInOut(duration: 0.2)) { dayOffset = next }
    }

    /// Swipe right for the day before, left for the day after, as on Today.
    private var daySwipe: some Gesture {
        DragGesture(minimumDistance: 24)
            .onEnded { value in
                let dx = value.translation.width, dy = value.translation.height
                guard abs(dx) > abs(dy) * 1.5, abs(dx) > 50 else { return }
                step(dx > 0 ? 1 : -1)
            }
    }

    var body: some View {
        QuietScreen(scrollToTopSignal: scrollToTopSignal, onRefresh: {
            await repo.refresh()
            await load()
        }) {
            if !plan.configured {
                setup
            } else if dayOffset == 0 {
                configured(snap)
            } else {
                pastDay(dayKey)
            }
        }
        .simultaneousGesture(daySwipe)
        .task(id: "\(repo.refreshSeq)-\(plan.configured)") { await load() }
        .sheet(item: $editing) { entry in
            QuietEditFoodView(entry: entry, day: dayKey)
        }
        .sheet(item: $sheet) { which in
            Group {
                switch which {
                case .addFood: QuietAddFoodView(day: dayKey)
                case .weighIn: QuietWeighInView(suggestedKg: snap.estimateKg)
                case .plan:
                    QuietFuelPlanView(suggestedKg: plan.configured ? snap.estimateKg
                                                                   : (healthKg ?? profile.weightKg))
                }
            }
            .environmentObject(profile)
        }
        .confirmationDialog(chosenEntry?.name ?? "", isPresented: Binding(
            get: { chosenEntry != nil }, set: { if !$0 { chosenEntry = nil } }),
            titleVisibility: .visible, presenting: chosenEntry) { entry in
            Button(String(localized: "Edit")) { editing = entry }
            Button(dayOffset == 0 ? String(localized: "Log again") : String(localized: "Log again today")) {
                plan.repeatFood(entry, day: Repository.localDayKey(Date()))
            }
            Button(String(localized: "Remove"), role: .destructive) { plan.removeFood(entry.id, day: dayKey) }
            Button(String(localized: "Cancel"), role: .cancel) {}
        }
    }

    // MARK: Set-up

    @ViewBuilder
    private var setup: some View {
        QuietHeaderBar { Text(String(localized: "Fuel")) } trailing: { EmptyView() }
        QuietHero(label: String(localized: "Fuel"), accent: Quiet.mint, value: "\u{2013}", size: 104)
            .padding(.top, 20)
        QuietSentence(text: String(localized: "Set a goal weight and a date to see what you can eat each day."))
            .padding(.top, 16)
        Spacer(minLength: 24)
        QuietPrimaryButton(title: String(localized: "Set a goal")) { sheet = .plan }
            .padding(.bottom, 20)
    }

    // MARK: Plan

    @ViewBuilder
    private func configured(_ snap: WeightPlanSnapshot) -> some View {
        let budget = snap.budget
        let line = trajectory(snap)
        let entries = plan.entries(day: snap.dayKey)

        QuietHeaderBar {
            dayTitle(String(localized: "Today"))
        } trailing: {
            QuietTextButton(title: String(localized: "Edit plan")) { sheet = .plan }
        }
        QuietHero(label: String(localized: "Fuel"), accent: Quiet.mint,
                  value: QuietData.whole(snap.loggedToday ? abs(budget.remaining) : budget.allowance),
                  unit: !snap.loggedToday ? String(localized: "kcal today")
                      : budget.remaining < 0 ? String(localized: "kcal over") : String(localized: "kcal left"),
                  size: 104)
            .padding(.top, 20)
        QuietSentence(text: QuietVoice.fuel(.init(loggedToday: snap.loggedToday,
                                                  remainingKcal: budget.remaining,
                                                  currentKg: snap.estimateKg, goalKg: plan.goalKg,
                                                  projected: snap.projectedGoalDate(plan: plan),
                                                  target: plan.targetDate)))
            .padding(.top, 16)
        VStack(alignment: .leading, spacing: 8) {
            QuietTrajectory(history: line.history, now: line.now, goalKg: plan.goalKg, accent: Quiet.mint,
                            nowLabel: String(localized: "\(QuietVoice.kilograms(snap.estimateKg)) today"),
                            description: String(localized: "Weight from \(QuietVoice.kilograms(plan.startKg)) at the start to \(QuietVoice.kilograms(snap.estimateKg)) today, heading for \(QuietVoice.kilograms(plan.goalKg)) by \(shortDate(plan.targetDate))."))
            QuietChartCaption(left: "\(shortDate(QuietData.noon(of: plan.startDay))), \(QuietVoice.kilograms(plan.startKg))",
                              right: "\(shortDate(plan.targetDate)), \(QuietVoice.kilograms(plan.goalKg))")
        }
        .padding(.top, Quiet.blockGap)
        QuietStrip(items: [
            QuietStripItem(value: snap.loggedToday ? QuietData.whole(budget.eaten) : "\u{2013}",
                           label: String(localized: "Eaten of \(QuietData.whole(budget.allowance))")),
            QuietStripItem(value: QuietData.whole(snap.burnedSoFar), label: String(localized: "Burned")),
            QuietStripItem(value: "\(Int(plan.protein(day: snap.dayKey).rounded())) g",
                           label: String(localized: "Protein of \(Int(plan.proteinTarget.rounded()))")),
        ])
        .padding(.top, 22)
        macroCaption(snap.dayKey)
        entryList(entries)
        Spacer(minLength: 24)
        QuietPrimaryButton(title: String(localized: "Add food")) { sheet = .addFood }
        QuietTextButton(title: String(localized: "Log a weigh-in")) { sheet = .weighIn }
            .frame(maxWidth: .infinity)
            .padding(.bottom, 8)
    }

    // MARK: An earlier day

    @ViewBuilder
    private func pastDay(_ day: String) -> some View {
        let entries = plan.entries(day: day)
        let date = QuietData.noon(of: day)
        QuietHeaderBar {
            dayTitle(date.formatted(.dateTime.weekday(.wide).day().month(.abbreviated)))
        } trailing: {
            EmptyView()
        }
        QuietHero(label: String(localized: "Fuel"), accent: Quiet.mint,
                  value: entries.isEmpty ? "\u{2013}" : QuietData.whole(plan.eaten(day: day)),
                  unit: entries.isEmpty ? nil : String(localized: "kcal eaten"), size: 104)
            .padding(.top, 20)
        QuietSentence(text: entries.isEmpty
                      ? String(localized: "Nothing logged this day. Add what you remember, or leave it out.")
                      : String(localized: "Tap a meal to fix it. Days left empty are skipped, never counted as fasts."))
            .padding(.top, 16)
        macroCaption(day)
        entryList(entries)
        Spacer(minLength: 24)
        QuietPrimaryButton(title: String(localized: "Add food to this day")) { sheet = .addFood }
        QuietTextButton(title: String(localized: "Back to today")) { withAnimation { dayOffset = 0 } }
            .frame(maxWidth: .infinity)
            .padding(.bottom, 8)
    }

    // MARK: Shared pieces

    private func dayTitle(_ title: String) -> some View {
        HStack(spacing: 0) {
            if dayOffset < maxOffset {
                QuietChevronButton(symbol: "chevron.left", label: String(localized: "Previous day")) { step(1) }
            }
            Text(title)
            if dayOffset > 0 {
                QuietChevronButton(symbol: "chevron.right", label: String(localized: "Next day")) { step(-1) }
            }
        }
    }

    /// Carbs and fat for the day, when any entry carries them. Protein is already in the strip.
    @ViewBuilder
    private func macroCaption(_ day: String) -> some View {
        let line = QuietVoice.macros(protein: dayOffset == 0 ? nil : plan.protein(day: day),
                                     carbs: plan.carbs(day: day), fat: plan.fat(day: day))
        if !line.isEmpty {
            Text(line)
                .font(QuietType.caption)
                .foregroundStyle(Quiet.textSecondary)
                .padding(.top, 12)
        }
    }

    @ViewBuilder
    private func entryList(_ entries: [WeightPlanStore.FoodEntry]) -> some View {
        if !entries.isEmpty {
            VStack(spacing: 0) {
                ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                    Button { chosenEntry = entry } label: {
                        QuietRow(title: entry.name, showsRule: index > 0) {
                            QuietRowValue(text: entry.kcal.formatted(), secondary: true)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.top, 8)
        }
    }

    /// The plan as points: the start, the trend at each weigh-in since, and today's estimate.
    private func trajectory(_ snap: WeightPlanSnapshot) -> (history: [QuietTrajectory.Point], now: QuietTrajectory.Point) {
        let start = QuietData.noon(of: plan.startDay)
        let total = Double(max(1, QuietData.daysBetween(start, plan.targetDate)))
        func progress(_ date: Date) -> Double { Double(max(0, QuietData.daysBetween(start, date))) / total }
        // The smoothed trend, not the raw readings: a day of water weight should not read as a setback.
        var history = [QuietTrajectory.Point(t: 0, kg: plan.startKg)]
        for point in plan.trendWeighIns.dropFirst() where progress(point.at) > 0 {
            history.append(QuietTrajectory.Point(t: progress(point.at), kg: point.kg))
        }
        return (history, QuietTrajectory.Point(t: progress(Date()), kg: snap.estimateKg))
    }

    private func shortDate(_ date: Date) -> String {
        date.formatted(.dateTime.day().month(.abbreviated))
    }

    // MARK: Load

    private func load() async {
        let latest = await repo.series(key: "weight", source: Repository.appleHealthSource).last
        healthKg = latest?.value
        // A scale that writes to Apple Health becomes a weigh-in with no typing.
        if let latest { plan.adoptHealthWeight(kg: latest.value, dayKey: latest.day) }

        let key = Repository.localDayKey(Date())
        let base = plan.estimatedKg(beforeDay: key, heightCm: profile.heightCm, age: profile.age,
                                    male: profile.sex != "female")
        let weight = plan.configured ? base.kg : profile.weightKg
        activeKcal = await WeightPlanSnapshot.activeKcalToday(repo: repo, profile: profile, weightKg: weight)
        if plan.configured {
            await WeightPlanSnapshot.backfillActive(plan: plan, repo: repo, profile: profile, weightKg: weight)
        }
    }
}
