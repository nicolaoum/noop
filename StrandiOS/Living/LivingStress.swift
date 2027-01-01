import SwiftUI
import StrandDesign
import StrandAnalytics

/// The Stress tab: how you are now, how today went, what to do about it, and the week behind it.
struct LivingStress: View {
    @EnvironmentObject private var repo: Repository
    @Environment(\.scenePhase) private var scenePhase
    @ObservedObject private var stress = StressNow.shared
    @State private var week: [TrendPoint] = []
    @State private var breathing = false

    var body: some View {
        ScreenScaffold(title: "Stress", onRefresh: { await repo.refresh(); await load() }) {
            VStack(alignment: .leading, spacing: 16) {
                headline
                if stress.level != nil {
                    VStack(alignment: .leading, spacing: 10) {
                        StressBars(hours: stress.hours).frame(height: 200)
                        if let note = dayNote {
                            Text(note).font(StrandFont.subhead).foregroundStyle(StrandPalette.textSecondary)
                        }
                    }
                    .padding(18).background(NoopPanelSurface(cornerRadius: 18))
                }
                RedButton(title: "Take a breathing break", icon: "wind") { breathing = true }
                if !week.isEmpty { weekCard }
                NavigationLink(value: TabRoute.stress) {
                    HStack {
                        Text("Trends and how it's worked out").font(StrandFont.headline)
                        Spacer()
                        Image(systemName: "chevron.right").font(.system(size: 13, weight: .bold))
                    }
                    .foregroundStyle(StrandPalette.textPrimary)
                    .padding(18).background(NoopPanelSurface(cornerRadius: 18))
                }
                .buttonStyle(LiquidPressStyle())
                Text("An estimate from your heart rate and the gaps between beats, not a medical reading.")
                    .font(StrandFont.footnote).foregroundStyle(StrandPalette.textSecondary)
            }
        }
        // Nothing is read while nobody can see it; coming back to the app reads the latest.
        .task(id: scenePhase == .background ? nil : repo.refreshSeq) {
            guard scenePhase != .background else { return }
            await load()
            // Stress keeps up with the live heart rate while the app is open.
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60))
                if !Task.isCancelled { await stress.refresh(repo) }
            }
        }
        .sheet(isPresented: $breathing) {
            NavigationStack {
                BreathingView().background(StrandPalette.surfaceBase.ignoresSafeArea())
                    .livingSheetDone { breathing = false }
            }
        }
    }

    private var headline: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(StressNow.word(stress.level))
                .font(StrandFont.rounded(stress.level == nil ? 60 : 140, weight: .heavy))
                .lineLimit(1).minimumScaleFactor(0.5)
                .foregroundStyle((stress.level ?? 0) >= 2 ? StrandPalette.accent : StrandPalette.textPrimary)
            Text(sentence).font(.system(size: 18, weight: .semibold)).foregroundStyle(StrandPalette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var sentence: String {
        guard let latest = stress.latest, let level = latest.level else {
            return String(localized: "Wear your strap with NOOP connected. It needs about five minutes of heart rate in an hour, between 6:00 and 22:00.")
        }
        let value = StressTrace.formatLevel(level)
        let time = AppClock.hourMinuteFormatter().string(from: Date(timeIntervalSince1970: Double(latest.startTs)))
        guard let change = stress.change, abs(change) >= 0.4 else {
            return String(localized: "\(value) of 3 in the hour from \(time).")
        }
        return change > 0
            ? String(localized: "\(value) of 3 in the hour from \(time), and rising.")
            : String(localized: "\(value) of 3 in the hour from \(time), and easing.")
    }

    private var dayNote: String? {
        var parts: [String] = []
        if stress.highMinutes > 0 { parts.append(String(localized: "\(stress.highMinutes) minutes high today.")) }
        if let moving = stressActivityMaskedHoursCaption(stress.movingHours) { parts.append(moving) }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    private var weekCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Last \(week.count) days").font(StrandFont.headline).foregroundStyle(StrandPalette.textPrimary)
            HStack(alignment: .bottom, spacing: 0) {
                ForEach(week) { point in
                    VStack(spacing: 6) {
                        RoundedRectangle(cornerRadius: 4, style: .continuous).fill(Color.stress(point.value))
                            .frame(width: 32, height: CGFloat(min(3, max(0, point.value)) / 3) * 112 + 6)
                        Text(point.date.formatted(Self.weekday))
                            .font(.system(size: 13, weight: .semibold)).foregroundStyle(StrandPalette.textSecondary)
                    }
                    .frame(maxWidth: .infinity)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(point.date.formatted(Self.fullWeekday))
                    .accessibilityValue(StressTrace.formatLevel(point.value))
                }
            }
            .frame(height: 146, alignment: .bottom)
        }
        .padding(18).background(NoopPanelSurface(cornerRadius: 18))
    }

    // The trend stamps each day at midnight UTC, so it is read back in UTC.
    private static let utc = TimeZone(identifier: "UTC") ?? .current
    private static let weekday = Date.FormatStyle(timeZone: utc).weekday(.narrow)
    private static let fullWeekday = Date.FormatStyle(timeZone: utc).weekday(.wide)

    private func load() async {
        await stress.refresh(repo)
        let stored = await repo.series(key: "stress", source: "my-whoop")
        let days = repo.days
        let trend = await Task.detached(priority: .utility) {
            StressModel(days: days, stored: stored)?.fullTrend ?? []
        }.value
        let oldest = Date().addingTimeInterval(-7 * 86_400)
        week = trend.filter { $0.date >= oldest }.suffix(7).map { $0 }
    }
}
