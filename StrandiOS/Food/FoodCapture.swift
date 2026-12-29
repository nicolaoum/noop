import SwiftUI
import AVFoundation
import Vision
import VisionKit
import StrandDesign

extension UIImage {
    /// A small JPEG to send. Redrawing also drops the original's metadata, including where it was taken.
    func foodUpload(longEdge: CGFloat = 1280) -> Data? {
        let longest = max(size.width, size.height)
        guard longest > 0 else { return nil }
        let factor = min(1, longEdge / longest)
        let target = CGSize(width: max(1, (size.width * factor).rounded()), height: max(1, (size.height * factor).rounded()))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: target, format: format)
            .image { _ in draw(in: CGRect(origin: .zero, size: target)) }
            .jpegData(compressionQuality: 0.8)
    }
}

/// The system camera. Calls back with nil when the user cancels.
struct FoodCamera: UIViewControllerRepresentable {
    let onImage: (UIImage?) -> Void

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: UIImagePickerController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(onImage: onImage) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let onImage: (UIImage?) -> Void
        init(onImage: @escaping (UIImage?) -> Void) { self.onImage = onImage }

        func imagePickerController(_ picker: UIImagePickerController,
                                   didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            onImage(info[.originalImage] as? UIImage)
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { onImage(nil) }
    }
}

/// Live barcode camera. Reports the first food barcode it reads.
private struct BarcodeScanner: UIViewControllerRepresentable {
    let onCode: (String) -> Void

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(
            recognizedDataTypes: [.barcode(symbologies: [.ean13, .ean8, .upce])],
            qualityLevel: .balanced, isHighlightingEnabled: true)
        scanner.delegate = context.coordinator
        return scanner
    }

    func updateUIViewController(_ scanner: DataScannerViewController, context: Context) {
        if !scanner.isScanning { try? scanner.startScanning() }
    }

    static func dismantleUIViewController(_ scanner: DataScannerViewController, coordinator: Coordinator) {
        scanner.stopScanning()
    }

    func makeCoordinator() -> Coordinator { Coordinator(onCode: onCode) }

    @MainActor
    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        let onCode: (String) -> Void
        init(onCode: @escaping (String) -> Void) { self.onCode = onCode }

        func dataScanner(_ dataScanner: DataScannerViewController, didAdd addedItems: [RecognizedItem],
                         allItems: [RecognizedItem]) {
            for case .barcode(let code) in addedItems {
                if let value = code.payloadStringValue { onCode(value); return }
            }
        }
    }
}

/// Scan or type a barcode, look the product up, choose how much.
struct FoodBarcodeSheet: View {
    let onItem: (FoodItem) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var cameraReady = false
    @State private var typed = ""
    @State private var product: FoodProduct?
    @State private var grams = 100.0
    @State private var looking = false
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let product { found(product) } else { search }
                    if let problem {
                        Text(verbatim: problem).font(StrandFont.subhead).foregroundStyle(StrandPalette.statusCritical)
                    }
                }
                .padding(16)
            }
            .background(StrandPalette.surfaceBase.ignoresSafeArea())
            .navigationTitle("Barcode").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .task {
            guard DataScannerViewController.isSupported else { return }
            let allowed = await AVCaptureDevice.requestAccess(for: .video)
            cameraReady = allowed && DataScannerViewController.isAvailable
        }
    }

    @ViewBuilder private var search: some View {
        if cameraReady {
            BarcodeScanner { look($0) }
                .frame(height: 300)
                .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        } else {
            Text("To scan, allow the camera for NOOP in the Settings app. You can also type the number below.")
                .font(StrandFont.subhead).foregroundStyle(StrandPalette.textSecondary)
        }
        if looking { ProgressView().frame(maxWidth: .infinity) }
        TextField("Barcode number", text: $typed).keyboardType(.numberPad).padding(12)
            .background(NoopPanelSurface(cornerRadius: 14))
        NoopButton("Look it up", systemImage: "magnifyingglass", kind: .secondary, fullWidth: true) { look(typed) }
        Text("Only the barcode number is sent, to Open Food Facts. Products you've looked up before work offline.")
            .font(StrandFont.footnote).foregroundStyle(StrandPalette.textTertiary)
    }

    @ViewBuilder private func found(_ product: FoodProduct) -> some View {
        let item = product.item(grams: grams)
        NoopCard {
            VStack(alignment: .leading, spacing: 12) {
                Text(verbatim: product.name).font(StrandFont.headline).foregroundStyle(StrandPalette.textPrimary)
                FoodNumberField(label: "How much did you have?", unit: "g / ml", value: $grams)
                Text("\(FoodFormat.whole(item.kcal)) kcal · \(FoodFormat.whole(item.proteinG)) g protein")
                    .font(StrandFont.body).foregroundStyle(StrandPalette.textPrimary)
            }
        }
        NoopButton("Continue", kind: .primary, fullWidth: true) { if grams > 0 { onItem(item) } }
        NoopButton("Scan something else", kind: .tertiary, fullWidth: true) { self.product = nil }
        Text("Product data from Open Food Facts, entered by volunteers. Check it against the label.")
            .font(StrandFont.footnote).foregroundStyle(StrandPalette.textTertiary)
    }

    private func look(_ raw: String) {
        guard !looking, product == nil else { return }
        guard let code = FoodLookup.cleaned(raw) else {
            problem = FoodLookupError.badBarcode.localizedDescription
            return
        }
        problem = nil
        if let known = FoodStore.shared.file.products[code] { show(known); return }
        looking = true
        Task { @MainActor in
            do {
                let result = try await FoodLookup.fetch(code)
                FoodStore.shared.remember(result)
                show(result)
            } catch {
                problem = error.localizedDescription
            }
            looking = false
        }
    }

    private func show(_ result: FoodProduct) {
        grams = result.servingG ?? 100
        product = result
        StrandHaptic.success.play()
    }
}
