import Foundation
import Observation

enum ConnectionHealth: Equatable, Sendable {
    case idle
    case connecting
    case live
    case error(String)
}

@MainActor
@Observable
final class EnvironmentStore {
    private static let snapshotCacheKey = "wristthreads_cached_snapshots_v2"
    private static let legacySnapshotCacheKey = "wristthreads_cached_snapshots_v1"
    private static let maxCachedThreadsPerEnv = 80
    private static let maxCachedPreviewChars = 240

    var environments: [PairedEnvironment] = []
    var healthByEnv: [String: ConnectionHealth] = [:]
    var selectedEnvironmentId: String? = nil {
        didSet {
            if oldValue != selectedEnvironmentId {
                rebuildDerivedState()
            }
        }
    }
    var watchStatus = WatchSyncStatus()
    var watchSyncFeedback: String?

    // Precomputed, UI-ready buckets (rebuilt once per snapshot/batch update, never inside SwiftUI body).
    private(set) var needsYouThreads: [WatchThread] = []
    private(set) var runningThreads: [WatchThread] = []
    private(set) var readyThreads: [WatchThread] = []
    private(set) var snoozedThreads: [WatchThread] = []
    private(set) var settledThreads: [WatchThread] = []
    private(set) var countsByEnv: [String: EnvironmentThreadCounts] = [:]
    private(set) var modelsByEnv: [String: [AvailableModel]] = [:]
    private var threadsById: [String: WatchThread] = [:]

    let client = T3Client()
    @ObservationIgnored private let syncBridge = WatchSyncBridge.shared
    @ObservationIgnored private var snapshots: [String: CachedEnvironmentSnapshot] = [:]
    @ObservationIgnored private var sessions: [String: T3WebSocketSession] = [:]
    @ObservationIgnored private var connectingEnvIds: Set<String> = []
    @ObservationIgnored private var detailCache: [String: LoadedThreadDetail] = [:]
    @ObservationIgnored private var pendingEventsByEnv: [String: [ShellStreamEvent]] = [:]
    @ObservationIgnored private var flushTask: Task<Void, Never>?
    @ObservationIgnored private var cacheSaveTask: Task<Void, Never>?
    @ObservationIgnored private var fallbackPollTask: Task<Void, Never>?

    init() {
        if DemoData.isEnabled {
            self.environments = DemoData.environments
            self.snapshots = DemoData.snapshots()
            for env in environments {
                healthByEnv[env.id] = .live
            }
            self.watchStatus = WatchSyncStatus(
                isActivated: true,
                isPaired: true,
                isWatchAppInstalled: true,
                isReachable: true,
                detail: "Connected"
            )
            rebuildDerivedState()
            return
        }

        self.environments = KeychainStore.loadEnvironments()
        self.snapshots = Self.loadCachedSnapshots()
        rebuildDerivedState()

        syncBridge.provideCurrentEnvironments = { [weak self] in
            self?.environments ?? KeychainStore.loadEnvironments()
        }
        syncBridge.onReceiveEnvironments = { [weak self] incoming in
            Task { @MainActor in
                self?.applySyncedEnvironments(incoming)
            }
        }
        syncBridge.onStatusChange = { [weak self] newStatus in
            self?.watchStatus = newStatus
        }
        self.watchStatus = syncBridge.status
        syncBridge.activate()
    }

    // MARK: - Precomputed Accessors

    var allThreads: [WatchThread] {
        needsYouThreads + runningThreads + readyThreads + snoozedThreads + settledThreads
    }

    func thread(for id: String) -> WatchThread? {
        threadsById[id]
    }

    func counts(for environmentId: String) -> EnvironmentThreadCounts {
        countsByEnv[environmentId] ?? .zero
    }

