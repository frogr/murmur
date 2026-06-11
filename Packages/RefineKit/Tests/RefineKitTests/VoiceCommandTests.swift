import Testing
@testable import RefineKit

struct VoiceCommandTests {
    // MARK: - Discard

    @Test func discardsWholeUtterance() {
        for phrase in ["scratch that", "Scratch that.", "never mind", "Nevermind!", "cancel that", "delete all that"] {
            let r = VoiceCommand.parse(phrase)
            #expect(r.discard, "expected discard for \(phrase)")
            #expect(r.text.isEmpty)
        }
    }

    @Test func discardToleratesLeadingHesitation() {
        let r = VoiceCommand.parse("okay scratch that")
        #expect(r.discard)
    }

    @Test func doesNotDiscardRealContentThatMentionsScratch() {
        let r = VoiceCommand.parse("Let me scratch that idea and start over.")
        #expect(!r.discard)
        #expect(r.text == "Let me scratch that idea and start over.")
    }

    // MARK: - Send

    @Test func trailingSendSetsReturnAndStrips() {
        let r = VoiceCommand.parse("tell him I'll be there, send it")
        #expect(r.pressReturnAfter)
        #expect(!r.discard)
        #expect(r.text == "tell him I'll be there")
    }

    @Test func sendOnlyLeavesEmptyTextButPressesReturn() {
        let r = VoiceCommand.parse("send it")
        #expect(r.pressReturnAfter)
        #expect(r.text.isEmpty)
    }

    @Test func longerSendPhraseWins() {
        let r = VoiceCommand.parse("here is the update send the message")
        #expect(r.pressReturnAfter)
        #expect(r.text == "here is the update")
    }

    @Test func doesNotMatchSendInsideAWord() {
        let r = VoiceCommand.parse("it was a godsend it changed everything")
        #expect(!r.pressReturnAfter)
        #expect(r.text == "it was a godsend it changed everything")
    }

    // MARK: - Line breaks

    @Test func newLineAfterSentenceBecomesBreak() {
        let out = VoiceCommand.formatLineBreaks("Item one. New line. Item two.")
        #expect(out == "Item one.\nItem two.")
    }

    @Test func newParagraphBecomesDoubleBreak() {
        let out = VoiceCommand.formatLineBreaks("First thought. New paragraph. Second thought.")
        #expect(out == "First thought.\n\nSecond thought.")
    }

    @Test func newLineAtStart() {
        let out = VoiceCommand.formatLineBreaks("new line and then text")
        #expect(out == "\nand then text")
    }

    @Test func leavesMidSentenceNewLineAlone() {
        // No clause boundary before the phrase: not a command.
        let out = VoiceCommand.formatLineBreaks("draw a new line of best fit")
        #expect(out == "draw a new line of best fit")
    }

    // MARK: - Pass-through

    @Test func plainTextUnchanged() {
        let r = VoiceCommand.parse("the quarterly numbers look strong")
        #expect(!r.discard)
        #expect(!r.pressReturnAfter)
        #expect(r.text == "the quarterly numbers look strong")
    }
}
