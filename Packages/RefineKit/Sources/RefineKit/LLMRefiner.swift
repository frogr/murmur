import Foundation
import MurmurCore

/// TextRefiner stage backed by an on-device LLM. With mode `.raw` (or an
/// unavailable engine) it throws, which makes a RefinerChain skip it — the
/// chain works identically with the LLM off, per the PRD.
public struct LLMRefiner: TextRefiner {
    public let name = "llm"

    private let engine: any LLMEngine
    private let mode: FormattingMode

    public init(engine: any LLMEngine, mode: FormattingMode) {
        self.engine = engine
        self.mode = mode
    }

    public func refine(_ text: String) async throws -> String {
        guard mode != .raw else { throw LLMEngineError.unavailable }
        guard await engine.isAvailable else { throw LLMEngineError.unavailable }
        let response = try await engine.complete(
            system: LLMPrompt.system(for: mode),
            user: LLMPrompt.user(for: text)
        )
        let cleaned = LLMResponseCleaner.clean(response)
        // An empty or wildly inflated answer is a model failure; keep the input.
        guard !cleaned.isEmpty, cleaned.count < max(64, text.count * 4) else {
            throw LLMEngineError.generationFailed("implausible response length")
        }
        return cleaned
    }
}
