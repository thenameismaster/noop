import Foundation
import Combine
import StrandAnalytics
import WhoopProtocol

/// A personal weight-loss plan: a goal weight and date, a per-day food log and weigh-ins.
///
/// Ported from the Zhoop fork of NOOP (github.com/hackyguru/zhoop, `CutPlanStore`, PolyForm
/// Noncommercial 1.0.0) and adapted for the Ledger shell. Two of the fork's behaviours were left out
/// on purpose: it seeded its author's own body measurements into the profile on first launch, and it
/// silently overwrote the profile weight with its running estimate. Here the plan starts unconfigured,
/// and the profile weight changes only when the wearer saves a plan or a weigh-in with that option on.
///
/// Everything lives in UserDefaults on this device, like `ProfileStore`. Nothing leaves the device.
@MainActor
final class WeightPlanStore: ObservableObject {
    static let shared = WeightPlanStore()

    struct FoodEntry: Codable, Identifiable, Equatable {
        var id = UUID()
        var name: String
        var kcal: Int
        var at: Date
        /// Grams of protein; nil when not entered.
        var protein: Double?
        /// Grams of carbohydrate and fat; nil when not known.
        var carbs: Double? = nil
        var fat: Double? = nil
        /// What the meal was made of, when it came from an AI estimate.
        var items: [FoodAIItem]? = nil
        /// How it was logged: "photo", "search", "barcode", "manual" or "repeat".
        var source: String? = nil
    }

    struct WeighIn: Codable, Identifiable, Equatable {
        var id = UUID()
        var kg: Double
        var at: Date
    }

    /// False until the wearer saves a plan. Every plan surface shows a set-up prompt until then.
    @Published var configured: Bool { didSet { d.set(configured, forKey: K.configured) } }
    @Published var startKg: Double { didSet { d.set(startKg, forKey: K.startKg) } }
    /// Local day key the plan (and `startKg`) started on; the estimated weight counts from here.
    @Published var startDay: String { didSet { d.set(startDay, forKey: K.startDay) } }
    @Published var goalKg: Double { didSet { d.set(goalKg, forKey: K.goalKg) } }
    /// The date the goal weight should be reached. The daily deficit is derived from it and the
    /// current weight, so the allowance re-plans itself every day.
    @Published var targetDate: Date { didSet { d.set(targetDate, forKey: K.targetDate) } }
    /// Share of the daily deficit planned as workout burn; the rest comes off the food allowance.
    @Published var workoutShare: Double { didSet { d.set(workoutShare, forKey: K.workoutShare) } }
    /// Share of workout calories BEYOND the day's workout target added back to the allowance.
    /// Heart-rate estimates run high, so only half is eaten back by default.
    @Published var workoutEatBack: Double { didSet { d.set(workoutEatBack, forKey: K.eatBack) } }
    /// Under-logging allowance: every logged kcal counts this much extra (0.10 = +10%) in the budget,
    /// the fat math and the estimated weight. Entries themselves are stored as typed.
    @Published var logBuffer: Double { didSet { d.set(logBuffer, forKey: K.logBuffer) } }
    /// Daily protein target in grams per kg of GOAL weight (2.0 = 150 g at 75 kg).
    @Published var proteinPerKg: Double { didSet { d.set(proteinPerKg, forKey: K.proteinPerKg) } }
    /// Food log keyed by local day key (`yyyy-MM-dd`).
    @Published private(set) var food: [String: [FoodEntry]] { didSet { save(food, K.food) } }
    @Published private(set) var weighIns: [WeighIn] { didSet { save(weighIns, K.weighIns) } }
    /// Strap-measured workout (active) kcal per local day. Past days are computed once from the full
    /// day's heart rate; today is refreshed as the day goes on.
    @Published private(set) var activeByDay: [String: Double] { didSet { save(activeByDay, K.active) } }
    /// Steps per local day, by the app's shared precedence (strap, then Apple Health, then the strap's
    /// estimate). Refreshed whenever a weight-plan surface loads.
    @Published private(set) var stepsByDay: [String: Double] { didSet { save(stepsByDay, K.steps) } }
    /// Minutes of exercise-level heart rate per local day. Steps taken in those minutes are already
    /// paid for by the workout energy, so they are taken off the day's step count.
    @Published private(set) var exerciseMinByDay: [String: Double] { didSet { save(exerciseMinByDay, K.exercise) } }
    /// Learned from the scale: kcal a day the formulas over-estimate this wearer's burn by (negative
    /// when they under-estimate). Taken off every day's maintenance. 0 until there is enough history.
    @Published private(set) var burnCorrection: Double { didSet { d.set(burnCorrection, forKey: K.correction) } }
    /// Logged days the correction was learned from, 0 when it is not in use.
    @Published private(set) var burnCorrectionDays: Int { didSet { d.set(burnCorrectionDays, forKey: K.correctionDays) } }
    /// Packaged foods already looked up by barcode, so a second scan needs no request.
    @Published private(set) var products: [String: FoodProduct] { didSet { save(products, K.products) } }

