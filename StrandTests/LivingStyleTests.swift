import XCTest
import SwiftUI
import StrandDesign
import StrandAnalytics
@testable import Strand

final class LivingStyleTests: XCTestCase {

    private func point(_ hour: Int, _ level: Double?) -> DaytimeStress.HourPoint {
        let start = Calendar.current.startOfDay(for: Date()).addingTimeInterval(Double(hour) * 3600)
        return .init(hour: hour, startTs: Int(start.timeIntervalSince1970), level: level, meanHR: nil, rmssd: nil)
    }

    /// An hour with no reading must stay a hole, and higher stress must sit higher up.
    func testCurveBreaksAtGapsAndRises() {
        let runs = StressCurve.runs([point(8, 0.5), point(9, 2.5), point(10, nil), point(11, 1)],
                                    in: CGSize(width: 320, height: 120))
        XCTAssertEqual(runs.map(\.count), [2, 1])
        XCTAssertLessThan(runs[0][1].y, runs[0][0].y)
        XCTAssertLessThan(runs[0][1].x, runs[1][0].x)
        XCTAssertTrue(StressCurve.runs([], in: CGSize(width: 320, height: 120)).isEmpty)
    }

    /// Draws the shared pieces together. The picture goes to the log in pieces, for looking at.
    @MainActor func testPiecesRender() throws {
        let levels: [Double?] = [0.5, 0.7, 1.1, 0.9, nil, 1.6, 2.1, 1.7, 1.3, 1.9, 2.4, 2.6]
        let points = levels.enumerated().map { point(7 + $0.offset, $0.element) }
        let food = FoodTotals([FoodItem(name: "Meal", grams: nil, kcal: 1480, proteinG: 96, carbsG: 150, fatG: 48)])
        let glass = RoundedRectangle(cornerRadius: 32, style: .continuous)
        let view = HStack(spacing: 0) {
            VStack(spacing: 14) {
                StressCurve(points: points).frame(height: 130).padding(18)
                    .background(glass.fill(NoopVisualStyle.glass).overlay(glass.strokeBorder(NoopVisualStyle.glassRim, lineWidth: 1.2)))
                HStack(spacing: 10) {
                    GlossyScore(name: "Charge", value: "72", colours: [Color(hex: "#25D39A"), Color(hex: "#0C9A78")])
                    GlossyScore(name: "Effort", value: "41", colours: [Color(hex: "#FFB13D"), Color(hex: "#EC6F1C")])
                    GlossyScore(name: "Rest", value: "86", colours: [Color(hex: "#8D7BFF"), Color(hex: "#5A3FE0")])
                }
                GlossyButton(title: "Take a breathing break", icon: "wind") {}
                Spacer()
            }
            .padding(16).padding(.top, 40).frame(width: 390, height: 520).background(LivingAura())
            VStack(spacing: 14) {
                FoodRing(totals: food, goal: 2200).frame(height: 280)
                GlossyScore(name: "Protein", value: "96/130 g", colours: FoodRing.protein)
                Spacer()
            }
            .padding(16).padding(.top, 40).frame(width: 390, height: 520).background(LivingAura(mood: .food))
        }
        .environment(\.colorScheme, .light)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 1.4
        let image = try XCTUnwrap(renderer.cgImage)
        let jpeg = try XCTUnwrap(NSBitmapImageRep(cgImage: image).representation(using: .jpeg, properties: [.compressionFactor: 0.8]))
        let text = jpeg.base64EncodedString()
        var start = text.startIndex, i = 0
        while start < text.endIndex {
            let end = text.index(start, offsetBy: 900, limitedBy: text.endIndex) ?? text.endIndex
            print("LIVINGPIC \(i) \(text[start..<end])")
            start = end; i += 1
        }
    }
}
