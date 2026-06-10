import Foundation

/// An on-device LLM backend. Implementations: FoundationModelsEngine (Apple
/// Intelligence, macOS 26 SDK) and LlamaEngine (llama.cpp + GGUF).
public protocol LLMEngine: Sendable {
    /// Human-readable, for settings/status UI.
    var engineName: String { get }

    /// Whether the engine can answer right now (model present, OS support…).
    var isAvailable: Bool { get async }

    /// Single-turn completion.
    func complete(system: String, user: String) async throws -> String
}

public enum LLMEngineError: Error, Equatable {
    case unavailable
    case loadFailed(String)
    case generationFailed(String)
}
