import Foundation

enum ShellStreamEvent: Sendable {
    case snapshot(ShellSnapshotResponse)
    case projectUpdated(ProjectShell)
    case projectRemoved(String)
    case threadUpdated(ThreadShell, location: String)
    case threadRemoved(String)
}

enum RPCError: LocalizedError {
    case notConnected
    case serverFailure(String)
    case disconnected
    case timeout

    var errorDescription: String? {
        switch self {
        case .notConnected: return "Not connected."
        case .serverFailure(let message): return message
        case .disconnected: return "Connection closed."
        case .timeout: return "Request timed out."
        }
    }
}

/// Live Effect RPC v4 JSON WebSocket session to a single T3 Code environment.
actor T3WebSocketSession {
    private let environment: PairedEnvironment
    private let client: T3Client
    private let onShellEvents: @MainActor @Sendable ([ShellStreamEvent]) -> Void
    private let onDisconnect: @MainActor @Sendable (Error?) -> Void

    private var urlSession: URLSession?
    private var webSocketTask: URLSessionWebSocketTask?
    private var receiveTask: Task<Void, Never>?
    private var pingTask: Task<Void, Never>?
    private var nextId: Int = 1
    private var shellRequestId: String?
    private var pendingExits: [String: CheckedContinuation<Data?, Error>] = [:]
    private var partBuffer = ""
    private var isClosed = false
    private let decoder = JSONDecoder()

    init(
        environment: PairedEnvironment,
        client: T3Client,
        onShellEvents: @escaping @MainActor @Sendable ([ShellStreamEvent]) -> Void,
        onDisconnect: @escaping @MainActor @Sendable (Error?) -> Void
    ) {
        self.environment = environment
        self.client = client
        self.onShellEvents = onShellEvents
        self.onDisconnect = onDisconnect
    }

    func connect(subscribeToShell: Bool = true, afterSequence: Int? = nil) async throws {
        isClosed = false
        let wsURL = try await client.mintWebSocketConnectionURL(for: environment)
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 25
        config.protocolClasses = []
        #if os(iOS)
        config.waitsForConnectivity = true
        #else
        config.waitsForConnectivity = false
        #endif
        let session = URLSession(configuration: config)
        let task = session.webSocketTask(with: wsURL)
        task.maximumMessageSize = 32 * 1024 * 1024
        self.urlSession = session
        self.webSocketTask = task
        task.resume()

        receiveTask = Task { [weak self] in
            await self?.receiveLoop()
        }
        pingTask = Task { [weak self] in
            await self?.pingLoop()
        }

        if subscribeToShell {
            try await subscribeShell(afterSequence: afterSequence)
        } else {
            try await sendFrame(["_tag": "Ping"])
        }
    }

    func close() {
        isClosed = true
        pingTask?.cancel()
        pingTask = nil
        receiveTask?.cancel()
        receiveTask = nil
        webSocketTask?.cancel(with: .normalClosure, reason: nil)
        webSocketTask = nil
        urlSession?.invalidateAndCancel()
        urlSession = nil
        for (_, cont) in pendingExits {
            cont.resume(throwing: RPCError.disconnected)
        }
        pendingExits.removeAll()
    }

    // MARK: - RPC Methods

    private func subscribeShell(afterSequence: Int?) async throws {
        var payload: [String: Any] = [
            "omitIdleSubagents": true,
            "omitOlderSettled": true,
        ]
        if let afterSequence {
            payload["afterSequence"] = afterSequence
        }
        let reqId = allocateRequestId()
        shellRequestId = reqId
        try await sendFrame([
            "_tag": "Request",
            "id": reqId,
            "tag": "orchestration.subscribeShell",
            "payload": payload,
            "headers": [],
        ])
    }

    @discardableResult
    func callRPC(tag: String, payload: Any, timeoutSeconds: Double = 15) async throws -> Data? {
        guard webSocketTask != nil, !isClosed else {
            throw RPCError.notConnected
        }
        let reqId = allocateRequestId()
        return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Data?, Error>) in
            pendingExits[reqId] = continuation
            Task { [weak self] in
                do {
                    try await self?.sendFrame([
                        "_tag": "Request",
                        "id": reqId,
                        "tag": tag,
                        "payload": payload,
                        "headers": [],
                    ])
                } catch {
                    await self?.failPending(requestId: reqId, error: error)
                }
            }
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(timeoutSeconds))
                await self?.failPending(requestId: reqId, error: RPCError.timeout)
            }
        }
    }

    func dispatchCommand(_ command: [String: Any]) async throws {
        _ = try await callRPC(tag: "orchestration.dispatchCommand", payload: command)
    }

    // MARK: - Wire Framing

    private func allocateRequestId() -> String {
        let id = String(nextId)
        nextId += 1
        return id
    }

    private func failPending(requestId: String, error: Error) {
        if let cont = pendingExits.removeValue(forKey: requestId) {
            cont.resume(throwing: error)
        }
    }

    private func failAllPending(error: Error) {
        let all = pendingExits
        pendingExits.removeAll()
        for (_, cont) in all {
            cont.resume(throwing: error)
        }
    }

    private func sendFrame(_ object: [String: Any]) async throws {
        guard let task = webSocketTask else { throw RPCError.notConnected }
        let data = try JSONSerialization.data(withJSONObject: object)
        guard let text = String(data: data, encoding: .utf8) else { return }
        try await task.send(.string(text))
    }

    private func pingLoop() async {
        while !Task.isCancelled && !isClosed {
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled && !isClosed else { break }
            try? await sendFrame(["_tag": "Ping"])
        }
    }

    private func receiveLoop() async {
        guard let task = webSocketTask else { return }
        while !Task.isCancelled && !isClosed {
            do {
                let message = try await task.receive()
                let text: String
                switch message {
                case .string(let s):
                    text = s
                case .data(let d):
                    text = String(decoding: d, as: UTF8.self)
                @unknown default:
                    continue
                }
                await handleRawText(text)
            } catch {
                if !isClosed {
                    let disconnectError = error
                    close()
                    await onDisconnect(disconnectError)
                }
                return
            }
        }
    }

    private func handleRawText(_ raw: String) async {
        // Reassemble split frames if a server sends \u001e-prefixed chunks.
        let whole: String
        if raw.hasPrefix("\u{001E}") {
            partBuffer.append(contentsOf: raw.dropFirst())
            return
        } else if !partBuffer.isEmpty {
            whole = partBuffer + raw
            partBuffer = ""
        } else {
            whole = raw
        }

        guard let data = whole.data(using: .utf8),
              let parsed = try? JSONSerialization.jsonObject(with: data) else {
            return
        }

        // Effect RpcSerialization.json may deliver either a single object or an array of frames.
        let frames: [[String: Any]]
        if let dict = parsed as? [String: Any] {
            frames = [dict]
        } else if let array = parsed as? [[String: Any]] {
            frames = array
        } else {
            return
        }

        for frame in frames {
            await handleFrame(frame)
        }
    }

    private func handleFrame(_ json: [String: Any]) async {
        guard let tag = json["_tag"] as? String else { return }

        switch tag {
        case "Pong":
            return

        case "Chunk":
            let requestId = Self.stringId(json["requestId"])
            if let requestId {
                try? await sendFrame(["_tag": "Ack", "requestId": requestId])
            }
            if requestId == shellRequestId, let values = json["values"] as? [[String: Any]] {
                var batch: [ShellStreamEvent] = []
                batch.reserveCapacity(values.count)
                for value in values {
                    if let event = decodeShellStreamItem(value) {
                        batch.append(event)
                    }
                }
                if !batch.isEmpty {
                    await onShellEvents(batch)
                }
            }

        case "Exit":
            guard let requestId = Self.stringId(json["requestId"]) else { return }
            if let cont = pendingExits.removeValue(forKey: requestId) {
                if let exitObj = json["exit"] as? [String: Any] {
                    if (exitObj["_tag"] as? String) == "Failure" {
                        let message = Self.extractFailureMessage(exitObj)
                        cont.resume(throwing: RPCError.serverFailure(message))
                    } else if let value = exitObj["value"],
                              JSONSerialization.isValidJSONObject(value),
                              let valueData = try? JSONSerialization.data(withJSONObject: value) {
                        cont.resume(returning: valueData)
                    } else {
                        cont.resume(returning: nil)
                    }
                } else {
                    cont.resume(returning: nil)
                }
            }

        case "Defect":
            let message = Self.extractFailureMessage(json)
            failAllPending(error: RPCError.serverFailure(message))

        case "ClientProtocolError":
            let message = Self.extractFailureMessage(json)
            if let ids = json["requestIds"] as? [Any] {
                for rawId in ids {
                    if let reqId = Self.stringId(rawId) {
                        failPending(requestId: reqId, error: RPCError.serverFailure(message))
                    }
                }
            } else {
                failAllPending(error: RPCError.serverFailure(message))
            }

        default:
            return
        }
    }

    private func decodeShellStreamItem(_ item: [String: Any]) -> ShellStreamEvent? {
        guard let kind = item["kind"] as? String else { return nil }
        switch kind {
        case "snapshot":
            if let snapObj = item["snapshot"],
               let data = try? JSONSerialization.data(withJSONObject: snapObj),
               let snapshot = try? decoder.decode(ShellSnapshotResponse.self, from: data) {
                return .snapshot(snapshot)
            }
        case "project.updated":
            if let projObj = item["project"],
               let data = try? JSONSerialization.data(withJSONObject: projObj),
               let project = try? decoder.decode(ProjectShell.self, from: data) {
                return .projectUpdated(project)
            }
        case "project.removed":
            if let projectId = item["projectId"] as? String {
                return .projectRemoved(projectId)
            }
        case "thread.updated":
            if let threadObj = item["thread"],
               let data = try? JSONSerialization.data(withJSONObject: threadObj),
               let thread = try? decoder.decode(ThreadShell.self, from: data) {
                let location = (item["location"] as? String) ?? "active"
                return .threadUpdated(thread, location: location)
            }
        case "thread.removed":
            if let threadId = item["threadId"] as? String {
                return .threadRemoved(threadId)
            }
        default:
            return nil
        }
        return nil
    }

    private static func stringId(_ value: Any?) -> String? {
        if let s = value as? String { return s }
        if let n = value as? NSNumber { return n.stringValue }
        return nil
    }

    private static func extractFailureMessage(_ obj: [String: Any]) -> String {
        if let data = try? JSONSerialization.data(withJSONObject: obj),
           let raw = String(data: data, encoding: .utf8) {
            if let range = raw.range(of: #""message":"([^"]+)""#, options: .regularExpression) {
                return String(raw[range])
                    .replacingOccurrences(of: "\"message\":\"", with: "")
                    .replacingOccurrences(of: "\"", with: "")
            }
        }
        return "Command failed."
    }
}

