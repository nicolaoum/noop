import SwiftUI
import StrandDesign
import StrandAnalytics

// MARK: - Iron heart style
//
// Black, steel and one red. `StressNow` holds today's stress; the heart, the bars and the backdrop all heat up
// with it, so red on screen always means load on you.

/// Today's stress, shared by every screen that shows or wears it.
@MainActor
final class StressNow: ObservableObject {
    static let shared = StressNow()

    /// Half-hour readings, in time order. Points without a level are gaps, never zeros.
    @Published private(set) var points: [DaytimeStress.HourPoint] = []
    /// The same day as separate hours, for the bars.
    @Published private(set) var hours: [DaytimeStress.HourPoint] = []
    @Published private(set) var movingHours = 0
    @Published private(set) var highMinutes = 0
    @Published private(set) var loaded = false

    /// The newest scored point today.
    var latest: DaytimeStress.HourPoint? { points.last { $0.level != nil } }
    var level: Double? { latest?.level }
    /// 0 while calm, 1 once stress is properly high.
    var heat: Double { min(1, max(0, ((level ?? 0) - 1) / 1.2)) }

    /// How far the level moved over roughly the last two hours, or nil without an earlier reading.
    var change: Double? {
        guard let latest, let now = latest.level else { return nil }
        let earlier = points.last { $0.level != nil && latest.startTs - $0.startTs >= 5_400 && latest.startTs - $0.startTs <= 10_800 }
        return earlier?.level.map { now - $0 }
    }

    func refresh(_ repo: Repository) async {
        // Nil means "couldn't read just now": keep what is on screen.
        if let read = await StressDayCurve.today(repo: repo,
                                                 personalBaseline: PuffinExperiment.stressPersonalBaselineEnabled) {
            points = read.result.timeline
            hours = read.result.hours
            movingHours = read.result.activityMaskedHours
            highMinutes = read.result.highStressMinutes
        }
        loaded = true
    }

    static func word(_ level: Double?) -> String {
        guard let level else { return String(localized: "No reading yet") }
        switch level {
        case ..<1: return String(localized: "Calm")
        case ..<2: return String(localized: "Steady")
        default: return String(localized: "High")
        }
    }
}

extension Color {
    static let ironRed = Color(hex: "#E0241E")
    static let ironAmber = Color(hex: "#D98A2B")
    static let ironBone = Color(hex: "#F4F2EF")
    static let ironSteel = Color(hex: "#8F8C88")

    static func stress(_ level: Double) -> Color {
        level < 1 ? .ironSteel : level < 2 ? .ironAmber : .ironRed
    }
}

/// The plain black behind every screen, with a low red heat at the top while stress is high.
struct IronBackdrop: View {
    @ObservedObject private var now = StressNow.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geo in
            ZStack {
                StrandPalette.surfaceBase
                RadialGradient(colors: [Color.ironRed.opacity(0.2 * now.heat), .clear], center: .top,
                               startRadius: 0, endRadius: max(1, geo.size.width * 1.1))
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 1.4), value: now.heat)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// A steel plate with one name and one big number. `fill` draws a level bar, `edge` a coloured top edge.
struct ScorePlate: View {
    let name: String
    let value: String
    var fill: Double?
    var edge: Color?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(name).font(.system(size: 15, weight: .semibold)).foregroundStyle(StrandPalette.textSecondary)
                .lineLimit(1).minimumScaleFactor(0.7)
            Text(value).font(StrandFont.rounded(edge == nil ? 50 : 38, weight: .heavy))
                .foregroundStyle(StrandPalette.textPrimary).lineLimit(1).minimumScaleFactor(0.45)
                // A long value shrinks; the plate must not.
                .frame(height: edge == nil ? 60 : 46, alignment: .leading)
            if let fill {
                Capsule().fill(StrandPalette.surfaceInset).frame(height: 5)
                    .overlay(alignment: .leading) {
                        GeometryReader { geo in
                            Capsule().fill(StrandPalette.textPrimary)
                                .frame(width: geo.size.width * CGFloat(min(1, max(0, fill))))
                        }
                    }
                    .accessibilityHidden(true)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(NoopPanelSurface(cornerRadius: 18))
        .overlay(alignment: .top) { if let edge { edge.frame(height: 4) } }
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

struct RedButton: View {
    let title: LocalizedStringKey
    var icon: String?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                if let icon { Image(systemName: icon).accessibilityHidden(true) }
                Text(title)
            }
            .font(.system(size: 19, weight: .heavy))
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, minHeight: 60)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.ironRed))
        }
        .buttonStyle(LiquidPressStyle())
    }
}

/// Today's stress as one bar an hour, 06:00 to 22:00, on the fixed 0 to 3 scale.
/// An hour without a reading is a low dark stub, never a zero-height bar pretending to be calm.
struct StressBars: View {
    let hours: [DaytimeStress.HourPoint]
    static let clock = Array(6...22)

    var body: some View {
        let levels = Self.levels(hours)
        HStack(alignment: .bottom, spacing: 5) {
            ForEach(Array(Self.clock.enumerated()), id: \.offset) { i, hour in
                VStack(spacing: 5) {
                    GeometryReader { geo in
                        VStack(spacing: 0) {
                            Spacer(minLength: 0)
                            RoundedRectangle(cornerRadius: 3, style: .continuous)
                                .fill(levels[i].map(Color.stress) ?? StrandPalette.surfaceInset)
                                .frame(height: levels[i].map { max(7, geo.size.height * CGFloat(min(3, max(0, $0)) / 3)) } ?? 5)
                        }
                    }
                    Text(verbatim: (hour - 6) % 4 == 0 ? "\(hour)" : " ")
                        .font(.system(size: 12, weight: .semibold)).foregroundStyle(StrandPalette.textSecondary)
                        .fixedSize().frame(width: 8)
                }
                .frame(maxWidth: .infinity)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Stress today"))
        .accessibilityValue(Text(hours.compactMap { p in
            p.level.map { "\(p.hour):00 \(StressTrace.formatLevel($0))" }
        }.joined(separator: ", ")))
    }

    /// One slot for each clock hour; nil where nothing was scored.
    static func levels(_ hours: [DaytimeStress.HourPoint]) -> [Double?] {
        clock.map { hour in hours.last { $0.hour == hour && $0.level != nil }?.level }
    }
}
