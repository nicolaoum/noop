import SwiftUI
import StrandDesign
import StrandAnalytics

// MARK: - Living heart style
//
// One idea runs through the app: the colour of the room is your stress. `StressNow` holds today's reading,
// `LivingAura` paints it behind every screen, and the glossy pieces below sit on top of it.

/// Today's stress, shared by every screen that shows or wears it.
@MainActor
final class StressNow: ObservableObject {
    static let shared = StressNow()

    /// The day's curve, in time order. Points without a level are gaps, never zeros.
    @Published private(set) var points: [DaytimeStress.HourPoint] = []
    @Published private(set) var movingHours = 0
    @Published private(set) var highMinutes = 0
    @Published private(set) var loaded = false

    /// The newest scored point today.
    var latest: DaytimeStress.HourPoint? { points.last { $0.level != nil } }
    var level: Double? { latest?.level }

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
    /// The two-stop fill for a stress level: teal when calm, amber in the middle, rose when high.
    static func stressPair(_ level: Double) -> [Color] {
        switch level {
        case ..<1: return [Color(hex: "#19BFA5"), Color(hex: "#0D9C8C")]
        case ..<2: return [Color(hex: "#FFB13D"), Color(hex: "#EC6F1C")]
        default: return [Color(hex: "#FF5F8A"), Color(hex: "#DC1F58")]
        }
    }
}

/// The coloured air behind a screen. Follows stress unless a screen brings its own mood.
struct LivingAura: View {
    enum Mood { case stress, food, night }
    var mood: Mood = .stress
    @ObservedObject private var now = StressNow.shared
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geo in
            let c = colours
            let w = geo.size.width, dim = scheme == .dark ? 0.34 : 1.0
            ZStack {
                StrandPalette.surfaceBase
                LinearGradient(colors: [c.wash, c.wash.opacity(0.35), .clear], startPoint: .top, endPoint: .bottom)
                    .opacity(dim)
                blob(c.left, UnitPoint(x: 0.08, y: 0.03), w * 1.05).opacity(dim)
                blob(c.right, UnitPoint(x: 1, y: 0.13), w * 1.15).opacity(dim)
                blob(c.low, UnitPoint(x: 0.38, y: 0.6), w * 1.1).opacity(dim)
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 1.6), value: now.level)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func blob(_ colour: Color, _ centre: UnitPoint, _ radius: CGFloat) -> some View {
        RadialGradient(colors: [colour, colour.opacity(0)], center: centre, startRadius: 0, endRadius: max(1, radius))
    }

    private var colours: (wash: Color, left: Color, right: Color, low: Color) {
        switch mood {
        case .food:
            return (Color(hex: "#FFF0B8"), Color(hex: "#FFE27A"), Color(hex: "#FFA58A"), Color(hex: "#C9F29B"))
        case .night:
            return (Color(hex: "#D9D4FF"), Color(hex: "#A9B8FF"), Color(hex: "#C7A6FF"), Color(hex: "#F3C9F0"))
        case .stress:
            // Calm below 1, high from 2; the middle blends, so the room warms gradually.
            let t = min(1, max(0, ((now.level ?? 0) - 0.8) / 1.4))
            return (mix(0xCFEEF7, 0xFFD9C2, t), mix(0x8FE9D2, 0xFFCF6B, t),
                    mix(0x8FBCFF, 0xFF7FA8, t), mix(0xD9C6FF, 0xFFB59A, t))
        }
    }

    private func mix(_ a: Int, _ b: Int, _ t: Double) -> Color {
        func part(_ shift: Int) -> Double {
            let x = Double((a >> shift) & 0xFF), y = Double((b >> shift) & 0xFF)
            return (x + (y - x) * t) / 255
        }
        return Color(.sRGB, red: part(16), green: part(8), blue: part(0), opacity: 1)
    }
}

/// A soft, candy-like fill: top light, bottom shade, a coloured shadow.
struct GlossyFill: View {
    let colours: [Color]
    var radius: CGFloat = 28

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        shape
            .fill(LinearGradient(colors: colours, startPoint: .topLeading, endPoint: .bottomTrailing))
            .overlay(shape.fill(LinearGradient(colors: [.white.opacity(0.34), .clear], startPoint: .top,
                                               endPoint: UnitPoint(x: 0.5, y: 0.3))))
            .overlay(shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.7), .white.opacity(0.05)],
                                                       startPoint: .top, endPoint: .bottom), lineWidth: 1.5))
            .shadow(color: (colours.last ?? .clear).opacity(0.38), radius: 10, y: 8)
    }
}

/// A coloured score block: one name, one number.
struct GlossyScore: View {
    let name: String
    let value: String
    let colours: [Color]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(name).font(StrandFont.rounded(15, weight: .bold)).lineLimit(1).minimumScaleFactor(0.7)
            Text(value).font(StrandFont.rounded(34, weight: .heavy)).lineLimit(1).minimumScaleFactor(0.5)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 15).padding(.vertical, 14)
        .frame(maxWidth: .infinity, minHeight: 96, alignment: .topLeading)
        .background(GlossyFill(colours: colours))
        .accessibilityElement(children: .combine)
    }
}

