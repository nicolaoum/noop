import SwiftUI
import StrandDesign

/// The steel heart. It heats up red with stress, beats at the live heart rate, and turns under a finger.
/// Owns the live state itself, so a new reading redraws only this view.
struct LivingHeart: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var live: LiveState
    @ObservedObject private var stress = StressNow.shared
    @ObservedObject private var motion = NoopMotionState.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var frame = Self.rest
    @State private var dragStart: Int?
    @State private var scale: CGFloat = 1
    @State private var rate = 0

    private static let frames = 17, rest = 7
    private var bpm: Int? { live.connected ? model.bpm : nil }
    /// Bluetooth keeps NOOP awake with the screen off, so the beat has to stop itself or it runs all day.
    private var beats: Bool { bpm != nil && scenePhase == .active && !motion.poseStill(reduceMotion) }

    var body: some View {
        ZStack {
            ZStack {
                metal("steel")
                metal("hot").opacity(bpm == nil ? 0 : stress.heat)
                    .animation(.easeInOut(duration: 1.4), value: stress.heat)
            }
            .opacity(bpm == nil ? 0.5 : 1)
            .scaleEffect(scale)
            VStack(spacing: -4) {
                Text(bpm.map(String.init) ?? "–")
                    .font(StrandFont.rounded(124, weight: .heavy))
                    .contentTransition(.numericText())
                    .animation(.easeOut(duration: 0.25), value: bpm)
                Text(bpm == nil ? "Strap not connected" : "beats per minute")
                    .font(.system(size: 14, weight: .bold))
            }
            .foregroundStyle(.white)
            .shadow(color: .black.opacity(0.85), radius: 10, y: 3)
            .offset(y: 4)
        }
        .frame(maxWidth: .infinity).frame(height: 330)
        .contentShape(Rectangle())
        .simultaneousGesture(turn)
        .onAppear { rate = bpm ?? 0 }
        .onChange(of: bpm) { _, new in rate = new ?? 0 }
        .task(id: beats) { await beat() }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(bpm.map { "Heart rate \($0) beats per minute" } ?? "Heart rate not available")
    }

    private func metal(_ name: String) -> some View {
        Image("\(name)-" + (frame < 10 ? "0" : "") + "\(frame)").resizable().scaledToFit()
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
        guard beats else { return }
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
