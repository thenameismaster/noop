import XCTest
@testable import Strand
import WhoopProtocol

/// The Quiet shell's pure rules: the statistics behind its charts, its sentences, the Today nudge,
/// and the food estimate's request and response handling.
final class QuietInsightTests: XCTestCase {

    // MARK: Normal range

    func testNormalRangeNeedsThreeReadings() {
        XCTAssertNil(QuietStats.normalRange([60, 62]))
        XCTAssertNotNil(QuietStats.normalRange([60, 62, 64]))
    }

    func testNormalRangeIsTheMiddleHalf() {
        let range = QuietStats.normalRange(Array(stride(from: 1.0, through: 9.0, by: 1.0)))
        XCTAssertEqual(range?.lowerBound ?? 0, 3, accuracy: 1e-9)
        XCTAssertEqual(range?.upperBound ?? 0, 7, accuracy: 1e-9)
    }

    // MARK: Weekly runs

    private func weeks(_ means: [Double]) -> [Double?] {
        means.flatMap { Array(repeating: Optional($0), count: 7) }
    }

    func testThreeRisingWeeksMakeARun() {
        let run = QuietStats.weeklyRun(weeks([50, 54, 58, 62]))
        XCTAssertEqual(run, QuietStats.WeeklyRun(weeks: 3, rising: true))
    }

    func testAFlatWeekEndsTheRun() {
        // Latest change is flat (62 → 62), so there is no run at all.
        XCTAssertNil(QuietStats.weeklyRun(weeks([50, 54, 62, 62])))
    }

    func testOneMoveIsNotARun() {
        XCTAssertNil(QuietStats.weeklyRun(weeks([60, 60, 60, 66])))
    }

    func testFallingWeeksReportFalling() {
        let run = QuietStats.weeklyRun(weeks([70, 66, 62]))
        XCTAssertEqual(run, QuietStats.WeeklyRun(weeks: 2, rising: false))
    }

    func testSparseWeeksAreIgnored() {
        var series = weeks([50, 54, 58, 62])
        for index in (series.count - 7)..<(series.count - 3) { series[index] = nil }
        XCTAssertNil(QuietStats.weeklyRun(series))
    }

    // MARK: Sleep timing

