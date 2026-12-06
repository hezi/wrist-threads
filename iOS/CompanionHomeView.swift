import SwiftUI

struct CompanionHomeView: View {
    @Bindable var store: EnvironmentStore
    @State private var showPairSheet = false

    var body: some View {
        NavigationStack {
            Group {
                if store.environments.isEmpty {
                    ContentUnavailableView {
                        Label("No environments", systemImage: "applewatch.radiowaves.left.and.right")
                    } description: {
                        Text("Scan a pairing QR code or paste a tunnel link to connect your Watch.")
                    } actions: {
                        Button("Add Environment") {
                            showPairSheet = true
                        }
                        .buttonStyle(.borderedProminent)
                    }
                } else {
                    environmentsList
                }
            }
            .navigationTitle("WristThreads")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        store.syncToWatch()
                    } label: {
                        Image(systemName: "applewatch")
                    }
                    .accessibilityLabel("Sync to Watch")
                    .disabled(store.environments.isEmpty)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showPairSheet = true
                    } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel("Add Environment")
                }
            }
            .sheet(isPresented: $showPairSheet) {
                PairEnvironmentSheet(store: store)
            }
        }
    }

    private var environmentsList: some View {
        List {
            Section {
                ForEach(store.environments) { env in
                    EnvironmentRowView(
                        env: env,
                        health: store.healthByEnv[env.id] ?? .idle,
                        counts: store.counts(for: env.id)
                    )
                }
                .onDelete { offsets in
                    for index in offsets {
                        store.removeEnvironment(id: store.environments[index].id)
                    }
                }
            } header: {
                Text("Environments")
            }

            Section {
                HStack {
                    Label("Apple Watch", systemImage: "applewatch")
                    Spacer()
                    HStack(spacing: 5) {
                        Circle()
                            .fill(watchDotColor)
                            .frame(width: 7, height: 7)
                        Text(watchStatusText)
                            .font(.footnote.weight(.medium))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.secondary.opacity(0.12), in: Capsule())
                }

                Button {
                    store.syncToWatch()
                } label: {
                    Label("Sync to Watch", systemImage: "arrow.triangle.2.circlepath")
                }
            } header: {
                Text("Watch")
            }
        }
        .refreshable {
            await store.refreshAllHTTP()
        }
    }

    private var watchDotColor: Color {
        if !store.watchStatus.isActivated { return T3Theme.approval }
        if !store.watchStatus.isPaired { return .secondary }
        if store.watchStatus.isReachable { return T3Theme.done }
        return T3Theme.primary
    }

    private var watchStatusText: String {
        if let detail = store.watchStatus.detail, !detail.isEmpty { return detail }
        if !store.watchStatus.isActivated { return "Connecting…" }
        if !store.watchStatus.isPaired { return "Not paired" }
        if !store.watchStatus.isWatchAppInstalled { return "Watch app not installed" }
        if store.watchStatus.isReachable { return "Connected" }
        return "Paired"
    }
}

private struct EnvironmentRowView: View {
    let env: PairedEnvironment
    let health: ConnectionHealth
    let counts: EnvironmentThreadCounts

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: "desktopcomputer")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                Text(env.label)
                    .font(.headline)
                Spacer()
                if case .connecting = health {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    Circle()
                        .fill(healthColor)
                        .frame(width: 8, height: 8)
                }
            }

            Text(env.hostDisplay)
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)
                .lineLimit(1)

            if case .error(let message) = health {
                Label(message, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(T3Theme.danger)
            } else {
                HStack(spacing: 8) {
                    if counts.needsYou > 0 {
                        StatusBadgePill(
                            icon: "exclamationmark.shield.fill",
                            text: "\(counts.needsYou) needs you",
                            tint: T3Theme.approval
                        )
                    }
                    if counts.running > 0 {
                        StatusBadgePill(
                            icon: "circle.dashed",
                            text: "\(counts.running) working",
                            tint: T3Theme.working
                        )
                    }
                    if counts.ready > 0 {
                        StatusBadgePill(
                            icon: "checkmark.circle.fill",
                            text: "\(counts.ready) done",
                            tint: T3Theme.done
                        )
                    }
                }
            }
        }
        .padding(.vertical, 4)
    }

    private var healthColor: Color {
        switch health {
        case .live: return T3Theme.done
        case .connecting: return T3Theme.approval
        case .error: return T3Theme.danger
        case .idle: return .secondary
        }
    }
}

private struct StatusBadgePill: View {
    let icon: String
    let text: String
    let tint: Color

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: icon)
                .font(.system(size: 10, weight: .semibold))
            Text(text)
                .font(.caption2.weight(.semibold))
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(tint.opacity(0.14), in: Capsule())
    }
}
