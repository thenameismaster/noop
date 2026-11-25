import SwiftUI
import StrandAnalytics

// MARK: - Fuel (weight plan) for the Ledger shell
//
// Calories left today, a food log, the deficit as fat, and a goal weight by a date. The plan logic is
// ported from the Zhoop fork of NOOP (github.com/hackyguru/zhoop) — see `WeightPlanStore` — and drawn
// here in the Ledger grammar: hairline-ruled sections, tracked overlines, Space Grotesk numerals and
// accent-coloured text links. Every figure comes from `WeightPlanSnapshot`, so this screen, the Today
// section and the Body section read one resolution of the same numbers.

/// Shared formatting for the weight-plan surfaces.
enum LedgerFuelFormat {
    static func kcal(_ v: Double) -> String { Int(v.rounded()).formatted() }
    static func kg(_ v: Double) -> String { String(format: "%.1f", locale: AppLanguage.activeLocale, v) }
    /// Fat for a kcal figure: grams under 1 kg, else kilograms.
    static func fat(_ kcal: Double) -> String {
        let g = abs(kcal) / WeightPlanStore.kcalPerKgFat * 1000
        return g < 1000 ? "\(Int(g.rounded())) g" : String(format: "%.2f kg", locale: AppLanguage.activeLocale, g / 1000)
    }
    static func shortDate(_ d: Date) -> String { d.formatted(.dateTime.day().month(.abbreviated)) }
}

/// The plan screen pushed from the Today FUEL section and the Body WEIGHT section.
struct LedgerFuelView: View {
    @EnvironmentObject private var repo: Repository
    @EnvironmentObject private var profile: ProfileStore
    @ObservedObject private var plan = WeightPlanStore.shared

    @State private var activeKcal: Double = 0
    @State private var sheet: LedgerFuelSheet?

    private static let blockTopGap: CGFloat = 18
    private static let overlineTop: CGFloat = 14
    private static let weekBarHeight: CGFloat = 60

