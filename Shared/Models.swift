import Foundation

// MARK: - Paired Environment

struct PairedEnvironment: Codable, Identifiable, Hashable, Sendable {
    let id: String // environmentId
    var label: String
    var httpBaseURL: String
    var wsBaseURL: String
    var accessToken: String
    var expiresAt: Date
    var privateKeyRawBase64: String // 32-byte P-256 rawRepresentation
    var pairedAt: Date

    var shortLabel: String {
        let trimmed = label.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.count <= 10 { return trimmed }
        return String(trimmed.prefix(10))
    }

    var hostDisplay: String {
        URL(string: httpBaseURL)?.host ?? httpBaseURL
    }

    var needsRenewal: Bool {
        expiresAt.timeIntervalSinceNow < 7 * 24 * 60 * 60
    }

    func makeSigner() throws -> DPoPSigner {
        guard let data = Data(base64Encoded: privateKeyRawBase64) else {
            throw DPoPError.invalidURL("Corrupt DPoP key for \(label)")
        }
        return try DPoPSigner(rawRepresentation: data)
    }
}

struct EnvironmentDescriptorResponse: Decodable, Sendable {
    let environmentId: String
    let label: String
    let serverVersion: String?
    let orchestrationProtocolVersion: Int?
}

struct TokenExchangeResponse: Decodable, Sendable {
    let access_token: String
    let token_type: String
    let expires_in: Double
    let scope: String
}

struct WebSocketTicketResponse: Decodable, Sendable {
    let ticket: String
    let expiresAt: String
}

// MARK: - Shell Snapshot & Thread Models

struct ShellSnapshotResponse: Decodable, Sendable {
    let schemaVersion: Int?
    let snapshotSequence: Int
    let projects: [ProjectShell]
    let threads: [ThreadShell]
    let archivedThreads: [ThreadShell]?
}

struct ProjectIconRecord: Codable, Hashable, Sendable {
    let kind: String?
    let emoji: String?
    let text: String?
    let name: String?
    let color: String?
}

struct ProjectShell: Codable, Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    let workspaceRoot: String?
    let archivedAt: String?
    let projectIcon: ProjectIconRecord?

    init(
        id: String,
        title: String,
        workspaceRoot: String?,
        archivedAt: String?,
        projectIcon: ProjectIconRecord? = nil
    ) {
        self.id = id
        self.title = title
        self.workspaceRoot = workspaceRoot
        self.archivedAt = archivedAt
        self.projectIcon = projectIcon
    }
}

struct PendingRuntimeRequestSummary: Codable, Hashable, Sendable {
    let id: String
    let kind: String
    let createdAt: String
    let blocking: Bool?
    let userOnly: Bool?

    var isQuestion: Bool {
        kind == "user_input"
    }

    var shortKindLabel: String {
        switch kind {
        case "user_input": return "Question"
        case "command": return "Command"
        case "file_change": return "File edit"
        case "dynamic_tool_call": return "Tool"
        default: return "Approval"
        }
    }
}

struct LatestMessageSummary: Codable, Hashable, Sendable {
    let id: String
    let role: String
    let text: String
    let updatedAt: String
}

struct ThreadLineage: Codable, Hashable, Sendable {
    let kind: String?
    let parentThreadId: String?

    var isSubagent: Bool {
        if let parentThreadId, !parentThreadId.isEmpty { return true }
        if let kind, kind != "root" && kind != "top_level" { return kind.contains("subagent") || kind.contains("child") }
        return false
    }
}

struct ModelSelectionRecord: Codable, Hashable, Sendable {
    let instanceId: String?
    let provider: String?
    let model: String

    var resolvedInstanceId: String? {
        instanceId ?? provider
    }

    var shortDisplayName: String {
        Self.shortenModelSlug(model)
    }

