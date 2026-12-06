import SwiftUI
import WatchKit

struct ThreadDetailView: View {
    @Bindable var store: EnvironmentStore
    let threadId: String

    @State private var detail: LoadedThreadDetail?
    @State private var isLoading = false
    @State private var isBusy = false
    @State private var showSnooze = false
    @State private var showModelPicker = false
    @State private var showActionsSheet = false
    @State private var expandedMessageIds: Set<String> = []
    @State private var replyText = ""
    @State private var selectedModel: ModelSelectionRecord?
    @State private var loadError: String?
    @State private var errorMessage: String?
    @State private var didInitialScroll = false

    private var thread: WatchThread? {
        store.thread(for: threadId)
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                if let thread {
                    VStack(alignment: .leading, spacing: 10) {
                        header(thread)
                            .id("thread-top")

                        messageSection(thread)

                        if let req = detail?.pendingRequest {
                            inlineRequestCard(thread: thread, req: req)
                                .id("pending-card")
                        }

                        if thread.shell.isRunning {
                            liveWorkCard(thread)
                                .id("work-card")
                        }

                        composerSection(thread)
                            .id("composer")

                        if let errorMessage {
                            HStack(alignment: .top, spacing: 5) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .font(.caption2)
                                Text(errorMessage)
                                    .font(.caption2)
                            }
                            .foregroundStyle(T3Theme.danger)
                            .padding(7)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(T3Theme.dangerSurface, in: RoundedRectangle(cornerRadius: 10))
                        }
                    }
                    .padding(.horizontal, 2)
                    .padding(.bottom, 6)
                } else {
                    Text("Thread closed")
                        .foregroundStyle(.secondary)
                }
            }
            .onChange(of: detail?.latestMessages.last?.id) { _, lastId in
                guard !didInitialScroll, lastId != nil else { return }
                didInitialScroll = true
                DispatchQueue.main.async {
                    scrollToInitialTarget(proxy: proxy)
                }
            }
            .onAppear {
                if DemoData.isEnabled {
                    let screen = ProcessInfo.processInfo.environment["WRISTTHREADS_SCREEN"]
                    if screen == "models" {
                        showModelPicker = true
                    } else if screen == "composer" {
                        didInitialScroll = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                            proxy.scrollTo("composer", anchor: .bottom)
                        }
                        return
                    }
                }
                if !didInitialScroll && detail != nil {
                    didInitialScroll = true
                    DispatchQueue.main.async {
                        scrollToInitialTarget(proxy: proxy)
                    }
                }
            }
        }
        .navigationTitle(thread?.projectTitle ?? "Thread")
        .toolbar {
            if thread != nil {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showActionsSheet = true
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                    .accessibilityLabel("Thread actions")
                }
            }
        }
        .sheet(isPresented: $showSnooze) {
            if let thread {
                SnoozeSheet(thread: thread) { until in
                    runAction {
                        try await store.snooze(thread, until: until)
                    }
                }
            }
        }
        .sheet(isPresented: $showModelPicker) {
            if let thread {
                ModelPickerSheet(
                    store: store,
                    environmentId: thread.environmentId,
                    currentSelection: selectedModel ?? thread.shell.modelSelection
                ) { picked in
                    selectedModel = picked
                }
            }
        }
        .sheet(isPresented: $showActionsSheet) {
            if let thread {
                ThreadActionsSheet(
                    thread: thread,
                    isBusy: isBusy,
                    onSettle: {
                        showActionsSheet = false
                        runAction { try await store.settle(thread) }
                    },
                    onReopen: {
                        showActionsSheet = false
                        runAction { try await store.unsettle(thread) }
                    },
                    onSnooze: {
                        showActionsSheet = false
                        showSnooze = true
                    },
                    onWake: {
                        showActionsSheet = false
                        runAction { try await store.unsnooze(thread) }
                    },
                    onStop: {
                        showActionsSheet = false
                        runAction { try await store.stop(thread) }
                    },
                    onRefresh: {
                        showActionsSheet = false
                        Task { await reloadDetail() }
                    }
                )
            }
        }
        .task(id: threadId) {
            await reloadDetail()
            if let thread {
                await store.loadModels(for: thread.environmentId)
            }
        }
        // Live-poll detail directly from Watch over HTTPS while the agent is actively working.
        .task(id: "\(threadId)::\(thread?.shell.isRunning ?? false)") {
            guard !DemoData.isEnabled, thread?.shell.isRunning == true else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(3))
                guard !Task.isCancelled, thread?.shell.isRunning == true else { break }
                if let t = thread, let fresh = try? await store.loadThreadDetail(for: t) {
                    detail = fresh
                }
            }
        }
    }

    // MARK: - Header (T3 iOS style)

    private func header(_ thread: WatchThread) -> some View {
        let statusColor = T3Theme.statusColor(for: thread.statusVisual)

        return VStack(alignment: .leading, spacing: 5) {
            Text(thread.title)
                .font(.headline)
                .foregroundStyle(T3Theme.foreground)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 6) {
                HStack(spacing: 3) {
                    Image(systemName: thread.statusIcon)
                        .font(.system(size: 10, weight: .semibold))
                    if thread.statusVisual == .working, let start = thread.workingStartedDate {
                        TimelineView(.periodic(from: .now, by: 1)) { ctx in
                            Text(T3DateParser.elapsedShort(from: start, to: ctx.date))
                                .monospacedDigit()
                        }
                    } else {
                        Text(thread.statusText)
                    }
                }
                .font(.caption2.weight(.semibold))
                .foregroundStyle(statusColor)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(statusColor.opacity(0.15), in: Capsule())

                if let branch = thread.shell.branch, !branch.isEmpty {
                    Label(branch, systemImage: "arrow.triangle.branch")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(T3Theme.secondary)
                        .lineLimit(1)
                } else {
                    Text(thread.environmentLabel)
                        .font(.caption2)
                        .foregroundStyle(T3Theme.secondary)
                        .lineLimit(1)
                }
            }
        }
    }

    // MARK: - Messages (T3 iOS ThreadFeed: right-aligned dark user pills + flat Markdown assistant prose)

    @ViewBuilder
    private func messageSection(_ thread: WatchThread) -> some View {
        let messages = Array((detail?.latestMessages ?? []).suffix(6))
        if !messages.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(messages.enumerated()), id: \.element.id) { index, msg in
                    let isLast = (index == messages.count - 1)
                    messageRow(
                        id: msg.id,
                        role: msg.role,
                        rawText: msg.text,
                        defaultExpanded: isLast
                    )
                    .id(isLast ? "latest-msg" : msg.id)
                }
            }
        } else if let fallback = thread.shell.latestVisibleMessage,
                  !fallback.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            messageRow(
                id: fallback.id,
                role: fallback.role,
                rawText: fallback.text,
                defaultExpanded: true
            )
            .id("latest-msg")
        } else if isLoading {
            ProgressView()
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
        } else if let loadError {
            VStack(alignment: .leading, spacing: 5) {
                Label(loadError, systemImage: "wifi.exclamationmark")
                    .font(.caption2)
                    .foregroundStyle(T3Theme.approval)
                Button("Retry") {
                    Task { await reloadDetail() }
                }
                .font(.caption2.weight(.semibold))
                .buttonStyle(.bordered)
            }
        }
    }

    @ViewBuilder
    private func messageRow(
        id: String,
        role: String,
        rawText: String,
        defaultExpanded: Bool
    ) -> some View {
        let expanded = defaultExpanded ? !expandedMessageIds.contains(id) : expandedMessageIds.contains(id)
        let isUser = (role == "user")

        if isUser {
            HStack {
                Spacer(minLength: 14)
                Button {
                    toggleExpanded(id)
                } label: {
                    WatchMarkdownView(rawText, isExpanded: expanded, textColor: T3Theme.foreground)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 7)
                        .background(
                            RoundedRectangle(cornerRadius: 13)
                                .fill(T3Theme.cardElevated)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 13)
                                        .stroke(T3Theme.border, lineWidth: 1)
                                )
                        )
                }
                .buttonStyle(.plain)
            }
        } else {
            Button {
                toggleExpanded(id)
            } label: {
                WatchMarkdownView(rawText, isExpanded: expanded, textColor: T3Theme.foreground)
                    .padding(.horizontal, 2)
            }
            .buttonStyle(.plain)
        }
    }

    private func toggleExpanded(_ id: String) {
        if expandedMessageIds.contains(id) {
            expandedMessageIds.remove(id)
        } else {
            expandedMessageIds.insert(id)
        }
    }

    private func scrollToInitialTarget(proxy: ScrollViewProxy) {
        if detail?.pendingRequest != nil {
            proxy.scrollTo("pending-card", anchor: .top)
        } else if let msgs = detail?.latestMessages, msgs.count > 1 {
            proxy.scrollTo("latest-msg", anchor: .top)
        }
    }

    // MARK: - Live Work Card (Elapsed time + Thinking + Current tool call)

    private func liveWorkCard(_ thread: WatchThread) -> some View {
        let start = thread.workingStartedDate ?? thread.updatedDate
        let work = detail?.activeWork

        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                ProgressView()
                    .controlSize(.mini)
                    .tint(T3Theme.working)
                    .frame(width: 14, height: 14)
                    .fixedSize()
                Text("Working")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(T3Theme.working)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                Spacer(minLength: 4)
                TimelineView(.periodic(from: .now, by: 1)) { ctx in
                    Text(T3DateParser.elapsedShort(from: start, to: ctx.date))
                        .font(.caption2.weight(.semibold).monospacedDigit())
                        .foregroundStyle(T3Theme.secondary)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                }
            }

            if let thinking = work?.thinkingText, !thinking.isEmpty {
                HStack(alignment: .top, spacing: 4) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 10))
                        .foregroundStyle(T3Theme.secondary)
                        .padding(.top, 1)
                    Text(thinking)
                        .font(.caption2)
                        .italic()
                        .foregroundStyle(T3Theme.secondary)
                        .lineLimit(2)
                }
            }

            if let tool = work?.currentTool {
                HStack(spacing: 5) {
                    Image(systemName: tool.icon)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(tool.isRunning ? T3Theme.working : T3Theme.secondary)
                    Text(tool.label)
                        .font(tool.isMonospace ? .system(size: 10, design: .monospaced) : .caption2.weight(.medium))
                        .foregroundStyle(T3Theme.foreground.opacity(0.9))
                        .lineLimit(2)
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 4)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(T3Theme.screen, in: RoundedRectangle(cornerRadius: 8))
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(T3Theme.borderSubtle, lineWidth: 1)
                )
            }
        }
        .padding(8)
        .background(
            RoundedRectangle(cornerRadius: 13)
                .fill(T3Theme.card)
                .overlay(
                    RoundedRectangle(cornerRadius: 13)
                        .stroke(T3Theme.border, lineWidth: 1)
                )
        )
    }

    // MARK: - Inline Pending Approval / Question Card (T3 iOS PendingApprovalCard style)

    @ViewBuilder
    private func inlineRequestCard(thread: WatchThread, req: ResolvedPendingRequest) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 4) {
                Image(systemName: req.isApproval ? "exclamationmark.shield.fill" : "questionmark.bubble.fill")
                    .font(.caption2)
                    .foregroundStyle(req.isApproval ? T3Theme.approval : T3Theme.input)
                Text(req.isApproval ? "APPROVAL NEEDED" : "INPUT NEEDED")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(T3Theme.secondary)
            }

            switch req.kind {
            case .approval(let prompt, _, let options):
                Text(prompt)
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundStyle(T3Theme.foreground)
                    .lineLimit(4)
                    .padding(6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(T3Theme.screen, in: RoundedRectangle(cornerRadius: 8))

                HStack(spacing: 6) {
                    let allow = options.first(where: { $0.decision == "accept" })
                    let deny = options.first(where: { $0.decision == "decline" || $0.decision == "cancel" })
                    Button(allow?.label ?? "Allow") {
                        runAction {
                            try await store.respondApproval(thread, requestId: req.requestId, decision: allow?.decision ?? "accept")
                            await reloadDetail()
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(T3Theme.primary)
                    .disabled(isBusy)

                    Button(deny?.label ?? "Decline") {
                        runAction {
                            try await store.respondApproval(thread, requestId: req.requestId, decision: deny?.decision ?? "decline")
                            await reloadDetail()
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(T3Theme.danger)
                    .disabled(isBusy)
                }

            case .userInput(let questions):
                if let q = questions.first {
                    Text(q.question)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(T3Theme.foreground)
                    ForEach(q.options, id: \.label) { opt in
                        Button(opt.label) {
                            let val = opt.value ?? opt.label
                            runAction {
                                try await store.respondUserInput(thread, requestId: req.requestId, answers: [q.id: val])
                                await reloadDetail()
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(T3Theme.primary)
                        .disabled(isBusy)
                    }
                }
            }
        }
        .padding(8)
        .background(
            RoundedRectangle(cornerRadius: 14)
                .fill(T3Theme.card)
                .overlay(
                    RoundedRectangle(cornerRadius: 14)
                        .stroke(T3Theme.border, lineWidth: 1)
                )
        )
    }

    // MARK: - Bottom T3 Composer (Reply box + Dictate + Send/Stop + Model picker)

    private func composerSection(_ thread: WatchThread) -> some View {
        let trimmed = replyText.trimmingCharacters(in: .whitespacesAndNewlines)
        let activeSelection = selectedModel ?? thread.shell.modelSelection
        let activeModelName = activeSelection?.shortDisplayName ?? "Model"

        return VStack(alignment: .leading, spacing: 6) {
            TextField("Reply…", text: $replyText)
                .onSubmit {
                    sendDraft(thread)
                }

            HStack(spacing: 6) {
                TextFieldLink(prompt: Text("Dictate reply")) {
                    Image(systemName: "mic.fill")
                        .font(.footnote.weight(.semibold))
                        .frame(maxWidth: .infinity)
                } onSubmit: { dictated in
                    let clean = dictated.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !clean.isEmpty else { return }
                    replyText = clean
                    sendDraft(thread)
                }
                .buttonStyle(.bordered)
                .tint(T3Theme.secondary)
                .disabled(isBusy)

                if thread.shell.isRunning && trimmed.isEmpty {
                    Button(role: .destructive) {
                        runAction {
                            try await store.stop(thread)
                            await reloadDetail()
                        }
                    } label: {
                        Label("Stop", systemImage: "stop.fill")
                            .labelStyle(.iconOnly)
                            .font(.footnote.weight(.bold))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(T3Theme.danger)
                    .disabled(isBusy)
                } else {
                    Button {
                        sendDraft(thread)
                    } label: {
                        Label("Send", systemImage: "arrow.up")
                            .labelStyle(.iconOnly)
                            .font(.footnote.weight(.bold))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(T3Theme.primary)
                    .disabled(isBusy || trimmed.isEmpty)
                }
            }

            // Model picker chip with provider icon (mirrors T3 iOS ComposerModelControl)
            Button {
                showModelPicker = true
            } label: {
                HStack(spacing: 6) {
                    ProviderModelIcon(
                        provider: activeSelection?.resolvedInstanceId ?? thread.shell.providerInstanceId,
                        modelSlug: activeSelection?.model,
                        size: 16
                    )
                    Text(activeModelName)
                        .font(.caption2.weight(.semibold))
                        .lineLimit(1)
                    Spacer()
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(T3Theme.secondary)
                }
                .foregroundStyle(T3Theme.foreground.opacity(0.92))
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(T3Theme.cardElevated, in: Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(7)
        .background(
            RoundedRectangle(cornerRadius: 15)
                .fill(T3Theme.card)
                .overlay(
                    RoundedRectangle(cornerRadius: 15)
                        .stroke(T3Theme.border, lineWidth: 1)
                )
        )
    }

    // MARK: - Helpers

    private func sendDraft(_ thread: WatchThread) {
        let message = replyText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !message.isEmpty else { return }
        let modelToUse = selectedModel
        replyText = ""
        runAction {
            try await store.sendMessage(thread, text: message, modelSelection: modelToUse)
            await reloadDetail()
        }
    }

    private func reloadDetail() async {
        guard let thread else { return }
        if let cached = store.cachedDetail(for: thread.id) {
            detail = cached
        }
        isLoading = true
        loadError = nil
        defer { isLoading = false }
        do {
            detail = try await store.loadThreadDetail(for: thread)
        } catch {
            if detail == nil {
                loadError = error.localizedDescription
            }
        }
    }

    private func runAction(_ work: @escaping () async throws -> Void) {
        isBusy = true
        errorMessage = nil
        Task {
            defer { isBusy = false }
            do {
                try await work()
                WKInterfaceDevice.current().play(.success)
            } catch {
                errorMessage = error.localizedDescription
                WKInterfaceDevice.current().play(.failure)
            }
        }
    }
}

// MARK: - Native Model Picker Sheet

private struct ModelPickerSheet: View {
    @Bindable var store: EnvironmentStore
    let environmentId: String
    let currentSelection: ModelSelectionRecord?
    let onSelect: (ModelSelectionRecord) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var isLoading = false

    var body: some View {
        let models = store.models(for: environmentId)

        NavigationStack {
            List {
                if models.isEmpty && isLoading {
                    ProgressView()
                        .frame(maxWidth: .infinity)
                } else if models.isEmpty {
                    Text("No models found")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(models) { item in
                        let isSelected = currentSelection?.model == item.slug
                        Button {
                            onSelect(item.selection)
                            WKInterfaceDevice.current().play(.click)
                            dismiss()
                        } label: {
                            HStack(spacing: 8) {
                                ProviderModelIcon(
                                    provider: item.driver,
                                    modelSlug: item.slug,
                                    size: 20
                                )
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.shortName)
                                        .font(.footnote.weight(.semibold))
                                        .lineLimit(1)
                                    Text(item.providerName)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                if isSelected {
                                    Image(systemName: "checkmark")
                                        .font(.caption.weight(.bold))
                                        .foregroundStyle(T3Theme.primary)
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("Model")
            .task {
                isLoading = true
                await store.loadModels(for: environmentId)
                isLoading = false
            }
        }
    }
}

// MARK: - Native Thread Actions Sheet

private struct ThreadActionsSheet: View {
    let thread: WatchThread
    let isBusy: Bool
    let onSettle: () -> Void
    let onReopen: () -> Void
    let onSnooze: () -> Void
    let onWake: () -> Void
    let onStop: () -> Void
    let onRefresh: () -> Void

    var body: some View {
        NavigationStack {
            List {
                if thread.shell.isSettled {
                    Button(action: onReopen) {
                        Label("Reopen", systemImage: "arrow.uturn.backward")
                    }
                    .disabled(isBusy)
                } else {
                    Button(action: onSettle) {
                        Label("Settle", systemImage: "checkmark.circle")
                            .foregroundStyle(T3Theme.done)
                    }
                    .disabled(isBusy)
                }

                if thread.shell.isSnoozedNow {
                    Button(action: onWake) {
                        Label("Wake", systemImage: "bell")
                            .foregroundStyle(T3Theme.input)
                    }
                    .disabled(isBusy)
                } else {
                    Button(action: onSnooze) {
                        Label("Snooze", systemImage: "clock")
                            .foregroundStyle(T3Theme.input)
                    }
                    .disabled(isBusy)
                }

                if thread.shell.isRunning {
                    Button(role: .destructive, action: onStop) {
                        Label("Stop run", systemImage: "stop.circle")
                    }
                    .disabled(isBusy)
                }

                Button(action: onRefresh) {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
            }
            .navigationTitle("Actions")
        }
    }
}

private extension ResolvedPendingRequest {
    var isApproval: Bool {
        if case .approval = kind { return true }
        return false
    }
}