    func models(for environmentId: String) -> [AvailableModel] {
        if let fetched = modelsByEnv[environmentId], !fetched.isEmpty {
            return fetched
        }
        if DemoData.isEnabled {
            return DemoData.models
        }
        // Synthesize immediately from models observed on threads in this environment.
        guard let snap = snapshots[environmentId] else { return [] }
        var seen: Set<String> = []
        var list: [AvailableModel] = []
        for thread in snap.threads {
            guard let sel = thread.modelSelection else { continue }
            let inst = sel.resolvedInstanceId ?? thread.providerInstanceId ?? "default"
            let key = "\(inst)::\(sel.model)"
            guard seen.insert(key).inserted else { continue }
            list.append(
                AvailableModel(
                    instanceId: inst,
                    providerName: ModelSelectionRecord.providerLabel(for: sel.provider ?? inst),
                    driver: sel.provider ?? inst,
                    slug: sel.model,
                    displayName: sel.shortDisplayName
                )
            )
        }
        return list
    }

    func loadModels(for environmentId: String) async {
        if DemoData.isEnabled {
            modelsByEnv[environmentId] = DemoData.models
            return
        }
        #if os(watchOS)
        if let fetched = try? await syncBridge.relayFetchModelsFromPhone(environmentId: environmentId),
           !fetched.isEmpty {
            modelsByEnv[environmentId] = fetched
        }
        #else
        if let fetched = try? await T3CommandRelay.shared.fetchModels(environmentId: environmentId),
           !fetched.isEmpty {
            modelsByEnv[environmentId] = fetched
        }
        #endif
    }

    // MARK: - Pairing & Watch Sync

    func pair(target: ResolvedPairingTarget) async throws -> PairedEnvironment {
        let paired = try await client.pairEnvironment(target: target)
        upsertEnvironment(paired)
        syncToWatch()
        await refreshEnvironment(paired)
        return paired
    }

    func removeEnvironment(id: String) {
        if let session = sessions.removeValue(forKey: id) {
            Task { await session.close() }
        }
        connectingEnvIds.remove(id)
        pendingEventsByEnv.removeValue(forKey: id)
        environments.removeAll { $0.id == id }
        snapshots.removeValue(forKey: id)
        healthByEnv.removeValue(forKey: id)
        if selectedEnvironmentId == id {
            selectedEnvironmentId = nil
        }
        rebuildDerivedState()
        KeychainStore.saveEnvironments(environments)
        scheduleSaveCachedSnapshots()
        syncToWatch()
    }

    func syncToWatch() {
        syncBridge.pushEnvironmentsToWatch(environments)
    }

    func requestSyncFromPhone(force: Bool = false) {
        watchSyncFeedback = nil
        if !force && !environments.isEmpty {
            // Already paired; only check iCloud Keychain quietly if something changed.
            let fromKeychain = KeychainStore.loadEnvironments()
            if !fromKeychain.isEmpty && fromKeychain != environments {
                applySyncedEnvironments(fromKeychain)
            }
            return
        }
        let fromKeychain = KeychainStore.loadEnvironments()
        if !fromKeychain.isEmpty && fromKeychain != environments {
            applySyncedEnvironments(fromKeychain)
            if !force { return }
        }
        syncBridge.requestSyncFromPhone(force: force) { [weak self] feedback in
            self?.watchSyncFeedback = feedback
        }
    }

    private func upsertEnvironment(_ env: PairedEnvironment) {
        if let idx = environments.firstIndex(where: { $0.id == env.id }) {
            environments[idx] = env
        } else {
            environments.append(env)
        }
        KeychainStore.saveEnvironments(environments)
    }

    private func applySyncedEnvironments(_ incoming: [PairedEnvironment]) {
        guard !DemoData.isEnabled else { return }
        guard incoming != environments else { return }

        let previousIds = Set(environments.map(\.id))
        let nextIds = Set(incoming.map(\.id))
        for removed in previousIds.subtracting(nextIds) {
            if let session = sessions.removeValue(forKey: removed) {
                Task { await session.close() }
            }
            connectingEnvIds.remove(removed)
            pendingEventsByEnv.removeValue(forKey: removed)
            snapshots.removeValue(forKey: removed)
            healthByEnv.removeValue(forKey: removed)
        }
        environments = incoming
        rebuildDerivedState()
        KeychainStore.saveEnvironments(incoming)
        scheduleSaveCachedSnapshots()
        Task { await connectAll(force: false) }
    }