    static func shortenModelSlug(_ slug: String) -> String {
        let lower = slug.lowercased()
        let base: String
        if lower.hasPrefix("claude-") {
            base = String(slug.dropFirst("claude-".count))
        } else {
            base = slug
        }
        // Convert version dashes between digits (e.g. "opus-4-6" -> "opus-4.6") before spacing.
        var formatted = base
        if let regex = try? NSRegularExpression(pattern: #"(?<=\d)-(?=\d)"#) {
            let range = NSRange(formatted.startIndex..., in: formatted)
            formatted = regex.stringByReplacingMatches(in: formatted, range: range, withTemplate: ".")
        }
        formatted = formatted.replacingOccurrences(of: "-", with: " ")
        return formatted
            .split(separator: " ")
            .map { word -> String in
                let w = String(word)
                if w.lowercased() == "gpt" { return "GPT" }
                return w.prefix(1).uppercased() + w.dropFirst()
            }
            .joined(separator: " ")
    }

    static func providerLabel(for raw: String?) -> String {
        guard let raw, !raw.isEmpty else { return "Model" }
        switch raw.lowercased() {
        case "claudeagent", "claude-code", "claude": return "Claude"
        case "codex", "openai": return "Codex"
        case "antigravity": return "Antigravity"
        case "gemini", "google": return "Gemini"
        case "cursor": return "Cursor"
        case "grok": return "Grok"
        case "opencode": return "OpenCode"
        case "kiro": return "Kiro"
        case "openrouter": return "OpenRouter"
        default: return raw.prefix(1).uppercased() + raw.dropFirst()
        }
    }
}

struct AvailableModel: Codable, Identifiable, Hashable, Sendable {
    let instanceId: String
    let providerName: String
    let driver: String
    let slug: String
    let displayName: String

    var id: String { "\(instanceId)::\(slug)" }

    var shortName: String {
        let trimmed = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty && trimmed.count <= 22 { return trimmed }
        return ModelSelectionRecord.shortenModelSlug(slug)
    }

    var selection: ModelSelectionRecord {
        ModelSelectionRecord(instanceId: instanceId, provider: driver, model: slug)
    }
}

struct ThreadShell: Codable, Identifiable, Hashable, Sendable {
    let id: String
    let projectId: String
    let title: String
    let status: String
    let providerInstanceId: String?
    let modelSelection: ModelSelectionRecord?
    let branch: String?
    let activeRunId: String?
    let activityRunStatus: String?
    let activityRunStartedAt: String?
    let latestRunStartedAt: String?
    let pendingRuntimeRequest: PendingRuntimeRequestSummary?
    let latestVisibleMessage: LatestMessageSummary?
    let lastError: String?
    let updatedAt: String
    let createdAt: String
    let archivedAt: String?
    let settledOverride: String?
    let settledAt: String?
    let snoozedUntil: String?
    let pinnedAt: String?
    let deletedAt: String?
    let lineage: ThreadLineage?
    let hasActionableProposedPlan: Bool?

    init(
        id: String,
        projectId: String,
        title: String,
        status: String,
        providerInstanceId: String? = nil,
        modelSelection: ModelSelectionRecord? = nil,
        branch: String? = nil,
        activeRunId: String?,
        activityRunStatus: String?,
        activityRunStartedAt: String? = nil,
        latestRunStartedAt: String? = nil,
        pendingRuntimeRequest: PendingRuntimeRequestSummary?,
        latestVisibleMessage: LatestMessageSummary?,
        lastError: String?,
        updatedAt: String,
        createdAt: String,
        archivedAt: String?,
        settledOverride: String?,
        settledAt: String?,
        snoozedUntil: String?,
        pinnedAt: String?,
        deletedAt: String?,
        lineage: ThreadLineage?,
        hasActionableProposedPlan: Bool?
    ) {
        self.id = id
        self.projectId = projectId
        self.title = title
        self.status = status
        self.providerInstanceId = providerInstanceId
        self.modelSelection = modelSelection
        self.branch = branch
        self.activeRunId = activeRunId
        self.activityRunStatus = activityRunStatus
        self.activityRunStartedAt = activityRunStartedAt
        self.latestRunStartedAt = latestRunStartedAt
        self.pendingRuntimeRequest = pendingRuntimeRequest
        self.latestVisibleMessage = latestVisibleMessage
        self.lastError = lastError
        self.updatedAt = updatedAt
        self.createdAt = createdAt
        self.archivedAt = archivedAt
        self.settledOverride = settledOverride
        self.settledAt = settledAt
        self.snoozedUntil = snoozedUntil
        self.pinnedAt = pinnedAt
        self.deletedAt = deletedAt
        self.lineage = lineage
        self.hasActionableProposedPlan = hasActionableProposedPlan
    }