    private let d = UserDefaults.standard
    private enum K {
        static let configured = "noop.weightPlan.configured", startKg = "noop.weightPlan.startKg"
        static let goalKg = "noop.weightPlan.goalKg", startDay = "noop.weightPlan.startDay"
        static let logBuffer = "noop.weightPlan.logBuffer", proteinPerKg = "noop.weightPlan.proteinPerKg"
        static let targetDate = "noop.weightPlan.targetDate", workoutShare = "noop.weightPlan.workoutShare"
        static let eatBack = "noop.weightPlan.workoutEatBack", food = "noop.weightPlan.food"
        static let weighIns = "noop.weightPlan.weighIns", active = "noop.weightPlan.activeByDay"
        static let products = "noop.weightPlan.products"
        static let steps = "noop.weightPlan.stepsByDay", exercise = "noop.weightPlan.exerciseMinByDay"
        static let correction = "noop.weightPlan.burnCorrection", correctionDays = "noop.weightPlan.burnCorrectionDays"
    }

    private init() {
        configured = d.bool(forKey: K.configured)
        startKg = d.object(forKey: K.startKg) as? Double ?? 0
        goalKg = d.object(forKey: K.goalKg) as? Double ?? 0
        targetDate = d.object(forKey: K.targetDate) as? Date
            ?? Calendar.current.date(byAdding: .day, value: 90, to: Date()) ?? Date()
        workoutShare = d.object(forKey: K.workoutShare) as? Double ?? 0.3
        workoutEatBack = d.object(forKey: K.eatBack) as? Double ?? 0.5
        logBuffer = d.object(forKey: K.logBuffer) as? Double ?? 0.10
        proteinPerKg = d.object(forKey: K.proteinPerKg) as? Double ?? 2.0
        food = Self.load(d, K.food) ?? [:]
        weighIns = Self.load(d, K.weighIns) ?? []
        activeByDay = Self.load(d, K.active) ?? [:]
        products = Self.load(d, K.products) ?? [:]
        stepsByDay = Self.load(d, K.steps) ?? [:]
        exerciseMinByDay = Self.load(d, K.exercise) ?? [:]
        burnCorrection = d.object(forKey: K.correction) as? Double ?? 0
        burnCorrectionDays = d.integer(forKey: K.correctionDays)
        startDay = d.string(forKey: K.startDay) ?? Repository.localDayKey(Date())
    }

    /// Saves a plan from the set-up sheet. Restarts the estimate from `currentKg` today.
    func savePlan(currentKg: Double, goalKg: Double, targetDate: Date) {
        startKg = currentKg
        startDay = Repository.localDayKey(Date())
        self.goalKg = goalKg
        self.targetDate = targetDate
        configured = true
    }

    func setActive(_ kcal: Double, day: String) {
        if activeByDay[day] != kcal { activeByDay[day] = kcal }
    }

    /// Merges freshly read step counts, publishing only when something changed.
    func mergeSteps(_ steps: [String: Double]) {
        var next = stepsByDay
        for (day, value) in steps where value >= 0 { next[day] = value }
        if next != stepsByDay { stepsByDay = next }
    }

    func setExerciseMinutes(_ minutes: Double, day: String) {
        if exerciseMinByDay[day] != minutes { exerciseMinByDay[day] = minutes }
    }

    /// Days that have at least one food entry, i.e. days a deficit can honestly be computed for.
    var loggedDays: [String] { food.keys.filter { !(food[$0]?.isEmpty ?? true) }.sorted() }

    // MARK: Food

    func entries(day: String) -> [FoodEntry] { (food[day] ?? []).sorted { $0.at < $1.at } }
    /// Calories as typed.
    func logged(day: String) -> Int { (food[day] ?? []).reduce(0) { $0 + $1.kcal } }
    /// Calories as counted everywhere: logged plus the under-logging buffer.
    func eaten(day: String) -> Double { Double(logged(day: day)) * (1 + logBuffer) }

    func addFood(name: String, kcal: Int, protein: Double? = nil, carbs: Double? = nil, fat: Double? = nil,
                 day: String, items: [FoodAIItem]? = nil, source: String? = nil) {
        guard kcal > 0 else { return }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        // A meal added to an earlier day is stamped inside that day, not at the moment of typing.
        let at = day == Repository.localDayKey(Date()) ? Date() : PlanDayNoon.date(day)
        food[day, default: []].append(FoodEntry(name: trimmed.isEmpty ? String(localized: "Food") : trimmed,
                                                kcal: kcal, at: at,
                                                protein: protein.flatMap { $0 > 0 ? $0 : nil },
                                                carbs: carbs.flatMap { $0 > 0 ? $0 : nil },
                                                fat: fat.flatMap { $0 > 0 ? $0 : nil },
                                                items: items, source: source))
    }

