import SwiftUI
import PhotosUI
import StrandDesign

/// The Food tab: one day of eating against your own goals, and four ways to add to it.
struct FoodView: View {
    @EnvironmentObject private var repo: Repository
    @ObservedObject private var store = FoodStore.shared

    @State private var dayOffset = 0
    @State private var sheet: FoodSheet?
    @State private var pickingPhoto = false
    @State private var photoItem: PhotosPickerItem?
    @State private var photoFailed = false

    private var date: Date { Calendar.current.date(byAdding: .day, value: dayOffset, to: Date()) ?? Date() }
    private var day: String { Repository.localDayKey(date) }
    private var totals: FoodTotals { store.totals(on: day) }

    var body: some View {
        ScreenScaffold(title: "Food", topBackground: liquidScaffoldSky()) {
            VStack(alignment: .leading, spacing: NoopMetrics.sectionGap) {
                dayBar
                summaryCard
                addButtons
                if store.saveFailed {
                    Text("That change couldn't be saved. Check your iPhone's free space.")
                        .font(StrandFont.subhead).foregroundStyle(StrandPalette.statusCritical)
                }
                diarySection
                if !store.file.meals.isEmpty { mealsSection }
                Text("Photo results are estimates. Check the portions before you save.")
                    .font(StrandFont.footnote).foregroundStyle(StrandPalette.textTertiary)
            }
        }
        .photosPicker(isPresented: $pickingPhoto, selection: $photoItem, matching: .images)
        .onChange(of: photoItem) { _, item in
            guard let item else { return }
            photoItem = nil
            Task {
                if let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data) {
                    sheet = .estimate(image)
                } else {
                    photoFailed = true
                }
            }
        }
        .alert("Couldn't open that photo", isPresented: $photoFailed) { Button("OK", role: .cancel) {} }
        .sheet(item: $sheet) { sheetContent($0) }
    }

    // MARK: Day and totals

    private var dayBar: some View {
        HStack {
            Button { dayOffset -= 1 } label: { Image(systemName: "chevron.left").frame(width: 44, height: 44) }
                .accessibilityLabel("Previous day")
            Spacer()
            Text(dayOffset == 0 ? String(localized: "Today")
                 : dayOffset == -1 ? String(localized: "Yesterday")
                 : date.formatted(.dateTime.weekday(.wide).day().month()))
                .font(StrandFont.headline).foregroundStyle(StrandPalette.textPrimary)
            Spacer()
            Button { dayOffset += 1 } label: { Image(systemName: "chevron.right").frame(width: 44, height: 44) }
                .disabled(dayOffset >= 0)
                .opacity(dayOffset >= 0 ? 0.3 : 1)
                .accessibilityLabel("Next day")
        }
        .foregroundStyle(StrandPalette.accent)
    }

    private var summaryCard: some View {
        let goals = store.file.goals
        return NoopCard {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(verbatim: FoodFormat.whole(totals.kcal))
                        .font(StrandFont.rounded(46, weight: .semibold)).foregroundStyle(StrandPalette.textPrimary)
                    Text(goals.kcal.map { String(localized: "of \(FoodFormat.whole($0)) kcal") } ?? "kcal")
                        .font(StrandFont.subhead).foregroundStyle(StrandPalette.textSecondary)
                    Spacer()
                    Button(goals.kcal == nil && goals.proteinG == nil ? "Set goals" : "Goals") { sheet = .goals }
                        .font(StrandFont.subhead).foregroundStyle(StrandPalette.accent)
                }
                if let goal = goals.kcal, goal > 0 { bar(totals.kcal / goal, StrandPalette.accent) }
                HStack(alignment: .top, spacing: 12) {
                    macro("Protein", totals.proteinG, goal: goals.proteinG)
                    macro("Carbs", totals.carbsG, goal: nil)
                    macro("Fat", totals.fatG, goal: nil)
                }
                if let burned = repo.days.first(where: { $0.day == day })?.activeKcalEst, burned > 0 {
                    Text("About \(FoodFormat.whole(burned)) kcal burned through activity (estimate)")
                        .font(StrandFont.caption).foregroundStyle(StrandPalette.textTertiary)
                }
            }
        }
    }

    private func bar(_ fraction: Double, _ tint: Color) -> some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(tint.opacity(0.14))
                Capsule().fill(tint).frame(width: geo.size.width * CGFloat(min(1, max(0, fraction))))
            }
        }
        .frame(height: 8)
        .accessibilityHidden(true)
    }

    private func macro(_ name: LocalizedStringKey, _ value: Double, goal: Double?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(name).font(StrandFont.caption).foregroundStyle(StrandPalette.textSecondary)
            Text(verbatim: "\(FoodFormat.whole(value)) g").font(StrandFont.number(20))
                .foregroundStyle(StrandPalette.textPrimary)
            if let goal, goal > 0 {
                bar(value / goal, StrandPalette.effortColor)
                Text("of \(FoodFormat.whole(goal)) g").font(StrandFont.caption)
                    .foregroundStyle(StrandPalette.textTertiary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Adding

    private var addButtons: some View {
        VStack(spacing: NoopMetrics.gap) {
            NoopButton("Take a photo", systemImage: "camera.fill", kind: .primary, fullWidth: true) {
                if UIImagePickerController.isSourceTypeAvailable(.camera) { sheet = .camera } else { pickingPhoto = true }
            }
            HStack(spacing: NoopMetrics.gap) {
                NoopButton("Library", systemImage: "photo", kind: .secondary, fullWidth: true) { pickingPhoto = true }
                NoopButton("Barcode", systemImage: "barcode.viewfinder", kind: .secondary, fullWidth: true) { sheet = .barcode }
            }
            NoopButton("Add by hand", systemImage: "square.and.pencil", kind: .tertiary, fullWidth: true) {
                sheet = .edit(draft([FoodItem(name: "", grams: nil, kcal: 0, proteinG: 0, carbsG: 0, fatG: 0)], .manual))
            }
        }
    }

    private func draft(_ items: [FoodItem], _ source: FoodSource, title: String? = nil) -> FoodEntry {
        FoodEntry(day: day, title: title ?? items.map(\.name).filter { !$0.isEmpty }.prefix(3).joined(separator: ", "),
                  items: items, source: source)
    }

    // MARK: Lists

    private var diarySection: some View {
        let entries = store.entries(on: day)
        return VStack(alignment: .leading, spacing: NoopMetrics.gap) {
            Text("Eaten").font(StrandFont.headline).foregroundStyle(StrandPalette.textPrimary)
            if entries.isEmpty {
                NoopCard { Text("Nothing logged yet.").font(StrandFont.subhead).foregroundStyle(StrandPalette.textTertiary) }
            }
            ForEach(entries) { entry in
                row(entry.title, entry.totals) { sheet = .edit(entry) } delete: {
                    store.deleteEntry(entry.id)
                    bank(entry.day)
                }
            }
        }
    }

    private var mealsSection: some View {
        VStack(alignment: .leading, spacing: NoopMetrics.gap) {
            Text("Saved meals").font(StrandFont.headline).foregroundStyle(StrandPalette.textPrimary)
            ForEach(store.file.meals) { meal in
                row(meal.name, meal.totals, icon: "plus.circle.fill") {
                    store.save(draft(meal.items, .saved, title: meal.name))
                    bank(day)
                    StrandHaptic.commit.play()
                } delete: { store.deleteMeal(meal.id) }
            }
        }
    }

    private func row(_ title: String, _ totals: FoodTotals, icon: String? = nil,
                     action: @escaping () -> Void, delete: @escaping () -> Void) -> some View {
        NoopCard {
            HStack(spacing: 12) {
                Button(action: action) {
                    HStack(spacing: 12) {
                        if let icon { Image(systemName: icon).foregroundStyle(StrandPalette.accent) }
                        VStack(alignment: .leading, spacing: 3) {
                            Text(title.isEmpty ? String(localized: "Meal") : title)
                                .font(StrandFont.body).foregroundStyle(StrandPalette.textPrimary)
                                .lineLimit(2).multilineTextAlignment(.leading)
                            Text("\(FoodFormat.whole(totals.kcal)) kcal · \(FoodFormat.whole(totals.proteinG)) g protein")
                                .font(StrandFont.caption).foregroundStyle(StrandPalette.textSecondary)
                        }
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                Button(role: .destructive, action: delete) {
                    Image(systemName: "trash").foregroundStyle(StrandPalette.textTertiary).frame(width: 40, height: 40)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Delete \(title)")
            }
        }
    }

    /// Keep Explore and the NOOP backup in step with the diary. A day left empty is removed, not zeroed.
    private func bank(_ day: String) {
        let totals = store.entries(on: day).isEmpty ? nil : store.totals(on: day)
        Task { await repo.bankFoodTotals(totals, day: day) }
    }

    // MARK: Sheets

    @ViewBuilder private func sheetContent(_ which: FoodSheet) -> some View {
        switch which {
        case .camera:
            FoodCamera { image in sheet = image.map { FoodSheet.estimate($0) } }.ignoresSafeArea()
        case .estimate(let image):
            FoodEstimateSheet(image: image) { sheet = .edit(draft($0, .photo)) }
        case .barcode:
            FoodBarcodeSheet { sheet = .edit(draft([$0], .barcode)) }
        case .edit(let entry):
            FoodEditSheet(entry: entry) { saved, mealName in
                store.save(saved)
                if let mealName { store.saveMeal(name: mealName, items: saved.items) }
                bank(saved.day)
                sheet = nil
            }
        case .goals:
            FoodGoalsSheet(goals: store.file.goals) { store.setGoals($0); sheet = nil }
        }
    }
}

private enum FoodSheet: Identifiable {
    case camera, barcode, goals
    case estimate(UIImage)
    case edit(FoodEntry)

    var id: String {
        switch self {
        case .camera: return "camera"
        case .barcode: return "barcode"
        case .goals: return "goals"
        case .estimate(let image): return "estimate-\(ObjectIdentifier(image).hashValue)"
        case .edit(let entry): return "edit-\(entry.id)"
        }
    }
}
