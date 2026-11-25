import XCTest
@testable import Strand

/// One real round trip to the Claude API with the request FoodAI actually builds. Skipped unless
/// `NOOP_FOOD_AI_KEY_FILE` names a file holding a key, so CI and shared builds never call out.
final class FoodAILiveTests: XCTestCase {

    func testTextEstimateRoundTrip() async throws {
        guard let path = ProcessInfo.processInfo.environment["NOOP_FOOD_AI_KEY_FILE"],
              let key = try? String(contentsOfFile: path, encoding: .utf8)
                  .trimmingCharacters(in: .whitespacesAndNewlines), !key.isEmpty else {
            throw XCTSkip("NOOP_FOOD_AI_KEY_FILE not set")
        }
        func send(fallbacks: Bool) async throws -> (Data, Int) {
            let body = FoodAI.requestBody(input: .text("two scrambled eggs on one slice of buttered toast"),
                                          fallbacks: fallbacks)
            let request = try FoodAI.request(key: key, body: body, fallbacks: fallbacks)
            let (data, response) = try await URLSession.shared.data(for: request)
            return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
        }
        var (data, status) = try await send(fallbacks: true)
        if FoodAI.isFallbackRejection(data, status: status) { (data, status) = try await send(fallbacks: false) }
        if status != 200 {
            XCTFail("HTTP \(status): \(String(decoding: data.prefix(600), as: UTF8.self))")
            return
        }
        let estimate = try FoodAI.parse(data, status: status)
        print("LIVE ESTIMATE:", estimate.mealName, estimate.totalKcal, "kcal", estimate.totalProteinG, "g protein,",
              "confidence", estimate.confidence)
        XCTAssertGreaterThan(estimate.totalKcal, 150)
        XCTAssertLessThan(estimate.totalKcal, 800)
    }
}
