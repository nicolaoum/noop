import SwiftUI
import StrandDesign

/// The 3D heart. It beats at the live heart rate and turns under a finger.
/// Owns the live state itself, so a new reading redraws only this view.
struct LivingHeart: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var live: LiveState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var frame = Self.rest
    @State private var dragStart: Int?
    @State private var scale: CGFloat = 1
    @State private var rate = 0

    private static let frames = 17, rest = 7
    private var bpm: Int? { live.connected ? model.bpm : nil }

    var body: some View {
        ZStack {
            Image("heart-" + (frame < 10 ? "0" : "") + "\(frame)")
                .resizable().scaledToFit()
                .saturation(bpm == nil ? 0.35 : 1)
                .opacity(bpm == nil ? 0.75 : 1)
                .shadow(color: Color(hex: "#96103C").opacity(0.3), radius: 18, y: 20)
                .scaleEffect(scale)
            VStack(spacing: -4) {
                Text(bpm.map(String.init) ?? "–")
                    .font(StrandFont.rounded(88, weight: .heavy))
                    .contentTransition(.numericText())
                    .animation(.easeOut(duration: 0.25), value: bpm)
                Text(bpm == nil ? "Strap not connected" : "beats per minute")
                    .font(StrandFont.rounded(14, weight: .bold))
            }
            .foregroundStyle(.white)
            .shadow(color: Color(hex: "#780028").opacity(0.6), radius: 8, y: 3)
            .offset(y: 4)
        }
        .frame(maxWidth: .infinity).frame(height: 318)
        .contentShape(Rectangle())
        .simultaneousGesture(turn)
        .onAppear { rate = bpm ?? 0 }
        .onChange(of: bpm) { _, new in rate = new ?? 0 }
        .task(id: bpm == nil || reduceMotion) { await beat() }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(bpm.map { "Heart rate \($0) beats per minute" } ?? "Heart rate not available")
    }

    private var turn: some Gesture {
        DragGesture(minimumDistance: 14)
            .onChanged { drag in
                guard abs(drag.translation.width) > abs(drag.translation.height) || dragStart != nil else { return }
                let start = dragStart ?? frame
                dragStart = start
                frame = min(Self.frames - 1, max(0, start + Int(drag.translation.width / 13)))
            }
            .onEnded { _ in
                dragStart = nil
                Task { @MainActor in
                    while dragStart == nil, frame != Self.rest {
                        frame += frame < Self.rest ? 1 : -1
                        try? await Task.sleep(nanoseconds: 28_000_000)
                    }
                }
            }
    }

    /// One quick squeeze per beat, paced by the latest reading.
    private func beat() async {
        scale = 1
        guard bpm != nil, !reduceMotion else { return }
        while !Task.isCancelled {
            let interval = 60 / Double(min(220, max(35, rate)))
            withAnimation(.easeOut(duration: 0.1)) { scale = 1.05 }
            do {
                try await Task.sleep(nanoseconds: 110_000_000)
                withAnimation(.spring(response: 0.32, dampingFraction: 0.55)) { scale = 1 }
                try await Task.sleep(nanoseconds: UInt64(max(0.12, interval - 0.11) * 1_000_000_000))
            } catch { return }
        }
    }
}
