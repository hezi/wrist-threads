import Foundation

enum DemoData {
    static var isEnabled: Bool {
        ProcessInfo.processInfo.environment["WRISTTHREADS_DEMO"] == "1"
    }

    static let environments: [PairedEnvironment] = [
        PairedEnvironment(
            id: "env-mac",
            label: "MacBook",
            httpBaseURL: "https://my-mac.t3.codes",
            wsBaseURL: "wss://my-mac.t3.codes",
            accessToken: "demo-token",
            expiresAt: Date().addingTimeInterval(30 * 86400),
            privateKeyRawBase64: DPoPSigner().rawRepresentation.base64EncodedString(),
            pairedAt: Date().addingTimeInterval(-86400)
        ),
        PairedEnvironment(
            id: "env-linux",
            label: "Linux",
            httpBaseURL: "https://linux-box.t3.codes",
            wsBaseURL: "wss://linux-box.t3.codes",
            accessToken: "demo-token-2",
            expiresAt: Date().addingTimeInterval(30 * 86400),
            privateKeyRawBase64: DPoPSigner().rawRepresentation.base64EncodedString(),
            pairedAt: Date().addingTimeInterval(-43200)
        ),
    ]

    static let models: [AvailableModel] = [
        AvailableModel(instanceId: "claude-code", providerName: "Claude", driver: "claudeAgent", slug: "claude-opus-4-6", displayName: "Opus 4.6"),
        AvailableModel(instanceId: "claude-code", providerName: "Claude", driver: "claudeAgent", slug: "claude-sonnet-4-6", displayName: "Sonnet 4.6"),
        AvailableModel(instanceId: "codex", providerName: "Codex", driver: "codex", slug: "gpt-5.4", displayName: "GPT-5.4"),
        AvailableModel(instanceId: "antigravity", providerName: "Antigravity", driver: "antigravity", slug: "gemini-3-pro", displayName: "Gemini 3 Pro"),
    ]

