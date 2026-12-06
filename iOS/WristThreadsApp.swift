import SwiftUI
import UIKit

final class WristThreadsAppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        // Activate WatchConnectivity at launch so background Watch sync requests always get answered.
        WatchSyncBridge.shared.activate()
        return true
    }
}

@main
struct WristThreadsApp: App {
    @UIApplicationDelegateAdaptor(WristThreadsAppDelegate.self) private var appDelegate
    @State private var store = EnvironmentStore()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            CompanionHomeView(store: store)
                .updatePrompt()
                .task {
                    await store.refreshAllHTTP()
                    if !store.environments.isEmpty {
                        store.syncToWatch()
                    }
                }
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active && !store.environments.isEmpty {
                        store.syncToWatch()
                    }
                }
        }
    }
}