    private var snap: WeightPlanSnapshot {
        WeightPlanSnapshot.make(plan: plan, profile: profile, activeKcal: activeKcal)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                LedgerHeader(overline: String(localized: "Weight plan"), title: String(localized: "Fuel")) {
                    if plan.configured {
                        link(String(localized: "Edit plan"), tint: Ledger.accentRecovery) { sheet = .plan }
                    }
                }
                if plan.configured {
                    hero
                    proteinRow
                    weekSection
                    foodSection
                    goalSection
                    footnote
                } else {
                    setupBlock
                }
            }
            .padding(.horizontal, Ledger.pageMargin)
            .padding(.bottom, 40)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Ledger.bgScreen.ignoresSafeArea())
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .task(id: repo.refreshSeq) { await load() }
        .sheet(item: $sheet) { which in
            Group {
                switch which {
                case .addFood: LedgerFuelAddFoodSheet(day: snap.dayKey)
                case .weighIn: LedgerFuelWeighInSheet(suggestedKg: snap.estimateKg)
                case .plan:    LedgerFuelPlanSheet(suggestedKg: plan.configured ? snap.estimateKg : profile.weightKg)
                }
            }
            .environmentObject(profile)
        }
    }

    private func load() async {
        let base = plan.estimatedKg(beforeDay: Repository.localDayKey(Date()), heightCm: profile.heightCm,
                                    age: profile.age, male: profile.sex != "female")
        let weight = plan.configured ? base.kg : profile.weightKg
        activeKcal = await WeightPlanSnapshot.activeKcalToday(repo: repo, profile: profile, weightKg: weight)
        if plan.configured {
            await WeightPlanSnapshot.backfillActive(plan: plan, repo: repo, profile: profile, weightKg: weight)
        }
    }

    // MARK: Set-up

    private var setupBlock: some View {
        VStack(alignment: .leading, spacing: 12) {
            rule
            Text(String(localized: "Get started")).ledgerOverline()
                .padding(.top, Self.overlineTop - 12)
            Text(String(localized: "Set a goal weight and a date. NOOP works out how much you can eat each day, splits the deficit between eating less and working out, and re-plans every day from what you log and what your strap burns."))
                .ledgerBody()
            link(String(localized: "Set a goal \u{203A}"), tint: Ledger.accentRecovery) { sheet = .plan }
        }
        .padding(.top, Self.blockTopGap)
    }

    // MARK: Hero — calories left

    private var hero: some View {
        let b = snap.budget
        let over = b.remaining < 0
        return VStack(spacing: 0) {
            LedgerScoreArc(score: max(0, b.remaining), scale: 0...max(b.allowance, 1),
                           accent: over ? Ledger.accentLiveHR : Ledger.accentRecovery,
                           stateWord: over ? String(localized: "OVER") : String(localized: "KCAL LEFT"),
                           format: { _ in LedgerFuelFormat.kcal(abs(b.remaining)) })
                .frame(maxWidth: .infinity)
                .padding(.top, 8)
            LedgerStatStrip([
                .init(value: LedgerFuelFormat.kcal(b.allowance), label: String(localized: "allowance")),
                .init(value: LedgerFuelFormat.kcal(b.eaten), label: String(localized: "eaten")),
                .init(value: LedgerFuelFormat.kcal(snap.burnedSoFar), label: String(localized: "burned"),
                      tint: Ledger.accentStrain),
                .init(value: LedgerFuelFormat.kcal(b.workoutDone),
                      suffix: "/\(LedgerFuelFormat.kcal(b.workoutTarget))",
                      label: String(localized: "workout"), tint: Ledger.accentStrain),
            ])
            .padding(.top, 16)
        }
    }

    private var proteinRow: some View {
        let have = plan.protein(day: snap.dayKey), target = max(plan.proteinTarget, 1)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(String(localized: "Protein")).ledgerOverline()
                Spacer(minLength: 0)
                Text("\(Int(have.rounded())) / \(Int(target.rounded())) g")
                    .font(LedgerType.rowValue(15)).foregroundStyle(Ledger.textPrimary)
            }
            bar(fraction: have / target, tint: Ledger.accentSleep)
        }
        .padding(.top, 14)
    }

    // MARK: Deficit · 7 days

    private struct DayBar: Identifiable {
        let id: String
        let letter: String
        let deficit: Double?
        let isToday: Bool
    }

    private var weekBars: [DayBar] {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        return (0..<7).reversed().compactMap { back -> DayBar? in
            guard let date = cal.date(byAdding: .day, value: -back, to: today) else { return nil }
            let k = Repository.localDayKey(date)
            var deficit: Double?
            if !plan.entries(day: k).isEmpty {
                let burn = k == snap.dayKey ? snap.dayBurn
                    : snap.pastDayBurn(plan: plan, day: k)
                deficit = burn - plan.eaten(day: k)
            }
            return DayBar(id: k, letter: String(date.formatted(.dateTime.weekday(.narrow))),
                          deficit: deficit, isToday: back == 0)
        }
    }

    private var weekSection: some View {
        let bars = weekBars
        let total = bars.compactMap(\.deficit).reduce(0, +)
        let peak = max(bars.compactMap { $0.deficit.map(abs) }.max() ?? 1, 1)
        return VStack(alignment: .leading, spacing: 0) {
            rule
            HStack(alignment: .firstTextBaseline) {
                Text(String(localized: "Deficit · 7 days")).ledgerOverline()
                Spacer(minLength: 0)
                Text(total >= 0 ? String(localized: "\(LedgerFuelFormat.fat(total)) fat")
                                : String(localized: "+\(LedgerFuelFormat.fat(total)) surplus"))
                    .font(LedgerType.label(12, LedgerType.semibold))
                    .foregroundStyle(total >= 0 ? Ledger.accentRecovery : Ledger.accentLiveHR)
            }
            .padding(.top, Self.overlineTop)
            LedgerDrawIn(.chart) { progress in
                HStack(alignment: .bottom, spacing: 8) {
                    ForEach(bars) { bar in
                        VStack(spacing: 6) {
                            ZStack(alignment: .bottom) {
                                Color.clear
                                if let d = bar.deficit {
                                    RoundedRectangle(cornerRadius: Ledger.barRadius, style: .continuous)
                                        .fill((d >= 0 ? Ledger.accentRecovery : Ledger.accentLiveHR)
                                            .opacity(bar.isToday ? 1 : Ledger.pastRecoveryBarOpacity))
                                        .frame(height: max(3, Self.weekBarHeight * abs(d) / peak * progress))
                                }
                            }
                            .frame(height: Self.weekBarHeight)
                            Text(bar.letter)
                                .font(LedgerType.label(10, bar.isToday ? LedgerType.bold : LedgerType.regular))
                                .foregroundStyle(bar.isToday ? Ledger.textPrimary : Ledger.textTertiary)
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
            }
            .padding(.top, 12)
            Text(String(localized: "Burned minus eaten on the days you logged food. A day with nothing logged is left empty, not counted as a fast."))
                .ledgerCaptionStyle(10.5)
                .padding(.top, 8)
        }
        .padding(.top, Self.blockTopGap)
    }

    // MARK: Food · today

    private var foodSection: some View {
        let entries = plan.entries(day: snap.dayKey)
        let recent = plan.recentFoods()
        return VStack(alignment: .leading, spacing: 0) {
            rule
            HStack(alignment: .firstTextBaseline) {
                Text(String(localized: "Food · today")).ledgerOverline()
                Spacer(minLength: 0)
                link(String(localized: "+ Add food"), tint: Ledger.accentRecovery) { sheet = .addFood }
            }
            .padding(.top, Self.overlineTop)
            if entries.isEmpty {
                Text(String(localized: "Nothing logged yet today."))
                    .ledgerBody()
                    .padding(.top, 10)
            } else {
                ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                    foodRow(entry, showsDivider: index < entries.count - 1)
                }
            }
            if !recent.isEmpty {
                Text(String(localized: "Recent · tap to add")).ledgerCaptionStyle(10.5)
                    .padding(.top, 14)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(recent) { f in
                            Button {
                                plan.addFood(name: f.name, kcal: f.kcal, protein: f.protein, day: snap.dayKey)
                            } label: {
                                Text("\(f.name) · \(f.kcal)")
                                    .font(LedgerType.label(12, LedgerType.regular))
                                    .foregroundStyle(Ledger.textSecondary)
                                    .padding(.horizontal, 10).padding(.vertical, 6)
                                    .overlay(Capsule().stroke(Ledger.hairlineStrong, lineWidth: Ledger.hairlineWidth))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(.top, 6)
            }
            if plan.logBuffer > 0 {
                Text(String(localized: "Logged calories count +\(Int((plan.logBuffer * 100).rounded()))% for under-logging."))
                    .ledgerCaptionStyle(10.5)
                    .padding(.top, 10)
            }
        }
        .padding(.top, Self.blockTopGap)
    }

    private func foodRow(_ entry: WeightPlanStore.FoodEntry, showsDivider: Bool) -> some View {
        VStack(spacing: 0) {
            HStack(alignment: .center, spacing: Ledger.rowGap) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.name).ledgerRowTitleStyle().lineLimit(1)
                    Text(entry.at.formatted(date: .omitted, time: .shortened)
                         + (entry.protein.map { " · \(Int($0.rounded())) g protein" } ?? ""))
                        .ledgerCaptionStyle(10.5)
                }
                Spacer(minLength: 0)
                Text(Int(entry.kcal).formatted()).font(LedgerType.rowValue()).foregroundStyle(Ledger.textPrimary)
                Text("kcal").ledgerCaptionStyle(10.5)
                Button {
                    plan.removeFood(entry.id, day: snap.dayKey)
                } label: {
                    Image(systemName: "xmark").font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Ledger.textTertiary)
                        .frame(width: 28, height: 28).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: "Remove \(entry.name)"))
            }
            .frame(minHeight: Ledger.rowMinHeight)
            if showsDivider {
                Rectangle().fill(Ledger.hairlineSoft).frame(height: Ledger.hairlineWidth)
            }
        }
    }

    // MARK: Goal

    /// The pace the goal date is predicted from: the average burn − food over the last 7 COMPLETE
    /// logged days (today is still in progress). Under two such days, the planned deficit stands in.
    private var pace: (kcal: Double, days: Int, fromPlan: Bool) {
        let recent = plan.loggedDays.filter { $0 < snap.dayKey && $0 >= plan.startDay }.suffix(7)
        guard recent.count >= 2 else { return (snap.budget.requiredDeficit, 0, true) }
        let total = recent.reduce(0.0) { sum, k in
            sum + snap.pastDayBurn(plan: plan, day: k) - plan.eaten(day: k)
        }
        return (total / Double(recent.count), recent.count, false)
    }

    private var goalSection: some View {
        let b = snap.budget
        let current = snap.estimateKg
        let span = max(plan.startKg - plan.goalKg, 0.1)
        let done = (plan.startKg - current) / span
        let projected = plan.projectedGoalDate(currentKg: current, avgDailyDeficit: pace.kcal)
        let onTrack = projected.map { $0 <= plan.targetDate } ?? (current <= plan.goalKg)
        return VStack(alignment: .leading, spacing: 0) {
            rule
            HStack(alignment: .firstTextBaseline) {
                Text(String(localized: "Goal")).ledgerOverline()
                Spacer(minLength: 0)
                link(String(localized: "Log weigh-in"), tint: Ledger.accentRecovery) { sheet = .weighIn }
            }
            .padding(.top, Self.overlineTop)

            HStack(alignment: .lastTextBaseline, spacing: 6) {
                Text(LedgerFuelFormat.kg(current)).ledgerSectionNumeral()
                    .foregroundStyle(Ledger.textPrimary)
                Text("kg").ledgerCaptionStyle(12)
                Text("\u{2192} \(LedgerFuelFormat.kg(plan.goalKg)) kg")
                    .font(LedgerType.label(14, LedgerType.semibold))
                    .foregroundStyle(Ledger.textSecondary)
                Spacer(minLength: 0)
            }
            .padding(.top, 10)
            Text(plan.latestWeighIn.map { w in
                String(localized: "Estimated from your last weigh-in on \(LedgerFuelFormat.shortDate(w.at))")
            } ?? String(localized: "Estimated from what you've logged since \(LedgerFuelFormat.shortDate(Self.date(plan.startDay))). Log a weigh-in to correct it."))
                .ledgerCaptionStyle(10.5)
                .padding(.top, 3)
            bar(fraction: done, tint: Ledger.accentRecovery)
                .padding(.top, 12)

            LedgerStatStrip([
                .init(value: LedgerFuelFormat.kcal(b.requiredDeficit), label: String(localized: "kcal/day needed")),
                .init(value: String(format: "%.2f", locale: AppLanguage.activeLocale, b.kgPerWeek),
                      suffix: "kg", label: String(localized: "per week")),
                .init(value: LedgerFuelFormat.shortDate(plan.targetDate), label: String(localized: "target")),
            ])
            .padding(.top, 14)

            Text(projected.map { p in
                pace.fromPlan
                    ? String(localized: "On plan, you reach it around \(LedgerFuelFormat.shortDate(p)).")
                    : String(localized: "At your last \(pace.days) days' pace, around \(LedgerFuelFormat.shortDate(p)).")
            } ?? (current <= plan.goalKg ? String(localized: "You've reached your goal.")
                                         : String(localized: "Not losing at your recent pace yet.")))
                .font(LedgerType.body)
                .lineSpacing(LedgerType.bodyLineSpacing)
                .foregroundStyle(onTrack ? Ledger.textCoach : Ledger.accentCaution)
                .padding(.top, 12)

            if b.floorHit {
                LedgerCoachNote(title: String(localized: "Food floor"),
                                message: String(localized: "Food is held at a safe minimum, so more of the deficit is planned as workout burn. A later target date eases it."),
                                accent: Ledger.accentCaution)
                    .padding(.top, 12)
            }
        }
        .padding(.top, Self.blockTopGap)
    }

    private var footnote: some View {
        Text(String(localized: "Estimates, not medical advice. Maintenance uses Mifflin–St Jeor from your profile; workouts come from your strap's heart rate. Weight plan adapted from the Zhoop fork of NOOP."))
            .ledgerCaptionStyle(10.5)
            .padding(.top, 24)
    }

    // MARK: Pieces

    private var rule: some View {
        Rectangle().fill(Ledger.hairline).frame(height: Ledger.hairlineWidth).frame(maxWidth: .infinity)
    }

    private func bar(fraction: Double, tint: Color) -> some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Ledger.track)
                Capsule().fill(tint).frame(width: geo.size.width * min(1, max(0, fraction)))
            }
        }
        .frame(height: 6)
    }

    private func link(_ title: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(LedgerType.label(12, LedgerType.semibold))
                .foregroundStyle(tint)
                .padding(.vertical, 6)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private static func date(_ key: String) -> Date {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f.date(from: key) ?? Date()
    }
}