    var updatedDate: Date {
        T3DateParser.parse(updatedAt) ?? .distantPast
    }

    var snoozedUntilDate: Date? {
        snoozedUntil.flatMap(T3DateParser.parse)
    }

    var isDeleted: Bool { deletedAt != nil }
    var isArchived: Bool { archivedAt != nil }

    func isSnoozed(at now: Date = Date()) -> Bool {
        guard let until = snoozedUntilDate else { return false }
        return until > now
    }

    var isSnoozedNow: Bool {
        isSnoozed(at: Date())
    }

    var isSettled: Bool {
        if settledOverride == "settled" { return true }
        if settledOverride == "active" { return false }
        return settledAt != nil
    }

    var isRunning: Bool {
        switch status {
        case "queued", "preparing", "starting", "running":
            return true
        default:
            break
        }
        switch activityRunStatus {
        case "queued", "preparing", "starting", "running":
            return true
        default:
            return false
        }
    }

    var needsAttention: Bool {
        pendingRuntimeRequest != nil || status == "waiting"
    }

    var isVisibleInInbox: Bool {
        guard !isDeleted && !isArchived else { return false }
        if lineage?.isSubagent == true && !needsAttention { return false }
        return true
    }

    func inboxBucket(at now: Date = Date()) -> ThreadInboxBucket {
        if needsAttention { return .needsYou }
        if isRunning { return .running }
        if isSnoozed(at: now) { return .snoozed }
        if isSettled { return .settled }
        return .ready
    }

    var inboxBucket: ThreadInboxBucket {
        inboxBucket(at: Date())
    }
}

enum ThreadInboxBucket: String, CaseIterable, Sendable {
    case needsYou
    case running
    case ready
    case snoozed
    case settled
}

struct EnvironmentThreadCounts: Equatable, Sendable {
    let needsYou: Int
    let running: Int
    let ready: Int

    static let zero = EnvironmentThreadCounts(needsYou: 0, running: 0, ready: 0)
}

enum ThreadStatusVisual: String, Hashable, Sendable {
    case approval
    case input
    case working
    case done
    case failed
    case snoozed
    case settled
}

/// View-ready thread bound to its owning environment and resolved project name.
/// Dates, bucket, status icon, and labels are precomputed once when indexing snapshots
/// so SwiftUI list rendering and sorting do zero date parsing on the main thread.
struct WatchThread: Identifiable, Hashable, Sendable {
    let id: String
    let environmentId: String
    let environmentLabel: String
    let projectTitle: String
    let projectIcon: ProjectIconRecord?
    let shell: ThreadShell
    let updatedDate: Date
    let snoozedUntilDate: Date?
    let workingStartedDate: Date?
    let bucket: ThreadInboxBucket
    let statusVisual: ThreadStatusVisual
    let statusIcon: String
    let statusText: String
    let modelShortName: String?

