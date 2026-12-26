import Foundation

// MARK: - Engine catalog

/// Static description of every dictation engine, so the picker and onboarding can
/// share one source of truth. Mirrors the tags/ids in the status bar menu's setEngine.
enum EngineCatalog {
    struct Engine { let id: String; let title: String; let blurb: String; let needs14: Bool; let recommended: Bool; let large: Bool }

    static let all: [Engine] = [
        .init(id: "apple",   title: "Apple Speech",
              blurb: "Built-in system dictation. Fast and always available; needs Speech Recognition permission.", needs14: false, recommended: true, large: false),
        .init(id: "whistle", title: "Whistle — 17 MB, on-device",
              blurb: "Tiny bundled model. CPU-only, no download, works on any Mac. Great low-footprint default.", needs14: false, recommended: true, large: false),
        .init(id: "whisper-tiny",   title: "Whisper Tiny (~40 MB)",
              blurb: "Smallest Whisper. Fast, lower accuracy. Downloads on first use.", needs14: true, recommended: false, large: false),
        .init(id: "whisper-base",   title: "Whisper Base (~140 MB)",
              blurb: "Small Whisper with a nice speed/accuracy balance.", needs14: true, recommended: true, large: false),
        .init(id: "whisper-small",  title: "Whisper Small (~460 MB)",
              blurb: "More accurate Whisper, a bit slower.", needs14: true, recommended: false, large: false),
        .init(id: "whisper-medium", title: "Whisper Medium (~1.5 GB)",
              blurb: "High-accuracy Whisper. Large download, heavier to run.", needs14: true, recommended: false, large: true),
        .init(id: "distil-large-v3", title: "Distil-Whisper Large v3 (~594 MB)",
              blurb: "Distilled large model — near-large accuracy, much faster.", needs14: true, recommended: false, large: true),
        .init(id: "distil-large-v3-turbo", title: "Distil-Whisper Large v3 Turbo (~600 MB)",
              blurb: "Turbo distilled large — fastest of the large-class Whispers.", needs14: true, recommended: false, large: true),
        .init(id: "whisper-large-v3-turbo", title: "Whisper Large v3 Turbo (~1.5 GB)",
              blurb: "Full large-v3 turbo. Top Whisper accuracy. Large download.", needs14: true, recommended: false, large: true),
        .init(id: "whisper-large-v3-turbo-632", title: "Whisper Large v3 Turbo (632 MB)",
              blurb: "Compressed large-v3 turbo — large accuracy, smaller footprint.", needs14: true, recommended: false, large: true),
        .init(id: "moonshine-tiny", title: "Moonshine Tiny (bundled)",
              blurb: "Bundled on-device model tuned for low latency on short phrases.", needs14: true, recommended: false, large: false),
    ]

    static var available: [Engine] {
        if #available(macOS 14, *) { return all }
        return all.filter { !$0.needs14 }
    }
    /// Everyday models shown by default (small/bundled). The big downloads are
    /// hidden until the user opts to see them.
    static var everyday: [Engine] { available.filter { !$0.large } }
    static var largeModels: [Engine] { available.filter { $0.large } }
    static func blurb(for id: String) -> String { all.first { $0.id == id }?.blurb ?? "" }
    static func title(for id: String) -> String { all.first { $0.id == id }?.title ?? id }
    static func isLarge(_ id: String) -> Bool { all.first { $0.id == id }?.large ?? false }
    static func isRecommended(_ id: String) -> Bool { all.first { $0.id == id }?.recommended ?? false }
}
