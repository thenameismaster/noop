import SwiftUI

// MARK: - Quiet · Fuel goal and weigh-in
//
// Setting a goal reads like the rest of the shell: one question, then the answer it produces. Type
// your weight now and your goal, pick when, and the page shows the one number the plan will give you
// each day, with a sentence on how hard that pace is. The finer controls sit under "Fine-tune".

/// The plan a goal produces, worked out before it is saved, so the page can show it live.
@MainActor
private struct QuietPlanPreview {
    let allowance: Double
    let deficit: Double
    let kgPerWeek: Double
    let floorHit: Bool

    init(currentKg: Double, goalKg: Double, target: Date, workoutShare: Double, profile: ProfileStore) {
        let male = profile.sex != "female"
        // The same planned everyday burn the saved plan will use, so the preview matches it.
        let maintenance = WeightPlanStore.maintenance(
            bmr: WeightPlanStore.bmr(weightKg: currentKg, heightCm: profile.heightCm, age: profile.age,
                                     male: male),
            netSteps: WeightPlanStore.shared.plannedNetSteps(beforeDay: Repository.localDayKey(Date())),
            weightKg: currentKg, heightCm: profile.heightCm) - WeightPlanStore.shared.burnCorrection
        deficit = WeightPlanStore.requiredDeficit(weightKg: currentKg, goalKg: goalKg, by: target)
        let floor: Double = male ? 1500 : 1200
        let wanted = deficit * (1 - min(max(workoutShare, 0), 1))
        let foodCut = max(0, min(wanted, maintenance - floor))
        floorHit = wanted > foodCut + 0.5
        allowance = maintenance - foodCut
        kgPerWeek = deficit * 7 / WeightPlanStore.kcalPerKgFat
    }

    var sentence: String {
        let pace = String(format: "%.1f", locale: AppLanguage.activeLocale, kgPerWeek)
        if deficit <= 0 { return String(localized: "You are already there.") }
        if floorHit {
            return String(localized: "About \(pace) kg a week. That is steep: food stays at a safe floor and the rest falls to workouts.")
        }
        if kgPerWeek > 1 { return String(localized: "About \(pace) kg a week. Steep. A later date makes it easier.") }
        if kgPerWeek > 0.6 { return String(localized: "About \(pace) kg a week. Firm, but doable.") }
        return String(localized: "About \(pace) kg a week. A steady pace.")
    }
}

struct QuietFuelPlanView: View {
    let suggestedKg: Double

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var profile: ProfileStore
    @ObservedObject private var plan = WeightPlanStore.shared

    @State private var current = ""
    @State private var goal = ""
    @State private var when = 1
    @State private var customDate = Date()
    @State private var workoutShare = 0.3
    @State private var eatBack = 0.5
    @State private var buffer = 0.10
    @State private var proteinPerKg = 2.0
    @State private var updateProfile = true
    @State private var showFineTune = false
    @State private var loaded = false

    /// Weeks for the four quick choices; the last opens a date.
    private static let quickWeeks = [8, 12, 16]

    private var currentKg: Double? { number(current).flatMap { $0 > 20 ? $0 : nil } }
    private var goalKg: Double? { number(goal).flatMap { $0 > 20 ? $0 : nil } }

    private var target: Date {
        if when < Self.quickWeeks.count {
            return Calendar.current.date(byAdding: .day, value: Self.quickWeeks[when] * 7, to: Date()) ?? Date()
        }
        return customDate
    }

