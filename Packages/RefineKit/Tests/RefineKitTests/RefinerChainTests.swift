import MurmurCore
import Testing
@testable import RefineKit

private struct UppercasingRefiner: TextRefiner {
    let name = "upper"
    func refine(_ text: String) async throws -> String { text.uppercased() }
}

private struct ExclaimingRefiner: TextRefiner {
    let name = "exclaim"
    func refine(_ text: String) async throws -> String { text + "!" }
}

private struct FailingRefiner: TextRefiner {
    let name = "failing"
    struct Boom: Error {}
    func refine(_ text: String) async throws -> String { throw Boom() }
}

@Suite("RefinerChain")
struct RefinerChainTests {
    @Test func emptyChainIsIdentity() async {
        #expect(await RefinerChain([]).refine("hello") == "hello")
    }

    @Test func appliesRefinersInOrder() async {
        let upperThenExclaim = await RefinerChain(
            [UppercasingRefiner(), ExclaimingRefiner()]
        ).refine("hi")
        #expect(upperThenExclaim == "HI!")

        let exclaimThenUpper = await RefinerChain(
            [ExclaimingRefiner(), UppercasingRefiner()]
        ).refine("hi")
        #expect(exclaimThenUpper == "HI!")

        let doubleExclaimUpper = await RefinerChain(
            [ExclaimingRefiner(), ExclaimingRefiner(), UppercasingRefiner()]
        ).refine("hi")
        #expect(doubleExclaimUpper == "HI!!")
    }

    @Test func failingStageIsSkippedAndChainContinues() async {
        let result = await RefinerChain(
            [UppercasingRefiner(), FailingRefiner(), ExclaimingRefiner()]
        ).refine("hi")
        #expect(result == "HI!")
    }

    @Test func allFailingYieldsInput() async {
        let result = await RefinerChain(
            [FailingRefiner(), FailingRefiner()]
        ).refine("survives")
        #expect(result == "survives")
    }

    /// The production chain: rules first (normalize), dictionary last so the
    /// user's casing/terms always win.
    @Test func ruleThenDictionaryEndToEnd() async {
        let chain = RefinerChain([
            RuleRefiner(),
            DictionaryRefiner(entries: [
                DictionaryEntry(pattern: "grdb", replacement: "GRDB"),
                DictionaryEntry(pattern: "wisper flow", replacement: "Wispr Flow")
            ])
        ])
        let raw = "um, so i think grdb beats, uh, wisper flow ."
        #expect(await chain.refine(raw) == "So I think GRDB beats, Wispr Flow.")
    }

    @Test func dictionaryAfterRulesPreservesUserCasing() async {
        let chain = RefinerChain([
            RuleRefiner(),
            DictionaryRefiner(entries: [
                DictionaryEntry(pattern: "iphone", replacement: "iPhone")
            ])
        ])
        // Sentence capitalization runs before the dictionary, so "iPhone"
        // at sentence start is not mangled to "IPhone".
        #expect(await chain.refine("iphone is here") == "iPhone is here")
    }
}
