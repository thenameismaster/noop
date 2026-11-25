import Foundation
import Security

// MARK: - Food estimates from Claude (bring-your-own key)
//
// The Fuel screen can estimate a meal's calories and protein from photos or a typed description by
// calling the Anthropic Messages API with the wearer's OWN key. This is the one place the weight plan
// leaves the device, so the boundary is narrow and explicit:
//
//   • nothing is sent until the wearer has pasted a key and tapped a photo, search or describe action;
//   • only the photos (or the typed text) for that one estimate are sent, never strap or health data;
//   • the key lives in the Keychain, or, in a personal build only, in a git-ignored bundled file.
//
// Same opt-in, bring-your-own-key shape as the existing AI Coach. There is no official Swift SDK, so
// this is the documented raw HTTP form of the Messages API.

/// One food or drink in an estimate.
struct FoodAIItem: Codable, Equatable {
    var name: String
    var portion: String
    var kcal: Int
    var proteinG: Double
    /// Absent on items logged before carbs and fat were asked for.
    var carbsG: Double? = nil
    var fatG: Double? = nil

    enum CodingKeys: String, CodingKey {
        case name, portion, kcal
        case proteinG = "protein_g"
        case carbsG = "carbs_g"
        case fatG = "fat_g"
    }
}

/// Claude's read of one meal.
struct FoodAIEstimate: Codable, Equatable {
    /// False when the input was not food or drink.
    var isFood: Bool
    var mealName: String
    var items: [FoodAIItem]
    var totalKcal: Int
    var totalProteinG: Double
    var totalCarbsG: Double? = nil
    var totalFatG: Double? = nil
    /// 0…1: how likely the total is within about 20% of the truth.
    var confidence: Double
    /// True when another photo would materially improve the estimate.
    var needsMorePhotos: Bool
    /// What each extra photo should show, in a few plain words.
    var photoRequests: [String]

    enum CodingKeys: String, CodingKey {
        case isFood = "is_food"
        case mealName = "meal_name"
        case items
        case totalKcal = "total_kcal"
        case totalProteinG = "total_protein_g"
        case totalCarbsG = "total_carbs_g"
        case totalFatG = "total_fat_g"
        case confidence
        case needsMorePhotos = "needs_more_photos"
        case photoRequests = "photo_requests"
    }

    /// Whether the app should ask for another photo before logging: the model asked for one, or its
    /// confidence is under the floor, and the photo budget is not spent.
    func wantsAnotherPhoto(photosSoFar: Int) -> Bool {
        guard isFood, photosSoFar < FoodAI.maxPhotos else { return false }
        return needsMorePhotos || confidence < FoodAI.confidenceFloor
    }
}

enum FoodAIError: LocalizedError, Equatable {
    case noKey
    case badKey
    case rateLimited
    case overloaded
    case refused
    case truncated
    case notFood
    case server(Int, String)
    case network(String)
    case decode

    var errorDescription: String? {
        switch self {
        case .noKey: return String(localized: "Add your Claude API key first.")
        case .badKey: return String(localized: "Claude rejected the key. Check it in the Claude Console.")
        case .rateLimited: return String(localized: "Too many requests just now. Try again in a moment.")
        case .overloaded: return String(localized: "Claude is busy right now. Try again in a moment.")
        case .refused: return String(localized: "Claude declined to read that. Try a different photo.")
        case .truncated: return String(localized: "The answer was cut short. Try again.")
        case .notFood: return String(localized: "That doesn't look like food or drink.")
        case .server(let status, let message):
            return message.isEmpty ? String(localized: "Claude returned an error (\(status)).") : message
        case .network(let message): return message
        case .decode: return String(localized: "Couldn't read Claude's answer. Try again.")
        }
    }
}

enum FoodAI {
    static let endpoint = URL(string: "https://api.anthropic.com/v1/messages")!
    static let apiVersion = "2026-10-21"
    /// Lets the API re-run a request on another model if a safety classifier declines it, inside the
    /// same call. Opt-in; a food photo should almost never need it.
    static let fallbackBeta = "server-side-fallback-2026-07-01"
    static let oauthBeta = "oauth-2025-04-20"
    static let defaultModel = "claude-opus-5-5"
    /// Below this confidence the app asks for another photo before logging.
    static let confidenceFloor = 0.7
    /// The most photos one estimate will ask for.
    static let maxPhotos = 3
    /// The long edge photos are scaled to before upload.
    static let photoLongEdge = 1568.0

