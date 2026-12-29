import XCTest
@testable import Strand

final class FoodDiaryTests: XCTestCase {

    private let rice = FoodItem(name: "Rice", grams: 200, kcal: 260, proteinG: 5, carbsG: 56, fatG: 1)

    private func tempURL() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("food-\(UUID().uuidString).json")
    }

    // MARK: Portions

    func testScalingKeepsProportions() {
        let half = rice.scaled(toGrams: 100)
        XCTAssertEqual(half.grams, 100)
        XCTAssertEqual(half.kcal, 130, accuracy: 0.001)
        XCTAssertEqual(half.carbsG, 28, accuracy: 0.001)
        XCTAssertEqual(half.id, rice.id)
    }

    func testScalingIgnoresUnusableWeights() {
        XCTAssertEqual(rice.scaled(toGrams: 0), rice)
        XCTAssertEqual(rice.scaled(toGrams: .infinity), rice)
        var unknown = rice
        unknown.grams = nil
        XCTAssertEqual(unknown.scaled(toGrams: 100), unknown)
    }

    func testNumberParsing() {
        XCTAssertEqual(FoodFormat.parse("12,5"), 12.5)
        XCTAssertEqual(FoodFormat.parse(" 200 "), 200)
        XCTAssertNil(FoodFormat.parse(""))
        XCTAssertNil(FoodFormat.parse("-5"))
        XCTAssertNil(FoodFormat.parse("nan"))
        XCTAssertEqual(FoodFormat.input(12.54), "12.5")
        XCTAssertEqual(FoodFormat.input(200), "200")
        XCTAssertEqual(FoodFormat.input(0), "")
    }

    // MARK: Diary

    @MainActor func testDiarySurvivesReload() {
        let url = tempURL()
        defer { try? FileManager.default.removeItem(at: url) }
        let store = FoodStore(url: url)
        var entry = FoodEntry(day: "2026-12-29", title: "Lunch", items: [rice], source: .manual)
        store.save(entry)
        entry.title = "Late lunch"
        store.save(entry)
        store.saveMeal(name: "Rice bowl", items: [rice])
        store.saveMeal(name: "rice BOWL", items: [rice.scaled(toGrams: 100)])
        store.setGoals(FoodGoals(kcal: 2500, proteinG: 150))

        let again = FoodStore(url: url)
        XCTAssertEqual(again.entries(on: "2026-12-29").map(\.title), ["Late lunch"])
        XCTAssertEqual(again.totals(on: "2026-12-29").kcal, 260, accuracy: 0.001)
        XCTAssertTrue(again.entries(on: "2026-12-28").isEmpty)
        XCTAssertEqual(again.file.meals.count, 1)
        XCTAssertEqual(again.file.meals.first?.items.first?.grams, 100)
        XCTAssertEqual(again.file.goals.proteinG, 150)

        again.deleteEntry(entry.id)
        XCTAssertTrue(FoodStore(url: url).entries(on: "2026-12-29").isEmpty)
    }

    @MainActor func testUnreadableDiaryIsKeptAside() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("diary.json")
        try Data("not json".utf8).write(to: url)
        let store = FoodStore(url: url)
        store.setGoals(FoodGoals(kcal: 2000))
        let names = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        XCTAssertEqual(names.count, 2)
        let aside = try XCTUnwrap(names.first { $0.contains("unreadable") })
        XCTAssertEqual(try Data(contentsOf: dir.appendingPathComponent(aside)), Data("not json".utf8))
    }

    // MARK: Barcodes

    func testBarcodeCleaning() {
        XCTAssertEqual(FoodLookup.cleaned("3017 620422003"), "3017620422003")
        XCTAssertNil(FoodLookup.cleaned("123"))
        XCTAssertNil(FoodLookup.cleaned("12345678/../x"))
    }

    func testParsesProductWithMixedNumberTypes() throws {
        let json = #"{"status":1,"product":{"product_name":"Nutella","brands":"Ferrero, Nutella","serving_quantity":"15","nutriments":{"energy-kcal_100g":539,"proteins_100g":"6.3","carbohydrates_100g":57.5,"fat_100g":30.9}}}"#
        let product = try FoodLookup.parse(Data(json.utf8), barcode: "3017620422003")
        XCTAssertEqual(product.name, "Nutella")
        XCTAssertEqual(product.servingG, 15)
        let item = product.item(grams: 15)
        XCTAssertEqual(item.kcal, 80.85, accuracy: 0.001)
        XCTAssertEqual(item.proteinG, 0.945, accuracy: 0.001)
    }

    func testKilojouleOnlyProductIsConverted() throws {
        let json = #"{"product":{"product_name":"Oats","nutriments":{"energy_100g":1569}}}"#
        XCTAssertEqual(try FoodLookup.parse(Data(json.utf8), barcode: "12345678").kcalPer100, 375, accuracy: 0.001)
    }

    func testMissingProductAndMissingNutrition() {
        XCTAssertThrowsError(try FoodLookup.parse(Data(#"{"status":0}"#.utf8), barcode: "12345678")) {
            XCTAssertEqual($0 as? FoodLookupError, .notFound)
        }
        XCTAssertThrowsError(try FoodLookup.parse(Data(#"{"product":{"product_name":"Water"}}"#.utf8), barcode: "12345678")) {
            XCTAssertEqual($0 as? FoodLookupError, .noNutrition)
        }
    }

    // MARK: Claude

    func testRequestCarriesOnlyThePhotoAndNote() throws {
        let body = FoodVision.body(jpegBase64: "QUJD", note: " 200 g chicken ")
        XCTAssertTrue(JSONSerialization.isValidJSONObject(body))
        let messages = try XCTUnwrap(body["messages"] as? [[String: Any]])
        XCTAssertEqual(messages.count, 1)
        let content = try XCTUnwrap(messages[0]["content"] as? [[String: Any]])
        XCTAssertEqual(content.map { $0["type"] as? String }, ["image", "text"])
        XCTAssertEqual(content[1]["text"] as? String, "Estimate this meal. Note: 200 g chicken")
        XCTAssertNil(body["temperature"])
    }

    func testParsesReplyPastThinkingBlock() throws {
        let inner = #"{"items":[{"name":"Chicken","grams":200,"kcal":330,"protein_g":62,"carbs_g":0,"fat_g":7},{"name":" ","grams":1,"kcal":1,"protein_g":0,"carbs_g":0,"fat_g":0},{"name":"Sauce","grams":0,"kcal":-5,"protein_g":0,"carbs_g":2,"fat_g":0}]}"#
        let items = try FoodVision.parse([
            "stop_reason": "end_turn",
            "content": [["type": "thinking", "thinking": ""], ["type": "text", "text": inner]],
        ])
        XCTAssertEqual(items.map(\.name), ["Chicken", "Sauce"])
        XCTAssertEqual(items[0].proteinG, 62)
        XCTAssertNil(items[1].grams)
        XCTAssertEqual(items[1].kcal, 0)
    }

    func testReplyFailuresAreNamed() {
        func fails(_ json: [String: Any], _ expected: FoodVisionError) {
            XCTAssertThrowsError(try FoodVision.parse(json)) { XCTAssertEqual($0 as? FoodVisionError, expected) }
        }
        fails(["stop_reason": "refusal"], .declined)
        fails(["stop_reason": "max_tokens"], .cutShort)
        fails(["stop_reason": "schema_enforcement_failed"], .cutShort)
        fails(["stop_reason": "end_turn", "content": [["type": "text", "text": "hello"]]], .cutShort)
        fails(["stop_reason": "end_turn", "content": [["type": "text", "text": #"{"items":[]}"#]]], .noFood)
    }
}
