/// How LLM refinement shapes the transcript. `.raw` disables the LLM stage
/// entirely (rule + dictionary refiners still run).
public enum FormattingMode: String, Codable, CaseIterable, Sendable {
    case raw
    case prose
    case bullets
    case email

    public var displayName: String {
        switch self {
        case .raw: "Raw"
        case .prose: "Prose"
        case .bullets: "Bullets"
        case .email: "Email"
        }
    }
}