    enum Input: Equatable {
        /// JPEG data for one or more views of the same meal.
        case photos([Data])
        /// A typed description of what was eaten.
        case text(String)
    }

    static let systemPrompt = """
    You estimate the calories and protein in food for a personal calorie tracker.

    You are given either one or more photos of a single meal or packaged food (several photos are \
    different views of the same meal), or a short text description of what was eaten. Identify each \
    distinct food or drink, estimate its portion from visual cues such as plate size, cutlery, hands and \
    packaging, and estimate the calories, protein, carbohydrate and fat for that portion. If a nutrition label or the \
    package weight is readable, use its numbers rather than estimating.

    Give your honest confidence, between 0 and 1, that the total calories are within about 20 percent \
    of the truth. Set needs_more_photos to true only when another photo would materially improve the \
    estimate, for example when the depth of a portion is hidden, items overlap, or a label is \
    unreadable, and say in photo_requests, in a few plain words each, what the extra photos should \
    show. For a text description, never ask for photos: state your confidence and estimate anyway.

    If the input does not show or describe food or drink, set is_food to false and leave items empty. \
    Keep names short and plain, like "Chicken rice bowl". meal_name names the whole meal in a few words.
    """

    /// The response schema. Structured outputs guarantee the first text block is JSON in this shape.
    static var schema: [String: Any] {
        let item: [String: Any] = [
            "type": "object",
            "properties": [
                "name": ["type": "string"],
                "portion": ["type": "string"],
                "kcal": ["type": "integer"],
                "protein_g": ["type": "number"],
                "carbs_g": ["type": "number"],
                "fat_g": ["type": "number"],
            ],
            "required": ["name", "portion", "kcal", "protein_g", "carbs_g", "fat_g"],
            "additionalProperties": false,
        ]
        return [
            "type": "object",
            "properties": [
                "is_food": ["type": "boolean"],
                "meal_name": ["type": "string"],
                "items": ["type": "array", "items": item],
                "total_kcal": ["type": "integer"],
                "total_protein_g": ["type": "number"],
                "total_carbs_g": ["type": "number"],
                "total_fat_g": ["type": "number"],
                "confidence": ["type": "number"],
                "needs_more_photos": ["type": "boolean"],
                "photo_requests": ["type": "array", "items": ["type": "string"]],
            ],
            "required": ["is_food", "meal_name", "items", "total_kcal", "total_protein_g",
                         "total_carbs_g", "total_fat_g", "confidence", "needs_more_photos", "photo_requests"],
            "additionalProperties": false,
        ]
    }

    /// The Messages API body for one estimate. `note` is the wearer's own hint ("half the plate").
    static func requestBody(model: String = defaultModel, input: Input, note: String? = nil,
                            fallbacks: Bool = true) -> [String: Any] {
        var content: [[String: Any]] = []
        var ask: String
        switch input {
        case .photos(let photos):
            for photo in photos {
                content.append([
                    "type": "image",
                    "source": ["type": "base64", "media_type": "image/jpeg", "data": photo.base64EncodedString()],
                ])
            }
            ask = photos.count > 1
                ? "These are \(photos.count) photos of the same meal. Estimate it."
                : "Estimate this meal."
        case .text(let text):
            ask = "I ate: \(text)"
        }
        if let note, !note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            ask += "\nNote from me: \(note)"
        }
        content.append(["type": "text", "text": ask])

