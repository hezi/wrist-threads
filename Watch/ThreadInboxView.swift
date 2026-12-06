import SwiftUI
import WatchKit

struct ThreadInboxView: View {
    @Bindable var store: EnvironmentStore
    @State private var deckStartThreadId: String?
    @State private var snoozeTarget: WatchThread?
    @State private var contextTarget: WatchThread?
    @State private var actionError: String?
    @State private var path = NavigationPath()
    @State private var readyLimit = 20

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if store.environments.isEmpty {
                    emptyPairedState
                } else {
                    inboxList
                }
            }
            .navigationTitle("Threads")
            .navigationDestination(for: String.self) { threadId in
                ThreadDetailView(store: store, threadId: threadId)
            }
            .onAppear {
                guard DemoData.isEnabled else { return }
                switch ProcessInfo.processInfo.environment["WRISTTHREADS_SCREEN"] {
                case "deck":
                    deckStartThreadId = store.needsYouThreads.first?.id
                case "detail":
                    if let first = store.readyThreads.first {
                        path = NavigationPath([first.id])
                    }
                case "running", "models", "composer":
                    if let first = store.runningThreads.first {
                        path = NavigationPath([first.id])
                    }
                case "context":
                    contextTarget = store.runningThreads.first ?? store.readyThreads.first
                default:
                    break
                }
            }
            .sheet(isPresented: Binding(
                get: { deckStartThreadId != nil },
                set: { if !$0 { deckStartThreadId = nil } }
            )) {
                PendingDeckView(
                    store: store,
                    initialThreadId: deckStartThreadId
                )
            }
            .sheet(item: $snoozeTarget) { thread in
                SnoozeSheet(thread: thread) { until in
                    perform {
                        try await store.snooze(thread, until: until)
                        WKInterfaceDevice.current().play(.success)
                    }
                }
            }
            .sheet(item: $contextTarget) { thread in
                ThreadRowContextSheet(
                    thread: thread,
                    onRespond: thread.bucket == .needsYou ? {
                        contextTarget = nil
                        deckStartThreadId = thread.id
                    } : nil,
                    onOpenThread: {
                        contextTarget = nil
                        path.append(thread.id)
                    },
                    onSettle: {
                        contextTarget = nil
                        perform {
                            try await store.settle(thread)
                            WKInterfaceDevice.current().play(.success)
                        }
                    },
                    onReopen: {
                        contextTarget = nil
                        perform {
                            try await store.unsettle(thread)
                            WKInterfaceDevice.current().play(.success)
                        }
                    },
                    onSnooze: {
                        contextTarget = nil
                        snoozeTarget = thread
                    },
                    onWake: {
                        contextTarget = nil
                        perform {
                            try await store.unsnooze(thread)
                            WKInterfaceDevice.current().play(.success)
                        }
                    },
                    onStop: {
                        contextTarget = nil
                        perform {
                            try await store.stop(thread)
                            WKInterfaceDevice.current().play(.success)
                        }
                    }
                )
            }
            .alert("Error", isPresented: Binding(
                get: { actionError != nil },
                set: { if !$0 { actionError = nil } }
            )) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(actionError ?? "")
            }
        }
    }

    private var emptyPairedState: some View {
        ScrollView {
            VStack(spacing: 10) {
                Image(systemName: "applewatch.radiowaves.left.and.right")
                    .font(.title3)
                    .foregroundStyle(T3Theme.primary)
                Text("Pair in WristThreads on iPhone.")
                    .font(.footnote)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let feedback = store.watchSyncFeedback, !feedback.isEmpty {
                    Text(feedback)
                        .font(.caption2)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(T3Theme.approval)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Button {
                    store.requestSyncFromPhone(force: true)
                } label: {
                    Label("Sync from iPhone", systemImage: "arrow.triangle.2.circlepath")
                }
                .buttonStyle(.borderedProminent)
                .tint(T3Theme.primary)
            }
            .padding(.horizontal, 6)
        }
    }

    private var inboxList: some View {
        let needsYou = store.needsYouThreads
        let running = store.runningThreads
        let ready = store.readyThreads
        let snoozed = store.snoozedThreads
        let settled = store.settledThreads
        let visibleReady = ready.prefix(readyLimit)

        return List {
            if store.environments.count > 1 {
                machineFilterBar
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 2, trailing: 0))
            }

            if !needsYou.isEmpty {
                Section {
                    ForEach(needsYou) { thread in
                        Button {
                            deckStartThreadId = thread.id
                        } label: {
                            SidebarThreadRow(thread: thread)
                        }
                        .listRowBackground(
                            RoundedRectangle(cornerRadius: 12)
                                .fill(T3Theme.card)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12)
                                        .stroke(T3Theme.statusColor(for: thread.statusVisual).opacity(0.35), lineWidth: 1)
                                )
                        )
                        .simultaneousGesture(
                            LongPressGesture(minimumDuration: 0.45).onEnded { _ in
                                WKInterfaceDevice.current().play(.click)
                                contextTarget = thread
                            }
                        )
                    }
                } header: {
                    SectionBadgeHeader(title: "Needs you", count: needsYou.count, tint: T3Theme.approval)
                }
            }

            if !running.isEmpty {
                Section {
                    ForEach(running) { thread in
                        NavigationLink(value: thread.id) {
                            SidebarThreadRow(thread: thread)
                        }
                        .listRowBackground(
                            RoundedRectangle(cornerRadius: 12)
                                .fill(T3Theme.card)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12)
                                        .stroke(T3Theme.border, lineWidth: 1)
                                )
                        )
                        .simultaneousGesture(
                            LongPressGesture(minimumDuration: 0.45).onEnded { _ in
                                WKInterfaceDevice.current().play(.click)
                                contextTarget = thread
                            }
                        )
                    }
                } header: {
                    SectionBadgeHeader(title: "Working", count: running.count, tint: T3Theme.working)
                }
            }

            if !ready.isEmpty {
                Section {
                    ForEach(visibleReady) { thread in
                        NavigationLink(value: thread.id) {
                            SidebarThreadRow(thread: thread)
                        }
                        .listRowBackground(
                            RoundedRectangle(cornerRadius: 12)
                                .fill(T3Theme.card)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12)
                                        .stroke(T3Theme.borderSubtle, lineWidth: 1)
                                )
                        )
                        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                            Button {
                                perform {
                                    try await store.settle(thread)
                                    WKInterfaceDevice.current().play(.success)
                                }
                            } label: {
                                Label("Settle", systemImage: "checkmark")
                            }
                            .tint(T3Theme.done)

                            Button {
                                snoozeTarget = thread
                            } label: {
                                Label("Snooze", systemImage: "clock")
                            }
                            .tint(T3Theme.input)
                        }
                        .simultaneousGesture(
                            LongPressGesture(minimumDuration: 0.45).onEnded { _ in
                                WKInterfaceDevice.current().play(.click)
                                contextTarget = thread
                            }
                        )
                    }
                    if ready.count > readyLimit {
                        Button {
                            readyLimit += 25
                        } label: {
                            Label("Show more (\(ready.count - readyLimit))", systemImage: "ellipsis")
                                .font(.footnote.weight(.medium))
                                .foregroundStyle(T3Theme.secondary)
                        }
                    }
                } header: {
                    SectionBadgeHeader(title: "Active", count: ready.count, tint: T3Theme.secondary)
                }
            }

            if needsYou.isEmpty && running.isEmpty && ready.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(T3Theme.done)
                    Text("All caught up")
                        .font(.subheadline.weight(.semibold))
                }
                .listRowBackground(Color.clear)
            }

            if !snoozed.isEmpty || !settled.isEmpty {
                Section {
                    if !snoozed.isEmpty {
                        NavigationLink {
                            BucketListView(
                                title: "Snoozed",
                                store: store,
                                bucket: .snoozed,
                                onLongPress: { contextTarget = $0 },
                                onPerform: perform
                            )
                        } label: {
                            HStack {
                                Label("Snoozed", systemImage: "clock.fill")
                                    .foregroundStyle(T3Theme.input)
                                Spacer()
                                CountPill(count: snoozed.count, tint: T3Theme.input)
                            }
                        }
                    }
                    if !settled.isEmpty {
                        NavigationLink {
                            BucketListView(
                                title: "Settled",
                                store: store,
                                bucket: .settled,
                                onLongPress: { contextTarget = $0 },
                                onPerform: perform
                            )
                        } label: {
                            HStack {
                                Label("Settled", systemImage: "checkmark.circle")
                                    .foregroundStyle(T3Theme.secondary)
                                Spacer()
                                CountPill(count: settled.count, tint: T3Theme.secondary)
                            }
                        }
                    }
                }
            }
        }
        .refreshable {
            await store.connectAll(force: true)
        }
    }

    private var machineFilterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                FilterChip(
                    title: "All",
                    icon: "square.grid.2x2",
                    selected: store.selectedEnvironmentId == nil
                ) {
                    store.selectedEnvironmentId = nil
                }
                ForEach(store.environments) { env in
                    FilterChip(
                        title: env.shortLabel,
                        icon: "desktopcomputer",
                        selected: store.selectedEnvironmentId == env.id
                    ) {
                        store.selectedEnvironmentId = env.id
                    }
                }
            }
            .padding(.vertical, 2)
        }
    }

    private func perform(_ work: @escaping () async throws -> Void) {
        Task {
            do {
                try await work()
            } catch {
                actionError = error.localizedDescription
                WKInterfaceDevice.current().play(.failure)
            }
        }
    }
}

