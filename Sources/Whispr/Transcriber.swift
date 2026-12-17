import CoreML
import Foundation
import WhisperKit

enum TranscriberError: Error { case notLoaded }

/// Wraps a loaded WhisperKit pipeline. Load once, transcribe many times.
/// An actor: WhisperKit is NOT safe under concurrent inference (preview loop, dictation,
/// meeting chunks, and file import all share this instance) — actor isolation serializes them.
actor Transcriber {
    private var pipe: WhisperKit?
    /// Second model that only supplies punctuation and spelling to `hinglishLarge`.
    private var punctuator: WhisperKit?
    private(set) var loadedModel: String?

    var isReady: Bool { pipe != nil }

    /// Load a model from an already-downloaded folder (no network).
    /// Load policy: one pipeline per model choice. A repeat call for the already-loaded model
    /// is a no-op, so foreground, onboarding, dictation and meetings never rebuild it
    /// (a rebuild can trigger a CoreML/ANE recompile of ~150 s and ~2 GiB of disk writes).
    private var loading: Task<Void, Error>?

    func load(model: String, folder: URL) async throws {
        // Serialise: wait out any in-flight load (its error is that caller's), then re-check.
        while let inflight = loading { _ = try? await inflight.value }
        if pipe != nil, loadedModel == model { return }
        let task = Task { try await self.doLoad(model: model, folder: folder) }
        loading = task
        defer { loading = nil }
        try await task.value
    }

    private func doLoad(model: String, folder: URL) async throws {
        let fm = FileManager.default
        let compiled = (try? fm.contentsOfDirectory(atPath: folder.path))?.filter { $0.hasSuffix(".mlmodelc") } ?? []
        Log.app.info("model load start: \(model, privacy: .public) folderExists=\(fm.fileExists(atPath: folder.path)) mlmodelc=\(compiled.count)")
        let t0 = Date()
        let warmKey = "\(model)|\(Self.osBuild)"
        let prewarm = Self.needsPrewarm(warmKey: warmKey, lastWarm: UserDefaults.standard.string(forKey: Self.lastWarmKey))
        let pipe = try await WhisperKit(
            modelFolder: folder.path,
            textDecoder: model == ModelManager.hinglishLargeModel ? MixedCodeDecoder() : nil,
            verbose: false,
            prewarm: prewarm,
            load: true,
            download: false
        )
        self.pipe = pipe
        self.loadedModel = model
        punctuator = nil
        if model == ModelManager.hinglishLargeModel, ModelManager.isComplete(ModelManager.hinglishModel) {
            // Optional: without it the text is still right, only without punctuation.
            punctuator = try? await WhisperKit(modelFolder: ModelManager.localFolder(ModelManager.hinglishModel).path,
                                               verbose: false, prewarm: prewarm, load: true, download: false)
        }
        UserDefaults.standard.set(warmKey, forKey: Self.lastWarmKey)
        Log.app.info("model load done: \(model, privacy: .public) prewarm=\(prewarm) in \(String(format: "%.1f", Date().timeIntervalSince(t0)))s")
    }

    /// Prewarm (load-unload-load per component) caps peak memory while Core ML specialises a
    /// model for the ANE, but doubles a cache-hit load (turbo: 1.9 s vs 1.0 s measured with
    /// --load-test). The specialised cache is keyed by OS build (~/Library/Caches/<bundle id>/
    /// com.apple.e5rt.e5bundlecache/<build>), not by code signature or app path — a rebuild or a
    /// moved copy did not recompile. So prewarm only for a model never loaded on this OS build.
    static let lastWarmKey = "lastWarmModel"
    static func needsPrewarm(warmKey: String, lastWarm: String?) -> Bool { warmKey != lastWarm }

    static var osBuild: String {
        var size = 0
        sysctlbyname("kern.osversion", nil, &size, nil, 0)
        var buf = [CChar](repeating: 0, count: max(size, 1))
        sysctlbyname("kern.osversion", &buf, &size, nil, 0)
        return String(cString: buf)
    }

    static func selfTest() {
        precondition(needsPrewarm(warmKey: "turbo|25E253", lastWarm: nil), "first load prewarms")
        precondition(!needsPrewarm(warmKey: "turbo|25E253", lastWarm: "turbo|25E253"), "same model+OS skips prewarm")
        precondition(needsPrewarm(warmKey: "turbo|25F10", lastWarm: "turbo|25E253"), "OS update prewarms")
        precondition(needsPrewarm(warmKey: "base|25E253", lastWarm: "turbo|25E253"), "model switch prewarms")
        precondition(!osBuild.isEmpty, "kern.osversion readable")
        precondition(wantsHinglish(language: "hi", output: "roman"), "Hindi + roman is Hinglish")
        precondition(wantsHinglish(language: Languages.hindiEnglish, output: "roman"), "mixed + roman is Hinglish")
        precondition(!wantsHinglish(language: nil, output: "roman"), "auto-detect gets no Hindi prompt")
        precondition(!wantsHinglish(language: "hi", output: "original"), "original script gets no prompt")
        precondition(padded([1]).count == 32000 && padded([Float](repeating: 0, count: 40000)).count == 40000, "pads short clips only")
        var talk = [Float](repeating: 0.1, count: 20 * 16000)
        for i in 9 * 16000..<10 * 16000 { talk[i] = 0 } // the only pause
        let parts = splitAtPauses(talk)
        precondition(parts.count == 2 && parts.flatMap { $0 } == talk, "split keeps every sample")
        precondition((9 * 16000...10 * 16000).contains(parts[0].count), "split lands in the pause")
        precondition(usesHinglishModel(ModelManager.hinglishModel, nil) && !usesHinglishModel(ModelManager.hinglishModel, "fr")
            && !usesHinglishModel(ModelManager.defaultModel, "hi"), "Hinglish model only for Hindi and English")
        precondition(isNoSpeech("nan") && isNoSpeech(" Nan. ") && !isNoSpeech("Nani ke ghar") && !isNoSpeech("haan"), "nan is silence")
        print("Transcriber prewarm selftest: 4 cases PASS (osBuild=\(osBuild))")
    }

    /// Dictation is a few seconds of one close voice; a meeting chunk is up to 30 s of
    /// possibly-quiet remote speech. The thresholds that suit the first discard the second.
    /// `.preview` is the live text while speaking: rough is fine, slow is not.
    enum Preset { case dictation, meeting, preview }

    /// Transcribe 16 kHz mono Float32 samples to plain text. `language` nil = auto-detect.
    func transcribe(_ samples: [Float], language: String? = nil, preset: Preset = .dictation) async throws -> String {
        guard let pipe else { throw TranscriberError.notLoaded }
        guard !samples.isEmpty else { return "" }
        // An accidental tap: Whisper answers a short silent clip with "Thank you."
        if samples.count < 32000, !DictationHealth.hadSpeech(samples) { return "" }
        if Self.usesHinglishModel(loadedModel, language) {
            if preset == .preview, let punctuator { return try await hinglish(samples, punctuator, preset) }
            return loadedModel == ModelManager.hinglishLargeModel
                ? try await hinglishLarge(samples, pipe, preset) : try await hinglish(samples, pipe, preset)
        }
        var texts: [String] = []
        for piece in Self.needsSplit(language) ? Self.splitAtPauses(samples) : [samples] {
            let audio = Self.padded(piece)
            let opts = try await Self.resolved(Self.options(language, preset), pipe, audio)
            var text = Self.join(try await pipe.transcribe(audioArray: audio, decodeOptions: opts))
            if text.isEmpty, opts.promptTokens != nil { // never lose speech to the prompt: plain Hindi, romanized by the caller
                text = Self.join(try await pipe.transcribe(audioArray: audio, decodeOptions: Self.options("hi", preset)))
            }
            texts.append(text)
        }
        return texts.filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// The fine-tuned model takes "en", no prompt and no timestamps: with timestamps on it dropped the
    /// first word ("Kal meeting hai" → "Meeting hai").
    private func hinglish(_ samples: [Float], _ pipe: WhisperKit, _ preset: Preset) async throws -> String {
        var opts = Self.options("en", preset)
        opts.task = .transcribe // it was never trained to translate
        opts.withoutTimestamps = true
        var texts: [String] = []
        for piece in Self.splitAtPauses(samples, maxSeconds: Self.hinglishPiece) {
            var text = Self.join(try await pipe.transcribe(audioArray: Self.padded(piece), decodeOptions: opts))
            if Self.isNoSpeech(text), DictationHealth.hadSpeech(piece) { // a whole 20 s of clear speech once came back empty
                var again = opts
                again.noSpeechThreshold = nil
                again.logProbThreshold = nil
                again.firstTokenLogProbThreshold = nil
                var halves: [String] = []
                for half in Self.splitAtPauses(piece, maxSeconds: max(2, piece.count / 16000 * 2 / 3)) {
                    halves.append(Self.join(try await pipe.transcribe(audioArray: Self.padded(half), decodeOptions: again)))
                }
                text = halves.filter { !Self.isNoSpeech($0) }.joined(separator: " ")
            }
            if !Self.isNoSpeech(text) { texts.append(TextProcessor.collapseRepeats(text)) }
        }
        return Transliterate.everydaySpelling(texts.joined(separator: " "))
    }

    /// The Trelis model writes Hindi in Devanagari and English in English letters, without punctuation.
    /// Told "Hindi" on an English stretch it loops ("वहीं पर वहीं पर…"), so each piece gets its own language.
    private func hinglishLarge(_ samples: [Float], _ pipe: WhisperKit, _ preset: Preset) async throws -> String {
        var opts = Self.options(nil, preset) // `MixedCodeDecoder` picks Hindi or English for each piece
        opts.task = .transcribe
        opts.withoutTimestamps = true
        // Devanagari letters are several tokens each and many repeat, so good text looks like a loop to the default
        // limit (2.4) and was re-rolled at random temperatures: "dhyan rakhna" became "dhyahan rachna".
        opts.compressionRatioThreshold = 6
        opts.logProbThreshold = nil
        opts.firstTokenLogProbThreshold = nil
        opts.noSpeechThreshold = nil
        var texts: [String] = []
        for piece in Self.splitAtPauses(samples, maxSeconds: Self.hinglishLargePiece) {
            let audio = Self.padded(piece)
            let results = try await pipe.transcribe(audioArray: audio, decodeOptions: opts)
            var heard = Self.join(results)
            if results.flatMap(\.segments).map(\.tokens.count).max() ?? 0 >= Self.fullWindow { // cut off mid-sentence
                var halves: [String] = []
                for half in Self.splitAtPauses(piece, maxSeconds: max(2, piece.count / 16000 * 2 / 3)) {
                    halves.append(Self.join(try await pipe.transcribe(audioArray: Self.padded(half), decodeOptions: opts)))
                }
                heard = halves.joined(separator: " ")
            }
            if Self.isNoSpeech(heard) { continue }
            let words = Transliterate.withoutFillers(TextProcessor.collapseRepeats(heard))
            var punctuated = ""
            if let punctuator { punctuated = (try? await hinglish(piece, punctuator, preset)) ?? "" }
            texts.append(BorrowedPunctuation.merge(words, from: punctuated))
        }
        return Transliterate.everydaySpelling(texts.joined(separator: " "))
    }

    /// WhisperKit stops a window at 224 tokens and this model needs up to 13 a second in Hindi.
    static let hinglishLargePiece = 16
    private static let fullWindow = 218

    /// Seconds per piece. More context helps until about 20: on 40 recordings 12 s got 12.3 in 100 words wrong,
    /// 20 s 11.9 and 27 s 12.2. A 20 s piece can come back empty; the retry in `hinglish` covers that.
    static let hinglishPiece = 20

    /// The Hinglish model covers Hindi, English and the mix; another language picked by hand keeps the normal path.
    static func usesHinglishModel(_ model: String?, _ language: String?) -> Bool {
        [ModelManager.hinglishModel, ModelManager.hinglishLargeModel].contains(model) && [nil, "hi", "en", Languages.hindiEnglish].contains(language)
    }

    /// What the Hinglish model writes for silence or noise.
    static func isNoSpeech(_ text: String) -> Bool {
        ["", "nan"].contains(text.lowercased().trimmingCharacters(in: CharacterSet.letters.inverted))
    }

    /// Transcribe an audio file (WhisperKit resamples internally). Used by the headless gates and file import.
    func transcribeFile(_ path: String, language: String? = nil) async throws -> String {
        guard let pipe else { throw TranscriberError.notLoaded }
        let load = { (end: Double?) in
            AudioProcessor.convertBufferToArray(buffer: try AudioProcessor.loadAudio(fromPath: path, endTime: end))
        }
        let head = try load(30)
        // Hindi needs splitting and a short clip needs padding; both happen in `transcribe`.
        if Self.needsSplit(language) || Self.usesHinglishModel(loadedModel, language) {
            return try await transcribe(load(nil), language: language, preset: .meeting)
        }
        if head.count < 32000 { return try await transcribe(head, language: language, preset: .meeting) }
        let opts = try await Self.resolved(Self.options(language, .meeting), pipe, head)
        let results = try await pipe.transcribe(audioPath: path, decodeOptions: opts)
        return Self.join(results)
    }

    /// Shown to the decoder as "what was said before", so it keeps writing this way: Hindi in Roman
    /// letters, English words spelled as English. Cleaner than romanizing Devanagari afterwards, which
    /// turns "meeting" into "miting".
    static let hinglishPrompt = "Haan bhai, main theek hoon. Aaj office mein bahut kaam tha, isliye late ho gaya. Aap kya kar rahe ho? "
        + "Mujhe lagta hai ki yeh sahi rahega, lekin pehle check karna padega. Usne bola tha ki woh kal aayega, but abhi tak nahi aaya. "
        + "Main ghar jaunga, phir call karunga. Tum please mujhe email kar dena, aur agar time mile to usko bhi bata dena."

    /// Hindi, or Hindi mixed with English, typed in Roman letters.
    static func wantsHinglish(language: String?, output: String) -> Bool {
        output == "roman" && (language == "hi" || language == Languages.hindiEnglish)
    }

    /// Whisper ignores a clip of a second or less, so "haan" or "okay, thank you" came back empty.
    static func padded(_ samples: [Float], to seconds: Double = 2) -> [Float] {
        samples + [Float](repeating: 0, count: max(0, Int(seconds * 16000) - samples.count))
    }

    /// Hindi uses many tokens in either script and a window holds 224 (the Hinglish prompt included), so
    /// 30 s of speech lost its last words.
    static func needsSplit(_ language: String?) -> Bool { language == "hi" || language == Languages.hindiEnglish }

    /// Cut at the quietest moment of the second half of each 12 s.
    static func splitAtPauses(_ samples: [Float], maxSeconds: Int = 12) -> [[Float]] {
        let most = maxSeconds * 16000, frame = 3200 // 0.2 s
        var pieces: [[Float]] = [], start = 0
        while samples.count - start > most {
            let cut = stride(from: start + most / 2, through: start + most - frame, by: frame)
                .min { ResamplingBuffer.rms(samples[$0..<$0 + frame]) < ResamplingBuffer.rms(samples[$1..<$1 + frame]) }! + frame / 2
            pieces.append(Array(samples[start..<cut]))
            start = cut
        }
        return pieces + [Array(samples[start...])]
    }

    /// Finish the options that need the loaded model: the Hinglish prompt, or replacing the
    /// `Languages.hindiEnglish` pseudo-code with the likelier of "hi" and "en" (one extra encoder
    /// pass). Every other setting passes through untouched.
    private static func resolved(_ options: DecodingOptions, _ pipe: WhisperKit,
                                 _ samples: [Float]) async throws -> DecodingOptions {
        var opts = options
        // On silence the decoder repeats the prompt instead of staying quiet, so it needs real speech.
        if wantsHinglish(language: options.language, output: Settings.outputMode), let tokenizer = pipe.tokenizer,
           DictationHealth.hadSpeech(samples) {
            opts.language = "hi" // with the prompt, "hi" still writes plain English speech as English
            opts.promptTokens = tokenizer.encode(text: " " + hinglishPrompt)
            // Roman Hindi scores lower than Devanagari; the default limits re-rolled good text at random
            // temperatures and sometimes dropped it.
            opts.logProbThreshold = -2
            opts.firstTokenLogProbThreshold = nil
            opts.noSpeechThreshold = nil
            return opts
        }
        guard options.language == Languages.hindiEnglish else { return options }
        opts.language = try await detect(among: ["hi", "en"], in: samples, pipe) ?? "hi"
        return opts
    }

    /// WhisperKit's own detection with the choice narrowed to `codes`. nil = could not tell.
    private static func detect(among codes: [String], in samples: [Float], _ pipe: WhisperKit) async throws -> String? {
        guard let tokenizer = pipe.tokenizer,
              let audio = pipe.audioProcessor.padOrTrim(
                  fromArray: samples, startAt: 0,
                  toLength: pipe.featureExtractor.windowSamples ?? Constants.defaultWindowSamples),
              let mel = try await pipe.featureExtractor.logMelSpectrogram(fromAudio: audio),
              let encoded = try await pipe.audioEncoder.encodeFeatures(mel) else { return nil }
        let inputs = try pipe.textDecoder.prepareDecoderInputs(withPrompt: [tokenizer.specialTokens.startOfTranscriptToken])
        let tokens = codes.compactMap { tokenizer.convertTokenToId("<|\($0)|>") }
        let found = try await pipe.textDecoder.detectLanguage(
            from: encoded, using: inputs, sampler: ChoiceSampler(allowed: tokens),
            options: DecodingOptions(), temperature: 0).language
        return codes.contains(found) ? found : nil
    }

    /// Picks the highest-scoring token among `allowed` and ignores the rest of the vocabulary.
    struct ChoiceSampler: TokenSampling {
        let allowed: [Int]
        func update(tokens: [Int], logits: MLMultiArray, logProbs: [Float]) async -> SamplingResult {
            let score = { (t: Int) in logits[[0, 0, NSNumber(value: t)]].floatValue }
            guard let best = allowed.max(by: { score($0) < score($1) }) else {
                return SamplingResult(tokens: tokens, logProbs: logProbs, completed: true)
            }
            return SamplingResult(tokens: tokens + [best], logProbs: logProbs + [0], completed: true)
        }
        func finalize(tokens: [Int], logProbs: [Float]) -> SamplingResult {
            SamplingResult(tokens: tokens, logProbs: logProbs, completed: true)
        }
    }

    private static func options(_ language: String?, _ preset: Preset = .dictation) -> DecodingOptions {
        var opts = DecodingOptions()
        opts.language = language
        // `detectLanguage` defaults to `!usePrefillPrompt`, and usePrefillPrompt is true — so
        // "auto" (language == nil) was running with NO detection pass and no language token,
        // which is how an English meeting produced a line of Portuguese. Ask for it explicitly.
        opts.detectLanguage = (language == nil)
        // Whisper's built-in any-language → English translation
        if Settings.outputMode == "translate" { opts.task = .translate }

        if preset == .meeting {
            // 5 fallbacks on a 30 s chunk costs seconds of wall clock; 3 still breaks loops.
            opts.temperatureFallbackCount = 3
            // 2.4 rejects legitimately repetitive meeting speech ("correct, correct").
            opts.compressionRatioThreshold = 2.6
            // -1.0 discarded quiet remote speech as low-confidence — the "Others" side is
            // played through speakers and arrives far below mic level.
            opts.logProbThreshold = -1.2
            opts.noSpeechThreshold = 0.7
        }
        return opts
    }

    private static func join(_ results: [TranscriptionResult]) -> String {
        results.map { $0.text }
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
