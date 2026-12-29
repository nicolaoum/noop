import SwiftUI
import StrandDesign

/// A number box bound to a Double. Commits on every keystroke, so tapping Save never loses the last edit.
struct FoodNumberField: View {
    let label: LocalizedStringKey
    let unit: String
    @Binding var value: Double
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(StrandFont.caption).foregroundStyle(StrandPalette.textSecondary)
            HStack(spacing: 4) {
                TextField("0", text: $text).keyboardType(.decimalPad).focused($focused)
                    .font(StrandFont.bodyNumber)
                Text(verbatim: unit).font(StrandFont.caption).foregroundStyle(StrandPalette.textTertiary)
            }
            .padding(10)
            .background(StrandPalette.surfaceInset, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .onAppear { text = FoodFormat.input(value) }
        .onChange(of: text) { _, new in
            guard focused else { return }
            if new.isEmpty { value = 0 } else if let parsed = FoodFormat.parse(new) { value = parsed }
        }
        .onChange(of: value) { _, new in if !focused { text = FoodFormat.input(new) } }
        .onChange(of: focused) { _, on in if !on { text = FoodFormat.input(value) } }
    }
}

/// The photo, an optional note, and the request to Claude. Asks for the API key the first time.
struct FoodEstimateSheet: View {
    let image: UIImage
    let onResult: ([FoodItem]) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var note = ""
    @State private var key = ""
    @State private var editingKey = FoodKeyStore.read() == nil
    @State private var working: Task<Void, Never>?
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Image(uiImage: image).resizable().scaledToFill()
                        .frame(maxWidth: .infinity).frame(height: 240)
                        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                        .accessibilityLabel("Your food photo")
                    if editingKey { keySection } else { noteSection }
                    if let problem {
                        Text(verbatim: problem).font(StrandFont.subhead).foregroundStyle(StrandPalette.statusCritical)
                    }
                }
                .padding(16)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(StrandPalette.surfaceBase.ignoresSafeArea())
            .navigationTitle("Estimate").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    if !editingKey { Button("API key") { editingKey = true }.disabled(working != nil) }
                }
            }
        }
        .onDisappear { working?.cancel() }
    }

    private var noteSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            TextField("Note, for example: 200 g chicken, cooked in oil", text: $note, axis: .vertical)
                .lineLimit(1...4).padding(12)
                .background(NoopPanelSurface(cornerRadius: 14))
            Text("This photo and your note are sent to Anthropic. Nothing else is, and the photo isn't kept in the diary.")
                .font(StrandFont.footnote).foregroundStyle(StrandPalette.textTertiary)
            if working == nil {
                NoopButton("Estimate calories", systemImage: "sparkles", kind: .primary, fullWidth: true) { start() }
            } else {
                HStack(spacing: 10) { ProgressView(); Text("Looking at your food…").font(StrandFont.subhead) }
                    .frame(maxWidth: .infinity).padding(.vertical, 12)
            }
        }
    }

    private var keySection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Claude API key").font(StrandFont.headline).foregroundStyle(StrandPalette.textPrimary)
            SecureField("sk-ant-…", text: $key)
                .textInputAutocapitalization(.never).autocorrectionDisabled().padding(12)
                .background(NoopPanelSurface(cornerRadius: 14))
            Text("Create one in the Claude Console. It's stored in this iPhone's Keychain and used only for food photos.")
                .font(StrandFont.footnote).foregroundStyle(StrandPalette.textTertiary)
            NoopButton("Save key", kind: .primary, fullWidth: true) {
                guard !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    problem = String(localized: "Paste your key first.")
                    return
                }
                if FoodKeyStore.save(key) {
                    key = ""
                    problem = nil
                    editingKey = false
                } else {
                    problem = String(localized: "The key couldn't be saved. Try again.")
                }
            }
        }
    }

    private func start() {
        problem = nil
        guard let jpeg = image.foodUpload() else {
            problem = String(localized: "That photo couldn't be prepared. Try another one.")
            return
        }
        let note = self.note
        working = Task { @MainActor in
            do {
                let items = try await FoodVision.estimate(jpeg: jpeg, note: note)
                guard !Task.isCancelled else { return }
                onResult(items)
            } catch {
                guard !Task.isCancelled else { return }
                problem = error.localizedDescription
            }
            working = nil
        }
    }
}