    init(
        environmentId: String,
        environmentLabel: String,
        projectTitle: String,
        projectIcon: ProjectIconRecord? = nil,
        shell: ThreadShell,
        now: Date = Date()
    ) {
        self.id = "\(environmentId)::\(shell.id)"
        self.environmentId = environmentId
        self.environmentLabel = environmentLabel
        self.projectTitle = projectTitle
        self.projectIcon = projectIcon
        self.shell = shell

        let parsedUpdated = T3DateParser.parse(shell.updatedAt) ?? .distantPast
        let parsedSnoozed = shell.snoozedUntil.flatMap(T3DateParser.parse)
        let isSnoozed = parsedSnoozed.map { $0 > now } ?? false
        let startedRaw = shell.activityRunStartedAt ?? shell.latestRunStartedAt
        let parsedWorkingStart = shell.isRunning ? (startedRaw.flatMap(T3DateParser.parse) ?? parsedUpdated) : nil

        self.updatedDate = parsedUpdated
        self.snoozedUntilDate = parsedSnoozed
        self.workingStartedDate = parsedWorkingStart
        self.modelShortName = shell.modelSelection?.shortDisplayName

        let computedBucket: ThreadInboxBucket
        if shell.needsAttention {
            computedBucket = .needsYou
        } else if shell.isRunning {
            computedBucket = .running
        } else if isSnoozed {
            computedBucket = .snoozed
        } else if shell.isSettled {
            computedBucket = .settled
        } else {
            computedBucket = .ready
        }
        self.bucket = computedBucket

        if let req = shell.pendingRuntimeRequest {
            if req.isQuestion {
                self.statusVisual = .input
                self.statusIcon = "questionmark.bubble.fill"
                self.statusText = "Input"
            } else {
                self.statusVisual = .approval
                self.statusIcon = "exclamationmark.shield.fill"
                self.statusText = req.shortKindLabel
            }
        } else {
            switch shell.status {
            case "waiting":
                self.statusVisual = .approval
                self.statusIcon = "exclamationmark.shield.fill"
                self.statusText = "Waiting"
            case "running", "starting", "preparing":
                self.statusVisual = .working
                self.statusIcon = "circle.dashed"
                self.statusText = "Working"
            case "queued":
                self.statusVisual = .working
                self.statusIcon = "clock.arrow.circlepath"
                self.statusText = "Queued"
            case "failed":
                self.statusVisual = .failed
                self.statusIcon = "exclamationmark.circle.fill"
                self.statusText = "Failed"
            case "interrupted":
                self.statusVisual = .done
                self.statusIcon = "stop.circle"
                self.statusText = "Stopped"
            default:
                if isSnoozed, let until = parsedSnoozed {
                    self.statusVisual = .snoozed
                    self.statusIcon = "clock.fill"
                    self.statusText = "Until \(T3DateParser.shortTime(until))"
                } else if shell.isSettled {
                    self.statusVisual = .settled
                    self.statusIcon = "checkmark.circle"
                    self.statusText = "Settled"
                } else {
                    self.statusVisual = .done
                    self.statusIcon = "checkmark.circle.fill"
                    self.statusText = "Done"
                }
            }
        }
    }

    var threadId: String { shell.id }
    var title: String { shell.title.isEmpty ? "Untitled" : shell.title }
}

// MARK: - Thread Detail & Pending Request Models

struct ThreadDetailSnapshotResponse: Decodable, Sendable {
    let snapshotSequence: Int
    let projection: ThreadProjection
}

struct ProjectedTurnItemRecord: Decodable, Sendable {
    let item: TurnItemRecord
}

struct ThreadProjection: Decodable, Sendable {
    let runtimeRequests: [RuntimeRequestRecord]?
    let messages: [ConversationMessageRecord]?
    let turnItems: [TurnItemRecord]?
    let visibleTurnItems: [ProjectedTurnItemRecord]?
}

struct RuntimeRequestRecord: Decodable, Identifiable, Sendable {
    let id: String
    let kind: String
    let status: String
    let createdAt: String
}

struct ConversationMessageRecord: Decodable, Identifiable, Hashable, Sendable {
    let id: String
    let role: String
    let text: String
    let createdAt: String?
    let updatedAt: String?
}