    static func snapshots() -> [String: CachedEnvironmentSnapshot] {
        let now = Date()
        let macProjects = [
            ProjectShell(id: "p-api", title: "api-server", workspaceRoot: "/Users/dev/api-server", archivedAt: nil, projectIcon: ProjectIconRecord(kind: "monogram", emoji: nil, text: "AS", name: nil, color: "amber")),
            ProjectShell(id: "p-watch", title: "WristThreads", workspaceRoot: "/Users/dev/wrist-threads", archivedAt: nil, projectIcon: ProjectIconRecord(kind: "monogram", emoji: nil, text: "WT", name: nil, color: "blue")),
            ProjectShell(id: "p-web", title: "web-app", workspaceRoot: "/Users/dev/web-app", archivedAt: nil, projectIcon: ProjectIconRecord(kind: "monogram", emoji: nil, text: "WA", name: nil, color: "emerald")),
        ]
        let macThreads = [
            ThreadShell(
                id: "t-deploy",
                projectId: "p-api",
                title: "Deploy reverse proxy",
                status: "waiting",
                providerInstanceId: "claude-code",
                modelSelection: ModelSelectionRecord(instanceId: "claude-code", provider: "claudeAgent", model: "claude-opus-4-6"),
                branch: "feat/proxy",
                activeRunId: "run-1",
                activityRunStatus: "waiting",
                pendingRuntimeRequest: PendingRuntimeRequestSummary(
                    id: "req-deploy",
                    kind: "command",
                    createdAt: T3DateParser.formatISO(now.addingTimeInterval(-45)),
                    blocking: true,
                    userOnly: false
                ),
                latestVisibleMessage: LatestMessageSummary(
                    id: "m-1",
                    role: "assistant",
                    text: "Updated the reverse proxy route. Ready to reload the service.",
                    updatedAt: T3DateParser.formatISO(now.addingTimeInterval(-50))
                ),
                lastError: nil,
                updatedAt: T3DateParser.formatISO(now.addingTimeInterval(-45)),
                createdAt: T3DateParser.formatISO(now.addingTimeInterval(-900)),
                archivedAt: nil,
                settledOverride: nil,
                settledAt: nil,
                snoozedUntil: nil,
                pinnedAt: nil,
                deletedAt: nil,
                lineage: ThreadLineage(kind: "root", parentThreadId: nil),
                hasActionableProposedPlan: false
            ),
            ThreadShell(
                id: "t-sync",
                projectId: "p-watch",
                title: "Add Markdown & live work",
                status: "running",
                providerInstanceId: "claude-code",
                modelSelection: ModelSelectionRecord(instanceId: "claude-code", provider: "claudeAgent", model: "claude-opus-4-6"),
                branch: "main",
                activeRunId: "run-2",
                activityRunStatus: "running",
                activityRunStartedAt: T3DateParser.formatISO(now.addingTimeInterval(-84)),
                pendingRuntimeRequest: nil,
                latestVisibleMessage: LatestMessageSummary(
                    id: "m-2",
                    role: "assistant",
                    text: "Updated **WristThreads** with:\n1. **Markdown** formatting and code blocks\n2. Live `Working` timer and tool activity",
                    updatedAt: T3DateParser.formatISO(now.addingTimeInterval(-120))
                ),
                lastError: nil,
                updatedAt: T3DateParser.formatISO(now.addingTimeInterval(-120)),
                createdAt: T3DateParser.formatISO(now.addingTimeInterval(-1800)),
                archivedAt: nil,
                settledOverride: nil,
                settledAt: nil,
                snoozedUntil: nil,
                pinnedAt: nil,
                deletedAt: nil,
                lineage: ThreadLineage(kind: "root", parentThreadId: nil),
                hasActionableProposedPlan: false
            ),
            ThreadShell(
                id: "t-snooze",
                projectId: "p-web",
                title: "Add snooze presets",
                status: "completed",
                providerInstanceId: "codex",
                modelSelection: ModelSelectionRecord(instanceId: "codex", provider: "codex", model: "gpt-5.4"),
                branch: "feat/snooze",
                activeRunId: nil,
                activityRunStatus: nil,
                pendingRuntimeRequest: nil,
                latestVisibleMessage: LatestMessageSummary(
                    id: "m-3",
                    role: "assistant",
                    text: "Added 15m, 1h, and 9am snooze presets with instant updates. All 12 tests pass.",
                    updatedAt: T3DateParser.formatISO(now.addingTimeInterval(-840))
                ),
                lastError: nil,
                updatedAt: T3DateParser.formatISO(now.addingTimeInterval(-840)),
                createdAt: T3DateParser.formatISO(now.addingTimeInterval(-3600)),
                archivedAt: nil,
                settledOverride: nil,
                settledAt: nil,
                snoozedUntil: nil,
                pinnedAt: nil,
                deletedAt: nil,
                lineage: ThreadLineage(kind: "root", parentThreadId: nil),
                hasActionableProposedPlan: false
            ),
        ]

        let linuxProjects = [
            ProjectShell(id: "p-db", title: "billing-db", workspaceRoot: "/home/dev/billing-db", archivedAt: nil, projectIcon: ProjectIconRecord(kind: "monogram", emoji: nil, text: "BD", name: nil, color: "indigo")),
        ]
        let linuxThreads = [
            ThreadShell(
                id: "t-migration",
                projectId: "p-db",
                title: "Pick DB migration",
                status: "waiting",
                providerInstanceId: "antigravity",
                modelSelection: ModelSelectionRecord(instanceId: "antigravity", provider: "antigravity", model: "gemini-3-pro"),
                branch: "main",
                activeRunId: "run-3",
                activityRunStatus: "waiting",
                pendingRuntimeRequest: PendingRuntimeRequestSummary(
                    id: "req-migration",
                    kind: "user_input",
                    createdAt: T3DateParser.formatISO(now.addingTimeInterval(-95)),
                    blocking: true,
                    userOnly: false
                ),
                latestVisibleMessage: LatestMessageSummary(
                    id: "m-4",
                    role: "assistant",
                    text: "Migration 004 adds recurring category tags. Should I apply it locally or run a dry run first?",
                    updatedAt: T3DateParser.formatISO(now.addingTimeInterval(-100))
                ),
                lastError: nil,
                updatedAt: T3DateParser.formatISO(now.addingTimeInterval(-95)),
                createdAt: T3DateParser.formatISO(now.addingTimeInterval(-2400)),
                archivedAt: nil,
                settledOverride: nil,
                settledAt: nil,
                snoozedUntil: nil,
                pinnedAt: nil,
                deletedAt: nil,
                lineage: ThreadLineage(kind: "root", parentThreadId: nil),
                hasActionableProposedPlan: false
            ),
        ]

        return [
            "env-mac": CachedEnvironmentSnapshot(
                environmentId: "env-mac",
                snapshotSequence: 10,
                projects: macProjects,
                threads: macThreads,
                savedAt: now
            ),
            "env-linux": CachedEnvironmentSnapshot(
                environmentId: "env-linux",
                snapshotSequence: 4,
                projects: linuxProjects,
                threads: linuxThreads,
                savedAt: now
            ),
        ]
    }

