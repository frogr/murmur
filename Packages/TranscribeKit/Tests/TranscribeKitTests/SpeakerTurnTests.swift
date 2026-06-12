import Foundation
import Testing
@testable import TranscribeKit

struct SpeakerTurnTests {
    private func turn(
        _ speaker: String, _ start: TimeInterval, _ end: TimeInterval, _ text: String
    ) -> SpeakerTurn {
        SpeakerTurn(speaker: speaker, start: start, end: end, text: text)
    }

    @Test func interleavesChannelsByTime() {
        let events = [
            turn("Them", 5, 9, "How was the demo?"),
            turn("Me", 0, 4, "Hey everyone."),
            turn("Me", 10, 14, "It went well."),
        ]
        let merged = SpeakerTurn.interleave(events)
        #expect(merged.map(\.speaker) == ["Me", "Them", "Me"])
        #expect(merged[0].text == "Hey everyone.")
    }

    @Test func mergesSameSpeakerRuns() {
        let events = [
            turn("Me", 0, 4, "First thought."),
            turn("Me", 5, 8, "Second thought."),
            turn("Them", 30, 33, "Reply."),
        ]
        let merged = SpeakerTurn.interleave(events)
        #expect(merged.count == 2)
        #expect(merged[0].text == "First thought. Second thought.")
        #expect(merged[0].end == 8)
    }

    @Test func doesNotMergeAcrossLargeGaps() {
        let events = [
            turn("Me", 0, 4, "Before the silence."),
            turn("Me", 60, 63, "After the silence."),
        ]
        #expect(SpeakerTurn.interleave(events).count == 2)
    }

    @Test func dropsEmptyEvents() {
        let events = [turn("Me", 0, 1, ""), turn("Them", 2, 3, "Hello.")]
        let merged = SpeakerTurn.interleave(events)
        #expect(merged.count == 1)
        #expect(merged[0].speaker == "Them")
    }

    @Test func rendersTimestampedLines() {
        let turns = [
            turn("Me", 0, 4, "Hi."),
            turn("Them", 65, 70, "Hello."),
        ]
        let text = SpeakerTurn.renderTranscript(turns)
        #expect(text == "[0:00] Me: Hi.\n[1:05] Them: Hello.")
    }

    @Test func timestampFormatsHours() {
        #expect(SpeakerTurn.timestamp(3725) == "1:02:05")
        #expect(SpeakerTurn.timestamp(59) == "0:59")
    }

    // MARK: - Echo dedup (real lines from a user-reported bleed transcript)

    @Test func dropsMicEchoOfSystemAudio() {
        let events = [
            turn("Them", 21, 24, "Like, it's crazy that he just gets away with so much"),
            turn("Me", 22, 26, "Like, it's crazy that he just gets away with so much and nobody is, like, researched enough"),
            turn("Them", 24, 26, "and nobody has, like, researched enough to call him out on anything."),
        ]
        let cleaned = SpeakerTurn.dropEchoDuplicates(events)
        #expect(cleaned.map(\.speaker) == ["Them", "Them"])
    }

    @Test func keepsGenuineMicSpeechMixedWithEcho() {
        // Real reaction + trailing echo: most bigrams are original, keep it.
        let events = [
            turn("Them", 34, 40, "you read them verbatim and then you move on to the next thing"),
            turn("Me", 34, 41, "Yeah, that is really true. There is no analysis going on there at all, I totally agree with that point he keeps making honestly."),
        ]
        let cleaned = SpeakerTurn.dropEchoDuplicates(events)
        #expect(cleaned.contains { $0.speaker == "Me" })
    }

    @Test func keepsShortRepliesEvenWithSharedWords() {
        let events = [
            turn("Them", 10, 14, "that is true and crazy"),
            turn("Me", 14, 15, "That's true."),
        ]
        let cleaned = SpeakerTurn.dropEchoDuplicates(events)
        #expect(cleaned.contains { $0.speaker == "Me" })
    }

    @Test func micOnlyMeetingsUntouched() {
        let events = [
            turn("Me", 0, 4, "Just me talking."),
            turn("Me", 5, 9, "Still just me."),
        ]
        #expect(SpeakerTurn.dropEchoDuplicates(events) == events)
    }

    @Test func doesNotDropEchoFarApartInTime() {
        // Same words a minute later is repetition, not echo.
        let events = [
            turn("Them", 10, 13, "we should look at the numbers again"),
            turn("Me", 70, 73, "we should look at the numbers again"),
        ]
        let cleaned = SpeakerTurn.dropEchoDuplicates(events)
        #expect(cleaned.count == 2)
    }

    // MARK: - Echo prefix trimming (real lines from a user-reported transcript:
    // the ad's tail bled into the front of the user's next turn)

    @Test func trimsEchoTailOffMixedMicTurn() {
        let events = [
            turn("Them", 10, 26, "not rushed not disposable not ordinary rather intentional luxurious timeless"),
            turn("Me", 26, 32, "luxurious timeless okay so that was the ad that we were seeing about"),
        ]
        let cleaned = SpeakerTurn.trimEchoPrefixes(events)
        let me = cleaned.first { $0.speaker == "Me" }
        #expect(me?.text == "okay so that was the ad that we were seeing about")
        #expect((me?.start ?? 0) > 26)
    }

    @Test func dropsMicTurnThatIsAllEchoDebris() {
        // Verbatim echo head plus a couple of misheard words: nothing real left.
        let events = [
            turn("Them", 10, 26, "rather intentional luxurious timeless"),
            turn("Me", 26, 29, "luxurious timeless how much"),
        ]
        let cleaned = SpeakerTurn.trimEchoPrefixes(events)
        #expect(!cleaned.contains { $0.speaker == "Me" })
    }

    @Test func keepsGenuineReplySharingOneWord() {
        let events = [
            turn("Them", 10, 14, "the design is timeless and intentional"),
            turn("Me", 14, 18, "timeless is exactly the word I would use for it too"),
        ]
        let cleaned = SpeakerTurn.trimEchoPrefixes(events)
        #expect(cleaned.contains { $0.text.hasPrefix("timeless is exactly") })
    }

    @Test func ignoresMatchingWordsFarApartInTime() {
        let events = [
            turn("Them", 10, 13, "luxurious timeless collection"),
            turn("Me", 70, 75, "luxurious timeless is how I would describe the launch plan"),
        ]
        let cleaned = SpeakerTurn.trimEchoPrefixes(events)
        #expect(cleaned.contains { $0.text.hasPrefix("luxurious timeless is how") })
    }

    @Test func trimMatchesAcrossPunctuationAndCase() {
        let events = [
            turn("Them", 10, 20, "The future looks like: Collection, not rushed."),
            turn("Me", 20, 26, "collection not rushed and that is my honest reaction to the whole video"),
        ]
        let cleaned = SpeakerTurn.trimEchoPrefixes(events)
        let me = cleaned.first { $0.speaker == "Me" }
        #expect(me?.text == "and that is my honest reaction to the whole video")
    }

    @Test func trimLeavesMicOnlyMeetingsUntouched() {
        let events = [
            turn("Me", 0, 4, "Just me talking."),
            turn("Me", 5, 9, "Still just me."),
        ]
        #expect(SpeakerTurn.trimEchoPrefixes(events) == events)
    }
}