/// Pure builders for T3 Code Orchestration V2 `orchestration.dispatchCommand` payloads.
enum T3Commands {
    static func newCommandId() -> String {
        "cmd-\(UUID().uuidString.lowercased())"
    }

    static func settle(threadId: String) -> [String: Any] {
        [
            "type": "thread.settle",
            "commandId": newCommandId(),
            "threadId": threadId,
        ]
    }

    static func unsettle(threadId: String) -> [String: Any] {
        [
            "type": "thread.unsettle",
            "commandId": newCommandId(),
            "threadId": threadId,
            "reason": "user",
        ]
    }

    static func snooze(threadId: String, until: Date) -> [String: Any] {
        [
            "type": "thread.snooze",
            "commandId": newCommandId(),
            "threadId": threadId,
            "snoozedUntil": T3DateParser.formatISO(until),
        ]
    }

    static func unsnooze(threadId: String) -> [String: Any] {
        [
            "type": "thread.unsnooze",
            "commandId": newCommandId(),
            "threadId": threadId,
            "reason": "user",
        ]
    }

    static func respondApproval(threadId: String, requestId: String, decision: String, feedback: String? = nil) -> [String: Any] {
        var cmd: [String: Any] = [
            "type": "runtime-request.respond",
            "commandId": newCommandId(),
            "threadId": threadId,
            "requestId": requestId,
            "decision": decision,
        ]
        if let feedback, !feedback.isEmpty {
            cmd["feedback"] = feedback
        }
        return cmd
    }

