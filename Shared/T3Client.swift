import Foundation

enum T3ClientError: LocalizedError {
    case invalidURL(String)
    case httpStatus(Int, String)
    case decoding(String)
    case unauthorized(String)

    var errorDescription: String? {
        switch self {
        case .invalidURL(let url):
            return "Invalid URL: \(url)"
        case .httpStatus(let code, let body):
            if body.isEmpty { return "Server returned HTTP \(code)." }
            return "HTTP \(code): \(body)"
        case .decoding(let msg):
            return "Unexpected server response: \(msg)"
        case .unauthorized(let msg):
            return msg.isEmpty ? "Session expired. Pair again on iPhone." : msg
        }
    }
}

/// HTTP client for direct T3 Code environment endpoints over T3 Connect tunnel URLs.
actor T3Client {
    static let orchestrationProtocolVersion = "2"
    private let session: URLSession

    init(session: URLSession? = nil) {
        if let session {
            self.session = session
        } else {
            let config = URLSessionConfiguration.default
            config.timeoutIntervalForRequest = 20
            config.timeoutIntervalForResource = 25
            config.waitsForConnectivity = true
            self.session = URLSession(configuration: config)
        }
    }

    func fetchDescriptor(httpBaseURL: String) async throws -> EnvironmentDescriptorResponse {
        let urlString = "\(httpBaseURL)/.well-known/t3/environment"
        guard let url = URL(string: urlString) else { throw T3ClientError.invalidURL(urlString) }
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.setValue("application/json", forHTTPHeaderField: "Accept")

        let (data, response) = try await session.data(for: req)
        try validateResponse(response, data: data)
        return try decode(EnvironmentDescriptorResponse.self, from: data)
    }

    /// Exchanges a one-time pairing credential for a self-renewing DPoP-bound access token.
    func pairEnvironment(target: ResolvedPairingTarget) async throws -> PairedEnvironment {
        let descriptor = try await fetchDescriptor(httpBaseURL: target.httpBaseURL)
        let signer = DPoPSigner()
        let tokenURLString = "\(target.httpBaseURL)/oauth/token"
        guard let tokenURL = URL(string: tokenURLString) else {
            throw T3ClientError.invalidURL(tokenURLString)
        }

        let proof = try signer.createProof(method: "POST", url: tokenURLString)
        var req = URLRequest(url: tokenURL)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue(proof, forHTTPHeaderField: "DPoP")
        req.httpBody = formEncode([
            ("grant_type", "urn:ietf:params:oauth:grant-type:token-exchange"),
            ("subject_token", target.credential),
            ("subject_token_type", "urn:t3:params:oauth:token-type:environment-bootstrap"),
            ("requested_token_type", "urn:ietf:params:oauth:token-type:access_token"),
            ("client_label", "WristThreads"),
            ("client_device_type", "mobile"),
            ("client_os", "watchOS"),
        ])

        let (data, response) = try await session.data(for: req)
        try validateResponse(response, data: data)
        let result = try decode(TokenExchangeResponse.self, from: data)

        let label = target.suggestedLabel ?? descriptor.label
        return PairedEnvironment(
            id: descriptor.environmentId,
            label: label,
            httpBaseURL: target.httpBaseURL,
            wsBaseURL: target.wsBaseURL,
            accessToken: result.access_token,
            expiresAt: Date().addingTimeInterval(result.expires_in),
            privateKeyRawBase64: signer.rawRepresentation.base64EncodedString(),
            pairedAt: Date()
        )
    }

    /// Renews a paired DPoP session in place before expiry.
    func renewAccessToken(for env: PairedEnvironment) async throws -> PairedEnvironment {
        let signer = try env.makeSigner()
        let tokenURLString = "\(env.httpBaseURL)/oauth/token"
        guard let tokenURL = URL(string: tokenURLString) else {
            throw T3ClientError.invalidURL(tokenURLString)
        }

        let proof = try signer.createProof(method: "POST", url: tokenURLString)
        var req = URLRequest(url: tokenURL)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue(proof, forHTTPHeaderField: "DPoP")
        req.httpBody = formEncode([
            ("grant_type", "urn:ietf:params:oauth:grant-type:token-exchange"),
            ("subject_token", env.accessToken),
            ("subject_token_type", "urn:ietf:params:oauth:token-type:access_token"),
            ("requested_token_type", "urn:ietf:params:oauth:token-type:access_token"),
        ])

        let (data, response) = try await session.data(for: req)
        try validateResponse(response, data: data)
        let result = try decode(TokenExchangeResponse.self, from: data)

        var updated = env
        updated.accessToken = result.access_token
        updated.expiresAt = Date().addingTimeInterval(result.expires_in)
        return updated
    }

    func fetchShellSnapshot(for env: PairedEnvironment) async throws -> ShellSnapshotResponse {
        let urlString = "\(env.httpBaseURL)/api/orchestration/shell?omitIdleSubagents=1&omitOlderSettled=1"
        let data = try await authenticatedGet(urlString: urlString, env: env, includeProtocolHeader: true)
        return try decode(ShellSnapshotResponse.self, from: data)
    }

    func fetchThreadDetail(for env: PairedEnvironment, threadId: String) async throws -> LoadedThreadDetail {
        let encodedId = threadId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? threadId
        let boundedURL = "\(env.httpBaseURL)/api/orchestration/threads/\(encodedId)/bounded?compactTurnItems=1"
        let data: Data
        do {
            data = try await authenticatedGet(urlString: boundedURL, env: env, includeProtocolHeader: true)
        } catch let T3ClientError.httpStatus(code, _) where code == 404 {
            let fullURL = "\(env.httpBaseURL)/api/orchestration/threads/\(encodedId)"
            data = try await authenticatedGet(urlString: fullURL, env: env, includeProtocolHeader: true)
        }
        let snapshot = try decode(ThreadDetailSnapshotResponse.self, from: data)
        return Self.extractDetail(from: snapshot.projection)
    }

    func mintWebSocketConnectionURL(for env: PairedEnvironment) async throws -> URL {
        let signer = try env.makeSigner()
        let ticket = try await mintWebSocketTicket(for: env, signer: signer)

        let wsURLString = "\(env.wsBaseURL)/ws"
        let httpUpgradeURL = "\(env.httpBaseURL)/ws"
        let upgradeProof = try signer.createProof(
            method: "GET",
            url: httpUpgradeURL,
            accessToken: ticket
        )

        guard var components = URLComponents(string: wsURLString) else {
            throw T3ClientError.invalidURL(wsURLString)
        }
        components.queryItems = [
            URLQueryItem(name: "orchestrationProtocol", value: Self.orchestrationProtocolVersion),
            URLQueryItem(name: "wsTicket", value: ticket),
            URLQueryItem(name: "dpop", value: upgradeProof),
        ]
        guard let finalURL = components.url else {
            throw T3ClientError.invalidURL(wsURLString)
        }
        return finalURL
    }

    private func mintWebSocketTicket(for env: PairedEnvironment, signer: DPoPSigner) async throws -> String {
        let rpcTicketURL = "\(env.httpBaseURL)/api/auth/websocket-ticket/rpc"
        do {
            return try await requestTicket(urlString: rpcTicketURL, env: env, signer: signer)
        } catch let T3ClientError.httpStatus(code, _) where code == 404 {
            let legacyURL = "\(env.httpBaseURL)/api/auth/websocket-ticket"
            return try await requestTicket(urlString: legacyURL, env: env, signer: signer)
        }
    }

    private func requestTicket(urlString: String, env: PairedEnvironment, signer: DPoPSigner) async throws -> String {
        guard let url = URL(string: urlString) else { throw T3ClientError.invalidURL(urlString) }
        let proof = try signer.createProof(method: "POST", url: urlString, accessToken: env.accessToken)
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("DPoP \(env.accessToken)", forHTTPHeaderField: "Authorization")
        req.setValue(proof, forHTTPHeaderField: "DPoP")
        req.setValue("application/json", forHTTPHeaderField: "Accept")

        let (data, response) = try await session.data(for: req)
        try validateResponse(response, data: data)
        let result = try decode(WebSocketTicketResponse.self, from: data)
        return result.ticket
    }

    private func authenticatedGet(
        urlString: String,
        env: PairedEnvironment,
        includeProtocolHeader: Bool
    ) async throws -> Data {
        guard let url = URL(string: urlString) else { throw T3ClientError.invalidURL(urlString) }
        let signer = try env.makeSigner()
        let proof = try signer.createProof(method: "GET", url: urlString, accessToken: env.accessToken)
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.setValue("DPoP \(env.accessToken)", forHTTPHeaderField: "Authorization")
        req.setValue(proof, forHTTPHeaderField: "DPoP")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if includeProtocolHeader {
            req.setValue(Self.orchestrationProtocolVersion, forHTTPHeaderField: "x-t3-orchestration-protocol")
        }

        let (data, response) = try await session.data(for: req)
        try validateResponse(response, data: data)
        return data
    }

    private func validateResponse(_ response: URLResponse, data: Data) throws {
        guard let http = response as? HTTPURLResponse else {
            throw T3ClientError.httpStatus(0, "No HTTP response")
        }
        guard (200..<300).contains(http.statusCode) else {
            let message = extractServerErrorMessage(from: data)
            if http.statusCode == 401 {
                throw T3ClientError.unauthorized(message)
            }
            throw T3ClientError.httpStatus(http.statusCode, message)
        }
    }

    private func extractServerErrorMessage(from data: Data) -> String {
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let message = json["message"] as? String, !message.isEmpty { return message }
            if let reason = json["reason"] as? String, !reason.isEmpty { return reason }
            if let code = json["code"] as? String, !code.isEmpty { return code }
        }
        return String(data: data.prefix(200), encoding: .utf8) ?? ""
    }

    private func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        do {
            return try JSONDecoder().decode(type, from: data)
        } catch {
            throw T3ClientError.decoding(error.localizedDescription)
        }
    }

    private func formEncode(_ pairs: [(String, String)]) -> Data {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&+=?")
        let body = pairs.map { key, value in
            let k = key.addingPercentEncoding(withAllowedCharacters: allowed) ?? key
            let v = value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
            return "\(k)=\(v)"
        }.joined(separator: "&")
        return Data(body.utf8)
    }

    static func extractDetail(from projection: ThreadProjection) -> LoadedThreadDetail {
        let visibleMessages = (projection.messages ?? []).filter { msg in
            (msg.role == "user" || msg.role == "assistant") &&
            !msg.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        let messages = visibleMessages.suffix(6)
        let pendingIds = Set(
            (projection.runtimeRequests ?? [])
                .filter { $0.status == "pending" }
                .map(\.id)
        )

        var resolved: ResolvedPendingRequest?
        let rawTurnItems = projection.turnItems ?? []
        let visibleItems = (projection.visibleTurnItems ?? []).map(\.item)
        let items = rawTurnItems.isEmpty ? visibleItems : (rawTurnItems + visibleItems)
        for item in items.reversed() {
            guard let reqId = item.requestId else { continue }
            let isPendingItem = pendingIds.contains(reqId) || item.status == "pending" || item.status == "waiting"
            guard isPendingItem else { continue }

            if item.type == "approval_request" {
                let promptText = [item.prompt, item.title, item.reason]
                    .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .first(where: { !$0.isEmpty }) ?? "Approve action?"
                let defaultOptions = [
                    ApprovalOptionRecord(decision: "accept", label: "Allow", warning: nil),
                    ApprovalOptionRecord(decision: "decline", label: "Deny", warning: nil),
                ]
                resolved = ResolvedPendingRequest(
                    requestId: reqId,
                    kind: .approval(
                        prompt: promptText,
                        reason: item.reason,
                        options: (item.options?.isEmpty == false) ? item.options! : defaultOptions
                    )
                )
                break
            } else if item.type == "user_input_request", let questions = item.questions, !questions.isEmpty {
                resolved = ResolvedPendingRequest(
                    requestId: reqId,
                    kind: .userInput(questions: questions)
                )
                break
            }
        }

        // Fallback if runtimeRequests has a pending request without a matching turnItem yet
        if resolved == nil, let pending = (projection.runtimeRequests ?? []).last(where: { $0.status == "pending" }) {
            resolved = ResolvedPendingRequest(
                requestId: pending.id,
                kind: .approval(
                    prompt: "Pending \(pending.kind) request",
                    reason: nil,
                    options: [
                        ApprovalOptionRecord(decision: "accept", label: "Allow", warning: nil),
                        ApprovalOptionRecord(decision: "decline", label: "Deny", warning: nil),
                    ]
                )
            )
        }

        let activeWork = extractActiveWork(from: items)

        return LoadedThreadDetail(
            latestMessages: Array(messages),
            pendingRequest: resolved,
            activeWork: activeWork
        )
    }

    private static func extractActiveWork(from items: [TurnItemRecord]) -> ActiveWorkSummary? {
        var thinkingText: String?
        var currentTool: ActiveToolCall?

        // Scan recent turn items backwards to surface the latest thinking + tool call.
        for item in items.reversed() {
            if thinkingText == nil, item.type == "reasoning", let raw = item.text {
                let cleaned = raw
                    .replacingOccurrences(of: "\n", with: " ")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if !cleaned.isEmpty {
                    thinkingText = String(cleaned.prefix(160))
                }
            }

            if currentTool == nil {
                let running = (item.status == "in_progress" || item.status == "running" || item.status == "pending")
                switch item.type {
                case "command_execution":
                    let title = item.title?.trimmingCharacters(in: .whitespacesAndNewlines)
                    let cmd = (item.commandInput ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    if let title, !title.isEmpty, !ToolActivityFormatter.looksLikeRawToolCode(title) {
                        currentTool = ActiveToolCall(icon: "terminal", label: String(title.prefix(64)), detail: cmd, isRunning: running, isMonospace: false)
                    } else {
                        let label = cmd.isEmpty ? (running ? "Running command" : "Ran command") : String(cmd.prefix(64))
                        currentTool = ActiveToolCall(icon: "terminal", label: label, detail: title, isRunning: running, isMonospace: !cmd.isEmpty)
                    }
                case "file_change":
                    let name = (item.fileName as NSString?)?.lastPathComponent ?? item.title ?? "file"
                    let verb = running ? "Editing" : "Edited"
                    currentTool = ActiveToolCall(icon: "doc.badge.gearshape", label: "\(verb) \(name)", detail: item.fileName, isRunning: running, isMonospace: false)
                case "dynamic_tool":
                    let formatted = ToolActivityFormatter.formatDynamicTool(
                        toolName: item.toolName,
                        title: item.title,
                        status: item.status,
                        toolIcon: item.toolIcon
                    )
                    currentTool = ActiveToolCall(
                        icon: formatted.icon,
                        label: formatted.label,
                        detail: item.toolName,
                        isRunning: running,
                        isMonospace: formatted.isMonospace
                    )
                case "web_search":
                    let query = item.patterns?.first ?? item.title
                    let label = query.map { "Searching \($0)" } ?? (running ? "Searching the web" : "Searched the web")
                    currentTool = ActiveToolCall(icon: "globe", label: String(label.prefix(64)), detail: nil, isRunning: running, isMonospace: false)
                case "file_search":
                    let pattern = item.pattern ?? item.title
                    let label = pattern.map { "Searching \($0)" } ?? (running ? "Searching files" : "Searched files")
                    currentTool = ActiveToolCall(icon: "magnifyingglass", label: String(label.prefix(64)), detail: nil, isRunning: running, isMonospace: false)
                case "subagent":
                    let label = item.title ?? (running ? "Running subagent" : "Subagent finished")
                    currentTool = ActiveToolCall(icon: "person.2", label: String(label.prefix(64)), detail: nil, isRunning: running, isMonospace: false)
                case "compaction":
                    let label = running ? "Compacting context" : "Compacted context"
                    currentTool = ActiveToolCall(icon: "arrow.triangle.2.circlepath", label: label, detail: nil, isRunning: running, isMonospace: false)
                default:
                    break
                }
            }

            if thinkingText != nil && currentTool != nil {
                break
            }
        }

        if thinkingText == nil && currentTool == nil {
            return nil
        }
        return ActiveWorkSummary(thinkingText: thinkingText, currentTool: currentTool)
    }
}