    /// Replaces a logged entry's name and figures, keeping when and how it was logged.
    func updateFood(_ id: UUID, day: String, name: String, kcal: Int, protein: Double?, carbs: Double?,
                    fat: Double?) {
        guard kcal > 0, let index = food[day]?.firstIndex(where: { $0.id == id }) else { return }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        var entry = food[day]![index]
        if !trimmed.isEmpty { entry.name = trimmed }
        entry.kcal = kcal
        entry.protein = protein.flatMap { $0 > 0 ? $0 : nil }
        entry.carbs = carbs.flatMap { $0 > 0 ? $0 : nil }
        entry.fat = fat.flatMap { $0 > 0 ? $0 : nil }
        // The item breakdown described the old figures; it would now disagree with them.
        if entry.kcal != food[day]![index].kcal { entry.items = nil }
        food[day]![index] = entry
    }

    /// Logs an earlier meal again, as it was. No request is made.
    func repeatFood(_ entry: FoodEntry, day: String) {
        addFood(name: entry.name, kcal: entry.kcal, protein: entry.protein, carbs: entry.carbs, fat: entry.fat,
                day: day, items: entry.items, source: "repeat")
    }

    /// Every meal ever logged, collapsed to one per name and calorie count, with how often it was
    /// logged. Most frequent first, then most recent.
    private func rankedFoods() -> [(count: Int, latest: FoodEntry)] {
        var groups: [String: (count: Int, latest: FoodEntry)] = [:]
        for entry in food.values.flatMap({ $0 }) {
            let key = "\(entry.name.lowercased())|\(entry.kcal)"
            if let existing = groups[key] {
                groups[key] = (existing.count + 1, entry.at > existing.latest.at ? entry : existing.latest)
            } else {
                groups[key] = (1, entry)
            }
        }
        return groups.values.sorted {
            $0.count != $1.count ? $0.count > $1.count : $0.latest.at > $1.latest.at
        }
    }

    /// The meals logged most often, so a repeat is one tap and no request.
    func frequentFoods(limit: Int = 6) -> [FoodEntry] {
        rankedFoods().prefix(limit).map(\.latest)
    }