enum LedgerFuelSheet: String, Identifiable {
    case addFood, weighIn, plan
    var id: String { rawValue }
}

// MARK: - Today · FUEL section

/// The Today screen's compact FUEL block: calories left and the estimated weight, or a set-up
/// prompt before a plan exists. Observes its own inputs so Today's model is untouched.
struct LedgerTodayFuelSection: View {
    @EnvironmentObject private var repo: Repository
    @EnvironmentObject private var profile: ProfileStore
    @ObservedObject private var plan = WeightPlanStore.shared
    @State private var activeKcal: Double = 0
    let onOpen: () -> Void

    var body: some View {
        Button(action: onOpen) {
            VStack(alignment: .leading, spacing: 0) {
                Rectangle().fill(Ledger.hairline).frame(height: Ledger.hairlineWidth).frame(maxWidth: .infinity)
                HStack(alignment: .firstTextBaseline) {
                    Text(String(localized: "Fuel")).ledgerOverline()
                    Spacer(minLength: 0)
                    Text(plan.configured ? String(localized: "Fuel \u{203A}") : String(localized: "Set up \u{203A}"))
                        .font(LedgerType.label(12, LedgerType.semibold))
                        .foregroundStyle(Ledger.accentRecovery)
                }
                .padding(.top, Ledger.sectionRulePadding)
                if plan.configured {
                    configured
                } else {
                    Text(String(localized: "Set a weight goal to see how much you can eat today."))
                        .ledgerBody()
                        .padding(.top, 8)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, Ledger.pageMargin)
        .padding(.top, Ledger.sectionGap)
        .task(id: repo.refreshSeq) {
            guard plan.configured else { return }
            let base = plan.estimatedKg(beforeDay: Repository.localDayKey(Date()), heightCm: profile.heightCm,
                                        age: profile.age, male: profile.sex != "female")
            activeKcal = await WeightPlanSnapshot.activeKcalToday(repo: repo, profile: profile, weightKg: base.kg)
        }
    }

    private var configured: some View {
        let snap = WeightPlanSnapshot.make(plan: plan, profile: profile, activeKcal: activeKcal)
        let b = snap.budget
        let over = b.remaining < 0
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(LedgerFuelFormat.kcal(abs(b.remaining))).ledgerSectionNumeral()
                        .foregroundStyle(over ? Ledger.accentLiveHR : Ledger.textPrimary)
                    Text(over ? String(localized: "kcal over") : String(localized: "kcal left of \(LedgerFuelFormat.kcal(b.allowance))"))
                        .ledgerCaptionStyle(10.5)
                }
                Spacer(minLength: 0)
                VStack(alignment: .trailing, spacing: 3) {
                    Text(LedgerFuelFormat.kg(snap.estimateKg)).ledgerSectionNumeral()
                        .foregroundStyle(Ledger.textPrimary)
                    Text(String(localized: "est. kg \u{2192} \(LedgerFuelFormat.kg(plan.goalKg))"))
                        .ledgerCaptionStyle(10.5)
                }
            }
            .padding(.top, 8)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Ledger.track)
                    Capsule().fill(over ? Ledger.accentLiveHR : Ledger.accentRecovery)
                        .frame(width: geo.size.width * min(1, max(0, b.eaten / max(b.allowance, 1))))
                }
            }
            .frame(height: 6)
        }
    }
}

