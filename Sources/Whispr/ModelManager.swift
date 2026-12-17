import Foundation
import WhisperKit

/// Tracks the selected Whisper model and ensures it is downloaded locally.
/// Downloads are cached by WhisperKit, so `ensureDownloaded` is idempotent across launches.
@MainActor
final class ModelManager {
    nonisolated static let defaultModel = "large-v3-v20240930_turbo"

    /// Oriserve/Whisper-Hindi2Hinglish-Apex (Apache 2.0): turbo fine-tuned on Indian speech, writes
    /// Hindi in Roman letters by itself. Not in WhisperKit's model repo, so it is converted with
    /// whisperkittools and copied into `localFolder` by hand; offered only where that was done.
    nonisolated static let hinglishModel = "hinglish-apex"

    /// Trelis/whisper-hinglish-preview (Apache 2.0): full large-v3 tuned on mixed Hindi and English. Converted by
    /// hand in the same way, with its "mixed code" token moved (see `MixedCodeDecoder`).
    nonisolated static let hinglishLargeModel = "hinglish-trelis"

    static func title(_ model: String) -> String {
        [hinglishLargeModel: "Hinglish, best accuracy (Trelis)", hinglishModel: "Hinglish, fast (Oriserve Apex)"][model] ?? model
    }

    /// Offered in the Models pane.
    static var available: [String] { [hinglishLargeModel, hinglishModel].filter(isComplete) + downloadable }

    /// Smaller = faster download / lower RAM / lower accuracy.
    private static let downloadable = [
        "large-v3-v20240930_turbo", // ~1.5 GB, best accuracy/speed on Apple Silicon
        "large-v3",                 // full large-v3, no turbo distillation — best for Hindi/Hinglish
        "large-v3-v20240930_626MB", // compressed large
        "medium",                   // ~1.5 GB; best translate quality on shelf (use for Hindi→English)
        "small",
        "base",
        "tiny",
    ]

    // Why `large-v3` is offered but NOT recommended by the UI:
    //
    // The theory says turbo should be worse on lower-resource languages — it cuts the decoder
    // from 32 layers to 4 (OpenAI model card), OpenAI's announcement rates it "similarly to
    // large-v2" across languages and names Thai and Cantonese as degraded, and large-v3 is
    // 10–20% relatively better than large-v2 on Common Voice 15 / FLEURS. One blog benchmark
    // put Hindi at 15.7% (large-v3) vs 22.3% (turbo).
    //
    // Measured 2026-08-11 on a synthetic Hinglish clip, same audio through both models:
    //   turbo     "हम अगले हफ्ते प्राम्प्स अपडेट करेंगे और डाशबॉर्ड पे डिपलॉय कर देंगे, मार्केटिंग प्रेशर भी है."
    //   large-v3  "हम अगले हफते प्राम्प्स अपडेट करेंगे और डाशबॉर्ड पे डिप्लॉय कर देंगे, मार्कटिंग प्रेशर भी है."
    // Turbo was right on हफ्ते and मार्केटिंग, large-v3 on डिप्लॉय — turbo 2, large-v3 1, and turbo
    // was 45s faster. Clean TTS is the easy case, so this fails to reproduce the penalty rather
    // than disproving it. Until it reproduces on real meeting audio, the app does not push a
    // 1.5 GB download at anyone. A/B it yourself:
    //   --transcribe-file clip.wav --model large-v3-v20240930_turbo --lang hi
    //   --transcribe-file clip.wav --model large-v3 --lang hi

    private let key = "selectedModel"

    var selectedModel: String {
        get {
            let m = UserDefaults.standard.string(forKey: key)
            return m.flatMap { Self.available.contains($0) ? $0 : nil }
                ?? (Self.bundled(Self.hinglishLargeModel) == nil ? Self.defaultModel : Self.hinglishLargeModel)
        }
        set { UserDefaults.standard.set(newValue, forKey: key) }
    }

    /// Default HubApi location WhisperKit uses (~/Documents/huggingface/models/...).
    nonisolated static func localFolder(_ model: String) -> URL {
        if let bundled = bundled(model) { return bundled }
        return downloadFolder(model)
    }

    /// The copy inside the app, in a package built with `OPENWISPR_MODELS=1`: nothing to download on a new Mac.
    nonisolated static func bundled(_ model: String) -> URL? {
        guard let folder = Bundle.main.resourceURL?.appendingPathComponent("Models/openai_whisper-\(model)"),
              FileManager.default.fileExists(atPath: folder.path) else { return nil }
        return folder
    }

    nonisolated private static func downloadFolder(_ model: String) -> URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("huggingface/models/argmaxinc/whisperkit-coreml/openai_whisper-\(model)")
    }

    /// WhisperKit has no completeness marker; a folder is complete when every compiled component
    /// and config.json are present.
    nonisolated static func isComplete(_ model: String) -> Bool {
        ["AudioEncoder.mlmodelc", "TextDecoder.mlmodelc", "MelSpectrogram.mlmodelc", "config.json"].allSatisfy {
            FileManager.default.fileExists(atPath: localFolder(model).appendingPathComponent($0).path)
        }
    }

    /// Download the model if not already cached. `progress` reports 0.0…1.0 on the main actor.
    /// Returns the local model folder to hand to `Transcriber.load`.
    func ensureDownloaded(_ model: String, progress: @escaping (Double) -> Void) async throws -> URL {
        if Self.isComplete(model) { // skip the network round-trip
            progress(1.0)
            return Self.localFolder(model)
        }
        return try await WhisperKit.download(variant: model, progressCallback: { p in
            Task { @MainActor in progress(p.fractionCompleted) }
        })
    }
}