    /// Earlier meals whose name contains `query`, most frequent first. Searched before any request.
    func matchingFoods(_ query: String, limit: Int = 8) -> [FoodEntry] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return [] }
        return rankedFoods()
            .filter { $0.latest.name.range(of: needle, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
            .prefix(limit).map(\.latest)
    }

    /// Remembers a scanned product.
    func cacheProduct(_ product: FoodProduct) {
        products[product.barcode] = product
    }

    /// Whole days since food was last logged, counted from `today`. `nil` when nothing was ever logged.
    func daysSinceFoodLog(today: String) -> Int? {
        guard let last = loggedDays.last(where: { $0 <= today }) else { return nil }
        return Self.dayDistance(from: last, to: today)
    }

    /// Consecutive logged days before `today` on which protein was under 80% of the target.
    func proteinShortDays(before today: String) -> Int {
        guard proteinTarget > 0 else { return 0 }
        var run = 0
        for day in loggedDays.reversed() where day < today {
            if protein(day: day) < proteinTarget * 0.8 { run += 1 } else { break }
        }
        return run
    }

    private static func dayDistance(from: String, to: String) -> Int? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyy-MM-dd"
        guard let a = formatter.date(from: from), let b = formatter.date(from: to) else { return nil }
        return Int((b.timeIntervalSince(a) / 86_400).rounded())
    }

    /// Protein logged for the day, grams (as typed; the calorie buffer does not apply).
    func protein(day: String) -> Double { (food[day] ?? []).reduce(0) { $0 + ($1.protein ?? 0) } }
    func carbs(day: String) -> Double { (food[day] ?? []).reduce(0) { $0 + ($1.carbs ?? 0) } }
    func fat(day: String) -> Double { (food[day] ?? []).reduce(0) { $0 + ($1.fat ?? 0) } }

    /// Daily protein target, grams.
    var proteinTarget: Double { goalKg * proteinPerKg }

    func removeFood(_ id: UUID, day: String) {
        food[day]?.removeAll { $0.id == id }
        if food[day]?.isEmpty == true { food[day] = nil }
    }

    /// Distinct recent foods (newest first) for one-tap re-adding.
    func recentFoods(limit: Int = 6) -> [FoodEntry] {
        var seen = Set<String>()
        return food.values.flatMap { $0 }.sorted { $0.at > $1.at }.filter {
            seen.insert("\($0.name.lowercased())|\($0.kcal)|\($0.protein ?? 0)").inserted
        }.prefix(limit).map { $0 }
    }

    // MARK: Weight

    func logWeight(_ kg: Double) {
        guard kg > 0 else { return }
        weighIns.append(WeighIn(kg: kg, at: Date()))
    }

    var latestWeighIn: WeighIn? { weighIns.max(by: { $0.at < $1.at }) }

    /// Adopts a weight from Apple Health as a weigh-in, when it is newer than every weigh-in already
    /// logged. A scale that writes to Health then keeps the estimate honest with no typing.
    func adoptHealthWeight(kg: Double, dayKey: String) {
        guard configured, kg > 0, dayKey >= startDay else { return }
        if let last = latestWeighIn, Repository.localDayKey(last.at) >= dayKey { return }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        guard let noon = formatter.date(from: "\(dayKey) 12:00") else { return }
        weighIns.append(WeighIn(kg: kg, at: noon))
    }

    // MARK: Math (Mifflin–St Jeor)

    struct Budget: Equatable {
        let bmr: Double
        let maintenance: Double      // planned everyday burn, before workouts
        let requiredDeficit: Double  // kcal/day needed to reach the goal weight by the target date
        let floorHit: Bool           // food would go below the safe floor; the rest moved to workouts
        let foodCut: Double          // part of the deficit taken off food
        let workoutTarget: Double    // part of the deficit to burn in workouts
        let workoutDone: Double      // strap-measured active kcal so far today
        let workoutBonus: Double     // eaten back from workouts beyond the target
        let allowance: Double
        let eaten: Double
        var remaining: Double { allowance - eaten }
        var kgPerWeek: Double { requiredDeficit * 7 / WeightPlanStore.kcalPerKgFat }
    }

    static func bmr(weightKg: Double, heightCm: Double, age: Int, male: Bool) -> Double {
        10 * weightKg + 6.25 * heightCm - 5 * Double(age) + (male ? 5 : -161)
    }

    // MARK: Everyday burn (steps)
    //
    // Maintenance is resting burn times a small base factor (digestion, standing, fidgeting) plus the
    // net cost of the steps actually walked. At about 4,500 steps this equals the classic sedentary
    // 1.2 multiplier, which remains the fallback for a day with no step count from any source.
    //
    // Deliberately conservative: for a weight-loss plan, over-crediting burn is the costly mistake.

    /// Resting-burn multiplier for a day with no step count.
    nonisolated static let sedentaryFactor = 1.2
    /// Resting-burn multiplier under a counted day's steps.
    nonisolated static let stepBaseFactor = 1.1
    /// Net cost of walking, kcal per kg per km (above resting).
    nonisolated static let walkKcalPerKgKm = 0.5
    /// Stride length as a share of height.
    nonisolated static let strideHeightRatio = 0.414
    /// Steps assumed per minute of exercise-level heart rate. Those steps are removed from the day's
    /// count because the workout energy already covers them. Assumed for every exercise minute, even
    /// on a bike or under a bar, so the error is toward crediting less.
    nonisolated static let exerciseStepsPerMin = 140.0

    nonisolated static func stepKcal(steps: Double, weightKg: Double, heightCm: Double) -> Double {
        let km = max(0, steps) * heightCm * strideHeightRatio / 100 / 1000
        return km * weightKg * walkKcalPerKgKm
    }

    /// A day's steps with the ones taken during exercise-level heart rate removed.
    nonisolated static func netSteps(steps: Double, exerciseMin: Double) -> Double {
        max(0, steps - max(0, exerciseMin) * exerciseStepsPerMin)
    }

    /// A day's burn before workouts. `netSteps == nil` means no step count: the sedentary fallback.
    nonisolated static func maintenance(bmr: Double, netSteps: Double?, weightKg: Double,
                                        heightCm: Double) -> Double {
        guard let netSteps else { return bmr * sedentaryFactor }
        return bmr * stepBaseFactor + stepKcal(steps: netSteps, weightKg: weightKg, heightCm: heightCm)
    }

    /// Minutes of heart rate at or above the day-energy exercise gate (half of heart-rate reserve),
    /// the same gate the workout energy uses. A gap credits at most a minute.
    nonisolated static func exerciseMinutes(_ hr: [HRSample], restingHR: Double?, hrmax: Double?) -> Double {
        let resting = restingHR ?? 60
        let top = (hrmax ?? 0) > resting ? (hrmax ?? 220) : 220
        let gate = resting + 0.5 * (top - resting)
        let ordered = hr.sorted { $0.ts < $1.ts }
        var seconds = 0.0
        for (sample, next) in zip(ordered, ordered.dropFirst()) where Double(sample.bpm) >= gate {
            seconds += min(Double(max(0, next.ts - sample.ts)), 60)
        }
        return seconds / 60
    }

    /// A day's net steps, or `nil` when no source counted any.
    func netSteps(day: String) -> Double? {
        stepsByDay[day].map { Self.netSteps(steps: $0, exerciseMin: exerciseMinByDay[day] ?? 0) }
    }

    /// The steps a day is PLANNED around: the mean net steps of the counted days among the seven
    /// before `day`. `nil` under three counted days. The allowance uses this rather than today's live
    /// count, so the number to eat does not start low each morning and climb as the day is walked.
    func plannedNetSteps(beforeDay day: String) -> Double? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        guard let noon = formatter.date(from: "\(day) 12:00") else { return nil }
        let counted = (1...7).compactMap { back -> Double? in
            Calendar.current.date(byAdding: .day, value: -back, to: noon)
                .flatMap { netSteps(day: Repository.localDayKey($0)) }
        }
        guard counted.count >= 3 else { return nil }
        return counted.reduce(0, +) / Double(counted.count)
    }

    /// A finished day's burn before workouts, from the steps counted that day.
    func maintenance(day: String, bmr: Double, weightKg: Double, heightCm: Double) -> Double {
        Self.maintenance(bmr: bmr, netSteps: netSteps(day: day), weightKg: weightKg, heightCm: heightCm)
            - burnCorrection
    }

    // MARK: Learning from the scale
    //
    // The formulas above are population averages, good to perhaps 10–15% for any one person, and food
    // logs run low. The scale settles both: if the trend weight fell more slowly than the logged
    // deficits predicted, the wearer burns less (or eats more) than the plan thinks, by an amount the
    // gap fixes. One correction absorbs both errors, which is what matters for what to eat.

    /// The smoothed weight at each weigh-in: an exponential moving average that moves 10% of the way
    /// to each new reading per day elapsed, so a day of water weight barely shifts it.
    nonisolated static func trend(_ readings: [(at: Date, kg: Double)]) -> [(at: Date, kg: Double)] {
        let ordered = readings.sorted { $0.at < $1.at }
        guard let first = ordered.first else { return [] }
        var value = first.kg, last = first.at
        return ordered.map { reading in
            let days = max(0, reading.at.timeIntervalSince(last) / 86_400)
            value += (1 - pow(0.9, max(days, 1))) * (reading.kg - value)
            last = reading.at
            return (reading.at, value)
        }
    }

    /// Minimum span between the two trend readings compared.
    nonisolated static let calibrationMinDays = 14
    /// Share of that span that must have food logged.
    nonisolated static let calibrationMinCoverage = 0.7
    /// The largest correction ever applied, either way.
    nonisolated static let calibrationLimit = 600.0

    /// The burn correction from one comparison. `predictedKcal` is the summed burn minus food over
    /// the `loggedDays` days with food logged; `trendLossKg` is how much the trend weight actually fell
    /// over `spanDays`. Unlogged days are assumed to look like logged ones. Shrunk toward zero while the
    /// span is short, since three weeks of scale noise can still look like a few hundred kcal a day.
    nonisolated static func burnCorrection(spanDays: Int, loggedDays: Int, predictedKcal: Double,
                                           trendLossKg: Double) -> Double? {
        guard spanDays >= calibrationMinDays, loggedDays > 0,
              Double(loggedDays) >= calibrationMinCoverage * Double(spanDays) else { return nil }
        let predictedPerDay = predictedKcal / Double(loggedDays)
        let actualPerDay = trendLossKg * kcalPerKgFat / Double(spanDays)
        let shrink = Double(spanDays) / Double(spanDays + 21)
        return min(max((predictedPerDay - actualPerDay) * shrink, -calibrationLimit), calibrationLimit)
    }

    /// Re-learns `burnCorrection` from the last six weeks of the plan's weigh-ins (the plan's start
    /// weight counts as the first). Leaves it at 0 when there is not yet enough to go on.
    func recalibrate(heightCm: Double, age: Int, male: Bool, now: Date = Date()) {
        var correction = 0.0, days = 0
        defer {
            if burnCorrection != correction { burnCorrection = correction }
            if burnCorrectionDays != days { burnCorrectionDays = days }
        }
        guard configured else { return }
        var readings: [(at: Date, kg: Double)] = [(PlanDayNoon.date(startDay), startKg)]
        readings += weighIns.filter { Repository.localDayKey($0.at) >= startDay }.map { ($0.at, $0.kg) }
        let trend = Self.trend(readings)
        guard let end = trend.last,
              let windowStart = Calendar.current.date(byAdding: .day, value: -42, to: end.at),
              let begin = trend.first(where: { $0.at >= windowStart }) else { return }
        let from = Repository.localDayKey(begin.at), to = Repository.localDayKey(end.at)
        let span = Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: begin.at),
                                                   to: Calendar.current.startOfDay(for: end.at)).day ?? 0
        let logged = loggedDays.filter { $0 >= from && $0 < to }
        let bmr = Self.bmr(weightKg: begin.kg, heightCm: heightCm, age: age, male: male)
        let predicted = logged.reduce(0.0) { sum, day in
            let raw = Self.maintenance(bmr: bmr, netSteps: netSteps(day: day), weightKg: begin.kg, heightCm: heightCm)
            return sum + dayBurn(maintenance: raw, activeKcal: activeByDay[day] ?? 0) - eaten(day: day)
        }
        guard let learned = Self.burnCorrection(spanDays: span, loggedDays: logged.count, predictedKcal: predicted,
                                                trendLossKg: begin.kg - end.kg) else { return }
        correction = learned
        days = logged.count
    }

    /// The trend weight at each of the plan's weigh-ins, the start weight first.
    var trendWeighIns: [(at: Date, kg: Double)] {
        guard configured else { return [] }
        var readings: [(at: Date, kg: Double)] = [(PlanDayNoon.date(startDay), startKg)]
        readings += weighIns.filter { Repository.localDayKey($0.at) >= startDay }.map { ($0.at, $0.kg) }
        return Self.trend(readings)
    }

    func budget(weightKg: Double, heightCm: Double, age: Int, male: Bool,
                activeKcal: Double, eaten: Double, plannedNetSteps: Double?) -> Budget {
        let bmr = Self.bmr(weightKg: weightKg, heightCm: heightCm, age: age, male: male)
        let maintenance = Self.maintenance(bmr: bmr, netSteps: plannedNetSteps, weightKg: weightKg,
                                           heightCm: heightCm) - burnCorrection
        let deficit = Self.requiredDeficit(weightKg: weightKg, goalKg: goalKg, by: targetDate)
        let share = min(max(workoutShare, 0), 1)
        // Never plan food below a safe floor; whatever the floor blocks moves onto the workout target.
        let floor: Double = male ? 1500 : 1200
        let wantedCut = deficit * (1 - share)
        let foodCut = max(0, min(wantedCut, maintenance - floor))
        let workoutTarget = deficit - foodCut
        let active = max(0, activeKcal)
        let bonus = max(0, active - workoutTarget) * workoutEatBack
        return Budget(bmr: bmr, maintenance: maintenance, requiredDeficit: deficit,
                      floorHit: wantedCut > foodCut + 0.5, foodCut: foodCut,
                      workoutTarget: workoutTarget, workoutDone: active, workoutBonus: bonus,
                      allowance: maintenance - foodCut + bonus, eaten: eaten)
    }

    /// Estimated weight at the START of `today`, for someone without a scale. Anchored on the latest
    /// weigh-in if there is one (from that day on), else `startKg` from `startDay`. Walks each logged
    /// day in order, recomputing maintenance at the weight reached so far. Days with no food logged
    /// are skipped (no deficit assumed). Returns the kg and the days counted.
    func estimatedKg(beforeDay today: String, heightCm: Double, age: Int, male: Bool) -> (kg: Double, days: Int) {
        var kg = startKg, from = startDay
        if let last = latestWeighIn {
            let day = Repository.localDayKey(last.at)
            if day >= startDay { kg = last.kg; from = day }
        }
        var n = 0
        for k in loggedDays where k >= from && k < today {
            let maintenance = maintenance(day: k, bmr: Self.bmr(weightKg: kg, heightCm: heightCm, age: age,
                                                                 male: male),
                                          weightKg: kg, heightCm: heightCm)
            kg -= (dayBurn(maintenance: maintenance, activeKcal: activeByDay[k] ?? 0) - eaten(day: k))
                / Self.kcalPerKgFat
            n += 1
        }
        return (kg, n)
    }

    /// Daily deficit to go from `weightKg` to `goalKg` by `date` (0 once the goal is reached).
    static func requiredDeficit(weightKg: Double, goalKg: Double, by date: Date, now: Date = Date()) -> Double {
        let cal = Calendar.current
        let days = max(1, cal.dateComponents([.day], from: cal.startOfDay(for: now),
                                             to: cal.startOfDay(for: date)).day ?? 1)
        return max(0, weightKg - goalKg) * kcalPerKgFat / Double(days)
    }

    /// Predicted date the goal is reached if the average daily deficit continues. nil when not losing.
    func projectedGoalDate(currentKg: Double, avgDailyDeficit: Double, from now: Date = Date()) -> Date? {
        let toLose = currentKg - goalKg
        guard toLose > 0, avgDailyDeficit > 0 else { return nil }
        let days = toLose * Self.kcalPerKgFat / avgDailyDeficit
        return Calendar.current.date(byAdding: .day, value: Int(days.rounded(.up)), to: now)
    }

    /// Energy in one kilogram of body fat (the common ~7,700 kcal rule of thumb).
    static let kcalPerKgFat: Double = 7700

    /// Full-day burn estimate: everyday maintenance plus ALL strap-measured workout energy.
    func dayBurn(maintenance: Double, activeKcal: Double) -> Double { maintenance + max(0, activeKcal) }

    /// Burn up to `now`: the elapsed share of the day's base burn, the steps walked so far, and the
    /// workout energy the strap has measured so far. `netSteps == nil` means no step count, and the
    /// sedentary multiplier is prorated instead.
    nonisolated static func burnedSoFar(bmr: Double, netSteps: Double?, weightKg: Double, heightCm: Double,
                                        activeKcal: Double, correction: Double = 0, now: Date,
                                        calendar: Calendar = .current) -> Double {
        let start = calendar.startOfDay(for: now)
        let end = calendar.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(86_400)
        let length = end.timeIntervalSince(start)
        let fraction = length > 0 ? min(max(now.timeIntervalSince(start) / length, 0), 1) : 1
        let base = (bmr * (netSteps == nil ? sedentaryFactor : stepBaseFactor) - correction) * fraction
        let walked = netSteps.map { stepKcal(steps: $0, weightKg: weightKg, heightCm: heightCm) } ?? 0
        return base + walked + max(0, activeKcal)
    }

    // MARK: Persistence

    private func save<T: Encodable>(_ value: T, _ key: String) {
        if let data = try? JSONEncoder().encode(value) { d.set(data, forKey: key) }
    }

    private static func load<T: Decodable>(_ d: UserDefaults, _ key: String) -> T? {
        d.data(forKey: key).flatMap { try? JSONDecoder().decode(T.self, from: $0) }
    }
}