    static func respondUserInput(threadId: String, requestId: String, answers: [String: Any]) -> [String: Any] {
        [
            "type": "runtime-request.respond",
            "commandId": newCommandId(),
            "threadId": threadId,
            "requestId": requestId,
            "answers": answers,
        ]
    }

    static func dismissUserInput(threadId: String, requestId: String) -> [String: Any] {
        [
            "type": "thread.user-input.dismiss",
            "commandId": newCommandId(),
            "threadId": threadId,
            "requestId": requestId,
        ]
    }

    static func sendMessage(
        threadId: String,
        text: String,
        activeRunId: String?,
        modelSelection: ModelSelectionRecord? = nil
    ) -> [String: Any] {
        let dispatchMode: [String: Any] = activeRunId != nil
            ? ["type": "queue_after_active"]
            : ["type": "start_immediately"]
        var cmd: [String: Any] = [
            "type": "message.dispatch",
            "commandId": newCommandId(),
            "threadId": threadId,
            "messageId": "msg-\(UUID().uuidString.lowercased())",
            "createdBy": "user",
            "creationSource": "mobile",
            "text": text,
            "attachments": [],
            "dispatchMode": dispatchMode,
        ]
        if let modelSelection {
            var selectionDict: [String: Any] = ["model": modelSelection.model]
            if let instanceId = modelSelection.resolvedInstanceId {
                selectionDict["instanceId"] = instanceId
            }
            cmd["modelSelection"] = selectionDict
        }
        return cmd
    }

