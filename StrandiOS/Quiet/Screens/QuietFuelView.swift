import SwiftUI
import WhoopStore

// MARK: - Quiet · Fuel
//
// One number (calories left today), one sentence, one drawing (the weight line to the goal date),
// then what was eaten and burned, today's food, and the one action: add food.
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

    private var snap: WeightPlanSnapshot {
        WeightPlanSnapshot.make(plan: plan, profile: profile, activeKcal: activeKcal)
    }

    var body: some View {
        QuietScreen(scrollToTopSignal: scrollToTopSignal, onRefresh: {
            await repo.refresh()
            await load()
        }) {
            if plan.configured {
                configured(snap)
            } else {
                setup
            }
        }
        .task(id: "\(repo.refreshSeq)-\(plan.configured)") { await load() }
        .sheet(item: $sheet) { which in
            Group {
                switch which {
                case .addFood: QuietAddFoodView(day: snap.dayKey)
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
            Button(String(localized: "Log again")) { plan.repeatFood(entry, day: snap.dayKey) }
            Button(String(localized: "Remove"), role: .destructive) { plan.removeFood(entry.id, day: snap.dayKey) }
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
            Text(String(localized: "Today"))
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
        }
        Spacer(minLength: 24)
        QuietPrimaryButton(title: String(localized: "Add food")) { sheet = .addFood }
        QuietTextButton(title: String(localized: "Log a weigh-in")) { sheet = .weighIn }
            .frame(maxWidth: .infinity)
            .padding(.bottom, 8)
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
