import Testing
@testable import RefineKit

@Suite("RuleRefiner")
struct RuleRefinerTests {
    private let refiner = RuleRefiner()

    // MARK: Filler stripping

    @Test func stripsLeadingFiller() {
        #expect(refiner.refineSync("um, hello there") == "Hello there")
    }

    @Test func stripsMidSentenceFiller() {
        #expect(refiner.refineSync("I think, uh, we should go") == "I think, we should go")
    }

    @Test func stripsMultipleFillers() {
        #expect(refiner.refineSync("um so uh basically er done") == "So basically done")
    }

    @Test func stripsFillersCaseInsensitively() {
        #expect(refiner.refineSync("Um, yes. UH, no.") == "Yes. No.")
    }

    @Test func keepsWordsContainingFillerSubstrings() {
        // "umbrella" contains "um"; "berserk" contains "er".
        #expect(refiner.refineSync("the umbrella went berserk")
            == "The umbrella went berserk")
    }

    @Test func keepsHummusIntact() {
        #expect(refiner.refineSync("hummus is great") == "Hummus is great")
    }

    @Test func customFillerList() {
        let custom = RuleRefiner(fillerWords: ["basically"])
        #expect(custom.refineSync("basically um done") == "Um done")
    }

    // MARK: Punctuation spacing

    @Test func removesSpaceBeforePunctuation() {
        #expect(refiner.refineSync("hello , world .") == "Hello, world.")
    }

    @Test func addsSpaceAfterPunctuation() {
        #expect(refiner.refineSync("first.second,third") == "First. Second, third")
    }

    @Test func preservesDecimalNumbers() {
        #expect(refiner.refineSync("pi is 3.14 and a bit") == "Pi is 3.14 and a bit")
    }

    @Test func preservesThousandsSeparators() {
        #expect(refiner.refineSync("about 1,000 people") == "About 1,000 people")
    }

    @Test func collapsesWhitespaceRuns() {
        #expect(refiner.refineSync("too   many    spaces") == "Too many spaces")
    }

    @Test func collapsesPunctuationRunsFromFillerRemoval() {
        #expect(refiner.refineSync("right, um, so we begin") == "Right, so we begin")
    }

    @Test func trimsEdges() {
        #expect(refiner.refineSync("  padded  ") == "Padded")
    }

    // MARK: Capitalization

    @Test func capitalizesFirstLetter() {
        #expect(refiner.refineSync("hello") == "Hello")
    }

    @Test func capitalizesAfterSentenceEnd() {
        #expect(refiner.refineSync("one. two! three? four")
            == "One. Two! Three? Four")
    }

    @Test func doesNotCapitalizeAfterComma() {
        #expect(refiner.refineSync("one, two") == "One, two")
    }

    @Test func doesNotCapitalizeAfterEllipsis() {
        // Whisper emits "..." for trailing/hesitant speech mid-sentence.
        #expect(refiner.refineSync("the app is... a bit slow")
            == "The app is... a bit slow")
    }

    @Test func uppercasesLonePronounI() {
        #expect(refiner.refineSync("so i said i would") == "So I said I would")
    }

    @Test func leavesWordsContainingIAlone() {
        #expect(refiner.refineSync("it is in italy") == "It is in italy")
    }

    // MARK: Edge cases

    @Test func emptyStringStaysEmpty() {
        #expect(refiner.refineSync("") == "")
    }

    @Test func onlyFillersBecomesEmpty() {
        #expect(refiner.refineSync("um, uh. umm") == "")
    }

    @Test func idempotentOnCleanText() {
        let clean = "This is already clean. Nothing to do here, right?"
        #expect(refiner.refineSync(clean) == clean)
    }
}