    // MARK: - Refresh & Live Streaming

    func connectAll(force: Bool = false) async {
        guard !DemoData.isEnabled else { return }
        let targets = environments.filter { env in
            if connectingEnvIds.contains(env.id) { return false }
            if !force, sessions[env.id] != nil, healthByEnv[env.id] == .live {
                return false
            }
            return true
        }
        guard !targets.isEmpty else { return }

        await withTaskGroup(of: Void.self) { group in
            for env in targets {
                group.addTask {
                    await self.refreshAndStream(env)
                }
            }
        }
    }

    func disconnectAll() {
        flushTask?.cancel()
        flushTask = nil
        fallbackPollTask?.cancel()
        fallbackPollTask = nil
        pendingEventsByEnv.removeAll()
        connectingEnvIds.removeAll()

        let active = sessions
        sessions.removeAll()
        for (_, session) in active {
            Task { await session.close() }
        }
        for key in healthByEnv.keys {
            if healthByEnv[key] == .live || healthByEnv[key] == .connecting {
                healthByEnv[key] = .idle
            }
        }
    }

    func refreshAllHTTP() async {
        guard !DemoData.isEnabled else { return }
        await withTaskGroup(of: Void.self) { group in
            for env in environments {
                group.addTask {
                    await self.refreshEnvironment(env)
                }
            }
        }
    }

    func refreshEnvironment(_ initialEnv: PairedEnvironment) async {
        guard !DemoData.isEnabled else { return }
        healthByEnv[initialEnv.id] = .connecting
        var env = initialEnv
        do {
            if env.needsRenewal {
                env = try await client.renewAccessToken(for: env)
                upsertEnvironment(env)
            }
            let snap = try await client.fetchShellSnapshot(for: env)
            applySnapshot(snap, environmentId: env.id)
            healthByEnv[env.id] = .live
        } catch {
            healthByEnv[env.id] = .error(error.localizedDescription)
        }
    }

    private func refreshAndStream(_ initialEnv: PairedEnvironment) async {
        let envId = initialEnv.id
        guard !connectingEnvIds.contains(envId) else { return }
        connectingEnvIds.insert(envId)
        defer { connectingEnvIds.remove(envId) }

        var env = initialEnv
        healthByEnv[envId] = .connecting

        do {
            if env.needsRenewal {
                env = try await client.renewAccessToken(for: env)
                upsertEnvironment(env)
            }
            let snap = try await client.fetchShellSnapshot(for: env)
            applySnapshot(snap, environmentId: envId)
            healthByEnv[envId] = .live

            #if os(watchOS)
            // Watch handles all reads directly over HTTPS (Apple TN3135 blocks direct watchOS WebSockets).
            startFallbackPollingIfNeeded()
            #else
            try await openWebSocket(for: env, afterSequence: snap.snapshotSequence)
            #endif
        } catch {
            healthByEnv[envId] = .error(error.localizedDescription)
        }
    }