private struct SectionBadgeHeader: View {
    let title: String
    let count: Int
    let tint: Color

    var body: some View {
        HStack(spacing: 6) {
            Text(title)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(T3Theme.secondary)
            CountPill(count: count, tint: tint)
        }
    }
}

private struct CountPill: View {
    let count: Int
    let tint: Color

    var body: some View {
        Text("\(count)")
            .font(.system(size: 10, weight: .bold).monospacedDigit())
            .foregroundStyle(tint)
            .padding(.horizontal, 6)
            .padding(.vertical, 1.5)
            .background(tint.opacity(0.16), in: Capsule())
    }
}

private struct FilterChip: View {
    let title: String
    let icon: String
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 9, weight: .semibold))
                Text(title)
                    .font(.caption2.weight(.semibold))
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(selected ? T3Theme.prominent : T3Theme.cardElevated, in: Capsule())
            .foregroundStyle(selected ? T3Theme.prominentForeground : T3Theme.secondary)
        }
        .buttonStyle(.plain)
    }
}

/// T3 iOS sidebar-inspired row: project monogram/emoji badge, crisp title, status icon + live working duration, and relative time.
private struct SidebarThreadRow: View {
    let thread: WatchThread

    var body: some View {
        let color = T3Theme.statusColor(for: thread.statusVisual)

        HStack(alignment: .center, spacing: 8) {
            ProjectBadgeView(
                title: thread.projectTitle,
                icon: thread.projectIcon,
                size: 20
            )

            VStack(alignment: .leading, spacing: 3) {
                Text(thread.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(T3Theme.foreground)
                    .lineLimit(1)

                HStack(spacing: 4) {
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
                    .foregroundStyle(color)
                    .lineLimit(1)

                    Spacer(minLength: 4)

                    if thread.statusVisual != .working {
                        Text(T3DateParser.relativeShort(thread.updatedDate))
                            .foregroundStyle(T3Theme.tertiary)
                            .monospacedDigit()
                    }
                }
                .font(.caption2.weight(.medium))
            }
        }
        .padding(.vertical, 2)
    }
}

private struct BucketListView: View {
    let title: String
    @Bindable var store: EnvironmentStore
    let bucket: ThreadInboxBucket
    let onLongPress: (WatchThread) -> Void
    let onPerform: (@escaping () async throws -> Void) -> Void
    @State private var limit = 25