// MARK: - Body · WEIGHT section

/// The Body screen's WEIGHT block: the estimated weight against the goal. Renders nothing until a
/// plan exists — the set-up prompt lives on Today, so Body never carries an empty section.
struct LedgerBodyWeightSection: View {
    @EnvironmentObject private var profile: ProfileStore
    @ObservedObject private var plan = WeightPlanStore.shared
    let topGap: CGFloat

    var body: some View {
        if plan.configured {
            let snap = WeightPlanSnapshot.make(plan: plan, profile: profile, activeKcal: 0)
            let span = max(plan.startKg - plan.goalKg, 0.1)
            let lost = plan.startKg - snap.estimateKg
            NavigationLink(value: TabRoute.fuel) {
                VStack(alignment: .leading, spacing: 0) {
                    Rectangle().fill(Ledger.hairline).frame(height: Ledger.hairlineWidth)
                    HStack(alignment: .firstTextBaseline) {
                        Text(String(localized: "Weight")).ledgerOverline()
                        Spacer(minLength: 0)
                        Text(String(localized: "Fuel \u{203A}"))
                            .font(LedgerType.label(12, LedgerType.semibold))
                            .foregroundStyle(Ledger.accentRecovery)
                    }
                    .padding(.top, Ledger.sectionRulePadding)
                    HStack(alignment: .lastTextBaseline, spacing: 6) {
                        Text(LedgerFuelFormat.kg(snap.estimateKg)).ledgerSectionNumeral()
                            .foregroundStyle(Ledger.textPrimary)
                        Text("kg").ledgerCaptionStyle(12)
                        Spacer(minLength: 0)
                        Text(lost >= 0 ? String(localized: "\u{2212}\(LedgerFuelFormat.kg(lost)) kg since start")
                                       : String(localized: "+\(LedgerFuelFormat.kg(-lost)) kg since start"))
                            .font(LedgerType.label(12, LedgerType.semibold))
                            .foregroundStyle(lost >= 0 ? Ledger.accentRecovery : Ledger.accentCaution)
                    }
                    .padding(.top, 10)
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Ledger.track)
                            Capsule().fill(Ledger.accentRecovery)
                                .frame(width: geo.size.width * min(1, max(0, lost / span)))
                        }
                    }
                    .frame(height: 6)
                    .padding(.top, 10)
                    Text(String(localized: "Goal \(LedgerFuelFormat.kg(plan.goalKg)) kg by \(LedgerFuelFormat.shortDate(plan.targetDate)) · estimated"))
                        .ledgerCaptionStyle(10.5)
                        .padding(.top, 6)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.top, topGap)
        }
    }
}