struct ApprovalOptionRecord: Codable, Hashable, Sendable {
    let decision: String
    let label: String
    let warning: String?
}

struct UserInputOptionRecord: Codable, Hashable, Sendable {
    let label: String
    let description: String?
    let value: String?
}

struct UserInputQuestionRecord: Codable, Identifiable, Hashable, Sendable {
    let id: String
    let header: String?
    let question: String
    let options: [UserInputOptionRecord]
    let multiSelect: Bool?
    let allowCustomAnswer: Bool?
}

struct TurnItemRecord: Decodable, Identifiable, Sendable {
    let id: String
    let type: String
    let status: String?
    let title: String?
    let requestId: String?
    let requestKind: String?
    let prompt: String?
    let reason: String?
    let text: String?
    let toolName: String?
    let toolIcon: String?
    let fileName: String?
    let commandInput: String?
    let pattern: String?
    let patterns: [String]?
    let streaming: Bool?
    let options: [ApprovalOptionRecord]?
    let questions: [UserInputQuestionRecord]?

    private enum CodingKeys: String, CodingKey {
        case id, type, status, title, requestId, requestKind, prompt, reason
        case text, toolName, toolIcon, fileName, input, pattern, patterns, streaming
        case options, questions
    }

    init(
        id: String,
        type: String,
        status: String?,
        title: String?,
        requestId: String?,
        requestKind: String?,
        prompt: String?,
        reason: String?,
        text: String? = nil,
        toolName: String? = nil,
        toolIcon: String? = nil,
        fileName: String? = nil,
        commandInput: String? = nil,
        pattern: String? = nil,
        patterns: [String]? = nil,
        streaming: Bool? = nil,
        options: [ApprovalOptionRecord]?,
        questions: [UserInputQuestionRecord]?
    ) {
        self.id = id
        self.type = type
        self.status = status
        self.title = title
        self.requestId = requestId
        self.requestKind = requestKind
        self.prompt = prompt
        self.reason = reason
        self.text = text
        self.toolName = toolName
        self.toolIcon = toolIcon
        self.fileName = fileName
        self.commandInput = commandInput
        self.pattern = pattern
        self.patterns = patterns
        self.streaming = streaming
        self.options = options
        self.questions = questions
    }

    /// Defensive decoding: turn items are a large polymorphic union (e.g. `dynamic_tool`,
    /// `command_execution`, `reasoning`, `approval_request`, `user_input_request`). Decoding optional
    /// fields with `try?` guarantees no unrelated item type can ever fail thread detail decoding.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = (try? c.decode(String.self, forKey: .id)) ?? UUID().uuidString
        self.type = (try? c.decode(String.self, forKey: .type)) ?? "unknown"
        self.status = try? c.decodeIfPresent(String.self, forKey: .status)
        self.title = try? c.decodeIfPresent(String.self, forKey: .title)
        self.requestId = try? c.decodeIfPresent(String.self, forKey: .requestId)
        self.requestKind = try? c.decodeIfPresent(String.self, forKey: .requestKind)
        self.prompt = try? c.decodeIfPresent(String.self, forKey: .prompt)
        self.reason = try? c.decodeIfPresent(String.self, forKey: .reason)
        self.text = try? c.decodeIfPresent(String.self, forKey: .text)
        self.toolName = try? c.decodeIfPresent(String.self, forKey: .toolName)
        self.toolIcon = try? c.decodeIfPresent(String.self, forKey: .toolIcon)
        self.fileName = try? c.decodeIfPresent(String.self, forKey: .fileName)
        self.commandInput = (self.type == "command_execution")
            ? (try? c.decodeIfPresent(String.self, forKey: .input))
            : nil
        self.pattern = try? c.decodeIfPresent(String.self, forKey: .pattern)
        self.patterns = try? c.decodeIfPresent([String].self, forKey: .patterns)
        self.streaming = try? c.decodeIfPresent(Bool.self, forKey: .streaming)
        self.options = (self.type == "approval_request")
            ? (try? c.decodeIfPresent([ApprovalOptionRecord].self, forKey: .options))
            : nil
        self.questions = (self.type == "user_input_request")
            ? (try? c.decodeIfPresent([UserInputQuestionRecord].self, forKey: .questions))
            : nil
    }
}