    private func number(_ text: String) -> Double? {
        Double(text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: "."))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            QuietHeaderBar {
                QuietTextButton(title: String(localized: "Cancel")) { dismiss() }
            } trailing: {
                EmptyView()
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text(String(localized: "Weight plan"))
                        .font(QuietType.label)
                        .tracking(QuietType.labelTracking)
                        .textCase(.uppercase)
                        .foregroundStyle(Quiet.mint)
                        .padding(.top, 12)
                    QuietSentence(text: plan.configured ? String(localized: "Adjust your goal.")
                                                        : String(localized: "Where are you headed?"),
                                  font: QuietType.sentenceLarge)
                        .padding(.top, 10)
                    HStack(spacing: 16) {
                        QuietField(label: String(localized: "Weight now"), text: $current, unit: "kg",
                                   keyboard: .decimalPad)
                        QuietField(label: String(localized: "Goal"), text: $goal, unit: "kg",
                                   keyboard: .decimalPad)
                    }
                    Text(String(localized: "By"))
                        .font(QuietType.caption)
                        .foregroundStyle(Quiet.textSecondary)
                        .padding(.top, 22)
                    QuietChoiceRow(options: [String(localized: "8 weeks"), String(localized: "12 weeks"),
                                             String(localized: "16 weeks"), String(localized: "A date")],
                                   selection: $when)
                    if when == Self.quickWeeks.count {
                        DatePicker("", selection: $customDate, in: Date()..., displayedComponents: .date)
                            .labelsHidden()
                            .tint(Quiet.mint)
                            .padding(.top, 6)
                    }
                    if let c = currentKg, let g = goalKg {
                        preview(QuietPlanPreview(currentKg: c, goalKg: g, target: target,
                                                 workoutShare: workoutShare, profile: profile))
                    }
                    fineTune
                }
                .padding(.bottom, 24)
            }
            .scrollDismissesKeyboard(.interactively)
            QuietPrimaryButton(title: String(localized: "Save plan"), enabled: currentKg != nil && goalKg != nil,
                               action: save)
                .padding(.bottom, 12)
        }
        .padding(.horizontal, Quiet.margin)
        .background(Quiet.ground.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .onAppear(perform: load)
    }

    private func preview(_ p: QuietPlanPreview) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            QuietRule()
            HStack(alignment: .lastTextBaseline, spacing: 8) {
                Text(QuietData.whole(p.allowance))
                    .font(QuietType.hero(72))
                    .tracking(QuietType.heroTracking(72))
                    .foregroundStyle(Quiet.textPrimary)
                Text(String(localized: "kcal a day"))
                    .font(QuietType.unit)
                    .foregroundStyle(Quiet.textSecondary)
            }
            .padding(.top, 16)
            QuietSentence(text: p.sentence, font: QuietType.aside,
                          tint: p.floorHit || p.kgPerWeek > 1 ? Quiet.sand : Quiet.textSecondary)
                .padding(.top, 10)
        }
        .padding(.top, Quiet.blockGap)
    }

    @ViewBuilder
    private var fineTune: some View {
        Button { withAnimation(.easeInOut(duration: 0.2)) { showFineTune.toggle() } } label: {
            QuietRow(title: String(localized: "Fine-tune")) {
                Text(showFineTune ? "\u{2212}" : "+")
                    .font(QuietType.body)
                    .foregroundStyle(Quiet.textSecondary)
            }
        }
        .buttonStyle(.plain)
        .padding(.top, Quiet.blockGap)
        if showFineTune {
            slider(String(localized: "Share from workouts"), $workoutShare, 0...0.8,
                   "\(Int((workoutShare * 100).rounded()))%")
            slider(String(localized: "Eat back extra workout"), $eatBack, 0...1, "\(Int((eatBack * 100).rounded()))%")
            slider(String(localized: "Under-logging buffer"), $buffer, 0...0.3, "+\(Int((buffer * 100).rounded()))%")
            slider(String(localized: "Protein"), $proteinPerKg, 1...2.6,
                   String(format: "%.1f g per kg", locale: AppLanguage.activeLocale, proteinPerKg))
            Toggle(isOn: $updateProfile) {
                Text(String(localized: "Use this as my profile weight"))
                    .font(QuietType.body)
                    .foregroundStyle(Quiet.textPrimary)
            }
            .tint(Quiet.mint)
            .frame(minHeight: Quiet.rowHeight)
            .padding(.top, 8)
            Text(plan.burnCorrectionDays > 0
                 ? String(localized: "Daily needs use your height, age, sex and steps, tuned by \(Int(abs(plan.burnCorrection).rounded())) kcal a day to match your weigh-ins.")
                 : String(localized: "Daily needs use your height, age, sex and steps. Weigh in now and then and they tune themselves to you."))
                .font(QuietType.caption)
                .foregroundStyle(Quiet.textSecondary)
                .padding(.top, 4)
        }
    }

    private func slider(_ title: String, _ value: Binding<Double>, _ range: ClosedRange<Double>,
                        _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(QuietType.body).foregroundStyle(Quiet.textPrimary)
                Spacer(minLength: 8)
                Text(text).font(QuietType.secondary).foregroundStyle(Quiet.textSecondary).monospacedDigit()
            }
            Slider(value: value, in: range).tint(Quiet.mint)
        }
        .padding(.top, 14)
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        if suggestedKg > 0 { current = QuietVoice.kilograms(suggestedKg).replacingOccurrences(of: " kg", with: "") }
        if plan.configured {
            goal = QuietVoice.kilograms(plan.goalKg).replacingOccurrences(of: " kg", with: "")
            when = Self.quickWeeks.count
            customDate = max(plan.targetDate, Date())
        } else {
            customDate = Calendar.current.date(byAdding: .day, value: 90, to: Date()) ?? Date()
        }
        workoutShare = plan.workoutShare
        eatBack = plan.workoutEatBack
        buffer = plan.logBuffer
        proteinPerKg = plan.proteinPerKg
    }

    private func save() {
        guard let c = currentKg, let g = goalKg else { return }
        plan.workoutShare = workoutShare
        plan.workoutEatBack = eatBack
        plan.logBuffer = buffer
        plan.proteinPerKg = proteinPerKg
        plan.savePlan(currentKg: c, goalKg: g, targetDate: target)
        if updateProfile { profile.weightKg = c }
        dismiss()
    }
}