// MARK: - Sheets

/// The shared chrome for the plan sheets: Ledger canvas, an overline + title header, Cancel / Save.
private struct LedgerFuelSheetChrome<Content: View>: View {
    @Environment(\.dismiss) private var dismiss
    let overline: String
    let title: String
    let canSave: Bool
    let onSave: () -> Void
    @ViewBuilder let content: () -> Content

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    LedgerHeader(overline: overline, title: title)
                    content()
                }
                .padding(.horizontal, Ledger.pageMargin)
                .padding(.bottom, 32)
            }
            .background(Ledger.bgScreen.ignoresSafeArea())
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "Cancel")) { dismiss() }.foregroundStyle(Ledger.textSecondary)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "Save")) { onSave(); dismiss() }
                        .foregroundStyle(canSave ? Ledger.accentRecovery : Ledger.textTertiary)
                        .disabled(!canSave)
                }
            }
        }
        #if os(iOS)
        .presentationDetents([.large])
        #endif
        .preferredColorScheme(.dark)
    }
}

/// One labelled text entry in the Ledger form grammar: overline above, value field with a unit.
private struct LedgerFuelField: View {
    let label: String
    @Binding var text: String
    var unit: String? = nil
    var numeric = true
    var placeholder = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).ledgerOverline()
            HStack(alignment: .lastTextBaseline, spacing: 6) {
                TextField(placeholder, text: $text)
                    .font(LedgerType.rowValue(20))
                    .foregroundStyle(Ledger.textPrimary)
                    #if os(iOS)
                    .keyboardType(numeric ? .decimalPad : .default)
                    #endif
                if let unit { Text(unit).ledgerCaptionStyle(12) }
            }
            Rectangle().fill(Ledger.hairline).frame(height: Ledger.hairlineWidth)
        }
        .padding(.top, 18)
    }
}