/// Local noon of a `yyyy-MM-dd` day key, safely inside that day.
enum PlanDayNoon {
    static func date(_ dayKey: String) -> Date {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter.date(from: "\(dayKey) 12:00") ?? Date()
    }
}

/// Today's energy and the plan figures every weight-plan surface shows, resolved in ONE place so the
/// Today section, the Body section and the Fuel screen can never disagree about the same number.
@MainActor
struct WeightPlanSnapshot {
    let dayKey: String
    let budget: WeightPlanStore.Budget
    /// Burned up to now: the elapsed share of base burn, the steps so far and the workouts so far.
    let burnedSoFar: Double
    /// The whole day's burn estimate: maintenance plus the workouts measured today. Deficits and the
    /// weight estimate use this, since the day's food is compared against the day's burn. While the
    /// day is in progress its maintenance is the planned figure, or the walked one once that is higher.
    let dayBurn: Double
    /// The weight and height the figures above were worked out at.
    let weightKg: Double
    let heightCm: Double

    /// A finished day's burn: that day's counted steps and measured workouts, at today's weight.
    func pastDayBurn(plan: WeightPlanStore, day: String) -> Double {
        plan.dayBurn(maintenance: plan.maintenance(day: day, bmr: budget.bmr, weightKg: weightKg,
                                                   heightCm: heightCm),
                     activeKcal: plan.activeByDay[day] ?? 0)
    }
    /// Estimated weight right now: the start-of-day estimate minus today's deficit so far.
    let estimateKg: Double
    let estimateDays: Int
    /// False on a day with no food logged. Nothing logged is never read as nothing eaten: the
    /// screens show the day's allowance instead of a remaining figure, and the day adds no deficit.
    let loggedToday: Bool

