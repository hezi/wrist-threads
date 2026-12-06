import Foundation
import Security

/// Stores paired environments in iCloud Keychain (shared between iPhone and Apple Watch via
/// `keychain-access-groups` + `kSecAttrSynchronizable`), with automatic fallback/migration from local Keychain.
enum KeychainStore {
    private static let account = "paired-environments-v1"

    private static var appBundleId: String {
        if let id = Bundle.main.object(forInfoDictionaryKey: "WristThreadsAppBundleId") as? String,
           !id.isEmpty, !id.contains("$(") {
            return id
        }
        let bundleId = Bundle.main.bundleIdentifier ?? "com.example.wristthreads"
        if bundleId.hasSuffix(".watchkitapp") {
            return String(bundleId.dropLast(".watchkitapp".count))
        }
        return bundleId
    }

    private static var service: String {
        "\(appBundleId).environments"
    }

    private static var sharedAccessGroup: String? {
        guard let team = Bundle.main.object(forInfoDictionaryKey: "WristThreadsTeamId") as? String,
              !team.isEmpty, !team.contains("$(")
        else { return nil }
        return "\(team).\(appBundleId)"
    }

    static func loadEnvironments() -> [PairedEnvironment] {
        // 1. Try shared iCloud-synced Keychain first when a team access group is configured.
        if let group = sharedAccessGroup,
           let synced = read(accessGroup: group, synchronizable: true),
           !synced.isEmpty {
            return synced
        }
        // 2. Fallback to local (non-synchronizable) Keychain (e.g. simulator or free Apple ID).
        if let local = read(accessGroup: nil, synchronizable: false), !local.isEmpty {
            // Best-effort migrate into shared iCloud Keychain so Apple Watch receives it automatically.
            if let group = sharedAccessGroup {
                _ = write(local, accessGroup: group, synchronizable: true)
            }
            return local
        }
        return []
    }

    static func saveEnvironments(_ environments: [PairedEnvironment]) {
        // Save to shared iCloud Keychain when configured (syncs iPhone <-> Watch automatically).
        if let group = sharedAccessGroup {
            _ = write(environments, accessGroup: group, synchronizable: true)
        }
        // Also keep a local copy so simulator / iCloud-off devices always persist cleanly.
        _ = write(environments, accessGroup: nil, synchronizable: false)
    }

    private static func read(accessGroup: String?, synchronizable: Bool) -> [PairedEnvironment]? {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        if let accessGroup {
            query[kSecAttrAccessGroup as String] = accessGroup
        }
        if synchronizable {
            query[kSecAttrSynchronizable as String] = kCFBooleanTrue as Any
        }
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else {
            return nil
        }
        return try? JSONDecoder().decode([PairedEnvironment].self, from: data)
    }

    @discardableResult
    private static func write(_ environments: [PairedEnvironment], accessGroup: String?, synchronizable: Bool) -> Bool {
        guard let data = try? JSONEncoder().encode(environments) else { return false }
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        if let accessGroup {
            query[kSecAttrAccessGroup as String] = accessGroup
        }
        if synchronizable {
            query[kSecAttrSynchronizable as String] = kCFBooleanTrue as Any
        }

        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock,
        ]
        let updateStatus = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if updateStatus == errSecSuccess {
            return true
        }
        if updateStatus == errSecItemNotFound {
            var addQuery = query
            addQuery[kSecValueData as String] = data
            addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            return SecItemAdd(addQuery as CFDictionary, nil) == errSecSuccess
        }
        return false
    }
}