struct QuietWeighInView: View {
    let suggestedKg: Double

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var profile: ProfileStore
    @ObservedObject private var plan = WeightPlanStore.shared

    @State private var kg = ""
    @State private var updateProfile = true

    private var value: Double? {
        Double(kg.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: "."))
            .flatMap { $0 > 20 ? $0 : nil }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            QuietHeaderBar {
                QuietTextButton(title: String(localized: "Cancel")) { dismiss() }
            } trailing: {
                EmptyView()
            }
            Text(String(localized: "Weigh-in"))
                .font(QuietType.label)
                .tracking(QuietType.labelTracking)
                .textCase(.uppercase)
                .foregroundStyle(Quiet.mint)
                .padding(.top, 12)
            QuietSentence(text: String(localized: "What does the scale say?"), font: QuietType.sentenceLarge)
                .padding(.top, 10)
            QuietField(label: String(localized: "Weight"), text: $kg, unit: "kg", keyboard: .decimalPad,
                       placeholder: String(format: "%.1f", locale: AppLanguage.activeLocale, suggestedKg))
            Text(String(localized: "Your estimate restarts from this weight. A scale that saves to Apple Health is picked up on its own."))
                .font(QuietType.caption)
                .foregroundStyle(Quiet.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 10)
            Toggle(isOn: $updateProfile) {
                Text(String(localized: "Use this as my profile weight"))
                    .font(QuietType.body)
                    .foregroundStyle(Quiet.textPrimary)
            }
            .tint(Quiet.mint)
            .frame(minHeight: Quiet.rowHeight)
            .padding(.top, 14)
            Spacer(minLength: 24)
            QuietPrimaryButton(title: String(localized: "Save"), enabled: value != nil) {
                guard let value else { return }
                plan.logWeight(value)
                if updateProfile { profile.weightKg = value }
                dismiss()
            }
            .padding(.bottom, 12)
        }
        .padding(.horizontal, Quiet.margin)
        .background(Quiet.ground.ignoresSafeArea())
        .preferredColorScheme(.dark)
    }
}
