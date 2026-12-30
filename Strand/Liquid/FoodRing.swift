import SwiftUI
import StrandDesign

/// A glossy ring: how far through the day's calories you are, split by where they came from.
/// Without a goal the ring is simply full, so the split still shows.
struct FoodRing: View {
    let totals: FoodTotals
    let goal: Double?

    static let protein = [Color(hex: "#FF5F86"), Color(hex: "#D91F4E")]
    static let carbs = [Color(hex: "#FFBE3D"), Color(hex: "#E88700")]
    static let fat = [Color(hex: "#5C9DFF"), Color(hex: "#1F62D6")]
    private static let width: CGFloat = 40

    private struct Part: Identifiable { let id: Int; let from: Double; let to: Double; let colours: [Color] }

    private var parts: [Part] {
        let energy = [totals.proteinG * 4, totals.carbsG * 4, totals.fatG * 9]
        let sum = energy.reduce(0, +)
        guard sum > 0 else { return [] }
        let filled = goal.map { $0 > 0 ? min(1, totals.kcal / $0) : 1 } ?? 1
        var start = 0.0, out: [Part] = []
        for (i, colours) in [Self.protein, Self.carbs, Self.fat].enumerated() {
            let share = energy[i] / sum * filled
            if share > 0.004 { out.append(Part(id: i, from: start, to: start + share, colours: colours)) }
            start += share
        }
        return out
    }

    var body: some View {
        ZStack {
            Circle().stroke(.white.opacity(0.6), lineWidth: Self.width - 8)
            // Last part first, so each rounded end laps over the one after it.
            ForEach(parts.reversed()) { part in
                arc(part, part.colours[1], Self.width).offset(y: 4)
                arc(part, part.colours[0], Self.width)
                arc(part, .white.opacity(0.55), 7).offset(x: -4, y: -9).blur(radius: 2.5)
            }
        }
        .padding(Self.width / 2 + 6)
        .aspectRatio(1, contentMode: .fit)
        .shadow(color: Color(hex: "#96460A").opacity(0.24), radius: 14, y: 16)
        .animation(.easeOut(duration: 0.7), value: totals)
    }

    private func arc(_ part: Part, _ colour: Color, _ width: CGFloat) -> some View {
        Circle().trim(from: part.from, to: part.to)
            .stroke(colour, style: StrokeStyle(lineWidth: width, lineCap: .round))
            .rotationEffect(.degrees(-90))
    }
}
