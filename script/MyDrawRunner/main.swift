import AppKit
import Foundation
import Darwin

private struct CommandResult {
    let status: Int32
    let output: Data

    var text: String {
        String(decoding: output, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

private struct RunnerFailure: LocalizedError {
    var message: String
    var errorDescription: String? { message }
}

private let home = FileManager.default.homeDirectoryForCurrentUser
private let searchPaths = [
    home.appendingPathComponent(".local/bin").path,
    home.appendingPathComponent(".antigravity/antigravity/bin").path,
    "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin"
]

private func executable(_ name: String) -> URL? {
    let fileManager = FileManager.default
    let candidates = searchPaths.map { URL(fileURLWithPath: $0).appendingPathComponent(name) }
    let bundledCodex = URL(fileURLWithPath: "/Applications/Codex.app/Contents/Resources/codex")
    return (name == "codex" ? candidates + [bundledCodex] : candidates).first {
        let info = try? $0.resolvingSymlinksInPath().resourceValues(forKeys: [.isRegularFileKey])
        return info?.isRegularFile == true && fileManager.isExecutableFile(atPath: $0.path)
    }
}

private func command(_ executable: URL, _ arguments: [String], directory: URL,
                     input: Data? = nil, timeout: TimeInterval) throws -> CommandResult {
    let stdin = directory.appendingPathComponent("stdin")
    let stdout = directory.appendingPathComponent("stdout")
    let stderr = directory.appendingPathComponent("stderr")
    try (input ?? Data()).write(to: stdin)
    try Data().write(to: stdout)
    try Data().write(to: stderr)
    let inputHandle = try FileHandle(forReadingFrom: stdin)
    let outputHandle = try FileHandle(forWritingTo: stdout)
    let errorHandle = try FileHandle(forWritingTo: stderr)
    defer {
        try? inputHandle.close()
        try? outputHandle.close()
        try? errorHandle.close()
    }

    let process = Process()
    process.executableURL = executable
    process.arguments = arguments
    process.currentDirectoryURL = directory
    var environment = ProcessInfo.processInfo.environment
    environment["PATH"] = searchPaths.joined(separator: ":")
    environment["HOME"] = home.path
    process.environment = environment
    process.standardInput = inputHandle
    process.standardOutput = outputHandle
    process.standardError = errorHandle
    let completed = DispatchSemaphore(value: 0)
    process.terminationHandler = { _ in completed.signal() }
    try process.run()
    if completed.wait(timeout: .now() + timeout) == .timedOut {
        process.terminate()
        if completed.wait(timeout: .now() + 2) == .timedOut {
            kill(process.processIdentifier, SIGKILL)
            process.waitUntilExit()
        }
        throw RunnerFailure(message: "The CLI timed out.")
    }
    return CommandResult(status: process.terminationStatus, output: try Data(contentsOf: stdout))
}

private func codexModels(_ data: Data) -> [HarnessRunnerModel] {
    struct Catalog: Decodable {
        struct Model: Decodable {
            struct Reasoning: Decodable { let effort: String }

            let slug: String
            let display_name: String
            let visibility: String
            let supported_reasoning_levels: [Reasoning]?
        }
        let models: [Model]
    }
    let models = (try? JSONDecoder().decode(Catalog.self, from: data).models) ?? []
    return models.filter { $0.visibility == "list" }.map { model in
        let efforts = model.supported_reasoning_levels?.compactMap { HarnessReasoningEffort(rawValue: $0.effort) }
        return HarnessRunnerModel(id: model.slug, name: model.display_name, efforts: efforts)
    }
}

private func antigravityModels(_ text: String) -> [HarnessRunnerModel] {
    var models: [HarnessRunnerModel] = []
    for line in text.split(whereSeparator: \.isNewline) {
        let fields = line.split(separator: "\t", maxSplits: 1)
        guard fields.count == 2, validModel(String(fields[0])) else { continue }
        let id = String(fields[0])
        let name = String(fields[1])
        guard let effort = HarnessReasoningEffort.allCases.first(where: {
            id.hasSuffix("-" + $0.rawValue) && name.lowercased().hasSuffix(" (" + $0.rawValue + ")")
        }) else {
            models.append(HarnessRunnerModel(id: id, name: name))
            continue
        }
        let baseID = String(id.dropLast(effort.rawValue.count + 1))
        if let index = models.firstIndex(where: { $0.id == baseID }) {
            models[index].efforts = HarnessReasoningEffort.allCases.filter {
                $0 == effort || models[index].efforts?.contains($0) == true
            }
        } else {
            let baseName = String(name.dropLast(effort.rawValue.count + 3))
            models.append(HarnessRunnerModel(id: baseID, name: baseName, efforts: [effort]))
        }
    }
    return models
}

private func validModel(_ model: String) -> Bool {
    model.range(of: #"^[A-Za-z0-9][A-Za-z0-9._:/-]{0,127}$"#, options: .regularExpression) != nil
}

private func discover(in directory: URL) -> HarnessRunnerReply {
    let runners: [(HarnessRunner, String)] = [(.codex, "codex"), (.antigravity, "agy")]
    let installations = runners.map { runner, name in
        guard let binary = executable(name) else {
            return HarnessRunnerInstallation(runner: runner, version: nil, models: [], status: "CLI not found")
        }
        guard let version = try? command(binary, ["--version"], directory: directory, timeout: 4),
              version.status == 0, !version.text.isEmpty else {
            return HarnessRunnerInstallation(runner: runner, version: nil, models: [], status: "CLI could not start")
        }
        let modelArgs = runner == .codex ? ["debug", "models", "--bundled"] : ["models"]
        let result = try? command(binary, modelArgs, directory: directory, timeout: 9)
        let models: [HarnessRunnerModel]
        if let result, result.status == 0 {
            models = runner == .codex ? codexModels(result.output) : antigravityModels(result.text)
        } else {
            models = []
        }
        let status = models.isEmpty ? "Default model available after CLI sign-in" : nil
        return HarnessRunnerInstallation(runner: runner, version: String(version.text.prefix(70)), models: models, status: status)
    }
    return HarnessRunnerReply(installations: installations)
}

private func draft(_ request: HarnessRunnerRequest, in directory: URL) throws -> HarnessRunnerReply {
    guard let runner = request.runner,
          let prompt = request.prompt, !prompt.isEmpty, prompt.utf8.count <= 400_000,
          request.model.map(validModel) ?? true else {
        throw RunnerFailure(message: "Invalid draft request.")
    }
    guard let binary = executable(runner == .codex ? "codex" : "agy") else {
        throw RunnerFailure(message: "\(runner.name) CLI was not found.")
    }

    let model = request.model.map { ["--model", $0] } ?? []
    let answer: String
    if runner == .codex {
        let reply = directory.appendingPathComponent("reply.txt")
        var args = [
            "-a", "never", "--disable", "shell_tool", "--disable", "hooks", "--disable", "plugins",
            "-c", "web_search=\"disabled\"", "exec", "--ignore-user-config", "--ephemeral",
            "--sandbox", "read-only", "--skip-git-repo-check", "--output-last-message", reply.path
        ] + model
        if let effort = request.effort {
            args += ["-c", "model_reasoning_effort=\"\(effort.rawValue)\""]
        }
        for (index, image) in (request.images ?? []).enumerated() {
            guard let data = Data(base64Encoded: image), data.count <= 5_000_000 else {
                throw RunnerFailure(message: "An image attachment could not be read.")
            }
            let format: String
            if data.starts(with: [137, 80, 78, 71, 13, 10, 26, 10]) {
                format = "png"
            } else if data.starts(with: [255, 216, 255]) {
                format = "jpg"
            } else {
                throw RunnerFailure(message: "Choose a PNG or JPEG attachment.")
            }
            let attachment = directory.appendingPathComponent("attachment-\(index).\(format)")
            try data.write(to: attachment)
            args += ["--image", attachment.path]
        }
        let result = try command(binary, args + ["--", "-"], directory: directory, input: Data(prompt.utf8), timeout: 165)
        guard result.status == 0, let text = try? String(contentsOf: reply, encoding: .utf8) else {
            throw RunnerFailure(message: "Codex could not generate a draft. Check codex login status and the selected model.")
        }
        answer = text
    } else {
        let settings = """
        {"toolPermission":"request-review","permissions":{"allow":[],"deny":["command(*)","read_file(*)","write_file(*)","read_url(*)","execute_url(*)","download_url(*)","mcp(*)"]}}
        """
        var args = [
            "--sandbox", "--disable-slash-commands", "--settings", settings,
            "--input-format", "stream-json", "--output-format", "stream-json", "--print-timeout", "160s"
        ] + model
        if let effort = request.effort {
            args += ["--effort", effort.rawValue]
        }
        let event = try JSONSerialization.data(withJSONObject: [
            "event": "user", "message": ["content": prompt]
        ])
        let result = try command(binary, args, directory: directory, input: event + Data([10]), timeout: 165)
        struct Event: Decodable {
            struct Result: Decodable {
                let status: String
                let response: String?
            }
            let event: String
            let result: Result?
        }
        let last = result.output.split(separator: 10).reversed().lazy
            .compactMap { try? JSONDecoder().decode(Event.self, from: Data($0)) }
            .first { $0.event == "result" }?.result
        guard result.status == 0, last?.status == "SUCCESS", let text = last?.response else {
            throw RunnerFailure(message: "Antigravity could not generate a draft. Check agy sign-in and the selected model.")
        }
        answer = text
    }
    let text = answer.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !text.isEmpty, text.utf8.count < HarnessRunnerBridge.replyLimit / 2 else {
        throw RunnerFailure(message: "The CLI returned an empty or oversized draft.")
    }
    return HarnessRunnerReply(answer: text)
}

private func serve(ticket: URL) async throws {
    let name = ticket.deletingPathExtension().lastPathComponent.split(separator: "-", maxSplits: 1)
    let parent = Bundle.main.bundleURL.deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().resolvingSymlinksInPath()
    guard ticket.isFileURL, ticket.pathExtension == HarnessRunnerBridge.ticketExtension,
          name.count == 2, let token = UUID(uuidString: String(name[1])),
          let port = UInt16(name[0]), [8486, 8487].contains(port),
          let identifier = Bundle(url: parent)?.bundleIdentifier,
          NSRunningApplication.runningApplications(withBundleIdentifier: identifier).contains(where: {
              $0.bundleURL?.resolvingSymlinksInPath().path == parent.path
          }),
          let url = URL(string: "http://127.0.0.1:\(port)\(HarnessRunnerBridge.path)") else { return }

    let configuration = URLSessionConfiguration.ephemeral
    configuration.connectionProxyDictionary = [:]
    var request = URLRequest(url: url, timeoutInterval: 6)
    request.setValue("Bearer " + token.uuidString, forHTTPHeaderField: "Authorization")
    request.httpMethod = "POST"
    let session = URLSession(configuration: configuration)
    defer { session.finishTasksAndInvalidate() }
    let (data, response) = try await session.data(for: request)
    guard (response as? HTTPURLResponse)?.statusCode == 200, data.count <= 8_000_000 else { return }
    let job = try JSONDecoder().decode(HarnessRunnerRequest.self, from: data)
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("mydraw-runner-" + UUID().uuidString)
    var reply: HarnessRunnerReply
    do {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false,
            attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: root) }
        reply = job.runner == nil ? discover(in: root) : try draft(job, in: root)
    } catch {
        reply = HarnessRunnerReply(error: error.localizedDescription)
    }
    request.httpMethod = "PUT"
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    request.httpBody = try JSONEncoder().encode(reply)
    _ = try await session.data(for: request)
}

@MainActor
private final class RunnerDelegate: NSObject, NSApplicationDelegate {
    private var started = false

    func application(_ application: NSApplication, open urls: [URL]) {
        guard !started, let ticket = urls.first else { return }
        started = true
        Task {
            try? await serve(ticket: ticket)
            application.terminate(nil)
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        Task {
            try? await Task.sleep(for: .seconds(5))
            if !started { NSApplication.shared.terminate(nil) }
        }
    }
}

MainActor.assumeIsolated {
    let application = NSApplication.shared
    let delegate = RunnerDelegate()
    application.delegate = delegate
    withExtendedLifetime(delegate) { application.run() }
}