/// Check and correct before anything reaches the diary.
struct FoodEditSheet: View {
    @State var entry: FoodEntry
    let onSave: (FoodEntry, _ mealName: String?) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var keepAsMeal = false

    init(entry: FoodEntry, onSave: @escaping (FoodEntry, _ mealName: String?) -> Void) {
        _entry = State(initialValue: entry)
        self.onSave = onSave
    }

    private var named: [FoodItem] {
        entry.items.filter { !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    NoopCard {
                        VStack(alignment: .leading, spacing: 8) {
                            TextField("Meal name", text: $entry.title).font(StrandFont.headline)
                            Text("\(FoodFormat.whole(entry.totals.kcal)) kcal · \(FoodFormat.whole(entry.totals.proteinG)) g protein")
                                .font(StrandFont.subhead).foregroundStyle(StrandPalette.textSecondary)
                        }
                    }
                    ForEach($entry.items) { $item in itemCard($item) }
                    NoopButton("Add another food", systemImage: "plus", kind: .tertiary, fullWidth: true) {
                        entry.items.append(FoodItem(name: "", grams: nil, kcal: 0, proteinG: 0, carbsG: 0, fatG: 0))
                    }
                    Toggle("Keep as a saved meal", isOn: $keepAsMeal).tint(StrandPalette.accent)
                    if named.isEmpty {
                        Text("Give at least one food a name to save.")
                            .font(StrandFont.footnote).foregroundStyle(StrandPalette.textTertiary)
                    }
                }
                .padding(16)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(StrandPalette.surfaceBase.ignoresSafeArea())
            .navigationTitle("Check and save").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        var saved = entry
                        saved.items = named
                        if saved.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            saved.title = named.map(\.name).prefix(3).joined(separator: ", ")
                        }
                        onSave(saved, keepAsMeal ? saved.title : nil)
                    }
                    .disabled(named.isEmpty)
                }
            }
        }
    }

    private func itemCard(_ item: Binding<FoodItem>) -> some View {
        // Changing a known weight rescales the food; typing a first weight only records it.
        let grams = Binding<Double>(
            get: { item.wrappedValue.grams ?? 0 },
            set: { new in
                guard new > 0 else { return }
                if item.wrappedValue.grams == nil { item.wrappedValue.grams = new }
                else { item.wrappedValue = item.wrappedValue.scaled(toGrams: new) }
            })
        let id = item.wrappedValue.id
        return NoopCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    TextField("Food name", text: item.name).font(StrandFont.body)
                    Button(role: .destructive) { entry.items.removeAll { $0.id == id } } label: {
                        Image(systemName: "trash").foregroundStyle(StrandPalette.textTertiary).frame(width: 40, height: 40)
                    }
                    .buttonStyle(.plain).accessibilityLabel("Remove this food")
                }
                HStack(spacing: 10) {
                    FoodNumberField(label: "Weight", unit: "g", value: grams)
                    FoodNumberField(label: "Calories", unit: "kcal", value: item.kcal)
                }
                HStack(spacing: 10) {
                    FoodNumberField(label: "Protein", unit: "g", value: item.proteinG)
                    FoodNumberField(label: "Carbs", unit: "g", value: item.carbsG)
                    FoodNumberField(label: "Fat", unit: "g", value: item.fatG)
                }
            }
        }
    }
}

struct FoodGoalsSheet: View {
    let onSave: (FoodGoals) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var kcal: Double
    @State private var protein: Double

    init(goals: FoodGoals, onSave: @escaping (FoodGoals) -> Void) {
        _kcal = State(initialValue: goals.kcal ?? 0)
        _protein = State(initialValue: goals.proteinG ?? 0)
        self.onSave = onSave
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 16) {
                FoodNumberField(label: "Calories per day", unit: "kcal", value: $kcal)
                FoodNumberField(label: "Protein per day", unit: "g", value: $protein)
                Text("Leave a box empty for no goal.").font(StrandFont.footnote)
                    .foregroundStyle(StrandPalette.textTertiary)
                Spacer()
            }
            .padding(16)
            .background(StrandPalette.surfaceBase.ignoresSafeArea())
            .navigationTitle("Daily goals").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        onSave(FoodGoals(kcal: kcal > 0 ? kcal : nil, proteinG: protein > 0 ? protein : nil))
                    }
                }
            }
        }
        .presentationDetents([.medium])
    }
}
