import SwiftUI
import WatchKit

/// Full-screen vertical paging deck for clearing pending approvals and user questions.
struct PendingDeckView: View {
    @Bindable var store: EnvironmentStore
    let initialThreadId: String?

    @Environment(\.dismiss) private var dismiss
    @State private var selectedId: String = ""

    private var pendingThreads: [WatchThread] {
        store.needsYouThreads
    }

    var body: some View {
        Group {
            if pendingThreads.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.largeTitle)
                        .foregroundStyle(.green)
                    Text("All clear")
                        .font(.headline)
                    Button("Done") { dismiss() }
                        .buttonStyle(.borderedProminent)
                        .tint(.green)
                }
            } else {
                TabView(selection: $selectedId) {
                    ForEach(Array(pendingThreads.enumerated()), id: \.element.id) { index, thread in
                        PendingCardView(
                            store: store,
                            thread: thread,
                            positionText: "\(index + 1) / \(pendingThreads.count)",
                            onResolved: {
                                if pendingThreads.count <= 1 {
                                    dismiss()
                                }
                            }
                        )
                        .tag(thread.id)
                    }
                }
                .tabViewStyle(.verticalPage)
            }
        }
        .onAppear {
            selectedId = initialThreadId ?? pendingThreads.first?.id ?? ""
        }
        .onChange(of: pendingThreads.map(\.id)) { _, ids in
            if ids.isEmpty {
                dismiss()
            } else if !ids.contains(selectedId), let first = ids.first {
                selectedId = first
            }
        }
    }
}

private struct PendingCardView: View {
    @Bindable var store: EnvironmentStore
    let thread: WatchThread
    let positionText: String
    let onResolved: () -> Void

