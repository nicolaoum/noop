import Foundation
import Combine
import StrandImport
import WhoopStore

// MARK: - Food diary (local-only)
//
// What you ate, meal by meal. The diary, goals, saved meals and looked-up barcodes live in one JSON file
// in the app's Documents folder, so it shows up in the Files app and can be copied out by hand. Day totals
// are also banked into the metric series the nutrition CSV import already uses, so Explore, Compare and the
// NOOP backup see calories, protein, carbs and fat. Photos are never stored.

/// One food on a plate. `grams` is nil when the amount isn't known by weight.
struct FoodItem: Identifiable, Equatable, Codable {
    var id = UUID()
    var name: String
    var grams: Double?
    var kcal: Double
    var proteinG: Double
    var carbsG: Double
    var fatG: Double

    /// The same food at a different weight. Unchanged when either weight is unknown or not positive.
    func scaled(toGrams newGrams: Double) -> FoodItem {
        guard let grams, grams > 0, newGrams > 0, newGrams.isFinite else { return self }
        let factor = newGrams / grams
        var copy = self
        copy.grams = newGrams
        copy.kcal = kcal * factor
        copy.proteinG = proteinG * factor
        copy.carbsG = carbsG * factor
        copy.fatG = fatG * factor
        return copy
    }
}

struct FoodTotals: Equatable {
    var kcal = 0.0
    var proteinG = 0.0
    var carbsG = 0.0
    var fatG = 0.0

    init() {}

    init(_ items: [FoodItem]) {
        for item in items {
            kcal += max(0, item.kcal)
            proteinG += max(0, item.proteinG)
            carbsG += max(0, item.carbsG)
            fatG += max(0, item.fatG)
        }
    }
}

enum FoodSource: String, Codable {
    case photo, barcode, manual, saved
}

struct FoodEntry: Identifiable, Equatable, Codable {
    var id = UUID()
    /// Local calendar day, `yyyy-MM-dd`.
    var day: String
    var loggedAt = Date()
    var title: String
    var items: [FoodItem]
    var source: FoodSource

    var totals: FoodTotals { FoodTotals(items) }
}

struct SavedMeal: Identifiable, Equatable, Codable {
    var id = UUID()
    var name: String
    var items: [FoodItem]

    var totals: FoodTotals { FoodTotals(items) }
}

/// Daily targets. Nil means the user hasn't set one; NOOP never picks a number for them.
struct FoodGoals: Equatable, Codable {
    var kcal: Double?
    var proteinG: Double?
}

struct FoodDiaryFile: Equatable, Codable {
    var entries: [FoodEntry] = []
    var meals: [SavedMeal] = []
    var goals = FoodGoals()
    /// Products already looked up, by barcode, so a repeat scan works offline.
    var products: [String: FoodProduct] = [:]
}

@MainActor
final class FoodStore: ObservableObject {
    static let shared = FoodStore(url: FoodStore.defaultURL)

    @Published private(set) var file = FoodDiaryFile()
    /// Set when a change could not be written, so the screen can say so instead of losing it quietly.
    @Published private(set) var saveFailed = false

    private let url: URL

    nonisolated static var defaultURL: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return docs.appendingPathComponent("noop-food-diary.json")
    }

    init(url: URL) {
        self.url = url
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        do {
            file = try JSONDecoder().decode(FoodDiaryFile.self, from: Data(contentsOf: url))
        } catch {
            // Never write over a diary that couldn't be read: put it aside and start clean.
            let aside = url.deletingPathExtension()
                .appendingPathExtension("unreadable-\(Int(Date().timeIntervalSince1970)).json")
            try? FileManager.default.moveItem(at: url, to: aside)
        }
    }

    func entries(on day: String) -> [FoodEntry] {
        file.entries.filter { $0.day == day }.sorted { $0.loggedAt < $1.loggedAt }
    }

    func totals(on day: String) -> FoodTotals {
        FoodTotals(entries(on: day).flatMap(\.items))
    }

    /// Add the entry, or replace the one with the same id.
    func save(_ entry: FoodEntry) {
        if let i = file.entries.firstIndex(where: { $0.id == entry.id }) {
            file.entries[i] = entry
        } else {
            file.entries.append(entry)
        }
        write()
    }

    func deleteEntry(_ id: UUID) {
        file.entries.removeAll { $0.id == id }
        write()
    }

    /// Saving a meal under a name that exists replaces it.
    func saveMeal(name: String, items: [FoodItem]) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !items.isEmpty else { return }
        if let i = file.meals.firstIndex(where: { $0.name.lowercased() == trimmed.lowercased() }) {
            file.meals[i].items = items
        } else {
            file.meals.append(SavedMeal(name: trimmed, items: items))
        }
        write()
    }

    func deleteMeal(_ id: UUID) {
        file.meals.removeAll { $0.id == id }
        write()
    }

    func setGoals(_ goals: FoodGoals) {
        file.goals = goals
        write()
    }

    func remember(_ product: FoodProduct) {
        file.products[product.barcode] = product
        write()
    }

    private func write() {
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            try encoder.encode(file).write(to: url, options: .atomic)
            saveFailed = false
        } catch {
            saveFailed = true
        }
    }
}