    static func make(plan: WeightPlanStore, profile: ProfileStore, activeKcal: Double,
                     now: Date = Date()) -> WeightPlanSnapshot {
        let day = Repository.localDayKey(now)
        let male = profile.sex != "female"
        let base = plan.estimatedKg(beforeDay: day, heightCm: profile.heightCm, age: profile.age, male: male)
        let planned = plan.plannedNetSteps(beforeDay: day)
        let budget = plan.budget(weightKg: base.kg, heightCm: profile.heightCm, age: profile.age, male: male,
                                 activeKcal: activeKcal, eaten: plan.eaten(day: day),
                                 plannedNetSteps: planned)
        // With a step history, a morning before the first count is zero steps, not "no step source".
        let todayNet = plan.netSteps(day: day) ?? (planned != nil ? 0 : nil)
        let walked = WeightPlanStore.maintenance(bmr: budget.bmr, netSteps: todayNet, weightKg: base.kg,
                                                 heightCm: profile.heightCm) - plan.burnCorrection
        let burned = plan.dayBurn(maintenance: max(budget.maintenance, walked), activeKcal: activeKcal)
        let todayLogged = !plan.entries(day: day).isEmpty
        let todayLoss = todayLogged ? (burned - plan.eaten(day: day)) / WeightPlanStore.kcalPerKgFat : 0
        let soFar = WeightPlanStore.burnedSoFar(bmr: budget.bmr, netSteps: todayNet, weightKg: base.kg,
                                                heightCm: profile.heightCm, activeKcal: activeKcal,
                                                correction: plan.burnCorrection, now: now)
        return WeightPlanSnapshot(dayKey: day, budget: budget, burnedSoFar: soFar, dayBurn: burned,
                                  weightKg: base.kg, heightCm: profile.heightCm,
                                  estimateKg: base.kg - todayLoss,
                                  estimateDays: base.days + (todayLogged ? 1 : 0),
                                  loggedToday: todayLogged)
    }