    static func detail(for threadId: String) -> LoadedThreadDetail {
        switch threadId {
        case "t-deploy":
            return LoadedThreadDetail(
                latestMessages: [
                    ConversationMessageRecord(
                        id: "m-1",
                        role: "assistant",
                        text: "Updated the reverse proxy route. Ready to reload the service.",
                        createdAt: nil,
                        updatedAt: nil
                    ),
                ],
                pendingRequest: ResolvedPendingRequest(
                    requestId: "req-deploy",
                    kind: .approval(
                        prompt: "caddy reload --config /etc/Caddyfile",
                        reason: "Reload reverse proxy configuration.",
                        options: [
                            ApprovalOptionRecord(decision: "accept", label: "Allow", warning: nil),
                            ApprovalOptionRecord(decision: "decline", label: "Decline", warning: nil),
                        ]
                    )
                )
            )
        case "t-migration":
            return LoadedThreadDetail(
                latestMessages: [
                    ConversationMessageRecord(
                        id: "m-4",
                        role: "assistant",
                        text: "Migration 004 adds recurring category tags.",
                        createdAt: nil,
                        updatedAt: nil
                    ),
                ],
                pendingRequest: ResolvedPendingRequest(
                    requestId: "req-migration",
                    kind: .userInput(questions: [
                        UserInputQuestionRecord(
                            id: "q-1",
                            header: "Migration",
                            question: "Run migration now?",
                            options: [
                                UserInputOptionRecord(label: "Apply locally", description: "Update dev SQLite now", value: "apply"),
                                UserInputOptionRecord(label: "Dry run first", description: "Print SQL only", value: "dry-run"),
                            ],
                            multiSelect: false,
                            allowCustomAnswer: false
                        ),
                    ])
                )
            )
        case "t-sync":
            return LoadedThreadDetail(
                latestMessages: [
                    ConversationMessageRecord(
                        id: "m-2u",
                        role: "user",
                        text: "Render Markdown and show live tool calls on the Watch.",
                        createdAt: nil,
                        updatedAt: nil
                    ),
                    ConversationMessageRecord(
                        id: "m-2",
                        role: "assistant",
                        text: "Updated **WristThreads** with:\n1. **Markdown** formatting and code blocks\n2. Live `Working` timer and tool activity",
                        createdAt: nil,
                        updatedAt: nil
                    ),
                ],
                pendingRequest: nil,
                activeWork: ActiveWorkSummary(
                    thinkingText: "Checking ThreadDetailView layout and composer controls on 46mm Watch.",
                    currentTool: ActiveToolCall(
                        icon: "doc.badge.gearshape",
                        label: "Editing ThreadDetailView.swift",
                        detail: "Watch/ThreadDetailView.swift",
                        isRunning: true,
                        isMonospace: false
                    )
                )
            )
        default:
            return LoadedThreadDetail(
                latestMessages: [
                    ConversationMessageRecord(
                        id: "m-3u",
                        role: "user",
                        text: "Add 15m, 1h, and 9am snooze presets.",
                        createdAt: nil,
                        updatedAt: nil
                    ),
                    ConversationMessageRecord(
                        id: "m-3",
                        role: "assistant",
                        text: "Added 15m, 1h, and 9am snooze presets with instant updates. All 12 tests pass.",
                        createdAt: nil,
                        updatedAt: nil
                    ),
                ],
                pendingRequest: nil
            )
        }
    }
}