/// Parses a typed number in either decimal separator.
private func fuelNumber(_ s: String) -> Double? {
    Double(s.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: "."))
}

struct LedgerFuelAddFoodSheet: View {
    @ObservedObject private var plan = WeightPlanStore.shared
    let day: String
    @State private var name = ""
    @State private var kcal = ""
    @State private var protein = ""

    private var kcalValue: Int? { fuelNumber(kcal).map { Int($0.rounded()) }.flatMap { $0 > 0 ? $0 : nil } }

    var body: some View {
        LedgerFuelSheetChrome(overline: String(localized: "Food"), title: String(localized: "Add food"),
                              canSave: kcalValue != nil) {
            if let k = kcalValue {
                plan.addFood(name: name, kcal: k, protein: fuelNumber(protein), day: day)
            }
        } content: {
            LedgerFuelField(label: String(localized: "What"), text: $name, numeric: false,
                            placeholder: String(localized: "e.g. Chicken and rice"))
            LedgerFuelField(label: String(localized: "Calories"), text: $kcal, unit: "kcal")
            LedgerFuelField(label: String(localized: "Protein (optional)"), text: $protein, unit: "g")
        }
    }
}

struct LedgerFuelWeighInSheet: View {
    @EnvironmentObject private var profile: ProfileStore
    @ObservedObject private var plan = WeightPlanStore.shared
    let suggestedKg: Double
    @State private var kg = ""
    @State private var updateProfile = true