    private func startFallbackPollingIfNeeded() {
        #if os(watchOS)
        guard !DemoData.isEnabled, fallbackPollTask == nil else { return }
        fallbackPollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(6))
                guard !Task.isCancelled, let self else { break }
                for env in self.environments {
                    if let snap = try? await self.client.fetchShellSnapshot(for: env) {
                        self.applySnapshot(snap, environmentId: env.id)
                        self.healthByEnv[env.id] = .live
                    }
                }
            }
            self?.fallbackPollTask = nil
        }
        #endif
    }

    private func refreshEnvironmentById(_ environmentId: String) async {
        guard let env = environments.first(where: { $0.id == environmentId }) else { return }
        if let snap = try? await client.fetchShellSnapshot(for: env) {
            applySnapshot(snap, environmentId: env.id)
            healthByEnv[env.id] = .live
        }
    }

    private func openWebSocket(for env: PairedEnvironment, afterSequence: Int?) async throws {
        if let existing = sessions.removeValue(forKey: env.id) {
            await existing.close()
        }
        let envId = env.id
        let ws = T3WebSocketSession(
            environment: env,
            client: client,
            onShellEvents: { [weak self] events in
                self?.enqueueShellEvents(events, environmentId: envId)
            },
            onDisconnect: { [weak self] error in
                guard let self else { return }
                self.sessions.removeValue(forKey: envId)
                #if os(watchOS)
                if error != nil {
                    self.startFallbackPollingIfNeeded()
                }
                #else
                if let error {
                    self.healthByEnv[envId] = .error(error.localizedDescription)
                } else {
                    self.healthByEnv[envId] = .idle
                }
                #endif
            }
        )
        sessions[envId] = ws
        do {
            try await ws.connect(subscribeToShell: true, afterSequence: afterSequence)
        } catch {
            sessions.removeValue(forKey: envId)
            await ws.close()
            throw error
        }
    }

    private func dispatchCommand(environmentId: String, command: [String: Any]) async throws {
        #if os(watchOS)
        // Watch does all reads directly over HTTPS; write commands relay through iPhone's WebSocket
        // because watchOS blocks direct WebSockets (Apple TN3135).
        let commandJson = try T3Commands.encodeToJSONString(command)
        try await syncBridge.relayCommandToPhone(environmentId: environmentId, commandJson: commandJson)
        await refreshEnvironmentById(environmentId)
        return
        #else
        if let existing = sessions[environmentId] {
            do {
                try await existing.dispatchCommand(command)
                flushPendingEventsNow()
                return
            } catch {
                sessions.removeValue(forKey: environmentId)
                await existing.close()
            }
        }

        if let env = environments.first(where: { $0.id == environmentId }) {
            let seq = snapshots[environmentId]?.snapshotSequence
            try await openWebSocket(for: env, afterSequence: seq)
            if let session = sessions[environmentId] {
                try await session.dispatchCommand(command)
                flushPendingEventsNow()
                return
            }
        }

        throw RPCError.notConnected
        #endif
    }

    // MARK: - Detail Loading & Commands

    func loadThreadDetail(for thread: WatchThread) async throws -> LoadedThreadDetail {
        if DemoData.isEnabled {
            return DemoData.detail(for: thread.threadId)
        }
        guard let env = environments.first(where: { $0.id == thread.environmentId }) else {
            throw RPCError.notConnected
        }
        let detail = try await client.fetchThreadDetail(for: env, threadId: thread.threadId)
        detailCache[thread.id] = detail
        return detail
    }

    func cachedDetail(for threadId: String) -> LoadedThreadDetail? {
        detailCache[threadId]
    }

    func settle(_ thread: WatchThread) async throws {
        if DemoData.isEnabled {
            mutateDemoThread(thread) { old in
                old.with(settledOverride: "settled", settledAt: T3DateParser.formatISO(Date()), snoozedUntil: nil)
            }
            return
        }
        try await dispatchCommand(
            environmentId: thread.environmentId,
            command: T3Commands.settle(threadId: thread.threadId)
        )
    }

    func unsettle(_ thread: WatchThread) async throws {
        if DemoData.isEnabled {
            mutateDemoThread(thread) { old in
                old.with(settledOverride: "active", settledAt: nil, snoozedUntil: nil)
            }
            return
        }
        try await dispatchCommand(
            environmentId: thread.environmentId,
            command: T3Commands.unsettle(threadId: thread.threadId)
        )
    }

    func snooze(_ thread: WatchThread, until: Date) async throws {
        if DemoData.isEnabled {
            mutateDemoThread(thread) { old in
                old.with(settledOverride: nil, settledAt: nil, snoozedUntil: T3DateParser.formatISO(until))
            }
            return
        }
        try await dispatchCommand(
            environmentId: thread.environmentId,
            command: T3Commands.snooze(threadId: thread.threadId, until: until)
        )
    }

    func unsnooze(_ thread: WatchThread) async throws {
        if DemoData.isEnabled {
            mutateDemoThread(thread) { old in
                old.with(settledOverride: old.settledOverride, settledAt: old.settledAt, snoozedUntil: nil)
            }
            return
        }
        try await dispatchCommand(
            environmentId: thread.environmentId,
            command: T3Commands.unsnooze(threadId: thread.threadId)
        )
    }

    func respondApproval(_ thread: WatchThread, requestId: String, decision: String) async throws {
        if DemoData.isEnabled {
            mutateDemoThread(thread) { old in
                old.clearingPendingRequest(newStatus: decision == "decline" ? "interrupted" : "running")
            }
            return
        }
        try await dispatchCommand(
            environmentId: thread.environmentId,
            command: T3Commands.respondApproval(threadId: thread.threadId, requestId: requestId, decision: decision)
        )
    }

    func respondUserInput(_ thread: WatchThread, requestId: String, answers: [String: Any]) async throws {
        if DemoData.isEnabled {
            mutateDemoThread(thread) { old in
                old.clearingPendingRequest(newStatus: "running")
            }
            return
        }
        try await dispatchCommand(
            environmentId: thread.environmentId,
            command: T3Commands.respondUserInput(threadId: thread.threadId, requestId: requestId, answers: answers)
        )
    }

    func dismissUserInput(_ thread: WatchThread, requestId: String) async throws {
        if DemoData.isEnabled {
            mutateDemoThread(thread) { old in
                old.clearingPendingRequest(newStatus: "completed")
            }
            return
        }
        try await dispatchCommand(
            environmentId: thread.environmentId,
            command: T3Commands.dismissUserInput(threadId: thread.threadId, requestId: requestId)
        )
    }

    func sendMessage(
        _ thread: WatchThread,
        text: String,
        modelSelection: ModelSelectionRecord? = nil
    ) async throws {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if DemoData.isEnabled {
            mutateDemoThread(thread) { old in
                old.clearingPendingRequest(newStatus: "running")
            }
            return
        }
        try await dispatchCommand(
            environmentId: thread.environmentId,
            command: T3Commands.sendMessage(
                threadId: thread.threadId,
                text: trimmed,
                activeRunId: thread.shell.activeRunId,
                modelSelection: modelSelection
            )
        )
    }

    func stop(_ thread: WatchThread) async throws {
        if DemoData.isEnabled {
            mutateDemoThread(thread) { old in
                old.clearingPendingRequest(newStatus: "interrupted")
            }
            return
        }
        try await dispatchCommand(
            environmentId: thread.environmentId,
            command: T3Commands.stopThread(threadId: thread.threadId, activeRunId: thread.shell.activeRunId)
        )
    }

    // MARK: - Snapshot Mutation, Coalescing & Derived Indexing

    private func applySnapshot(_ snap: ShellSnapshotResponse, environmentId: String) {
        pendingEventsByEnv.removeValue(forKey: environmentId)
        snapshots[environmentId] = CachedEnvironmentSnapshot(
            environmentId: environmentId,
            snapshotSequence: snap.snapshotSequence,
            projects: snap.projects,
            threads: snap.threads,
            savedAt: Date()
        )
        rebuildDerivedState()
        scheduleSaveCachedSnapshots()
    }

    private func enqueueShellEvents(_ events: [ShellStreamEvent], environmentId: String) {
        guard !events.isEmpty else { return }

        // If a full snapshot arrived, drop earlier buffered deltas and apply immediately.
        if let lastSnapshotIndex = events.lastIndex(where: {
            if case .snapshot = $0 { return true }
            return false
        }) {
            pendingEventsByEnv.removeValue(forKey: environmentId)
            for event in events[lastSnapshotIndex...] {
                mutateSnapshotInMemory(event, environmentId: environmentId)
            }
            rebuildDerivedState()
            scheduleSaveCachedSnapshots()
            return
        }

        pendingEventsByEnv[environmentId, default: []].append(contentsOf: events)
        if flushTask == nil {
            flushTask = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(350))
                guard !Task.isCancelled else { return }
                self?.flushPendingEventsNow()
            }
        }
    }

    private func flushPendingEventsNow() {
        flushTask?.cancel()
        flushTask = nil
        guard !pendingEventsByEnv.isEmpty else { return }

        let queued = pendingEventsByEnv
        pendingEventsByEnv.removeAll(keepingCapacity: true)

        var mutated = false
        for (envId, events) in queued {
            for event in events {
                if mutateSnapshotInMemory(event, environmentId: envId) {
                    mutated = true
                }
            }
        }

        if mutated {
            rebuildDerivedState()
            scheduleSaveCachedSnapshots()
        }
    }

    @discardableResult
    private func mutateSnapshotInMemory(_ event: ShellStreamEvent, environmentId: String) -> Bool {
        switch event {
        case .snapshot(let snap):
            snapshots[environmentId] = CachedEnvironmentSnapshot(
                environmentId: environmentId,
                snapshotSequence: snap.snapshotSequence,
                projects: snap.projects,
                threads: snap.threads,
                savedAt: Date()
            )
            return true

        case .projectUpdated(let project):
            guard let current = snapshots[environmentId] else { return false }
            var projects = current.projects
            if let idx = projects.firstIndex(where: { $0.id == project.id }) {
                if projects[idx] == project { return false }
                projects[idx] = project
            } else {
                projects.append(project)
            }
            snapshots[environmentId] = CachedEnvironmentSnapshot(
                environmentId: environmentId,
                snapshotSequence: current.snapshotSequence,
                projects: projects,
                threads: current.threads,
                savedAt: Date()
            )
            return true

        case .projectRemoved(let projectId):
            guard let current = snapshots[environmentId] else { return false }
            let projects = current.projects.filter { $0.id != projectId }
            guard projects.count != current.projects.count else { return false }
            snapshots[environmentId] = CachedEnvironmentSnapshot(
                environmentId: environmentId,
                snapshotSequence: current.snapshotSequence,
                projects: projects,
                threads: current.threads,
                savedAt: Date()
            )
            return true

        case .threadUpdated(let thread, let location):
            guard let current = snapshots[environmentId] else { return false }
            var threads = current.threads
            if location == "archive" {
                let before = threads.count
                threads.removeAll { $0.id == thread.id }
                guard threads.count != before else { return false }
            } else if let idx = threads.firstIndex(where: { $0.id == thread.id }) {
                if threads[idx] == thread { return false }
                threads[idx] = thread
            } else {
                threads.append(thread)
            }
            snapshots[environmentId] = CachedEnvironmentSnapshot(
                environmentId: environmentId,
                snapshotSequence: current.snapshotSequence,
                projects: current.projects,
                threads: threads,
                savedAt: Date()
            )
            return true

        case .threadRemoved(let threadId):
            guard let current = snapshots[environmentId] else { return false }
            let threads = current.threads.filter { $0.id != threadId }
            guard threads.count != current.threads.count else { return false }
            snapshots[environmentId] = CachedEnvironmentSnapshot(
                environmentId: environmentId,
                snapshotSequence: current.snapshotSequence,
                projects: current.projects,
                threads: threads,
                savedAt: Date()
            )
            return true
        }
    }

    /// Single-pass indexing of all visible threads into pre-sorted buckets + O(1) lookup dictionary.
    private func rebuildDerivedState() {
        let now = Date()
        var nextNeedsYou: [WatchThread] = []
        var nextRunning: [WatchThread] = []
        var nextReady: [WatchThread] = []
        var nextSnoozed: [WatchThread] = []
        var nextSettled: [WatchThread] = []
        var nextById: [String: WatchThread] = [:]
        var nextCounts: [String: EnvironmentThreadCounts] = [:]

        for env in environments {
            guard let snap = snapshots[env.id] else {
                nextCounts[env.id] = .zero
                continue
            }

            var projectMap: [String: ProjectShell] = [:]
            projectMap.reserveCapacity(snap.projects.count)
            for proj in snap.projects {
                projectMap[proj.id] = proj
            }

            let includedInFilter = (selectedEnvironmentId == nil || selectedEnvironmentId == env.id)
            var envNeedsYou = 0
            var envRunning = 0
            var envReady = 0

            for thread in snap.threads where thread.isVisibleInInbox {
                let project = projectMap[thread.projectId]
                let watchThread = WatchThread(
                    environmentId: env.id,
                    environmentLabel: env.label,
                    projectTitle: project?.title ?? env.label,
                    projectIcon: project?.projectIcon,
                    shell: thread,
                    now: now
                )

                switch watchThread.bucket {
                case .needsYou:
                    envNeedsYou += 1
                    if includedInFilter { nextNeedsYou.append(watchThread) }
                case .running:
                    envRunning += 1
                    if includedInFilter { nextRunning.append(watchThread) }
                case .ready:
                    envReady += 1
                    if includedInFilter { nextReady.append(watchThread) }
                case .snoozed:
                    if includedInFilter { nextSnoozed.append(watchThread) }
                case .settled:
                    if includedInFilter { nextSettled.append(watchThread) }
                }

                nextById[watchThread.id] = watchThread
            }

            nextCounts[env.id] = EnvironmentThreadCounts(
                needsYou: envNeedsYou,
                running: envRunning,
                ready: envReady
            )
        }

        nextNeedsYou.sort { $0.updatedDate > $1.updatedDate }
        nextRunning.sort { $0.updatedDate > $1.updatedDate }
        nextReady.sort { $0.updatedDate > $1.updatedDate }
        nextSnoozed.sort { $0.updatedDate > $1.updatedDate }
        nextSettled.sort { $0.updatedDate > $1.updatedDate }

        if needsYouThreads != nextNeedsYou { needsYouThreads = nextNeedsYou }
        if runningThreads != nextRunning { runningThreads = nextRunning }
        if readyThreads != nextReady { readyThreads = nextReady }
        if snoozedThreads != nextSnoozed { snoozedThreads = nextSnoozed }
        if settledThreads != nextSettled { settledThreads = nextSettled }
        if countsByEnv != nextCounts { countsByEnv = nextCounts }
        if threadsById != nextById { threadsById = nextById }
    }

    private func mutateDemoThread(_ target: WatchThread, transform: (ThreadShell) -> ThreadShell) {
        guard let current = snapshots[target.environmentId] else { return }
        let updated = current.threads.map { $0.id == target.threadId ? transform($0) : $0 }
        snapshots[target.environmentId] = CachedEnvironmentSnapshot(
            environmentId: current.environmentId,
            snapshotSequence: current.snapshotSequence + 1,
            projects: current.projects,
            threads: updated,
            savedAt: Date()
        )
        rebuildDerivedState()
    }

    // MARK: - Off-Main-Actor Snapshot Cache

    private static func loadCachedSnapshots() -> [String: CachedEnvironmentSnapshot] {
        if UserDefaults.standard.object(forKey: legacySnapshotCacheKey) != nil {
            UserDefaults.standard.removeObject(forKey: legacySnapshotCacheKey)
        }
        guard let data = UserDefaults.standard.data(forKey: snapshotCacheKey),
              let decoded = try? JSONDecoder().decode([String: CachedEnvironmentSnapshot].self, from: data) else {
            return [:]
        }
        return decoded
    }

    private func scheduleSaveCachedSnapshots() {
        guard !DemoData.isEnabled else { return }
        cacheSaveTask?.cancel()
        let copy = snapshots
        let cacheKey = Self.snapshotCacheKey
        let maxThreads = Self.maxCachedThreadsPerEnv
        let maxPreview = Self.maxCachedPreviewChars

        cacheSaveTask = Task.detached(priority: .utility) {
            try? await Task.sleep(for: .seconds(2.5))
            guard !Task.isCancelled else { return }

            var compacted: [String: CachedEnvironmentSnapshot] = [:]
            compacted.reserveCapacity(copy.count)
            for (envId, snap) in copy {
                let visible = snap.threads.filter(\.isVisibleInInbox)
                let sorted = visible
                    .map { ($0, T3DateParser.parse($0.updatedAt) ?? .distantPast) }
                    .sorted { $0.1 > $1.1 }
                    .prefix(maxThreads)
                    .map { $0.0.truncatedForCache(maxPreviewChars: maxPreview) }

                compacted[envId] = CachedEnvironmentSnapshot(
                    environmentId: snap.environmentId,
                    snapshotSequence: snap.snapshotSequence,
                    projects: snap.projects,
                    threads: Array(sorted),
                    savedAt: snap.savedAt
                )
            }

            guard !Task.isCancelled,
                  let data = try? JSONEncoder().encode(compacted) else { return }
            UserDefaults.standard.set(data, forKey: cacheKey)
        }
    }
}

