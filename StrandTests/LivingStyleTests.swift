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

    /// Every clock hour gets a slot, and an hour with no reading stays empty rather than calm.
    func testBarsKeepMissingHoursEmpty() {
        let levels = StressBars.levels([point(8, 0.5), point(9, 2.5), point(10, nil), point(23, 3)])
        XCTAssertEqual(levels.count, 17)
        XCTAssertEqual(levels[2], 0.5)
        XCTAssertEqual(levels[3], 2.5)
        XCTAssertNil(levels[4])
        XCTAssertEqual(levels.compactMap { $0 }.count, 2)
    }

    /// Draws the shared pieces together. The picture goes to the log in pieces, for looking at.
    @MainActor func testPiecesRender() throws {
        let levels: [Double?] = [0.5, 0.7, 1.1, 0.9, nil, 1.6, 2.1, 1.7, 1.3, 1.9, 2.4, 2.6]
        let points = levels.enumerated().map { point(7 + $0.offset, $0.element) }
        let food = FoodTotals([FoodItem(name: "Meal", grams: nil, kcal: 1480, proteinG: 96, carbsG: 150, fatG: 48)])
        let view = HStack(spacing: 0) {
            VStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(verbatim: "High").font(StrandFont.rounded(46, weight: .heavy)).foregroundStyle(StrandPalette.accent)
                    StressBars(hours: points).frame(height: 116)
                }
                .padding(18).background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(NoopVisualStyle.glass))
                HStack(spacing: 10) {
                    ScorePlate(name: "Charge", value: "72", fill: 0.72)
                    ScorePlate(name: "Effort", value: "41", fill: 0.41)
                    ScorePlate(name: "Rest", value: "86", fill: 0.86)
                }
                RedButton(title: "Take a breathing break", icon: "wind") {}
                Spacer()
            }
            .padding(16).padding(.top, 30).frame(width: 390, height: 560).background(IronBackdrop())
            VStack(spacing: 14) {
                FoodRing(totals: food, goal: 2200).frame(height: 290)
                    .overlay(Text(verbatim: "1480").font(StrandFont.rounded(80, weight: .heavy)).foregroundStyle(StrandPalette.textPrimary))
                HStack(spacing: 10) {
                    ScorePlate(name: "Protein", value: "96/130 g", edge: FoodRing.protein)
                    ScorePlate(name: "Carbs", value: "150 g", edge: FoodRing.carbs)
                    ScorePlate(name: "Fat", value: "48 g", edge: FoodRing.fat)
                }
                Spacer()
            }
            .padding(16).padding(.top, 30).frame(width: 390, height: 560).background(IronBackdrop())
        }
        .environment(\.colorScheme, .dark)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 1.4
        var drawn: CGImage?
        NSAppearance(named: .darkAqua)?.performAsCurrentDrawingAppearance { drawn = renderer.cgImage }
        let image = try XCTUnwrap(drawn)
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
