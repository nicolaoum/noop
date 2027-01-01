import SwiftUI
import StrandDesign
import StrandAnalytics

/// Today: your heart, your stress, then everything else.
struct LivingHome: View {
    let openStress: () -> Void
    let openFood: () -> Void

    @EnvironmentObject private var repo: Repository
    @Environment(\.scenePhase) private var scenePhase
    @EnvironmentObject private var profile: ProfileStore
    @EnvironmentObject private var ble: BLEManager
    @EnvironmentObject private var router: NavRouter
    @ObservedObject private var stress = StressNow.shared
    @ObservedObject private var food = FoodStore.shared
    @AppStorage(UnitPrefs.effortScaleKey) private var effortScaleRaw = EffortScale.hundred.rawValue
    @State private var charge: (value: Double, carried: Bool)?
    @State private var effort: Double?
    @State private var rest: Double?
    @State private var showSettings = false

    private var effortScale: EffortScale { EffortScale(rawValue: effortScaleRaw) ?? .hundred }

    var body: some View {
        ScreenScaffold(title: "Today", onRefresh: { ble.syncNow(); await repo.refresh(); await load() },
                       trailing: { headerButtons }) {
            VStack(spacing: 14) {
                LivingHeart().padding(.top, -14)
                HealthAlertBanner()
                stressCard
                HStack(spacing: 10) {
                    score(charge?.carried == true ? String(localized: "Last charge") : String(localized: "Charge"),
                          charge.map { whole($0.value) }, charge?.value, HeroRingMetric.charge)
                    score(String(localized: "Effort"), effort.map { effortScale == .whoop ? UnitFormatter.effortDisplay($0, scale: .whoop) : whole($0) },
                          effort, HeroRingMetric.effort)
                    score(String(localized: "Rest"), rest.map(whole), rest, HeroRingMetric.rest)
                }
                foodCard
                ActiveWorkoutIndicatorSection(showStart: true)
                NavigationLink { LiquidTodayView() } label: {
                    HStack {
                        Text("All of today's numbers").font(StrandFont.headline)
                        Spacer()
                        Image(systemName: "chevron.right").font(.system(size: 13, weight: .bold))
                    }
                    .foregroundStyle(StrandPalette.textPrimary)
                    .padding(18).background(NoopPanelSurface(cornerRadius: 18))
                }
                .buttonStyle(LiquidPressStyle())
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
        .sheet(isPresented: $showSettings) {
            NavigationStack {
                SettingsView().background(StrandPalette.surfaceBase.ignoresSafeArea())
                    .livingSheetDone { showSettings = false }
            }
        }
    }

    private var headerButtons: some View {
        HStack(spacing: 10) {
            Button { router.requestQuickActions() } label: {
                Image(systemName: "plus").font(.system(size: 18, weight: .bold)).foregroundStyle(StrandPalette.textPrimary)
                    .frame(width: 44, height: 44).background(NoopPanelSurface(cornerRadius: 22))
            }
            .accessibilityLabel("Quick actions")
            Button { showSettings = true } label: {
                ProfileAvatarView(imageData: profile.avatarImageData, size: 40).frame(width: 44, height: 44)
            }
            .accessibilityLabel("Profile and settings")
        }
        .buttonStyle(.plain)
    }

    private var stressCard: some View {
        Button(action: openStress) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .bottom) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text("Stress").font(.system(size: 15, weight: .semibold)).foregroundStyle(StrandPalette.textSecondary)
                        Text(StressNow.word(stress.level)).font(StrandFont.rounded(stress.level == nil ? 32 : 46, weight: .heavy))
                            .foregroundStyle((stress.level ?? 0) >= 2 ? StrandPalette.accent : StrandPalette.textPrimary)
                    }
                    Spacer()
                    if let level = stress.level {
                        HStack(alignment: .firstTextBaseline, spacing: 4) {
                            Text(verbatim: StressTrace.formatLevel(level)).font(StrandFont.rounded(46, weight: .heavy))
                            Text("of 3").font(.system(size: 15, weight: .semibold)).foregroundStyle(StrandPalette.textSecondary)
                        }
                    }
                }
                if stress.level == nil {
                    Text("It appears once NOOP has a few minutes of heart rate from your strap.")
                        .font(StrandFont.subhead).foregroundStyle(StrandPalette.textSecondary)
                        .multilineTextAlignment(.leading)
                } else {
                    StressBars(hours: stress.hours).frame(height: 116)
                }
            }
            .foregroundStyle(StrandPalette.textPrimary)
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(NoopPanelSurface(cornerRadius: 18))
        }
        .buttonStyle(LiquidPressStyle())
        .accessibilityHint("Opens Stress")
    }

    private var foodCard: some View {
        let totals = food.totals(on: Repository.localDayKey(Date()))
        return Button(action: openFood) {
            HStack(spacing: 14) {
                Image(systemName: "fork.knife").font(.system(size: 20, weight: .bold)).foregroundStyle(.white)
                    .frame(width: 50, height: 50)
                    .background(RoundedRectangle(cornerRadius: 13, style: .continuous).fill(Color.ironRed))
                VStack(alignment: .leading, spacing: 1) {
                    Text(totals.kcal > 0 ? String(localized: "\(FoodFormat.whole(totals.kcal)) kcal eaten")
                                         : String(localized: "Nothing eaten yet")).font(StrandFont.headline)
                    Text(totals.kcal > 0 ? String(localized: "\(FoodFormat.whole(totals.proteinG)) g protein")
                                         : String(localized: "Photograph your first meal"))
                        .font(StrandFont.subhead).foregroundStyle(StrandPalette.textSecondary)
                }
                Spacer(minLength: 0)
            }
            .foregroundStyle(StrandPalette.textPrimary)
            .padding(14).background(NoopPanelSurface(cornerRadius: 18))
        }
        .buttonStyle(LiquidPressStyle())
        .accessibilityHint("Opens Food")
    }

    private func score(_ name: String, _ value: String?, _ level: Double?, _ metric: String) -> some View {
        NavigationLink(value: TabRoute.metric(metric)) {
            ScorePlate(name: name, value: value ?? "–", fill: (level ?? 0) / 100)
        }
        .buttonStyle(LiquidPressStyle())
    }

    private func whole(_ value: Double) -> String { String(Int(value.rounded())) }

    /// The same numbers, by the same rules, as the full Today screen.
    private func load() async {
        let today = repo.today
        let key = today?.day ?? Repository.logicalDayKey(Date())
        if let value = today?.recovery {
            charge = (value, false)
        } else if let prior = repo.days.last(where: { $0.recovery != nil && $0.day < key }), let value = prior.recovery,
                  !TodayView.isCarryStale(priorDayKey: prior.day, todayKey: key) {
            charge = (value, true)
        } else {
            charge = nil
        }
        await stress.refresh(repo)

        let series = await repo.exploreSeries(key: "sleep_performance", source: "my-whoop")
        rest = TodayView.freshRestScore(todayValue: series.last(where: { $0.day == key })?.value,
                                        lastDay: series.last?.day, lastValue: series.last?.value,
                                        isTodaySelected: true, todayKey: key)

        let from = Int(Calendar.current.startOfDay(for: Date()).timeIntervalSince1970)
        let hr = await repo.hrSamples(from: from, to: Int(Date().timeIntervalSince1970), limit: 200_000)
        let maxHR = profile.effortHRmax, sex = profile.sex, method = PuffinExperiment.effortMethod
        let restingHR = today?.restingHr.map(Double.init) ?? StrainScorer.defaultRestingHR
        let live = await Task.detached(priority: .utility) {
            StrainScorer.strain(hr, maxHR: maxHR, restingHR: restingHR, method: method, sex: sex)
        }.value
        effort = StrainScorer.effectiveEffort(live: live, stored: today?.strain)
    }
}

extension View {
    /// Inline title bar with a Done button, for a screen shown as a sheet.
    func livingSheetDone(_ done: @escaping () -> Void) -> some View {
        navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done", action: done).foregroundStyle(StrandPalette.accent)
                }
            }
    }
}