struct GlossyButton: View {
    let title: LocalizedStringKey
    var icon: String?
    var colours = [Color(hex: "#FF5F8A"), Color(hex: "#DC1F58")]
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                if let icon { Image(systemName: icon).accessibilityHidden(true) }
                Text(title)
            }
            .font(StrandFont.rounded(19, weight: .heavy))
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, minHeight: 62)
            .background(GlossyFill(colours: colours, radius: 31))
        }
        .buttonStyle(LiquidPressStyle())
    }
}

/// Today's stress from 06:00 to 22:00 on the fixed 0 to 3 scale. Hours without a reading stay empty.
struct StressCurve: View {
    let points: [DaytimeStress.HourPoint]
    private static let ramp = Gradient(stops: [
        .init(color: Color(hex: "#14B8A0"), location: 0), .init(color: Color(hex: "#FF9A2E"), location: 0.55),
        .init(color: Color(hex: "#F0285C"), location: 1),
    ])

    var body: some View {
        VStack(spacing: 6) {
            GeometryReader { geo in
                let runs = Self.runs(points, in: geo.size)
                let fill = LinearGradient(gradient: Self.ramp, startPoint: .bottom, endPoint: .top)
                ZStack {
                    ForEach(1..<3, id: \.self) { level in
                        Rectangle().fill(StrandPalette.textPrimary.opacity(0.07)).frame(height: 1)
                            .position(x: geo.size.width / 2, y: Self.y(Double(level), geo.size.height))
                    }
                    fill.opacity(0.26).mask(Self.area(runs, geo.size.height))
                    fill.mask(Self.line(runs).stroke(style: StrokeStyle(lineWidth: 6, lineCap: .round, lineJoin: .round)))
                    if let end = runs.last?.last {
                        Circle().fill(.white).frame(width: 13, height: 13)
                            .padding(4).background(Circle().fill(StrandPalette.textPrimary))
                            .position(end)
                    }
                }
            }
            HStack {
                ForEach([6, 10, 14, 18, 22], id: \.self) { hour in
                    Text(verbatim: "\(hour)").font(StrandFont.rounded(12, weight: .bold))
                        .foregroundStyle(StrandPalette.textSecondary)
                    if hour < 22 { Spacer(minLength: 0) }
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Stress today"))
        .accessibilityValue(Text(points.compactMap { p in
            p.level.map { "\(p.hour):00 \(StressTrace.formatLevel($0))" }
        }.joined(separator: ", ")))
    }

    private static func y(_ level: Double, _ height: CGFloat) -> CGFloat {
        let inset: CGFloat = 12
        return height - inset - CGFloat(min(3, max(0, level)) / 3) * (height - inset * 2)
    }

    /// Scored points as unbroken runs in view coordinates; a gap starts a new run.
    static func runs(_ points: [DaytimeStress.HourPoint], in size: CGSize) -> [[CGPoint]] {
        var out: [[CGPoint]] = [], run: [CGPoint] = []
        for p in points {
            guard let level = p.level else {
                if !run.isEmpty { out.append(run); run = [] }
                continue
            }
            let c = Calendar.current.dateComponents([.hour, .minute], from: Date(timeIntervalSince1970: Double(p.startTs)))
            // A point covers the hour that starts at it, so it sits at that hour's middle.
            let hour = Double(c.hour ?? 0) + Double(c.minute ?? 0) / 60 + 0.5
            let x = CGFloat(min(1, max(0, (hour - 6) / 16))) * max(0, size.width - 20) + 10
            run.append(CGPoint(x: x, y: y(level, size.height)))
        }
        if !run.isEmpty { out.append(run) }
        return out
    }

    private static func line(_ runs: [[CGPoint]]) -> Path {
        Path { path in
            for run in runs {
                guard let first = run.first else { continue }
                path.move(to: first)
                if run.count == 1 { path.addLine(to: CGPoint(x: first.x + 0.5, y: first.y)) }
                for (a, b) in zip(run, run.dropFirst()) {
                    let mid = (a.x + b.x) / 2
                    path.addCurve(to: b, control1: CGPoint(x: mid, y: a.y), control2: CGPoint(x: mid, y: b.y))
                }
            }
        }
    }

    private static func area(_ runs: [[CGPoint]], _ height: CGFloat) -> Path {
        var path = Path()
        for run in runs where run.count > 1 {
            var piece = line([run])
            piece.addLine(to: CGPoint(x: run[run.count - 1].x, y: height))
            piece.addLine(to: CGPoint(x: run[0].x, y: height))
            piece.closeSubpath()
            path.addPath(piece)
        }
        return path
    }
}