        // Effort is the only depth control on this model, and its default is one notch lower than
        // earlier models', so it is set explicitly: photos get medium, a typed line gets low.
        let effort: String = { if case .photos = input { return "medium" } else { return "low" } }()
        var body: [String: Any] = [
            "model": model,
            "max_tokens": 16000,
            "system": systemPrompt,
            "output_config": [
                "effort": effort,
                "format": ["type": "json_schema", "schema": schema],
            ],
            "messages": [["role": "user", "content": content]],
        ]
        if fallbacks { body["fallbacks"] = "default" }
        return body
    }

    /// The HTTP request. A Console API key goes in `x-api-key`; an OAuth access token goes in
    /// `Authorization: Bearer` with its beta header.
    static func request(key: String, body: [String: Any], fallbacks: Bool = true) throws -> URLRequest {
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 120
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.setValue(apiVersion, forHTTPHeaderField: "anthropic-version")
        var betas: [String] = fallbacks ? [fallbackBeta] : []
        if key.hasPrefix("sk-ant-oat") {
            request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
            betas.append(oauthBeta)
        } else {
            request.setValue(key, forHTTPHeaderField: "x-api-key")
        }
        if !betas.isEmpty {
            request.setValue(betas.joined(separator: ","), forHTTPHeaderField: "anthropic-beta")
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return request
    }

    /// Reads a Messages API response. Checks the HTTP status and the stop reason before touching
    /// the content, then decodes the first text block.
    static func parse(_ data: Data, status: Int) throws -> FoodAIEstimate {
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        guard (200..<300).contains(status) else {
            let message = ((json?["error"] as? [String: Any])?["message"] as? String) ?? ""
            switch status {
            case 401, 403: throw FoodAIError.badKey
            case 429: throw FoodAIError.rateLimited
            case 529: throw FoodAIError.overloaded
            default: throw FoodAIError.server(status, message)
            }
        }
        guard let json else { throw FoodAIError.decode }
        switch json["stop_reason"] as? String {
        case "refusal": throw FoodAIError.refused
        case "max_tokens": throw FoodAIError.truncated
        default: break
        }
        guard let blocks = json["content"] as? [[String: Any]],
              let text = blocks.first(where: { ($0["type"] as? String) == "text" })?["text"] as? String,
              let payload = text.data(using: .utf8),
              let estimate = try? JSONDecoder().decode(FoodAIEstimate.self, from: payload)
        else { throw FoodAIError.decode }
        guard estimate.isFood else { throw FoodAIError.notFood }
        return estimate
    }

    /// True for a 400 that rejects the optional fallback beta, so the call can be repeated without it.
    static func isFallbackRejection(_ data: Data, status: Int) -> Bool {
        guard status == 400,
              let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let message = (json["error"] as? [String: Any])?["message"] as? String
        else { return false }
        return message.contains("anthropic-beta") || message.contains("fallbacks")
    }

    /// Sends one estimate request with the stored key.
    static func estimate(input: Input, note: String? = nil, model: String = defaultModel,
                         session: URLSession = .shared) async throws -> FoodAIEstimate {
        guard let key = FoodAIKeyStore.read() else { throw FoodAIError.noKey }
        func send(fallbacks: Bool) async throws -> (Data, Int) {
            let body = requestBody(model: model, input: input, note: note, fallbacks: fallbacks)
            let request = try request(key: key, body: body, fallbacks: fallbacks)
            do {
                let (data, response) = try await session.data(for: request)
                return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
            } catch {
                throw FoodAIError.network(error.localizedDescription)
            }
        }
        var (data, status) = try await send(fallbacks: true)
        if isFallbackRejection(data, status: status) {
            (data, status) = try await send(fallbacks: false)
        } else if status == 500 || status == 529 {
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            (data, status) = try await send(fallbacks: true)
        }
        return try parse(data, status: status)
    }
}

/// Keychain storage for the Claude key the Fuel screen uses.
///
/// Its own slot, so it can never be sent to another provider's endpoint. When the slot is empty and
/// the AI Coach already holds an Anthropic key, that key is used, so the wearer pastes it once.
enum FoodAIKeyStore {
    private static let service = "com.noop.fuel"
    private static let account = "anthropic-key"

    private static var baseQuery: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }

    /// Stores (or replaces) the key. Empty input clears it. Returns false if the Keychain write failed.
    @discardableResult
    static func save(_ key: String) -> Bool {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { clear(); return true }
        guard let data = trimmed.data(using: .utf8) else { return false }
        SecItemDelete(baseQuery as CFDictionary)
        var attributes = baseQuery
        attributes[kSecValueData as String] = data
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(attributes as CFDictionary, nil) == errSecSuccess
    }

    /// The key to use: one entered in the app, else one bundled into this build, else the AI Coach's
    /// when that one is an Anthropic key.
    static func read() -> String? {
        if let own = readOwn() { return own }
        if let bundled = bundled() { return bundled }
        if AIKeyStore.ownerProvider == AIProvider.anthropic.rawValue { return AIKeyStore.read() }
        return nil
    }

    static var hasKey: Bool { read() != nil }

    /// A key bundled into a personal build from `LocalFoodAIKey.txt` (git-ignored; absent from any
    /// shared build, where this returns nil).
    private static func bundled() -> String? {
        guard let url = Bundle.main.url(forResource: "LocalFoodAIKey", withExtension: "txt"),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        let key = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return key.isEmpty ? nil : key
    }

    private static func readOwn() -> String? {
        var query = baseQuery
        query[kSecReturnData as String] = kCFBooleanTrue
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data,
              let string = String(data: data, encoding: .utf8),
              !string.isEmpty
        else { return nil }
        return string
    }

    static func clear() {
        SecItemDelete(baseQuery as CFDictionary)
    }
}

