import Foundation
import WatchConnectivity

struct WatchSyncStatus: Equatable, Sendable {
    var isActivated: Bool = false
    var isPaired: Bool = false
    var isWatchAppInstalled: Bool = false
    var isReachable: Bool = false
    var detail: String? = nil
}

/// Syncs paired environments from iPhone to Apple Watch over WatchConnectivity
/// (complementing iCloud Keychain sync).
final class WatchSyncBridge: NSObject, WCSessionDelegate {
    static let shared = WatchSyncBridge()

    private static let environmentsJsonKey = "paired_environments_json_str"
    private static let environmentsDataKey = "paired_environments_json"
    private static let updatedAtKey = "paired_environments_updated_at"

    var onReceiveEnvironments: (([PairedEnvironment]) -> Void)?
    var onStatusChange: ((WatchSyncStatus) -> Void)?
    var provideCurrentEnvironments: (() -> [PairedEnvironment])?

    private(set) var status = WatchSyncStatus()
    private var pendingPushEnvironments: [PairedEnvironment]?

    func activate() {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        session.delegate = self
        if session.activationState != .activated {
            session.activate()
            refreshStatus(from: session, detailOverride: nil, preserveDetail: false)
        } else {
            refreshStatus(from: session, detailOverride: nil, preserveDetail: true)
        }
    }

    /// Pushes the full environment list from iPhone to Watch via all available channels.
    func pushEnvironmentsToWatch(_ environments: [PairedEnvironment]) {
        guard WCSession.isSupported() else {
            updateDetail("iCloud Keychain only")
            return
        }
        let session = WCSession.default
        guard session.activationState == .activated else {
            DispatchQueue.main.async {
                self.pendingPushEnvironments = environments
            }
            session.delegate = self
            session.activate()
            refreshStatus(from: session, detailOverride: nil, preserveDetail: false)
            return
        }

        DispatchQueue.main.async {
            self.pendingPushEnvironments = nil
        }

        #if os(iOS)
        guard session.isPaired else {
            refreshStatus(from: session, detailOverride: "Saved to iCloud Keychain", preserveDetail: false)
            return
        }
        #endif

        guard let payload = makePayload(from: environments) else {
            updateDetail("Encode failed")
            return
        }

        var contextError: String?
        do {
            try session.updateApplicationContext(payload)
        } catch {
            contextError = error.localizedDescription
        }

        session.transferUserInfo(payload)

        // Update status immediately after queuing so the UI never hangs waiting on sendMessage.
        let sentLabel = contextError == nil
            ? "Sent \(T3DateParser.shortTime(Date()))"
            : "Saved to iCloud"
        refreshStatus(from: session, detailOverride: sentLabel, preserveDetail: false)

        // Attempt live wake/delivery; upgrade status to "Synced" if the Watch replies.
        session.sendMessage(
            payload,
            replyHandler: { [weak self] _ in
                self?.refreshStatus(
                    from: session,
                    detailOverride: "Synced \(T3DateParser.shortTime(Date()))",
                    preserveDetail: false
                )
            },
            errorHandler: { [weak self] _ in
                // Keep the already-queued status (normal when the Watch screen is asleep).
                self?.refreshStatus(from: session, detailOverride: nil, preserveDetail: true)
            }
        )
    }

    /// Watch checks iCloud Keychain, cached applicationContext, AND wakes iPhone directly via sendMessage.
    func requestSyncFromPhone(force: Bool = false, completion: ((String?) -> Void)? = nil) {
        #if os(watchOS)
        let current = provideCurrentEnvironments?() ?? []

        // 1. Check shared iCloud Keychain first (works even if WatchConnectivity is unavailable).
        let fromKeychain = KeychainStore.loadEnvironments()
        if !fromKeychain.isEmpty {
            if fromKeychain != current {
                deliver(fromKeychain)
            }
            if !force {
                DispatchQueue.main.async { completion?(nil) }
                return
            }
        }

        guard WCSession.isSupported() else {
            DispatchQueue.main.async {
                completion?(current.isEmpty ? "Waiting for iCloud Keychain…" : nil)
            }
            return
        }
        let session = WCSession.default
        guard session.activationState == .activated else {
            session.delegate = self
            session.activate()
            DispatchQueue.main.async {
                completion?(current.isEmpty ? "Connecting to iPhone…" : nil)
            }
            return
        }

        // 2. Check cached applicationContext.
        if !session.receivedApplicationContext.isEmpty,
           let envs = decodePayload(session.receivedApplicationContext),
           !envs.isEmpty {
            if envs != current {
                deliver(envs)
            }
            if !force {
                DispatchQueue.main.async { completion?(nil) }
                return
            }
        }

        // 3. Send message directly to wake iPhone app (do NOT gate on isReachable).
        session.sendMessage(
            ["request": "sync"],
            replyHandler: { [weak self] reply in
                if let envs = self?.decodePayload(reply) {
                    if !envs.isEmpty {
                        self?.deliver(envs)
                    }
                    DispatchQueue.main.async {
                        completion?(envs.isEmpty ? "No environments on iPhone" : nil)
                    }
                } else {
                    DispatchQueue.main.async {
                        completion?("Empty reply from iPhone")
                    }
                }
            },
            errorHandler: { error in
                DispatchQueue.main.async {
                    completion?(current.isEmpty ? error.localizedDescription : nil)
                }
            }
        )
        #endif
    }

