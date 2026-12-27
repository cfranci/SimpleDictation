import SwiftUI
import Cocoa
import CoreAudio

/// A small live-animated preview of the recording dot with the current style.
struct DotPreview: View {
    @ObservedObject var store: DictationSettingsStore
    /// false shows the idle look, so the idle opacity can be judged too.
    var recording: Bool = true

    var body: some View {
        GeometryReader { geo in
            let side = min(geo.size.width, geo.size.height)
            TimelineView(.animation) { timeline in
                let t = timeline.date.timeIntervalSinceReferenceDate
                // Same rate as the real indicator: 3.6 rad/s at 1×.
                let phase = (t * 3.6 * store.dotSpeed).truncatingRemainder(dividingBy: .pi * 2)
                IndicatorPreview(recording: recording, phase: CGFloat(phase),
                                 level: CGFloat(0.35 + 0.3 * sin(t * 2.6)))
                    // The real view is the circle plus its padding and a label strip.
                    .frame(width: max(20, side - 14), height: max(34, side))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }
}

/// Hosts the real floating-indicator view, so the preview is drawn by the exact
/// code that draws the indicator on screen: ring, mic glyph, opacity and all.
struct IndicatorPreview: NSViewRepresentable {
    var recording: Bool
    var phase: CGFloat
    var level: CGFloat

    func makeNSView(context: Context) -> MicPillView { MicPillView(frame: .zero) }

    func updateNSView(_ view: MicPillView, context: Context) {
        view.isRecording = recording
        view.effectPhase = phase
        view.audioLevel = recording ? level : 0
        view.needsDisplay = true
    }
}
