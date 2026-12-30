import SwiftUI
import StrandDesign

/// A flat machined ring: how far through the day's calories you are, split by where they came from.
/// Without a goal the ring is simply full, so the split still shows.
struct FoodRing: View {
    let totals: FoodTotals
    let goal: Double?

    static let protein = Color.ironRed, carbs = Color.ironBone, fat = Color.ironSteel
    private static let width: CGFloat = 30

    private struct Part: Identifiable { let id: Int; let from: Double; let to: Double; let colour: Color }

    private var parts: [Part] {
        let energy = [totals.proteinG * 4, totals.carbsG * 4, totals.fatG * 9]
        let sum = energy.reduce(0, +)
        guard sum > 0 else { return [] }
        let filled = goal.map { $0 > 0 ? min(1, totals.kcal / $0) : 1 } ?? 1
        var start = 0.0, out: [Part] = []
        for (i, colour) in [Self.protein, Self.carbs, Self.fat].enumerated() {
            let share = energy[i] / sum * filled
            // A hairline gap separates neighbours; a sliver thinner than the gap is not drawn.
            if share > 0.014 { out.append(Part(id: i, from: start, to: start + share - 0.007, colour: colour)) }
            start += share
        }
        return out
    }

    var body: some View {
        ZStack {
            Circle().stroke(StrandPalette.surfaceInset, lineWidth: Self.width)
            ForEach(parts) { part in
                Circle().trim(from: part.from, to: part.to)
                    .stroke(part.colour, style: StrokeStyle(lineWidth: Self.width, lineCap: .butt))
                    .rotationEffect(.degrees(-90))
            }
        }
        .padding(Self.width / 2 + 4)
        .aspectRatio(1, contentMode: .fit)
        .animation(.easeOut(duration: 0.7), value: totals)
    }
}
