import SwiftUI

/// On launch, asks the OTA page which build it serves. If that is newer than the
/// installed build, offers to install it. Any failure is silent. Release builds only,
/// since Xcode runs carry build number 1.
struct UpdatePrompt: ViewModifier {
    private static var otaBase: String? {
        guard let raw = Bundle.main.object(forInfoDictionaryKey: "WristThreadsOTAHost") as? String else {
            return nil
        }
        let trimmed = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !trimmed.isEmpty, !trimmed.contains("$(") else { return nil }
        if trimmed.hasPrefix("https://") || trimmed.hasPrefix("http://") {
            return trimmed
        }
        return "https://\(trimmed)"
    }

    @Environment(\.openURL) private var openURL
    @State private var updateAvailable = false

    func body(content: Content) -> some View {
        content
            .task {
                #if !DEBUG
                updateAvailable = await Self.servedBuildIsNewer()
                #endif
            }
            .alert("Update available", isPresented: $updateAvailable) {
                Button("Later", role: .cancel) {}
                Button("Update") {
                    if let base = Self.otaBase,
                       let url = URL(string: "itms-services://?action=download-manifest&url=\(base)/manifest.plist") {
                        openURL(url)
                    }
                }
            } message: {
                Text("A newer build of WristThreads is ready to install.")
            }
    }

    private static func servedBuildIsNewer() async -> Bool {
        guard let otaBase else { return false }
        let cfg = URLSessionConfiguration.ephemeral
        cfg.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        cfg.timeoutIntervalForResource = 5
        guard let url = URL(string: "\(otaBase)/build.txt"),
              let (data, response) = try? await URLSession(configuration: cfg).data(from: url),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let served = UInt64(String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)),
              let installed = UInt64(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "")
        else { return false }
        return served > installed
    }
}

extension View {
    func updatePrompt() -> some View {
        modifier(UpdatePrompt())
    }
}