private extension ThreadShell {
    func truncatedForCache(maxPreviewChars: Int) -> ThreadShell {
        guard let msg = latestVisibleMessage, msg.text.count > maxPreviewChars else {
            return self
        }
        let clipped = LatestMessageSummary(
            id: msg.id,
            role: msg.role,
            text: String(msg.text.prefix(maxPreviewChars)) + "…",
            updatedAt: msg.updatedAt
        )
        return ThreadShell(
            id: id,
            projectId: projectId,
            title: title,
            status: status,
            providerInstanceId: providerInstanceId,
            modelSelection: modelSelection,
            branch: branch,
            activeRunId: activeRunId,
            activityRunStatus: activityRunStatus,
            activityRunStartedAt: activityRunStartedAt,
            latestRunStartedAt: latestRunStartedAt,
            pendingRuntimeRequest: pendingRuntimeRequest,
            latestVisibleMessage: clipped,
            lastError: lastError,
            updatedAt: updatedAt,
            createdAt: createdAt,
            archivedAt: archivedAt,
            settledOverride: settledOverride,
            settledAt: settledAt,
            snoozedUntil: snoozedUntil,
            pinnedAt: pinnedAt,
            deletedAt: deletedAt,
            lineage: lineage,
            hasActionableProposedPlan: hasActionableProposedPlan
        )
    }

