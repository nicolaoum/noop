import Foundation
import Security

// MARK: - Food photo estimate (Claude, bring your own key)
//
// One request to the Claude API: the food photo and the user's note go up, a list of foods comes back.
// Nothing else is sent: no heart, sleep or profile data.

enum FoodVisionError: LocalizedError, Equatable {
    case noKey, noFood, cutShort, declined

    var errorDescription: String? {
        switch self {
        case .noKey:    return String(localized: "Add your Claude API key first.")
        case .noFood:   return String(localized: "Claude couldn't see any food in that photo.")
        case .cutShort: return String(localized: "The answer didn't come back complete. Try again.")
        case .declined: return String(localized: "Claude declined to read that photo. Add the food by hand.")
        }
    }
}

/// The key used for food photos, in the Keychain. Falls back to the Coach's key when that one is for Claude.
enum FoodKeyStore {
    private static let query: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "com.noop.food",
        kSecAttrAccount as String: "claude-api-key",
    ]

    static func read() -> String? {
        var q = query
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        if SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess,
           let data = out as? Data, let key = String(data: data, encoding: .utf8), !key.isEmpty {
            return key
        }
        return AIKeyStore.ownerProvider == AIProvider.anthropic.rawValue ? AIKeyStore.read() : nil
    }

    /// An empty key removes the stored one. False when the Keychain refused the write.
    @discardableResult
    static func save(_ key: String) -> Bool {
        SecItemDelete(query as CFDictionary)
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return true }
        var q = query
        q[kSecValueData as String] = Data(trimmed.utf8)
        q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(q as CFDictionary, nil) == errSecSuccess
    }
}

enum FoodVision {
    static let model = "claude-opus-5-6"

    private static let instructions = """
    You estimate the nutrition of a meal from one photo for a personal food diary. List each distinct food \
    or drink you can see as its own item, with your best single estimate of the edible weight in grams and \
    the calories, protein, carbohydrate and fat for that weight. Use the plate, cutlery and packaging to \
    judge size. Count oil, butter, dressing and sauce that the dish was likely made with, inside the item \
    they belong to. The user's note is about the meal: where it gives a weight, amount, ingredient or \
    cooking method, use it over what the photo suggests. Read nutrition labels when they are legible. Keep \
    names short and plain. Return an empty list when there is no food in the photo.
    """

    /// Pure, so the request shape is unit-tested.
    static func body(jpegBase64: String, note: String) -> [String: Any] {
        let number: [String: Any] = ["type": "number"]
        let item: [String: Any] = [
            "type": "object",
            "properties": [
                "name": ["type": "string"], "grams": number, "kcal": number,
                "protein_g": number, "carbs_g": number, "fat_g": number,
            ] as [String: Any],
            "required": ["name", "grams", "kcal", "protein_g", "carbs_g", "fat_g"],
            "additionalProperties": false,
        ]
        let schema: [String: Any] = [
            "type": "object",
            "properties": ["items": ["type": "array", "items": item] as [String: Any]],
            "required": ["items"],
            "additionalProperties": false,
        ]
        let trimmed = note.trimmingCharacters(in: .whitespacesAndNewlines)
        let image: [String: Any] = [
            "type": "image",
            "source": ["type": "base64", "media_type": "image/jpeg", "data": jpegBase64],
        ]
        let text: [String: Any] = [
            "type": "text",
            "text": trimmed.isEmpty ? "Estimate this meal." : "Estimate this meal. Note: \(trimmed)",
        ]
        return [
            "model": model,
            "max_tokens": 16000,
            "system": instructions,
            "output_config": [
                "effort": "medium",
                "format": ["type": "json_schema", "schema": schema] as [String: Any],
            ] as [String: Any],
            "fallbacks": "default",
            "messages": [["role": "user", "content": [image, text]] as [String: Any]],
        ]
    }

    static func estimate(jpeg: Data, note: String, session: URLSession = .shared) async throws -> [FoodItem] {
        guard let key = FoodKeyStore.read() else { throw FoodVisionError.noKey }
        var request = URLRequest(url: AIProvider.anthropic.endpoint, timeoutInterval: 120)
        request.httpMethod = "POST"
        request.setValue(key, forHTTPHeaderField: "x-api-key")
        request.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")
        request.setValue("server-side-fallback-2026-07-01", forHTTPHeaderField: "anthropic-beta")
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.httpBody = try JSONSerialization.data(
            withJSONObject: body(jpegBase64: jpeg.base64EncodedString(), note: note))
        return try parse(await performRequest(request, session: session))
    }

    /// Pure: the API's reply to diary items. Thinking blocks come first, so take text blocks by type.
    static func parse(_ json: [String: Any]) throws -> [FoodItem] {
        switch json["stop_reason"] as? String {
        case "refusal": throw FoodVisionError.declined
        case "max_tokens", "schema_enforcement_failed": throw FoodVisionError.cutShort
        default: break
        }
        let blocks = json["content"] as? [[String: Any]] ?? []
        let text = blocks.filter { $0["type"] as? String == "text" }.compactMap { $0["text"] as? String }.joined()
        guard let reply = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any],
              let rows = reply["items"] as? [[String: Any]] else { throw FoodVisionError.cutShort }

        func amount(_ raw: Any?) -> Double {
            guard let value = (raw as? NSNumber)?.doubleValue, value.isFinite else { return 0 }
            return min(max(0, value), 100_000)
        }
        let items: [FoodItem] = rows.compactMap { row in
            let name = (row["name"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { return nil }
            let grams = amount(row["grams"])
            return FoodItem(name: name, grams: grams > 0 ? grams : nil, kcal: amount(row["kcal"]),
                            proteinG: amount(row["protein_g"]), carbsG: amount(row["carbs_g"]),
                            fatG: amount(row["fat_g"]))
        }
        guard !items.isEmpty else { throw FoodVisionError.noFood }
        return items
    }
}
