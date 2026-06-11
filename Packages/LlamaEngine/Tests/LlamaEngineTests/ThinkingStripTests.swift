import Testing
@testable import LlamaEngine

/// Qwen3 is a hybrid reasoning model; even with thinking disabled the chat
/// template emits a (usually empty) `<think>…</think>` block. These verify we
/// strip it without eating legitimate output.
struct ThinkingStripTests {
    @Test func stripsEmptyThinkBlock() {
        let raw = "<think>\n\n</think>\n\nShip the feature on Thursday."
        #expect(LlamaEngine.stripThinking(raw) == "Ship the feature on Thursday.")
    }

    @Test func stripsNonEmptyThinkBlock() {
        let raw = "<think>The user rambled; clean it.</think>We should ship Thursday."
        #expect(LlamaEngine.stripThinking(raw) == "We should ship Thursday.")
    }

    @Test func leavesPlainOutputUntouched() {
        let raw = "  We should ship the feature on Thursday.  "
        #expect(LlamaEngine.stripThinking(raw) == "We should ship the feature on Thursday.")
    }

    @Test func doesNotEatContentBeforeAStandaloneCloseTag() {
        // No opening tag and real text precedes a stray close tag: keep it all.
        let raw = "Use the </think> tag to close a block."
        #expect(LlamaEngine.stripThinking(raw) == "Use the </think> tag to close a block.")
    }

    @Test func handlesMissingThinkBlock() {
        let raw = "Just the answer, no reasoning."
        #expect(LlamaEngine.stripThinking(raw) == "Just the answer, no reasoning.")
    }
}