struct ActiveToolCall: Equatable, Sendable {
    let icon: String
    let label: String
    let detail: String?
    let isRunning: Bool
    let isMonospace: Bool

    init(
        icon: String,
        label: String,
        detail: String?,
        isRunning: Bool,
        isMonospace: Bool = false
    ) {
        self.icon = icon
        self.label = label
        self.detail = detail
        self.isRunning = isRunning
        self.isMonospace = isMonospace
    }
}

struct ActiveWorkSummary: Equatable, Sendable {
    let thinkingText: String?
    let currentTool: ActiveToolCall?
}

struct ResolvedPendingRequest: Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        case approval(
            prompt: String,
            reason: String?,
            options: [ApprovalOptionRecord]
        )
        case userInput(questions: [UserInputQuestionRecord])
    }

    let requestId: String
    let kind: Kind
}

struct LoadedThreadDetail: Sendable {
    let latestMessages: [ConversationMessageRecord]
    let pendingRequest: ResolvedPendingRequest?
    let activeWork: ActiveWorkSummary?

    init(
        latestMessages: [ConversationMessageRecord],
        pendingRequest: ResolvedPendingRequest?,
        activeWork: ActiveWorkSummary? = nil
    ) {
        self.latestMessages = latestMessages
        self.pendingRequest = pendingRequest
        self.activeWork = activeWork
    }
}

// MARK: - Snooze Presets

enum SnoozePreset: String, CaseIterable, Identifiable, Sendable {
    case fifteenMinutes = "15m"
    case oneHour = "1h"
    case tomorrowMorning = "9am"

    var id: String { rawValue }

    func targetDate(from now: Date = Date(), calendar: Calendar = .current) -> Date {
        switch self {
        case .fifteenMinutes:
            return now.addingTimeInterval(15 * 60)
        case .oneHour:
            return now.addingTimeInterval(60 * 60)
        case .tomorrowMorning:
            var comps = calendar.dateComponents([.year, .month, .day], from: now)
            comps.hour = 9
            comps.minute = 0
            comps.second = 0
            if let todayNine = calendar.date(from: comps), todayNine > now.addingTimeInterval(30 * 60) {
                return todayNine
            }
            let tomorrow = calendar.date(byAdding: .day, value: 1, to: now) ?? now.addingTimeInterval(24 * 3600)
            var tComps = calendar.dateComponents([.year, .month, .day], from: tomorrow)
            tComps.hour = 9
            tComps.minute = 0
            tComps.second = 0
            return calendar.date(from: tComps) ?? now.addingTimeInterval(12 * 3600)
        }
    }
}

// MARK: - Date Helpers

enum T3DateParser {
    private static let lock = NSLock()

