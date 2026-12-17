import CoreML
import WhisperKit

/// WhisperKit's decoder plus the one extra start token the Trelis Hinglish model was trained with. After
/// "Hindi" it expects a "mixed code" marker that says English words stay in English letters; without it
/// "class" comes out as "क्लास". WhisperKit builds the start tokens itself and filters special ones out of
/// `promptTokens`, so this wraps the decoder and adds the marker to the prompt it built.
final class MixedCodeDecoder: TextDecoding, WhisperMLModel {
    /// The converted model keeps the marker in the slot of the unused Cantonese language token: its own id
    /// (51866) would make the vocabulary one larger than any size WhisperKit recognises.
    static let marker = "<|yue|>"

    private let base = TextDecoder()

    var model: MLModel? { get { base.model } set { base.model = newValue } }
    var tokenizer: WhisperTokenizer? { get { base.tokenizer } set { base.tokenizer = newValue } }
    var isModelMultilingual: Bool { get { base.isModelMultilingual } set { base.isModelMultilingual = newValue } }
    var logitsFilters: [any LogitsFiltering]? { get { base.logitsFilters } set { base.logitsFilters = newValue } }
    var supportsWordTimestamps: Bool { base.supportsWordTimestamps }
    var logitsSize: Int? { base.logitsSize }
    var kvCacheEmbedDim: Int? { base.kvCacheEmbedDim }
    var kvCacheMaxSequenceLength: Int? { base.kvCacheMaxSequenceLength }
    var windowSize: Int? { base.windowSize }
    var embedSize: Int? { base.embedSize }
    func unloadModel() { base.unloadModel() }

    func predictLogits(_ inputs: any TextDecoderInputType) async throws -> TextDecoderOutputType? {
        try await base.predictLogits(inputs)
    }

    func prefillDecoderInputs(_ decoderInputs: any DecodingInputsType, withOptions options: DecodingOptions?) async throws -> any DecodingInputsType {
        var inputs = try await base.prefillDecoderInputs(decoderInputs, withOptions: options)
        if let tokenizer, let hindi = tokenizer.convertTokenToId("<|hi|>"), let marker = tokenizer.convertTokenToId(Self.marker) {
            inputs.initialPrompt = Self.marked(inputs.initialPrompt, hindi: hindi, marker: marker)
        }
        return inputs
    }

    /// The marker goes right after the Hindi token; a prompt in any other language is left alone.
    static func marked(_ prompt: [Int], hindi: Int, marker: Int) -> [Int] {
        guard let at = prompt.firstIndex(of: hindi) else { return prompt }
        return Array(prompt[...at]) + [marker] + prompt[(at + 1)...]
    }

    func decodeText(from encoderOutput: any AudioEncoderOutputType, using decoderInputs: any DecodingInputsType,
                    sampler: TokenSampling, options: DecodingOptions, callback: TranscriptionCallback?) async throws -> DecodingResult {
        try await base.decodeText(from: encoderOutput, using: decoderInputs, sampler: sampler, options: options, callback: callback)
    }

    func detectLanguage(from encoderOutput: any AudioEncoderOutputType, using decoderInputs: any DecodingInputsType,
                        sampler: TokenSampling, options: DecodingOptions, temperature: FloatType) async throws -> DecodingResult {
        // Only the two languages it was tuned for; left free, short Hindi can be taken for another language.
        let allowed = ["<|hi|>", "<|en|>"].compactMap { tokenizer?.convertTokenToId($0) }
        return try await base.detectLanguage(from: encoderOutput, using: decoderInputs, sampler: Transcriber.ChoiceSampler(allowed: allowed),
                                             options: options, temperature: temperature)
    }

    static func selfTest() {
        precondition(marked([1, 7, 3, 4], hindi: 7, marker: 9) == [1, 7, 9, 3, 4], "marker follows Hindi")
        precondition(marked([1, 8, 3, 4], hindi: 7, marker: 9) == [1, 8, 3, 4], "English is unmarked")
        print("MixedCodeDecoder.selfTest PASS")
    }
}
