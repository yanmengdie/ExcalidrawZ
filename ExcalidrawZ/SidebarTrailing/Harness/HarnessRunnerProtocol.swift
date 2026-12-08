#if os(macOS)
import Foundation

enum HarnessRunner: String, CaseIterable, Codable, Identifiable, Sendable {
    case sample, codex, antigravity, ollama

    var id: String { rawValue }

    var name: String {
        switch self {
        case .sample: "Writing sample"
        case .codex: "Codex"
        case .antigravity: "Antigravity"
        case .ollama: "Ollama"
        }
    }

    var icon: String {
        switch self {
        case .sample: "doc.text"
        case .codex: "terminal"
        case .antigravity: "sparkles"
        case .ollama: "desktopcomputer"
        }
    }

    var supportsImage: Bool { self == .codex || self == .ollama }
}

struct HarnessRunnerModel: Codable, Identifiable, Sendable {
    let id: String
    let name: String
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
