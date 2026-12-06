import SwiftUI

@main
struct WristThreadsWatchApp: App {
    @State private var store = EnvironmentStore()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            ThreadInboxView(store: store)
                .task {
                    store.requestSyncFromPhone(force: false)
                    await store.connectAll(force: false)
                }
                .onChange(of: scenePhase) { _, phase in
                    switch phase {
                    case .active:
                        store.requestSyncFromPhone(force: false)
                        Task { await store.connectAll(force: false) }
                    case .background:
                        store.disconnectAll()
                    default:
                        break
                    }
                }
        }
    }
}