    private var threads: [WatchThread] {
        switch bucket {
        case .snoozed: return store.snoozedThreads
        case .settled: return store.settledThreads
        default: return []
        }
    }

    var body: some View {
        let all = threads
        List {
            ForEach(all.prefix(limit)) { thread in
                NavigationLink(value: thread.id) {
                    SidebarThreadRow(thread: thread)
                }
                .listRowBackground(
                    RoundedRectangle(cornerRadius: 12)
                        .fill(T3Theme.card)
                )
                .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                    if bucket == .snoozed {
                        Button("Wake") {
                            onPerform {
                                try await store.unsnooze(thread)
                                WKInterfaceDevice.current().play(.success)
                            }
                        }
                        .tint(T3Theme.input)
                    } else if bucket == .settled {
                        Button("Reopen") {
                            onPerform {
                                try await store.unsettle(thread)
                                WKInterfaceDevice.current().play(.success)
                            }
                        }
                        .tint(T3Theme.primary)
                    }
                }
                .simultaneousGesture(
                    LongPressGesture(minimumDuration: 0.45).onEnded { _ in
                        WKInterfaceDevice.current().play(.click)
                        onLongPress(thread)
                    }
                )
            }
            if all.count > limit {
                Button("Show more (\(all.count - limit))") {
                    limit += 25
                }
                .font(.footnote.weight(.medium))
                .foregroundStyle(T3Theme.secondary)
            }
        }
        .navigationTitle(title)
    }
}

private struct ThreadRowContextSheet: View {
    let thread: WatchThread
    let onRespond: (() -> Void)?
    let onOpenThread: () -> Void
    let onSettle: () -> Void
    let onReopen: () -> Void
    let onSnooze: () -> Void
    let onWake: () -> Void
    let onStop: () -> Void

    var body: some View {
        NavigationStack {
            List {
                if let onRespond {
                    Button(action: onRespond) {
                        Label("Respond", systemImage: thread.statusIcon)
                            .foregroundStyle(T3Theme.statusColor(for: thread.statusVisual))
                    }
                }

                Button(action: onOpenThread) {
                    Label("Open thread", systemImage: "bubble.left.and.text.bubble.right")
                }

                if thread.shell.isSettled {
                    Button(action: onReopen) {
                        Label("Reopen", systemImage: "arrow.uturn.backward")
                    }
                } else {
                    Button(action: onSettle) {
                        Label("Settle", systemImage: "checkmark.circle")
                            .foregroundStyle(T3Theme.done)
                    }
                }

                if thread.shell.isSnoozedNow {
                    Button(action: onWake) {
                        Label("Wake", systemImage: "bell")
                            .foregroundStyle(T3Theme.input)
                    }
                } else {
                    Button(action: onSnooze) {
                        Label("Snooze", systemImage: "clock")
                            .foregroundStyle(T3Theme.input)
                    }
                }

                if thread.shell.isRunning {
                    Button(role: .destructive, action: onStop) {
                        Label("Stop run", systemImage: "stop.circle")
                    }
                }
            }
            .navigationTitle(thread.title)
        }
    }
}