    @State private var detail: LoadedThreadDetail?
    @State private var isLoading = false
    @State private var isSubmitting = false
    @State private var customAnswer = ""
    @State private var selectedMulti: Set<String> = []
    @State private var errorMessage: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 4) {
                    HStack(spacing: 3) {
                        Image(systemName: thread.statusIcon)
                        Text(thread.statusText)
                    }
                    .font(.caption2.weight(.bold))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(T3Theme.statusColor(for: thread.statusVisual).opacity(0.18), in: Capsule())
                    .foregroundStyle(T3Theme.statusColor(for: thread.statusVisual))

                    Spacer()

                    Text(positionText)
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(T3Theme.secondary)
                }

                Text(thread.title)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(T3Theme.foreground)
                    .lineLimit(1)

                Text(thread.projectTitle == thread.environmentLabel ? thread.projectTitle : "\(thread.projectTitle) · \(thread.environmentLabel)")
                    .font(.caption2)
                    .foregroundStyle(T3Theme.secondary)
                    .lineLimit(1)

                if isLoading && detail == nil {
                    ProgressView()
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                } else if let req = detail?.pendingRequest {
                    requestBody(req)
                } else if let fallback = thread.shell.pendingRuntimeRequest {
                    approvalControls(
                        requestId: fallback.id,
                        prompt: thread.shell.latestVisibleMessage?.text ?? "Waiting for approval",
                        options: [
                            ApprovalOptionRecord(decision: "accept", label: "Allow", warning: nil),
                            ApprovalOptionRecord(decision: "decline", label: "Decline", warning: nil),
                        ]
                    )
                }

                if let errorMessage {
                    Text(errorMessage)
                        .font(.caption2)
                        .foregroundStyle(T3Theme.danger)
                }
            }
            .padding(8)
            .background(
                RoundedRectangle(cornerRadius: 16)
                    .fill(T3Theme.card)
                    .overlay(
                        RoundedRectangle(cornerRadius: 16)
                            .stroke(T3Theme.border, lineWidth: 1)
                    )
            )
        }
        .task(id: thread.id) {
            if let cached = store.cachedDetail(for: thread.id) {
                detail = cached
            }
            isLoading = true
            defer { isLoading = false }
            detail = try? await store.loadThreadDetail(for: thread)
        }
    }

    @ViewBuilder
    private func requestBody(_ req: ResolvedPendingRequest) -> some View {
        switch req.kind {
        case .approval(let prompt, _, let options):
            approvalControls(requestId: req.requestId, prompt: prompt, options: options)

        case .userInput(let questions):
            if let first = questions.first {
                questionControls(requestId: req.requestId, question: first)
            }
        }
    }

    private func approvalControls(
        requestId: String,
        prompt: String,
        options: [ApprovalOptionRecord]
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(prompt)
                .font(.system(.caption2, design: .monospaced))
                .foregroundStyle(T3Theme.foreground)
                .lineLimit(2)
                .padding(6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(T3Theme.screen, in: RoundedRectangle(cornerRadius: 8))

            if isSubmitting {
                ProgressView()
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
            } else {
                let primaryAllow = options.first(where: { $0.decision == "accept" })
                let primaryDeny = options.first(where: { $0.decision == "decline" || $0.decision == "cancel" })

                HStack(spacing: 6) {
                    Button {
                        submitApproval(requestId: requestId, decision: primaryAllow?.decision ?? "accept")
                    } label: {
                        Text(primaryAllow?.label ?? "Allow")
                            .font(.footnote.weight(.bold))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(T3Theme.primary)

                    Button {
                        submitApproval(requestId: requestId, decision: primaryDeny?.decision ?? "decline")
                    } label: {
                        Text(primaryDeny?.label ?? "Decline")
                            .font(.footnote.weight(.bold))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(T3Theme.danger)
                }

                let extras = options.filter {
                    $0.decision != (primaryAllow?.decision ?? "accept") &&
                    $0.decision != (primaryDeny?.decision ?? "decline")
                }
                ForEach(extras, id: \.decision) { extra in
                    Button {
                        submitApproval(requestId: requestId, decision: extra.decision)
                    } label: {
                        Text(extra.label)
                            .font(.caption.weight(.semibold))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                }
            }
        }
    }

    private func questionControls(requestId: String, question: UserInputQuestionRecord) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(question.question)
                .font(.footnote.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)

            if isSubmitting {
                ProgressView()
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
            } else {
                let isMulti = question.multiSelect == true
                ForEach(question.options, id: \.label) { opt in
                    let value = opt.value ?? opt.label
                    let chosen = selectedMulti.contains(value)
                    Button {
                        if isMulti {
                            if chosen { selectedMulti.remove(value) } else { selectedMulti.insert(value) }
                        } else {
                            submitAnswers(requestId: requestId, answers: [question.id: value])
                        }
                    } label: {
                        HStack {
                            Text(opt.label)
                                .font(.caption.weight(.semibold))
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                            Spacer()
                            if isMulti && chosen {
                                Image(systemName: "checkmark")
                                    .font(.caption2.weight(.bold))
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(chosen ? .cyan : Color.white.opacity(0.18))
                }

                if isMulti && !selectedMulti.isEmpty {
                    Button("Send") {
                        submitAnswers(requestId: requestId, answers: [question.id: Array(selectedMulti)])
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.cyan)
                }

                if question.allowCustomAnswer == true || question.options.isEmpty {
                    TextField("Reply", text: $customAnswer)
                        .onSubmit {
                            let trimmed = customAnswer.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !trimmed.isEmpty else { return }
                            submitAnswers(requestId: requestId, answers: [question.id: trimmed])
                        }
                }
            }
        }
    }

    private func submitApproval(requestId: String, decision: String) {
        isSubmitting = true
        errorMessage = nil
        Task {
            defer { isSubmitting = false }
            do {
                try await store.respondApproval(thread, requestId: requestId, decision: decision)
                WKInterfaceDevice.current().play(.success)
                onResolved()
            } catch {
                errorMessage = error.localizedDescription
                WKInterfaceDevice.current().play(.failure)
            }
        }
    }

    private func submitAnswers(requestId: String, answers: [String: Any]) {
        isSubmitting = true
        errorMessage = nil
        Task {
            defer { isSubmitting = false }
            do {
                try await store.respondUserInput(thread, requestId: requestId, answers: answers)
                WKInterfaceDevice.current().play(.success)
                onResolved()
            } catch {
                errorMessage = error.localizedDescription
                WKInterfaceDevice.current().play(.failure)
            }
        }
    }
}