    private static let fractionalFormatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    private static let standardFormatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    private static let shortTimeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.timeStyle = .short
        f.dateStyle = .none
        return f
    }()

    /// Fast, thread-safe ISO-8601 parser. Handles standard UTC timestamps directly
    /// without ObjC/ICU overhead, falling back to locked ISO8601DateFormatter for offsets.
    static func parse(_ string: String) -> Date? {
        if let fast = parseFastUTC(string) {
            return fast
        }
        lock.lock()
        defer { lock.unlock() }
        return fractionalFormatter.date(from: string) ?? standardFormatter.date(from: string)
    }

    static func formatISO(_ date: Date) -> String {
        lock.lock()
        defer { lock.unlock() }
        return fractionalFormatter.string(from: date)
    }

    static func relativeShort(_ date: Date, now: Date = Date()) -> String {
        let delta = max(0, Int(now.timeIntervalSince(date)))
        if delta < 60 { return "now" }
        if delta < 3600 { return "\(delta / 60)m" }
        if delta < 86400 { return "\(delta / 3600)h" }
        return "\(delta / 86400)d"
    }

    static func elapsedShort(from start: Date, to now: Date = Date()) -> String {
        let total = max(0, Int(now.timeIntervalSince(start)))
        if total < 60 { return "\(total)s" }
        let mins = total / 60
        let secs = total % 60
        if mins < 60 {
            return secs > 0 ? "\(mins)m \(secs)s" : "\(mins)m"
        }
        let hours = mins / 60
        let remMins = mins % 60
        return "\(hours)h \(remMins)m"
    }

    static func shortTime(_ date: Date) -> String {
        lock.lock()
        defer { lock.unlock() }
        return shortTimeFormatter.string(from: date)
    }

    /// Parses "YYYY-MM-DDTHH:mm:ssZ" or "YYYY-MM-DDTHH:mm:ss.sss...Z" directly via Howard Hinnant's civil-from-days formula.
    private static func parseFastUTC(_ string: String) -> Date? {
        let bytes = Array(string.utf8)
        let n = bytes.count
        // Minimum length: "2026-12-06T12:34:56Z" (20 chars)
        guard n >= 20,
              bytes[4] == 45, bytes[7] == 45, // '-'
              (bytes[10] == 84 || bytes[10] == 116 || bytes[10] == 32), // 'T' / 't' / ' '
              bytes[13] == 58, bytes[16] == 58, // ':'
              (bytes[n - 1] == 90 || bytes[n - 1] == 122) // 'Z' / 'z'
        else {
            return nil
        }

        func digit(_ index: Int) -> Int? {
            let v = Int(bytes[index]) - 48
            return (v >= 0 && v <= 9) ? v : nil
        }

        guard let y0 = digit(0), let y1 = digit(1), let y2 = digit(2), let y3 = digit(3),
              let m0 = digit(5), let m1 = digit(6),
              let d0 = digit(8), let d1 = digit(9),
              let h0 = digit(11), let h1 = digit(12),
              let min0 = digit(14), let min1 = digit(15),
              let s0 = digit(17), let s1 = digit(18) else {
            return nil
        }

        let year = y0 * 1000 + y1 * 100 + y2 * 10 + y3
        let month = m0 * 10 + m1
        let day = d0 * 10 + d1
        let hour = h0 * 10 + h1
        let minute = min0 * 10 + min1
        let second = s0 * 10 + s1

        guard (1...12).contains(month),
              (1...31).contains(day),
              (0...23).contains(hour),
              (0...59).contains(minute),
              (0...60).contains(second) else {
            return nil
        }

        var fraction: Double = 0
        if n > 20 {
            guard bytes[19] == 46 else { return nil } // '.'
            var scale = 0.1
            for i in 20..<(n - 1) {
                guard let fd = digit(i) else { return nil }
                fraction += Double(fd) * scale
                scale *= 0.1
            }
        }

        // Convert civil date to days since 1970-01-01 (UTC)
        let y = month <= 2 ? year - 1 : year
        let era = (y >= 0 ? y : y - 399) / 400
        let yoe = y - era * 400
        let doy = (153 * (month + (month > 2 ? -3 : 9)) + 2) / 5 + day - 1
        let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
        let days = era * 146097 + doe - 719468

        let epochSeconds = Double(days) * 86400.0 + Double(hour * 3600 + minute * 60 + second) + fraction
        return Date(timeIntervalSince1970: epochSeconds)
    }
}

// MARK: - Cached Snapshot

struct CachedEnvironmentSnapshot: Codable, Sendable {
    let environmentId: String
    let snapshotSequence: Int
    let projects: [ProjectShell]
    let threads: [ThreadShell]
    let savedAt: Date
}
