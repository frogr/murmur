import MurmurCore
import Testing
@testable import RefineKit

private struct StubEngine: LLMEngine {
    let engineName = "stub"
    var available = true
    var response: String = ""
    var error: LLMEngineError?

    var isAvailable: Bool { get async { available } }

    func complete(system: String, user: String) async throws -> String {
        if let error { throw error }
        return response
    }
}

@Suite("LLMPrompt")
struct LLMPromptTests {
    @Test func everyNonRawModeHasDistinctInstructions() {
        let prompts = FormattingMode.allCases.map { LLMPrompt.system(for: $0) }
        #expect(Set(prompts).count == prompts.count)
    }

    @Test func systemPromptDemandsOnlyCleanedText() {
        for mode in FormattingMode.allCases {
            #expect(LLMPrompt.system(for: mode).contains("ONLY the cleaned text"))
        }
    }

    @Test func bulletsModeAsksForBullets() {
        #expect(LLMPrompt.system(for: .bullets).contains("- "))
    }

    @Test func userPromptEmbedsTranscript() {
        #expect(LLMPrompt.user(for: "hello world").contains("hello world"))
    }
}

@Suite("LLMResponseCleaner")
struct LLMResponseCleanerTests {
    @Test func trimsWhitespace() {
        #expect(LLMResponseCleaner.clean("  hi  \n") == "hi")
    }

    @Test func stripsCodeFences() {
        #expect(LLMResponseCleaner.clean("```\nclean text\n```") == "clean text")
    }

    @Test func stripsCodeFenceWithLanguageTag() {
        #expect(LLMResponseCleaner.clean("```text\nclean text\n```") == "clean text")
    }

    @Test func stripsHereIsPreamble() {
        #expect(LLMResponseCleaner.clean("Here is the cleaned text:\nHello.") == "Hello.")
        #expect(LLMResponseCleaner.clean("Here's the cleaned transcript: Hello.") == "Hello.")
    }

    @Test func stripsWrappingQuotes() {
        #expect(LLMResponseCleaner.clean("\"Quoted reply.\"") == "Quoted reply.")
    }

    @Test func keepsInternalQuotes() {
        #expect(LLMResponseCleaner.clean(#"She said "hi" to me."#) == #"She said "hi" to me."#)
    }

    @Test func plainResponsePassesThrough() {
        #expect(LLMResponseCleaner.clean("Just a normal sentence.") == "Just a normal sentence.")
    }
}

@Suite("LLMRefiner")
struct LLMRefinerTests {
    @Test func rawModeThrowsSoChainSkipsIt() async {
        let refiner = LLMRefiner(engine: StubEngine(response: "SHOULD NOT APPEAR"), mode: .raw)
        await #expect(throws: LLMEngineError.self) {
            _ = try await refiner.refine("input")
        }
    }

    @Test func unavailableEngineThrows() async {
        let refiner = LLMRefiner(
            engine: StubEngine(available: false, response: "x"), mode: .prose
        )
        await #expect(throws: LLMEngineError.self) {
            _ = try await refiner.refine("input")
        }
    }

    @Test func cleansEngineResponse() async throws {
        let refiner = LLMRefiner(
            engine: StubEngine(response: "```\nCleaned.\n```"), mode: .prose
        )
        #expect(try await refiner.refine("raw input text") == "Cleaned.")
    }

    @Test func emptyResponseThrows() async {
        let refiner = LLMRefiner(engine: StubEngine(response: "   "), mode: .prose)
        await #expect(throws: LLMEngineError.self) {
            _ = try await refiner.refine("input")
        }
    }

    @Test func implausiblyLongResponseThrows() async {
        let refiner = LLMRefiner(
            engine: StubEngine(response: String(repeating: "spam ", count: 200)),
            mode: .prose
        )
        await #expect(throws: LLMEngineError.self) {
            _ = try await refiner.refine("short")
        }
    }

    @Test func chainFallsBackToRulesWhenLLMFails() async {
        let chain = RefinerChain([
            RuleRefiner(),
            LLMRefiner(engine: StubEngine(available: false), mode: .prose)
        ])
        // LLM stage throws -> skipped; rule output survives.
        #expect(await chain.refine("um hello") == "Hello")
    }
}
