import Foundation

/// One step of the text post-processing pipeline. Refiners are composable in
/// an ordered chain; each receives the previous one's output.
public protocol TextRefiner: Sendable {
    var name: String { get }
    func refine(_ text: String) async throws -> String
}

/// Runs refiners in order. A refiner that throws is skipped (the chain
/// continues with the last good text) — refinement must never lose the
/// transcript.
public struct RefinerChain: TextRefiner {
    public let name = "chain"
    public let refiners: [any TextRefiner]

    public init(_ refiners: [any TextRefiner]) {
        self.refiners = refiners
    }

    /// Never throws: a failing stage is skipped and the chain continues with
    /// the last good text — refinement must never lose the transcript.
    public func refine(_ text: String) async -> String {
        var current = text
        for refiner in refiners {
            do {
                current = try await refiner.refine(current)
            } catch {
                continue
            }
        }
        return current
    }
}
