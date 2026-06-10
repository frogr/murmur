import MurmurCore
import Testing
@testable import RefineKit

@Suite("DictionaryRefiner")
struct DictionaryRefinerTests {
    @Test func literalReplacementIsCaseInsensitive() {
        let refiner = DictionaryRefiner(entries: [
            DictionaryEntry(pattern: "wispr", replacement: "Wispr")
        ])
        #expect(refiner.refineSync("WISPR and wispr and Wispr")
            == "Wispr and Wispr and Wispr")
    }

    @Test func literalReplacementIsWholeWord() {
        let refiner = DictionaryRefiner(entries: [
            DictionaryEntry(pattern: "cat", replacement: "dog")
        ])
        #expect(refiner.refineSync("the cat in the catalog") == "the dog in the catalog")
    }

    @Test func literalWithNonWordEdgesSkipsBoundaries() {
        let refiner = DictionaryRefiner(entries: [
            DictionaryEntry(pattern: "c++", replacement: "C++")
        ])
        #expect(refiner.refineSync("i write c++ daily") == "i write C++ daily")
    }

    @Test func multiWordLiteral() {
        let refiner = DictionaryRefiner(entries: [
            DictionaryEntry(pattern: "muh mur", replacement: "Murmur")
        ])
        #expect(refiner.refineSync("the muh mur app") == "the Murmur app")
    }

    @Test func disabledEntriesAreSkipped() {
        let refiner = DictionaryRefiner(entries: [
            DictionaryEntry(pattern: "cat", replacement: "dog", isEnabled: false)
        ])
        #expect(refiner.refineSync("the cat") == "the cat")
    }

    @Test func entriesApplyInOrder() {
        let refiner = DictionaryRefiner(entries: [
            DictionaryEntry(pattern: "a", replacement: "b"),
            DictionaryEntry(pattern: "b", replacement: "c")
        ])
        // First entry turns a→b, second then turns every b→c.
        #expect(refiner.refineSync("a b") == "c c")
    }

    @Test func regexEntryWithCaptureGroups() {
        let refiner = DictionaryRefiner(entries: [
            DictionaryEntry(
                pattern: #"(\d+) dollars"#,
                replacement: #"\$$1"#, // template syntax: \$ = literal $, $1 = capture
                isRegex: true
            )
        ])
        #expect(refiner.refineSync("costs 50 dollars") == "costs $50")
    }

    @Test func regexEntryIsCaseSensitiveByDefault() {
        let refiner = DictionaryRefiner(entries: [
            DictionaryEntry(pattern: "API", replacement: "interface", isRegex: true)
        ])
        #expect(refiner.refineSync("API api") == "interface api")
    }

    @Test func invalidRegexIsSkippedNotFatal() {
        let refiner = DictionaryRefiner(entries: [
            DictionaryEntry(pattern: "([broken", replacement: "x", isRegex: true),
            DictionaryEntry(pattern: "ok", replacement: "fine")
        ])
        #expect(refiner.refineSync("this is ok") == "this is fine")
    }

    @Test func literalReplacementEscapesTemplateCharacters() {
        let refiner = DictionaryRefiner(entries: [
            DictionaryEntry(pattern: "price", replacement: "$1 only")
        ])
        // "$1" in a literal replacement is text, not a capture reference.
        #expect(refiner.refineSync("the price") == "the $1 only")
    }

    @Test func emptyPatternIsIgnored() {
        let refiner = DictionaryRefiner(entries: [
            DictionaryEntry(pattern: "", replacement: "boom")
        ])
        #expect(refiner.refineSync("untouched") == "untouched")
    }

    @Test func emptyEntriesLeaveTextAlone() {
        #expect(DictionaryRefiner(entries: []).refineSync("hello") == "hello")
    }
}
