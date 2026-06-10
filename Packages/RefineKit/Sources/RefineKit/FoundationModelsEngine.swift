import Foundation
import MurmurCore

#if canImport(FoundationModels)
import FoundationModels

/// Apple Foundation Models (Apple Intelligence) engine — free on-device
/// inference on macOS 26+. Compiled in only when the build SDK has the
/// framework (requires the macOS 26 SDK / Xcode 26).
public struct FoundationModelsEngine: LLMEngine {
    public static let isCompiledIn = true

    public let engineName = "Apple Intelligence"

    public init() {}

    public var isAvailable: Bool {
        get async {
            guard #available(macOS 26.0, *) else { return false }
            return SystemLanguageModel.default.availability == .available
        }
    }

    public func complete(system: String, user: String) async throws -> String {
        guard #available(macOS 26.0, *) else { throw LLMEngineError.unavailable }
        let session = LanguageModelSession(instructions: system)
        do {
            let response = try await session.respond(to: user)
            return response.content
        } catch {
            throw LLMEngineError.generationFailed(String(describing: error))
        }
    }
}
#else
/// Stub used when the build SDK predates FoundationModels (e.g. building
/// with Command Line Tools and the macOS 15 SDK). Always unavailable; the
/// app then falls back to the llama.cpp engine. See docs/DECISIONS.md.
public struct FoundationModelsEngine: LLMEngine {
    public static let isCompiledIn = false

    public let engineName = "Apple Intelligence"

    public init() {}

    public var isAvailable: Bool {
        get async { false }
    }

    public func complete(system: String, user: String) async throws -> String {
        throw LLMEngineError.unavailable
    }
}
#endif
