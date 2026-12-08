#if os(macOS)
import Foundation

enum HarnessRunner: String, CaseIterable, Codable, Identifiable, Sendable {
    case codex, antigravity

    var id: String { rawValue }

    var name: String {
        switch self {
        case .codex: "Codex"
        case .antigravity: "Antigravity"
        }
    }

    var icon: String {
        switch self {
        case .codex: "terminal"
        case .antigravity: "sparkles"
        }
    }

    var supportsImage: Bool { self == .codex }
}

enum HarnessReasoningEffort: String, CaseIterable, Codable, Identifiable, Sendable {
    case none, minimal, low, medium, high, xhigh, max

    var id: String { rawValue }
    var name: String { self == .xhigh ? "Extra high" : rawValue.capitalized }
}

struct HarnessRunnerModel: Codable, Identifiable, Sendable {
    let id: String
    let name: String
    var efforts: [HarnessReasoningEffort]? = nil
}

struct HarnessRunnerInstallation: Codable, Sendable {
    let runner: HarnessRunner
    let version: String?
    let models: [HarnessRunnerModel]
    let status: String?
}

struct HarnessRunnerRequest: Codable, Sendable {
    var runner: HarnessRunner?
    var model: String?
    var effort: HarnessReasoningEffort?
    var prompt: String?
    var images: [String]?
}

struct HarnessRunnerReply: Codable, Sendable {
    var installations: [HarnessRunnerInstallation]? = nil
    var answer: String? = nil
    var error: String? = nil
}

enum HarnessRunnerBridge {
    static let path = "/native/runner"
    static let ticketExtension = "mydraw-runner-ticket"
    static let replyLimit = 1_000_000
}
#endif
