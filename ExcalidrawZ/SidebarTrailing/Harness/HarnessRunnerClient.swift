#if os(macOS)
import AppKit
import FlyingFox

actor HarnessRunnerJobs {
    static let shared = HarnessRunnerJobs()

    private struct Job {
        var request: HarnessRunnerRequest?
        var reply: HarnessRunnerReply?
    }

    private var jobs: [UUID: Job] = [:]

    func add(_ request: HarnessRunnerRequest) -> UUID {
        let token = UUID()
        jobs[token] = Job(request: request)
        return token
    }

    func take(_ token: UUID) -> HarnessRunnerRequest? {
        let request = jobs[token]?.request
        jobs[token]?.request = nil
        return request
    }

    func store(_ reply: HarnessRunnerReply, token: UUID) -> Bool {
        guard let job = jobs[token], job.request == nil, job.reply == nil else { return false }
        jobs[token]?.reply = reply
        return true
    }

    func result(_ token: UUID) -> HarnessRunnerReply? { jobs[token]?.reply }
    func remove(_ token: UUID) { jobs.removeValue(forKey: token) }
}

struct HarnessRunnerRoute: HTTPHandler {
    func handleRequest(_ request: HTTPRequest) async throws -> HTTPResponse {
        guard request.headers[HTTPHeader("Origin")] == nil,
              let authorization = request.headers[HTTPHeader("Authorization")],
              authorization.hasPrefix("Bearer "),
              let token = UUID(uuidString: String(authorization.dropFirst("Bearer ".count))) else {
            return HTTPResponse(statusCode: .notFound)
        }
        if request.method == .POST, let job = await HarnessRunnerJobs.shared.take(token) {
            return HTTPResponse(statusCode: .ok, headers: [.contentType: "application/json"],
                                body: try JSONEncoder().encode(job))
        }
        if request.method == .PUT,
           let length = request.headers[HTTPHeader("Content-Length")].flatMap(Int.init),
           (1...HarnessRunnerBridge.replyLimit).contains(length),
           let reply = try? JSONDecoder().decode(HarnessRunnerReply.self, from: await request.bodyData),
           await HarnessRunnerJobs.shared.store(reply, token: token) {
            return HTTPResponse(statusCode: .ok)
        }
        return HTTPResponse(statusCode: .notFound)
    }
}

enum HarnessRunnerClient {
    @MainActor
    static func run(_ request: HarnessRunnerRequest) async throws -> HarnessRunnerReply {
        let helper = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/MyDraw Runner.app")
        guard FileManager.default.fileExists(atPath: helper.path) else {
            throw HarnessError.message("Local CLI runners are available in the packaged MyDraw preview.")
        }

        let jobs = HarnessRunnerJobs.shared
        let token = await jobs.add(request)
        let ticket = FileManager.default.temporaryDirectory.appendingPathComponent(
            "\(ExcalidrawServer.port)-\(token.uuidString).\(HarnessRunnerBridge.ticketExtension)")
        defer { try? FileManager.default.removeItem(at: ticket) }
        do {
            try Data().write(to: ticket, options: .withoutOverwriting)
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = false
            configuration.createsNewApplicationInstance = true
            // The sandbox strips launch arguments and environment overrides from NSWorkspace.
            // Launch Services delivers the empty ticket as a document open event instead.
            let application = try await NSWorkspace.shared.open([ticket], withApplicationAt: helper,
                                                                 configuration: configuration)
            let deadline = ContinuousClock.now + .seconds(request.runner == nil ? 28 : 185)
            while ContinuousClock.now < deadline {
                if let reply = await jobs.result(token) {
                    await jobs.remove(token)
                    if let error = reply.error { throw HarnessError.message(error) }
                    return reply
                }
                if application.isTerminated, await jobs.result(token) == nil { break }
                try await Task.sleep(for: .milliseconds(120))
            }
            throw HarnessError.message("The local runner did not return a result.")
        } catch {
            await jobs.remove(token)
            throw error
        }
    }
}
#endif