    /// Reads the step counts and exercise minutes the everyday burn is worked out from into the
    /// plan store: steps for the last 120 days in one query, exercise minutes for today (from the
    /// heart rate already in hand), yesterday (a late sync can still add to it), and once each for
    /// the other days of the planning week and every logged day since the plan started.
    static func refreshMovement(plan: WeightPlanStore, repo: Repository, profile: ProfileStore,
                                todayHR: [HRSample], now: Date = Date()) async {
        let cal = Calendar.current
        let today = cal.startOfDay(for: now)
        let todayKey = Repository.localDayKey(now)
        guard let earliest = cal.date(byAdding: .day, value: -120, to: today) else { return }
        let points = await repo.resolvedSteps(from: Repository.localDayKey(earliest), to: todayKey).points
        plan.mergeSteps(Dictionary(points.map { ($0.day, $0.value) }, uniquingKeysWith: { _, last in last }))
        defer { plan.recalibrate(heightCm: profile.heightCm, age: profile.age, male: profile.sex != "female") }

        let hrmax = Double(profile.hrMax)
        plan.setExerciseMinutes(WeightPlanStore.exerciseMinutes(
            todayHR, restingHR: repo.today?.restingHr.map(Double.init), hrmax: hrmax), day: todayKey)
        for offset in 1..<120 {
            guard let start = cal.date(byAdding: .day, value: -offset, to: today),
                  let end = cal.date(byAdding: .day, value: 1, to: start) else { continue }
            let key = Repository.localDayKey(start)
            let inPlan = plan.configured && key >= plan.startDay && !plan.entries(day: key).isEmpty
            if offset > 7 && !(plan.configured && key >= plan.startDay) { break }
            guard plan.stepsByDay[key] != nil, offset <= 7 || inPlan,
                  offset == 1 || plan.exerciseMinByDay[key] == nil else { continue }
            let hr = await repo.hrSamples(from: Int(start.timeIntervalSince1970),
                                          to: Int(end.timeIntervalSince1970) - 1, limit: 200_000)
            let resting = repo.days.last(where: { $0.day == key })?.restingHr.map(Double.init)
            plan.setExerciseMinutes(WeightPlanStore.exerciseMinutes(hr, restingHR: resting, hrmax: hrmax),
                                    day: key)
        }
    }