    var body: some View {
        LedgerFuelSheetChrome(overline: String(localized: "Weight"), title: String(localized: "Log weigh-in"),
                              canSave: (fuelNumber(kg) ?? 0) > 0) {
            guard let v = fuelNumber(kg), v > 0 else { return }
            plan.logWeight(v)
            if updateProfile { profile.weightKg = v }
        } content: {
            LedgerFuelField(label: String(localized: "Weight on the scale"), text: $kg, unit: "kg",
                            placeholder: LedgerFuelFormat.kg(suggestedKg))
            Text(String(localized: "The estimate restarts from this weight."))
                .ledgerCaptionStyle(10.5).padding(.top, 8)
            Toggle(String(localized: "Also update my profile weight"), isOn: $updateProfile)
                .font(LedgerType.label(14, LedgerType.regular))
                .foregroundStyle(Ledger.textPrimary)
                .tint(Ledger.accentRecovery)
                .padding(.top, 18)
        }
    }
}

struct LedgerFuelPlanSheet: View {
    @EnvironmentObject private var profile: ProfileStore
    @ObservedObject private var plan = WeightPlanStore.shared
    let suggestedKg: Double

    @State private var current = ""
    @State private var goal = ""
    @State private var target = Date()
    @State private var workoutShare = 0.3
    @State private var eatBack = 0.5
    @State private var buffer = 0.10
    @State private var proteinPerKg = 2.0
    @State private var updateProfile = true
    @State private var loaded = false

    private var currentKg: Double? { fuelNumber(current).flatMap { $0 > 20 ? $0 : nil } }
    private var goalKg: Double? { fuelNumber(goal).flatMap { $0 > 20 ? $0 : nil } }