    func with(settledOverride: String?, settledAt: String?, snoozedUntil: String?) -> ThreadShell {
        ThreadShell(
            id: id,
            projectId: projectId,
            title: title,
            status: status,
            providerInstanceId: providerInstanceId,
            modelSelection: modelSelection,
            branch: branch,
            activeRunId: activeRunId,
            activityRunStatus: activityRunStatus,
            activityRunStartedAt: activityRunStartedAt,
            latestRunStartedAt: latestRunStartedAt,
            pendingRuntimeRequest: pendingRuntimeRequest,
            latestVisibleMessage: latestVisibleMessage,
            lastError: lastError,
            updatedAt: T3DateParser.formatISO(Date()),
            createdAt: createdAt,
            archivedAt: archivedAt,
            settledOverride: settledOverride,
            settledAt: settledAt,
            snoozedUntil: snoozedUntil,
            pinnedAt: pinnedAt,
            deletedAt: deletedAt,
            lineage: lineage,
            hasActionableProposedPlan: hasActionableProposedPlan
        )
    }

    func clearingPendingRequest(newStatus: String) -> ThreadShell {
        ThreadShell(
            id: id,
            projectId: projectId,
            title: title,
            status: newStatus,
            providerInstanceId: providerInstanceId,
            modelSelection: modelSelection,
            branch: branch,
            activeRunId: newStatus == "running" ? activeRunId : nil,
            activityRunStatus: newStatus == "running" ? "running" : nil,
            activityRunStartedAt: newStatus == "running" ? T3DateParser.formatISO(Date()) : nil,
            latestRunStartedAt: latestRunStartedAt,
            pendingRuntimeRequest: nil,
            latestVisibleMessage: latestVisibleMessage,
            lastError: lastError,
            updatedAt: T3DateParser.formatISO(Date()),
            createdAt: createdAt,
            archivedAt: archivedAt,
            settledOverride: settledOverride,
            settledAt: settledAt,
            snoozedUntil: snoozedUntil,
            pinnedAt: pinnedAt,
            deletedAt: deletedAt,
            lineage: lineage,
            hasActionableProposedPlan: hasActionableProposedPlan
        )
    }
}