    func testOnsetMinutesKeepsMidnightTogether() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let elevenPM = Date(timeIntervalSince1970: 23 * 3600)
        let oneAM = Date(timeIntervalSince1970: 25 * 3600)
        XCTAssertEqual(QuietStats.onsetMinutes(elevenPM, calendar: calendar), 660)
        XCTAssertEqual(QuietStats.onsetMinutes(oneAM, calendar: calendar), 780)
    }

    func testDeepShareInFirstHalf() {
        let night: [(start: Double, end: Double, deep: Bool)] = [
            (0, 100, true), (100, 200, false), (200, 300, false), (300, 400, true),
        ]
        XCTAssertEqual(QuietStats.deepShareInFirstHalf(night) ?? 0, 0.5, accuracy: 1e-9)
        XCTAssertNil(QuietStats.deepShareInFirstHalf([(0, 100, false)]))
    }

    // MARK: Sentences

    func testTodayWithoutAScoreNeverInventsOne() {
        let text = QuietVoice.today(.init(recovery: nil, normal: nil, sleepShortMin: nil, isToday: true,
                                          hasHistory: false, calibrationDetail: nil))
        XCTAssertFalse(text.contains("%"))
        XCTAssertTrue(text.contains("first score"))
    }

    func testTodayAboveNormalInvitesPush() {
        let text = QuietVoice.today(.init(recovery: 82, normal: 58...72, sleepShortMin: 0, isToday: true,
                                          hasHistory: true, calibrationDetail: nil))
        XCTAssertEqual(text, "Well rested. A good day to push a little.")
    }

    func testTodayLowWithShortNight() {
        let text = QuietVoice.today(.init(recovery: 31, normal: 58...72, sleepShortMin: 90, isToday: true,
                                          hasHistory: true, calibrationDetail: nil))
        XCTAssertTrue(text.hasPrefix("Rough night."))
    }

    func testSleepShortNightNamesTheGap() {
        let text = QuietVoice.sleep(.init(asleepMin: 300, needMin: 480, awakeMin: 20, deepMin: 60,
                                          deepInFirstHalf: 0.9))
        XCTAssertEqual(text, "A short night, 3h under what you needed.")
    }

    func testTrainPastTarget() {
        let text = QuietVoice.train(.init(strain: 16, target: 10...14, recovery: 50, hour: 15, isToday: true))
        XCTAssertEqual(text, "Past your target. Ease off from here.")
    }

    func testFuelWithNothingLoggedNeverAssumesAFast() {
        let text = QuietVoice.fuel(.init(loggedToday: false, remainingKcal: 2250, currentKg: 82, goalKg: 75,
                                         projected: nil, target: Date()))
        XCTAssertEqual(text, "Nothing logged yet today.")
    }

    func testTrendHeadline() {
        let text = QuietVoice.trend(.hrv, run: .init(weeks: 3, rising: true))
        XCTAssertEqual(text, "Your HRV has climbed three weeks running.")
    }

    func testLeadingTrendPrefersTheLongestRun() {
        let lead = QuietVoice.leadingTrend([
            .hrv: .init(weeks: 2, rising: true),
            .steps: .init(weeks: 4, rising: false),
        ])
        XCTAssertEqual(lead?.metric, .steps)
    }

    // MARK: Nudges

    func testNoNudgeWhenNothingSlips() {
        XCTAssertNil(QuietNudges.pick(.init()))
    }

    func testSleepComesFirst() {
        var inputs = QuietNudges.Inputs()
        inputs.shortNights = 3
        inputs.daysSinceWorkout = 9
        XCTAssertEqual(QuietNudges.pick(inputs)?.kind, .shortNights)
    }

    func testTrainingGapIsNotNaggedOnALowDay() {
        var inputs = QuietNudges.Inputs()
        inputs.daysSinceWorkout = 6
        inputs.recovery = 20
        XCTAssertNil(QuietNudges.pick(inputs))
        inputs.recovery = 70
        XCTAssertEqual(QuietNudges.pick(inputs)?.kind, .trainingGap)
    }

    func testStepsDropNeedsARealBaseline() {
        var inputs = QuietNudges.Inputs()
        inputs.stepsMonthAverage = 9000
        inputs.stepsWeekAverage = 5000
        XCTAssertEqual(QuietNudges.pick(inputs)?.text, "Steps are down 44% this week.")
        inputs.stepsMonthAverage = 1500
        inputs.stepsWeekAverage = 500
        XCTAssertNil(QuietNudges.pick(inputs))
    }

    func testFoodNudgesOnlyWithAPlan() {
        var inputs = QuietNudges.Inputs()
        inputs.daysSinceFoodLog = 3
        XCTAssertNil(QuietNudges.pick(inputs))
        inputs.planConfigured = true
        XCTAssertEqual(QuietNudges.pick(inputs)?.kind, .foodGap)
    }

    // MARK: Zones

    func testZoneSentenceNamesTheMainZoneAndTheHardMinutes() {
        XCTAssertEqual(QuietVoice.zones(seconds: [300, 600, 1500, 240, 120]),
                       "Mostly zone 3, with 6 min in zone 4 and above.")
        XCTAssertEqual(QuietVoice.zones(seconds: [300, 900, 0, 0, 0]), "Mostly zone 2.")
        XCTAssertEqual(QuietVoice.zones(seconds: [0, 0, 60, 900, 0]), "Mostly zone 4.")
        XCTAssertEqual(QuietVoice.zones(seconds: [10, 0, 0, 0, 0]), "No time in your heart rate zones.")
    }

    func testZoneTimeReadsShortAndLong() {
        XCTAssertEqual(QuietVoice.zoneTime(0), "\u{2013}")
        XCTAssertEqual(QuietVoice.zoneTime(40), "under 1 min")
        XCTAssertEqual(QuietVoice.zoneTime(725), "12 min")
        XCTAssertEqual(QuietVoice.zoneTime(4500), "1h 15m")
    }

    func testLiveSentenceTellsNoReadingFromAnEasyOne() {
        XCTAssertEqual(QuietVoice.live(zone: 0, trend: .steady, paused: false, hasHeartRate: false),
                       "Waiting for your heart rate.")
        XCTAssertEqual(QuietVoice.live(zone: 0, trend: .steady, paused: false), "Below zone 1. Warming up.")
        XCTAssertEqual(QuietVoice.live(zone: 3, trend: .climbing, paused: false), "Zone 3. Climbing.")
    }

    // MARK: Burned so far

    func testBurnedCountsUpThroughTheDay() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let midnight = Date(timeIntervalSince1970: 0)
        func burned(_ hours: Double, steps: Double? = nil, active: Double = 0) -> Double {
            WeightPlanStore.burnedSoFar(bmr: 2000, netSteps: steps, weightKg: 80, heightCm: 180,
                                        activeKcal: active, now: midnight.addingTimeInterval(hours * 3600),
                                        calendar: calendar)
        }
        // No step count: the sedentary multiplier, prorated.
        XCTAssertEqual(burned(0), 0, accuracy: 1e-9)
        XCTAssertEqual(burned(6), 600, accuracy: 1e-9)
        XCTAssertEqual(burned(12, active: 300), 1500, accuracy: 1e-9)
        // Counted steps: the base factor prorated, plus the steps walked so far.
        let walked = WeightPlanStore.stepKcal(steps: 5000, weightKg: 80, heightCm: 180)
        XCTAssertEqual(burned(12, steps: 5000), 1100 + walked, accuracy: 1e-9)
    }

    // MARK: Everyday burn from steps

    func testStepCaloriesFollowDistanceAndWeight() {
        // 10,000 steps at 180 cm is 7.452 km; at 80 kg and 0.5 kcal per kg per km that is 298 kcal.
        XCTAssertEqual(WeightPlanStore.stepKcal(steps: 10_000, weightKg: 80, heightCm: 180), 298.08,
                       accuracy: 1e-6)
        XCTAssertEqual(WeightPlanStore.stepKcal(steps: -5, weightKg: 80, heightCm: 180), 0)
    }

    func testMaintenanceFallsBackWithoutSteps() {
        XCTAssertEqual(WeightPlanStore.maintenance(bmr: 1800, netSteps: nil, weightKg: 80, heightCm: 180),
                       2160, accuracy: 1e-9)
    }

    func testMaintenanceTracksSteps() {
        func maintenance(_ steps: Double) -> Double {
            WeightPlanStore.maintenance(bmr: 1800, netSteps: steps, weightKg: 80, heightCm: 180)
        }
        // A quiet day sits under the sedentary fallback, an active one over it, and they cross
        // somewhere in the range a sedentary day actually walks.
        XCTAssertLessThan(maintenance(2000), 2160)
        XCTAssertGreaterThan(maintenance(12_000), 2160)
        XCTAssertEqual(maintenance(6039), 2160, accuracy: 1)
        XCTAssertEqual(maintenance(12_000) - maintenance(2000),
                       WeightPlanStore.stepKcal(steps: 10_000, weightKg: 80, heightCm: 180), accuracy: 1e-9)
    }

    func testStepsDuringExerciseAreNotPaidTwice() {
        XCTAssertEqual(WeightPlanStore.netSteps(steps: 12_000, exerciseMin: 30), 7800, accuracy: 1e-9)
        // More exercise minutes than the steps can cover never goes negative.
        XCTAssertEqual(WeightPlanStore.netSteps(steps: 3000, exerciseMin: 60), 0)
    }

    func testExerciseMinutesCountOnlyExerciseLevelHeartRate() {
        // Resting 60, max 180: the gate is 120. Ten minutes at 150, then ten at 90.
        var samples: [HRSample] = []
        for second in stride(from: 0, to: 600, by: 10) { samples.append(HRSample(ts: second, bpm: 150)) }
        for second in stride(from: 600, through: 1200, by: 10) { samples.append(HRSample(ts: second, bpm: 90)) }
        XCTAssertEqual(WeightPlanStore.exerciseMinutes(samples, restingHR: 60, hrmax: 180), 10, accuracy: 1e-9)
        // A dropout after an exercise-level reading credits a minute at most.
        let gappy = [HRSample(ts: 0, bpm: 150), HRSample(ts: 3600, bpm: 150)]
        XCTAssertEqual(WeightPlanStore.exerciseMinutes(gappy, restingHR: 60, hrmax: 180), 1, accuracy: 1e-9)
        XCTAssertEqual(WeightPlanStore.exerciseMinutes([], restingHR: nil, hrmax: nil), 0)
    }

    // MARK: Learning from the scale

    func testTrendDampsOneHeavyDay() {
        let day = 86_400.0
        let readings: [(at: Date, kg: Double)] = [
            (Date(timeIntervalSince1970: 0), 80), (Date(timeIntervalSince1970: day), 81.5),
        ]
        let trend = WeightPlanStore.trend(readings)
        XCTAssertEqual(trend.first?.kg ?? 0, 80, accuracy: 1e-9)
        XCTAssertEqual(trend.last?.kg ?? 0, 80.15, accuracy: 1e-9)
    }

    func testCorrectionNeedsTwoWeeksAndMostDaysLogged() {
        XCTAssertNil(WeightPlanStore.burnCorrection(spanDays: 10, loggedDays: 10, predictedKcal: 5000,
                                                    trendLossKg: 0))
        XCTAssertNil(WeightPlanStore.burnCorrection(spanDays: 21, loggedDays: 10, predictedKcal: 5000,
                                                    trendLossKg: 0))
    }

    func testSlowerLossThanPredictedLowersTheBurn() {
        // 28 days logged at a predicted 500 kcal deficit a day would lose 1.82 kg; the trend lost 0.91 kg,
        // half that, so the formulas over-estimate by 250 a day, shrunk by 28 / 49 to about 143.
        let correction = WeightPlanStore.burnCorrection(spanDays: 28, loggedDays: 28, predictedKcal: 14_000,
                                                        trendLossKg: 14_000 / 2 / WeightPlanStore.kcalPerKgFat)
        XCTAssertEqual(correction ?? 0, 250 * 28 / 49, accuracy: 1e-6)
    }

    func testFasterLossRaisesTheBurnWithinLimits() {
        let correction = WeightPlanStore.burnCorrection(spanDays: 42, loggedDays: 42, predictedKcal: 0,
                                                        trendLossKg: 10)
        XCTAssertEqual(correction ?? 0, -WeightPlanStore.calibrationLimit, accuracy: 1e-9)
    }

    // MARK: Food estimate

    private func response(_ estimate: [String: Any], stop: String = "end_turn") throws -> Data {
        let text = String(data: try JSONSerialization.data(withJSONObject: estimate), encoding: .utf8)!
        return try JSONSerialization.data(withJSONObject: [
            "content": [["type": "text", "text": text]],
            "stop_reason": stop,
        ])
    }

    private let meal: [String: Any] = [
        "is_food": true, "meal_name": "Chicken rice bowl",
        "items": [["name": "Rice", "portion": "1 cup", "kcal": 240, "protein_g": 4.5]],
        "total_kcal": 520, "total_protein_g": 38, "confidence": 0.55,
        "needs_more_photos": false, "photo_requests": [String](),
    ]

    func testParsesAnEstimate() throws {
        let estimate = try FoodAI.parse(try response(meal), status: 200)
        XCTAssertEqual(estimate.totalKcal, 520)
        XCTAssertEqual(estimate.items.first?.proteinG ?? 0, 4.5, accuracy: 1e-9)
    }

    func testLowConfidenceAsksForAnotherPhotoUntilTheBudgetIsSpent() throws {
        let estimate = try FoodAI.parse(try response(meal), status: 200)
        XCTAssertTrue(estimate.wantsAnotherPhoto(photosSoFar: 1))
        XCTAssertFalse(estimate.wantsAnotherPhoto(photosSoFar: FoodAI.maxPhotos))
    }

    func testRefusalAndTruncationAreCheckedBeforeContent() throws {
        XCTAssertThrowsError(try FoodAI.parse(try response(meal, stop: "refusal"), status: 200)) {
            XCTAssertEqual($0 as? FoodAIError, .refused)
        }
        XCTAssertThrowsError(try FoodAI.parse(try response(meal, stop: "max_tokens"), status: 200)) {
            XCTAssertEqual($0 as? FoodAIError, .truncated)
        }
    }

    func testNotFoodIsReported() throws {
        var notFood = meal
        notFood["is_food"] = false
        XCTAssertThrowsError(try FoodAI.parse(try response(notFood), status: 200)) {
            XCTAssertEqual($0 as? FoodAIError, .notFood)
        }
    }

    func testAuthFailureIsABadKey() {
        XCTAssertThrowsError(try FoodAI.parse(Data("{}".utf8), status: 401)) {
            XCTAssertEqual($0 as? FoodAIError, .badKey)
        }
    }

    func testRequestShape() throws {
        let body = FoodAI.requestBody(input: .photos([Data([1, 2, 3])]))
        XCTAssertEqual(body["model"] as? String, "claude-opus-5-5")
        XCTAssertNil(body["thinking"], "thinking is left to its adaptive default")
        XCTAssertNil(body["temperature"])
        let output = body["output_config"] as? [String: Any]
        XCTAssertEqual(output?["effort"] as? String, "medium")
        XCTAssertEqual((output?["format"] as? [String: Any])?["type"] as? String, "json_schema")
        let content = ((body["messages"] as? [[String: Any]])?.first?["content"] as? [[String: Any]]) ?? []
        XCTAssertEqual(content.first?["type"] as? String, "image")
        XCTAssertEqual(content.last?["type"] as? String, "text")

        let request = try FoodAI.request(key: "sk-ant-api03-test", body: body)
        XCTAssertEqual(request.value(forHTTPHeaderField: "x-api-key"), "sk-ant-api03-test")
        XCTAssertEqual(request.value(forHTTPHeaderField: "anthropic-version"), "2026-10-21")
        XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
    }

    func testOAuthTokenUsesBearer() throws {
        let request = try FoodAI.request(key: "sk-ant-oat01-test", body: FoodAI.requestBody(input: .text("toast")))
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer sk-ant-oat01-test")
        XCTAssertNil(request.value(forHTTPHeaderField: "x-api-key"))
        XCTAssertTrue(request.value(forHTTPHeaderField: "anthropic-beta")?.contains(FoodAI.oauthBeta) == true)
    }

    func testEstimateWithCarbsAndFat() throws {
        var withMacros = meal
        withMacros["total_carbs_g"] = 61.5
        withMacros["total_fat_g"] = 14
        let estimate = try FoodAI.parse(try response(withMacros), status: 200)
        XCTAssertEqual(estimate.totalCarbsG ?? 0, 61.5, accuracy: 1e-9)
        XCTAssertEqual(estimate.totalFatG ?? 0, 14, accuracy: 1e-9)
        // An older estimate without them still reads.
        XCTAssertNil(try FoodAI.parse(try response(meal), status: 200).totalCarbsG)
        let required = (FoodAI.schema["required"] as? [String]) ?? []
        XCTAssertTrue(required.contains("total_carbs_g") && required.contains("total_fat_g"))
    }

    func testMacroLineLeavesOutWhatIsUnknown() {
        XCTAssertEqual(QuietVoice.macros(protein: 32, carbs: nil, fat: 12.4), "32 g protein \u{00B7} 12 g fat")
        XCTAssertEqual(QuietVoice.macros(protein: nil, carbs: nil, fat: nil), "")
    }

    // MARK: Barcode

    func testOpenFoodFactsParse() {
        let json = """
        {"product":{"product_name":"Greek yogurt","brands":"Fage, Total","serving_quantity":"170",
        "nutriments":{"energy-kcal_100g":97,"proteins_100g":"9,0","carbohydrates_100g":4,"fat_100g":5}}}
        """
        let product = OpenFoodFacts.parse(Data(json.utf8), barcode: "5201054017609")
        XCTAssertEqual(product?.name, "Greek yogurt")
        XCTAssertEqual(product?.brand, "Fage")
        XCTAssertEqual(product?.kcal(grams: 170), 165)
        XCTAssertEqual(product?.protein(grams: 170) ?? 0, 15.3, accuracy: 1e-9)
        XCTAssertEqual(product?.defaultGrams, 170)
        XCTAssertEqual(product?.carbs(grams: 170) ?? 0, 6.8, accuracy: 1e-9)
        XCTAssertEqual(product?.fat(grams: 170) ?? 0, 8.5, accuracy: 1e-9)
    }

    func testOpenFoodFactsWithoutCaloriesIsUnknown() {
        let json = #"{"product":{"product_name":"Mystery","nutriments":{}}}"#
        XCTAssertNil(OpenFoodFacts.parse(Data(json.utf8), barcode: "1"))
    }
}