    static func stopThread(threadId: String, activeRunId: String?) -> [String: Any] {
        if let activeRunId {
            return [
                "type": "run.interrupt",
                "commandId": newCommandId(),
                "threadId": threadId,
                "runId": activeRunId,
            ]
        }
        return [
            "type": "thread.stop",
            "commandId": newCommandId(),
            "threadId": threadId,
        ]
    }

    static func encodeToJSONString(_ command: [String: Any]) throws -> String {
        let data = try JSONSerialization.data(withJSONObject: command)
        guard let str = String(data: data, encoding: .utf8) else {
            throw RPCError.serverFailure("Could not encode command.")
        }
        return str
    }

    static func decodeFromJSONString(_ jsonString: String) throws -> [String: Any] {
        guard let data = jsonString.data(using: .utf8),
              let dict = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw RPCError.serverFailure("Invalid relayed command.")
        }
        return dict
    }

    static func parseAvailableModels(from configData: Data) -> [AvailableModel] {
        guard let root = try? JSONSerialization.jsonObject(with: configData) as? [String: Any],
              let providers = root["providers"] as? [[String: Any]] else {
            return []
        }
        var results: [AvailableModel] = []
        for provider in providers {
            if let enabled = provider["enabled"] as? Bool, !enabled { continue }
            guard let instanceId = provider["instanceId"] as? String,
                  let driver = provider["driver"] as? String,
                  let models = provider["models"] as? [[String: Any]] else { continue }
            let rawName = provider["displayName"] as? String
            let providerName = (rawName?.isEmpty == false ? rawName! : ModelSelectionRecord.providerLabel(for: driver))
            for model in models {
                guard let slug = model["slug"] as? String, !slug.isEmpty else { continue }
                let name = (model["name"] as? String) ?? slug
                results.append(
                    AvailableModel(
                        instanceId: instanceId,
                        providerName: providerName,
                        driver: driver,
                        slug: slug,
                        displayName: name
                    )
                )
            }
        }
        return results
    }
}

/// Executes relayed Watch write commands and config RPCs on iPhone over iPhone's WebSocket connection.
/// Works even when iOS cold-wakes the companion app in the background via WatchConnectivity.
actor T3CommandRelay {
    static let shared = T3CommandRelay()

    private let client = T3Client()
    private var sessions: [String: T3WebSocketSession] = [:]

    func execute(environmentId: String, commandJson: String) async throws {
        let command = try T3Commands.decodeFromJSONString(commandJson)
        _ = try await callRPC(environmentId: environmentId, tag: "orchestration.dispatchCommand", payload: command)
    }

    func fetchModels(environmentId: String) async throws -> [AvailableModel] {
        guard let data = try await callRPC(environmentId: environmentId, tag: "server.getConfig", payload: [:] as [String: Any]) else {
            return []
        }
        return T3Commands.parseAvailableModels(from: data)
    }

    private func callRPC(environmentId: String, tag: String, payload: Any) async throws -> Data? {
        var environments = KeychainStore.loadEnvironments()
        guard let index = environments.firstIndex(where: { $0.id == environmentId }) else {
            throw RPCError.serverFailure("Environment not paired on iPhone.")
        }

        var env = environments[index]
        if env.needsRenewal {
            env = try await client.renewAccessToken(for: env)
            environments[index] = env
            KeychainStore.saveEnvironments(environments)
        }

        if let existing = sessions[environmentId] {
            do {
                return try await existing.callRPC(tag: tag, payload: payload)
            } catch {
                await existing.close()
                sessions.removeValue(forKey: environmentId)
            }
        }

        let session = T3WebSocketSession(
            environment: env,
            client: client,
            onShellEvents: { _ in },
            onDisconnect: { [weak self] _ in
                Task { await self?.clearSession(for: environmentId) }
            }
        )
        try await session.connect(subscribeToShell: false)
        sessions[environmentId] = session

        do {
            return try await session.callRPC(tag: tag, payload: payload)
        } catch {
            await session.close()
            sessions.removeValue(forKey: environmentId)
            throw error
        }
    }

    private func clearSession(for environmentId: String) {
        sessions.removeValue(forKey: environmentId)
    }
}