extension Repository {
    /// Mirror one day's diary totals into the nutrition metric series. Nil removes the day.
    func bankFoodTotals(_ totals: FoodTotals?, day: String) async {
        guard let store = await storeHandle() else { return }
        let source = NutritionCsvImporter.sourceId
        if let totals {
            let points = [
                MetricPoint(day: day, key: NutritionCsvImporter.Keys.caloriesIn, value: totals.kcal),
                MetricPoint(day: day, key: NutritionCsvImporter.Keys.proteinG, value: totals.proteinG),
                MetricPoint(day: day, key: NutritionCsvImporter.Keys.carbsG, value: totals.carbsG),
                MetricPoint(day: day, key: NutritionCsvImporter.Keys.fatG, value: totals.fatG),
            ]
            _ = try? await store.upsertMetricSeries(points, deviceId: source)
        } else {
            for key in [NutritionCsvImporter.Keys.caloriesIn, NutritionCsvImporter.Keys.proteinG,
                        NutritionCsvImporter.Keys.carbsG, NutritionCsvImporter.Keys.fatG] {
                _ = try? await store.deleteMetricSeriesPoint(deviceId: source, day: day, key: key)
            }
        }
    }
}

// MARK: - Barcode lookup (Open Food Facts)

/// A packaged food, per 100 g (or per 100 ml for a drink).
struct FoodProduct: Equatable, Codable {
    var barcode: String
    var name: String
    var kcalPer100: Double
    var proteinPer100: Double
    var carbsPer100: Double
    var fatPer100: Double
    var servingG: Double?

    func item(grams: Double) -> FoodItem {
        FoodItem(name: name, grams: grams,
                 kcal: kcalPer100 * grams / 100, proteinG: proteinPer100 * grams / 100,
                 carbsG: carbsPer100 * grams / 100, fatG: fatPer100 * grams / 100)
    }
}

enum FoodLookupError: LocalizedError, Equatable {
    case badBarcode, notFound, noNutrition, busy, offline

    var errorDescription: String? {
        switch self {
        case .badBarcode:  return String(localized: "That doesn't look like a food barcode.")
        case .notFound:    return String(localized: "That product isn't in Open Food Facts. Add it by hand.")
        case .noNutrition: return String(localized: "That product has no calorie information. Add it by hand.")
        case .busy:        return String(localized: "Open Food Facts is busy. Try again in a minute.")
        case .offline:     return String(localized: "Couldn't reach Open Food Facts. Check your connection.")
        }
    }
}

enum FoodLookup {
    /// Digits only, at a length retail barcodes use. Anything else never reaches the URL.
    static func cleaned(_ barcode: String) -> String? {
        let code = barcode.filter { !$0.isWhitespace }
        guard (8...14).contains(code.count), code.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        return code
    }

    static func fetch(_ barcode: String, session: URLSession = .shared) async throws -> FoodProduct {
        guard let code = cleaned(barcode),
              let url = URL(string: "https://world.openfoodfacts.org/api/v2/product/\(code).json"
                            + "?fields=product_name,brands,serving_quantity,nutriments") else {
            throw FoodLookupError.badBarcode
        }
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.setValue("NOOPFoodDiary/1.0", forHTTPHeaderField: "User-Agent")
        let data: Data
        let response: URLResponse
        do { (data, response) = try await session.data(for: request) } catch { throw FoodLookupError.offline }
        switch (response as? HTTPURLResponse)?.statusCode ?? 0 {
        case 200...299, 404: return try parse(data, barcode: code)
        case 429, 500...599: throw FoodLookupError.busy
        default: throw FoodLookupError.offline
        }
    }

    /// Pure, so the shape is unit-tested without a network.
    static func parse(_ data: Data, barcode: String) throws -> FoodProduct {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let product = json["product"] as? [String: Any] else { throw FoodLookupError.notFound }
        let n = product["nutriments"] as? [String: Any] ?? [:]
        // Some products carry energy in kilojoules only.
        guard let kcal = number(n["energy-kcal_100g"]) ?? number(n["energy_100g"]).map({ $0 / 4.184 }) else {
            throw FoodLookupError.noNutrition
        }
        let title = (product["product_name"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let brand = (product["brands"] as? String ?? "").split(separator: ",").first
            .map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
        return FoodProduct(
            barcode: barcode,
            name: title.isEmpty ? (brand.isEmpty ? String(localized: "Packaged food") : brand) : title,
            kcalPer100: kcal,
            proteinPer100: number(n["proteins_100g"]) ?? 0,
            carbsPer100: number(n["carbohydrates_100g"]) ?? 0,
            fatPer100: number(n["fat_100g"]) ?? 0,
            servingG: number(product["serving_quantity"]).flatMap { $0 > 0 ? $0 : nil })
    }

    /// The database mixes numbers and numeric strings.
    private static func number(_ raw: Any?) -> Double? {
        let value = (raw as? NSNumber)?.doubleValue ?? (raw as? String).flatMap { Double($0) }
        guard let value, value.isFinite, value >= 0 else { return nil }
        return value
    }
}

// MARK: - Typed numbers

enum FoodFormat {
    static func input(_ value: Double) -> String {
        guard value.isFinite, value > 0 else { return "" }
        let rounded = (value * 10).rounded() / 10
        return rounded == rounded.rounded() ? String(Int(rounded)) : String(rounded)
    }

    /// Accepts a decimal comma as well as a point. Nil for anything that isn't a sensible amount.
    static func parse(_ text: String) -> Double? {
        let clean = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        guard let value = Double(clean), value.isFinite, (0...100_000).contains(value) else { return nil }
        return value
    }

    static func whole(_ value: Double) -> String {
        value.isFinite ? String(Int(max(0, value).rounded())) : "0"
    }
}
