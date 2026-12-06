import Foundation

struct ResolvedPairingTarget: Equatable, Sendable {
    let httpBaseURL: String
    let wsBaseURL: String
    let credential: String
    let suggestedLabel: String?
}

enum PairingParseError: LocalizedError, Equatable {
    case emptyInput
    case invalidURL
    case missingToken

    var errorDescription: String? {
        switch self {
        case .emptyInput:
            return "Enter a pairing link or tunnel URL."
        case .invalidURL:
            return "That pairing link is not valid."
        case .missingToken:
            return "Pairing link is missing its token."
        }
    }
}

/// Parses all T3 Code pairing formats (app links, hosted /pair links, direct URLs, and manual host + code).
enum PairingParser {
    static func parse(pairingInput: String) throws -> ResolvedPairingTarget {
        let trimmed = pairingInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw PairingParseError.emptyInput }

        // Unwrap t3code://pair?pairingUrl=... (or t3code-dev://, t3code-preview://)
        if let unwrapped = unwrapAppLink(trimmed) {
            return try parse(pairingInput: unwrapped)
        }

        let normalizedInput = hasScheme(trimmed) ? trimmed : "https://\(trimmed)"
        guard let url = URL(string: normalizedInput),
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let scheme = components.scheme?.lowercased(),
              ["http", "https", "ws", "wss"].contains(scheme),
              components.host != nil else {
            throw PairingParseError.invalidURL
        }

        // Hosted pairing link: https://app.t3.codes/pair?host=<tunnel>&label=<name>#token=<code>
        let queryItems = components.queryItems ?? []
        let queryHost = queryItems.first(where: { $0.name == "host" })?.value?.trimmingCharacters(in: .whitespacesAndNewlines)
        let queryLabel = queryItems.first(where: { $0.name == "label" })?.value?.trimmingCharacters(in: .whitespacesAndNewlines)
        let token = extractToken(from: components)

        if let queryHost, !queryHost.isEmpty {
            guard let token, !token.isEmpty else {
                throw PairingParseError.missingToken
            }
            let (httpBase, wsBase) = try normalizeBaseURLs(queryHost)
            return ResolvedPairingTarget(
                httpBaseURL: httpBase,
                wsBaseURL: wsBase,
                credential: token,
                suggestedLabel: queryLabel?.isEmpty == false ? queryLabel : nil
            )
        }

        guard let token, !token.isEmpty else {
            throw PairingParseError.missingToken
        }

        let (httpBase, wsBase) = try normalizeBaseURLs(normalizedInput)
        return ResolvedPairingTarget(
            httpBaseURL: httpBase,
            wsBaseURL: wsBase,
            credential: token,
            suggestedLabel: queryLabel?.isEmpty == false ? queryLabel : nil
        )
    }

    static func parseManual(host: String, pairingCode: String) throws -> ResolvedPairingTarget {
        let trimmedHost = host.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedCode = pairingCode.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedHost.isEmpty else { throw PairingParseError.emptyInput }
        guard !trimmedCode.isEmpty else { throw PairingParseError.missingToken }

        let (httpBase, wsBase) = try normalizeBaseURLs(trimmedHost)
        return ResolvedPairingTarget(
            httpBaseURL: httpBase,
            wsBaseURL: wsBase,
            credential: trimmedCode,
            suggestedLabel: nil
        )
    }

    private static func unwrapAppLink(_ raw: String) -> String? {
        guard let components = URLComponents(string: raw),
              let scheme = components.scheme?.lowercased(),
              scheme == "t3code" || scheme.hasPrefix("t3code-"),
              components.host?.lowercased() == "pair",
              let pairingURL = components.queryItems?.first(where: { $0.name == "pairingUrl" })?.value?
                .replacingOccurrences(of: "+", with: " "),
              !pairingURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }
        return pairingURL
    }

    private static func extractToken(from components: URLComponents) -> String? {
        if let fragment = components.percentEncodedFragment, !fragment.isEmpty {
            var hashComponents = URLComponents()
            hashComponents.percentEncodedQuery = fragment
            if let hashToken = hashComponents.queryItems?.first(where: { $0.name == "token" })?.value?.trimmingCharacters(in: .whitespacesAndNewlines),
               !hashToken.isEmpty {
                return hashToken
            }
        }
        if let queryToken = components.queryItems?.first(where: { $0.name == "token" })?.value?.trimmingCharacters(in: .whitespacesAndNewlines),
           !queryToken.isEmpty {
            return queryToken
        }
        return nil
    }

    private static func hasScheme(_ value: String) -> Bool {
        value.range(of: #"^[a-zA-Z][a-zA-Z\d+\-.]*://"#, options: .regularExpression) != nil
    }

    static func normalizeBaseURLs(_ rawHost: String) throws -> (http: String, ws: String) {
        let trimmed = rawHost.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: #"^/+"#, with: "", options: .regularExpression)
        let withScheme = hasScheme(trimmed) ? trimmed : "https://\(trimmed)"
        guard var components = URLComponents(string: withScheme),
              let scheme = components.scheme?.lowercased(),
              ["http", "https", "ws", "wss"].contains(scheme),
              let host = components.host, !host.isEmpty else {
            throw PairingParseError.invalidURL
        }
        components.path = ""
        components.query = nil
        components.fragment = nil

        let isSecure = scheme == "https" || scheme == "wss"
        components.scheme = isSecure ? "https" : "http"
        guard let httpURL = components.url?.absoluteString else {
            throw PairingParseError.invalidURL
        }
        components.scheme = isSecure ? "wss" : "ws"
        guard let wsURL = components.url?.absoluteString else {
            throw PairingParseError.invalidURL
        }
        return (httpURL.trimmingCharacters(in: CharacterSet(charactersIn: "/")),
                wsURL.trimmingCharacters(in: CharacterSet(charactersIn: "/")))
    }
}