    /// Relays an `orchestration.dispatchCommand` JSON payload from Watch to iPhone over WatchConnectivity.
    func relayCommandToPhone(environmentId: String, commandJson: String) async throws {
        let session = try await ensureActivatedSession()

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            session.sendMessage(
                [
                    "rpcCommand": [
                        "environmentId": environmentId,
                        "commandJson": commandJson,
                    ]
                ],
                replyHandler: { reply in
                    if (reply["ok"] as? Bool) == true {
                        continuation.resume()
                    } else {
                        let msg = (reply["error"] as? String) ?? "Command failed on iPhone."
                        continuation.resume(throwing: RPCError.serverFailure(msg))
                    }
                },
                errorHandler: { error in
                    continuation.resume(throwing: error)
                }
            )
        }
    }

    /// Relays a `server.getConfig` lookup to iPhone to retrieve available providers and models.
    func relayFetchModelsFromPhone(environmentId: String) async throws -> [AvailableModel] {
        let session = try await ensureActivatedSession()

        return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<[AvailableModel], Error>) in
            session.sendMessage(
                ["rpcGetModels": ["environmentId": environmentId]],
                replyHandler: { reply in
                    if let jsonString = reply["modelsJson"] as? String,
                       let data = jsonString.data(using: .utf8),
                       let models = try? JSONDecoder().decode([AvailableModel].self, from: data) {
                        continuation.resume(returning: models)
                    } else if let err = reply["error"] as? String {
                        continuation.resume(throwing: RPCError.serverFailure(err))
                    } else {
                        continuation.resume(returning: [])
                    }
                },
                errorHandler: { error in
                    continuation.resume(throwing: error)
                }
            )
        }
    }

    private func ensureActivatedSession() async throws -> WCSession {
        guard WCSession.isSupported() else {
            throw RPCError.notConnected
        }
        let session = WCSession.default
        if session.activationState == .activated {
            return session
        }
        session.delegate = self
        session.activate()
        for _ in 0..<15 {
            try? await Task.sleep(for: .milliseconds(200))
            if session.activationState == .activated {
                return session
            }
        }
        throw RPCError.serverFailure("iPhone connection unavailable.")
    }

    // MARK: - WCSessionDelegate

    func session(
        _ session: WCSession,
        activationDidCompleteWith activationState: WCSessionActivationState,
        error: Error?
    ) {
        let activated = (activationState == .activated)
        refreshStatus(from: session, detailOverride: error?.localizedDescription, preserveDetail: false)

        guard activated else { return }

        #if os(iOS)
        if session.isPaired {
            DispatchQueue.main.async {
                let envs = self.pendingPushEnvironments ?? self.currentEnvironmentsForReply()
                self.pendingPushEnvironments = nil
                if !envs.isEmpty {
                    self.pushEnvironmentsToWatch(envs)
                }
            }
        }
        #else
        if !session.receivedApplicationContext.isEmpty,
           let envs = decodePayload(session.receivedApplicationContext),
           !envs.isEmpty {
            deliver(envs)
        } else {
            DispatchQueue.main.async {
                if self.currentEnvironmentsForReply().isEmpty {
                    self.requestSyncFromPhone()
                }
            }
        }
        #endif
    }

    #if os(iOS)
    func sessionDidBecomeInactive(_ session: WCSession) {}

    func sessionDidDeactivate(_ session: WCSession) {
        session.activate()
    }

    func sessionWatchStateDidChange(_ session: WCSession) {
        refreshStatus(from: session, detailOverride: nil, preserveDetail: true)
        if session.activationState == .activated && session.isPaired {
            DispatchQueue.main.async {
                let envs = self.pendingPushEnvironments ?? self.currentEnvironmentsForReply()
                if !envs.isEmpty {
                    self.pushEnvironmentsToWatch(envs)
                }
            }
        }
    }
    #endif

    func sessionReachabilityDidChange(_ session: WCSession) {
        refreshStatus(from: session, detailOverride: nil, preserveDetail: true)
        #if os(iOS)
        if session.isReachable && session.isPaired {
            DispatchQueue.main.async {
                let envs = self.pendingPushEnvironments ?? self.currentEnvironmentsForReply()
                if !envs.isEmpty {
                    self.pushEnvironmentsToWatch(envs)
                }
            }
        }
        #else
        if session.isReachable {
            DispatchQueue.main.async {
                if self.currentEnvironmentsForReply().isEmpty {
                    self.requestSyncFromPhone()
                }
            }
        }
        #endif
    }

    func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        if let envs = decodePayload(applicationContext) {
            deliver(envs)
        }
    }

    func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        if let envs = decodePayload(userInfo) {
            deliver(envs)
        }
    }

    func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        if let envs = decodePayload(message) {
            deliver(envs)
        }
    }

    func session(
        _ session: WCSession,
        didReceiveMessage message: [String: Any],
        replyHandler: @escaping ([String: Any]) -> Void
    ) {
        if let rpc = message["rpcCommand"] as? [String: Any],
           let envId = rpc["environmentId"] as? String,
           let commandJson = rpc["commandJson"] as? String {
            Task {
                do {
                    try await T3CommandRelay.shared.execute(environmentId: envId, commandJson: commandJson)
                    replyHandler(["ok": true])
                } catch {
                    replyHandler(["ok": false, "error": error.localizedDescription])
                }
            }
            return
        }
        if let req = message["rpcGetModels"] as? [String: Any],
           let envId = req["environmentId"] as? String {
            Task {
                do {
                    let models = try await T3CommandRelay.shared.fetchModels(environmentId: envId)
                    if let data = try? JSONEncoder().encode(models),
                       let json = String(data: data, encoding: .utf8) {
                        replyHandler(["ok": true, "modelsJson": json])
                    } else {
                        replyHandler(["ok": true, "modelsJson": "[]"])
                    }
                } catch {
                    replyHandler(["ok": false, "error": error.localizedDescription])
                }
            }
            return
        }
        if (message["request"] as? String) == "sync" {
            DispatchQueue.main.async {
                let envs = self.currentEnvironmentsForReply()
                if let payload = self.makePayload(from: envs) {
                    replyHandler(payload)
                } else {
                    replyHandler(["ok": false])
                }
            }
            return
        }
        if let envs = decodePayload(message) {
            deliver(envs)
        }
        replyHandler(["ok": true])
    }

    // MARK: - Helpers

    private func currentEnvironmentsForReply() -> [PairedEnvironment] {
        if let provided = provideCurrentEnvironments?(), !provided.isEmpty {
            return provided
        }
        return KeychainStore.loadEnvironments()
    }

    private func makePayload(from environments: [PairedEnvironment]) -> [String: Any]? {
        guard let data = try? JSONEncoder().encode(environments),
              let jsonString = String(data: data, encoding: .utf8) else {
            return nil
        }
        return [
            Self.environmentsJsonKey: jsonString,
            Self.updatedAtKey: Date().timeIntervalSince1970,
        ]
    }

    private func decodePayload(_ payload: [String: Any]) -> [PairedEnvironment]? {
        if let jsonString = payload[Self.environmentsJsonKey] as? String,
           let data = jsonString.data(using: .utf8),
           let envs = try? JSONDecoder().decode([PairedEnvironment].self, from: data) {
            return envs
        }
        if let data = payload[Self.environmentsDataKey] as? Data,
           let envs = try? JSONDecoder().decode([PairedEnvironment].self, from: data) {
            return envs
        }
        return nil
    }

    private func deliver(_ environments: [PairedEnvironment]) {
        DispatchQueue.main.async {
            self.onReceiveEnvironments?(environments)
        }
    }

    private func updateDetail(_ detail: String?) {
        DispatchQueue.main.async {
            self.status.detail = detail
            self.onStatusChange?(self.status)
        }
    }

    private func refreshStatus(from session: WCSession, detailOverride: String?, preserveDetail: Bool) {
        let activated = session.activationState == .activated
        #if os(iOS)
        let paired = activated ? session.isPaired : false
        let installed = activated ? session.isWatchAppInstalled : false
        #else
        let paired = true
        let installed = true
        #endif
        let reachable = activated ? session.isReachable : false

        DispatchQueue.main.async {
            let nextDetail: String?
            if let detailOverride {
                nextDetail = detailOverride
            } else if preserveDetail {
                nextDetail = self.status.detail
            } else {
                nextDetail = nil
            }
            self.status = WatchSyncStatus(
                isActivated: activated,
                isPaired: paired,
                isWatchAppInstalled: installed,
                isReachable: reachable,
                detail: nextDetail
            )
            self.onStatusChange?(self.status)
        }
    }
}