    /// Strap-measured workout kcal so far today, from the day's heart rate. 0 with no samples.
    /// Also refreshes the plan store's steps and exercise minutes, so every surface that loads
    /// today's energy works from the same movement.
    static func activeKcalToday(repo: Repository, profile: ProfileStore, weightKg: Double) async -> Double {
        let start = Calendar.current.startOfDay(for: Date())
        let hr = await repo.hrSamples(from: Int(start.timeIntervalSince1970),
                                      to: Int(Date().timeIntervalSince1970), limit: 200_000)
        await refreshMovement(plan: .shared, repo: repo, profile: profile, todayHR: hr)
        guard !hr.isEmpty else { return 0 }
        let up = UserProfile(weightKg: weightKg, heightCm: profile.heightCm,
                             age: Double(profile.age), sex: profile.sex)
        return Calories.estimateDayEnergy(hr, profile: up, hrmax: Double(profile.hrMax),
                                          restingHR: repo.today?.restingHr.map(Double.init)).activeKcal
    }

    /// Fills workout kcal for past logged days since the plan started (up to 120 days back) that have
    /// no stored value, once each, so the fat totals and the estimate count them.
    static func backfillActive(plan: WeightPlanStore, repo: Repository, profile: ProfileStore,
                               weightKg: Double) async {
        let cal = Calendar.current
        let up = UserProfile(weightKg: weightKg, heightCm: profile.heightCm,
                             age: Double(profile.age), sex: profile.sex)
        for offset in 1..<120 {
            guard let start = cal.date(byAdding: .day, value: -offset, to: cal.startOfDay(for: Date())),
                  let end = cal.date(byAdding: .day, value: 1, to: start) else { continue }
            let key = Repository.localDayKey(start)
            if key < plan.startDay { break }
            guard plan.activeByDay[key] == nil, !plan.entries(day: key).isEmpty else { continue }
            let hr = await repo.hrSamples(from: Int(start.timeIntervalSince1970),
                                          to: Int(end.timeIntervalSince1970) - 1, limit: 200_000)
            let resting = repo.days.last(where: { $0.day == key })?.restingHr.map(Double.init)
            let e = Calories.estimateDayEnergy(hr, profile: up, hrmax: Double(profile.hrMax), restingHR: resting)
            plan.setActive(e.activeKcal, day: key)
        }
    }
}

extension WeightPlanSnapshot {
    /// The pace the goal date is predicted from: the average burn minus food over the last seven
    /// COMPLETE logged days (today is still in progress). Under two such days the plan's own
    /// required deficit stands in, and `fromPlan` says so.
    func pace(plan: WeightPlanStore) -> (kcal: Double, days: Int, fromPlan: Bool) {
        let recent = plan.loggedDays.filter { $0 < dayKey && $0 >= plan.startDay }.suffix(7)
        guard recent.count >= 2 else { return (budget.requiredDeficit, 0, true) }
        let total = recent.reduce(0.0) { sum, day in
            sum + pastDayBurn(plan: plan, day: day) - plan.eaten(day: day)
        }
        return (total / Double(recent.count), recent.count, false)
    }

    /// When the goal weight lands at the recent pace. `nil` when the wearer is not losing.
    func projectedGoalDate(plan: WeightPlanStore) -> Date? {
        plan.projectedGoalDate(currentKg: estimateKg, avgDailyDeficit: pace(plan: plan).kcal)
    }
}
