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
}
