import Testing
@testable import TranscribeKit

struct TranscriptSanitizerTests {
    @Test func stripsBlankAudioMarker() {
        #expect(TranscriptSanitizer.clean("[BLANK_AUDIO]") == "")
    }

    @Test func stripsBlankAudioCaseInsensitively() {
        #expect(TranscriptSanitizer.clean("[Blank_Audio]") == "")
        #expect(TranscriptSanitizer.clean("[ blank audio ]") == "")
    }

    @Test func stripsParentheticalSilence() {
        #expect(TranscriptSanitizer.clean("(silence)") == "")
    }

    @Test func stripsMarkerButKeepsSurroundingSpeech() {
        #expect(TranscriptSanitizer.clean("Hello there [BLANK_AUDIO] how are you") == "Hello there how are you")
    }

    @Test func tidiesSpacingBeforePunctuation() {
        #expect(TranscriptSanitizer.clean("I was saying [INAUDIBLE], then I left.") == "I was saying, then I left.")
    }

    @Test func preservesLegitimateParentheticals() {
        let input = "The total (including tax) is forty dollars."
        #expect(TranscriptSanitizer.clean(input) == input)
    }

    @Test func preservesBracketedRealContent() {
        let input = "Replace [name] with the recipient."
        #expect(TranscriptSanitizer.clean(input) == input)
    }

    @Test func leavesPlainSpeechUntouched() {
        let input = "The quarterly numbers look strong this year."
        #expect(TranscriptSanitizer.clean(input) == input)
    }

    @Test func multipleMarkersAllRemoved() {
        #expect(TranscriptSanitizer.clean("[NOISE] okay [MUSIC] done") == "okay done")
    }

    // MARK: - Repetition-loop collapse

    @Test func collapsesTripleLoopedPhrase() {
        let input = "the future looks like the future looks like the future looks like collection"
        #expect(
            TranscriptSanitizer.collapseRepeatedPhrases(input)
                == "the future looks like collection"
        )
    }

    @Test func collapsesDoubledShortPhrase() {
        #expect(
            TranscriptSanitizer.collapseRepeatedPhrases("I think I think we should ship it")
                == "I think we should ship it"
        )
    }

    @Test func collapseIgnoresPunctuationAndCase() {
        #expect(
            TranscriptSanitizer.collapseRepeatedPhrases("Not rushed, not rushed. Not ordinary.")
                == "Not rushed, Not ordinary."
        )
    }

    @Test func keepsSeparatedRefrains() {
        // Same phrase used apart from itself is rhetoric, not a decoder loop.
        let input = "we ship on time because we plan and we ship on time"
        #expect(TranscriptSanitizer.collapseRepeatedPhrases(input) == input)
    }

    @Test func keepsSingleWordRepeats() {
        // "very very" is how people talk; only multi-word loops collapse.
        let input = "that was very very good"
        #expect(TranscriptSanitizer.collapseRepeatedPhrases(input) == input)
    }

    @Test func collapseLeavesNormalSpeechUntouched() {
        let input = "The quarterly numbers look strong this year."
        #expect(TranscriptSanitizer.collapseRepeatedPhrases(input) == input)
    }
}