// MARK: - Barcode lookup (Open Food Facts)
//
// A scanned barcode is looked up in Open Food Facts, a free public food database. Only the barcode
// number is sent. A product found once is cached by the weight plan, so scanning it again is instant
// and makes no request.

/// A packaged food identified by its barcode.
struct FoodProduct: Codable, Equatable {
    var barcode: String
    var name: String
    var brand: String?
    var kcalPer100g: Double?
    var proteinPer100g: Double?
    var carbsPer100g: Double? = nil
    var fatPer100g: Double? = nil
    /// The pack's stated serving in grams, when it gives one.
    var servingG: Double?
    var servingLabel: String?

    /// Calories for `grams` of the product.
    func kcal(grams: Double) -> Int? {
        kcalPer100g.map { Int(($0 * grams / 100).rounded()) }
    }

    /// Protein in grams for `grams` of the product.
    func protein(grams: Double) -> Double? {
        proteinPer100g.map { ($0 * grams / 100 * 10).rounded() / 10 }
    }

    func carbs(grams: Double) -> Double? { carbsPer100g.map { ($0 * grams / 100 * 10).rounded() / 10 } }
    func fat(grams: Double) -> Double? { fatPer100g.map { ($0 * grams / 100 * 10).rounded() / 10 } }

    /// The amount a first log should default to: the pack's serving, else 100 g.
    var defaultGrams: Double { servingG ?? 100 }
}

enum OpenFoodFacts {
    static func url(barcode: String) -> URL? {
        let digits = barcode.filter(\.isNumber)
        guard !digits.isEmpty else { return nil }
        return URL(string: "https://world.openfoodfacts.org/api/v2/product/\(digits).json"
                   + "?fields=product_name,brands,nutriments,serving_size,serving_quantity")
    }

    /// Reads one product response. `nil` when the product is unknown or carries no calories.
    static func parse(_ data: Data, barcode: String) -> FoodProduct? {
        guard let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let product = json["product"] as? [String: Any]
        else { return nil }
        let nutriments = product["nutriments"] as? [String: Any] ?? [:]
        // The database stores numbers as numbers or strings depending on the contributor.
        func number(_ any: Any?) -> Double? {
            if let value = any as? Double { return value }
            if let value = any as? Int { return Double(value) }
            if let value = any as? String { return Double(value.replacingOccurrences(of: ",", with: ".")) }
            return nil
        }
        let name = (product["product_name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let kcal = number(nutriments["energy-kcal_100g"])
        guard !name.isEmpty, let kcal, kcal > 0 else { return nil }
        let brand = (product["brands"] as? String)?
            .split(separator: ",").first.map { $0.trimmingCharacters(in: .whitespaces) }
        let serving = number(product["serving_quantity"]).flatMap { $0 > 0 ? $0 : nil }
        return FoodProduct(barcode: barcode, name: name,
                           brand: (brand?.isEmpty ?? true) ? nil : brand,
                           kcalPer100g: kcal,
                           proteinPer100g: number(nutriments["proteins_100g"]),
                           carbsPer100g: number(nutriments["carbohydrates_100g"]),
                           fatPer100g: number(nutriments["fat_100g"]),
                           servingG: serving,
                           servingLabel: product["serving_size"] as? String)
    }

    /// Looks a barcode up. `nil` when the database has no usable entry for it.
    static func lookup(barcode: String, session: URLSession = .shared) async throws -> FoodProduct? {
        guard let url = url(barcode: barcode) else { return nil }
        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        request.setValue("NOOP-personal/1.0 (iOS)", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return parse(data, barcode: barcode)
    }
}