    var body: some View {
        LedgerFuelSheetChrome(overline: String(localized: "Weight plan"),
                              title: plan.configured ? String(localized: "Edit plan") : String(localized: "Set a goal"),
                              canSave: currentKg != nil && goalKg != nil) {
            guard let c = currentKg, let g = goalKg else { return }
            plan.workoutShare = workoutShare
            plan.workoutEatBack = eatBack
            plan.logBuffer = buffer
            plan.proteinPerKg = proteinPerKg
            plan.savePlan(currentKg: c, goalKg: g, targetDate: target)
            if updateProfile { profile.weightKg = c }
        } content: {
            LedgerFuelField(label: String(localized: "Weight now"), text: $current, unit: "kg")
            LedgerFuelField(label: String(localized: "Goal weight"), text: $goal, unit: "kg")
            VStack(alignment: .leading, spacing: 6) {
                Text(String(localized: "Reach it by")).ledgerOverline()
                DatePicker("", selection: $target, in: Date()..., displayedComponents: .date)
                    .labelsHidden()
                    .tint(Ledger.accentRecovery)
            }
            .padding(.top, 18)
            if let c = currentKg, let g = goalKg {
                let need = WeightPlanStore.requiredDeficit(weightKg: c, goalKg: g, by: target)
                Text(String(localized: "That's about \(LedgerFuelFormat.kcal(need)) kcal a day below what you burn, \(String(format: "%.2f", locale: AppLanguage.activeLocale, need * 7 / WeightPlanStore.kcalPerKgFat)) kg a week."))
                    .font(LedgerType.body)
                    .lineSpacing(LedgerType.bodyLineSpacing)
                    .foregroundStyle(need > 1000 ? Ledger.accentCaution : Ledger.textCoach)
                    .padding(.top, 12)
            }
            slider(String(localized: "From workouts"), value: $workoutShare, range: 0...0.8,
                   text: "\(Int((workoutShare * 100).rounded()))% of the deficit")
            slider(String(localized: "Eat back extra workout"), value: $eatBack, range: 0...1,
                   text: "\(Int((eatBack * 100).rounded()))%")
            slider(String(localized: "Under-logging buffer"), value: $buffer, range: 0...0.3,
                   text: "+\(Int((buffer * 100).rounded()))%")
            slider(String(localized: "Protein target"), value: $proteinPerKg, range: 1...2.6,
                   text: String(format: "%.1f g per kg of goal", locale: AppLanguage.activeLocale, proteinPerKg))
            Text(String(localized: "Maintenance uses your profile's height, age and sex (Settings \u{2192} Profile)."))
                .ledgerCaptionStyle(10.5).padding(.top, 18)
            Toggle(String(localized: "Also update my profile weight"), isOn: $updateProfile)
                .font(LedgerType.label(14, LedgerType.regular))
                .foregroundStyle(Ledger.textPrimary)
                .tint(Ledger.accentRecovery)
                .padding(.top, 14)
        }
        .onAppear {
            guard !loaded else { return }
            loaded = true
            current = suggestedKg > 0 ? LedgerFuelFormat.kg(suggestedKg) : ""
            if plan.configured {
                goal = LedgerFuelFormat.kg(plan.goalKg)
                target = max(plan.targetDate, Date())
            } else {
                target = Calendar.current.date(byAdding: .day, value: 90, to: Date()) ?? Date()
            }
            workoutShare = plan.workoutShare
            eatBack = plan.workoutEatBack
            buffer = plan.logBuffer
            proteinPerKg = plan.proteinPerKg
        }
    }

    private func slider(_ label: String, value: Binding<Double>, range: ClosedRange<Double>,
                        text: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(label).ledgerOverline()
                Spacer(minLength: 0)
                Text(text).font(LedgerType.label(12, LedgerType.semibold)).foregroundStyle(Ledger.textSecondary)
            }
            Slider(value: value, in: range).tint(Ledger.accentRecovery)
        }
        .padding(.top, 18)
    }
}
