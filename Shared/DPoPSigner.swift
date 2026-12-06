import CryptoKit
import Foundation

/// RFC 9449 ES256 (P-256) DPoP proof signer compatible with T3 Code's environment auth.
struct DPoPSigner: Sendable {
    let privateKey: P256.Signing.PrivateKey

    init(privateKey: P256.Signing.PrivateKey = P256.Signing.PrivateKey()) {
        self.privateKey = privateKey
    }

    init(rawRepresentation: Data) throws {
        self.privateKey = try P256.Signing.PrivateKey(rawRepresentation: rawRepresentation)
    }

    var rawRepresentation: Data {
        privateKey.rawRepresentation
    }

    /// Public JWK components (x and y are 32-byte big-endian unsigned coordinates).
    var publicJWK: [String: String] {
        let raw = privateKey.publicKey.rawRepresentation // 64 bytes: x (32) || y (32)
        let x = raw.prefix(32)
        let y = raw.suffix(32)
        return [
            "kty": "EC",
            "crv": "P-256",
            "x": x.base64URLEncodedString(),
            "y": y.base64URLEncodedString(),
        ]
    }

    /// RFC 7638 JWK thumbprint (SHA-256 over canonical JSON with lexicographically sorted keys).
    var thumbprint: String {
        let jwk = publicJWK
        let canonical = "{\"crv\":\"\(jwk["crv"]!)\",\"kty\":\"\(jwk["kty"]!)\",\"x\":\"\(jwk["x"]!)\",\"y\":\"\(jwk["y"]!)\"}"
        let digest = SHA256.hash(data: Data(canonical.utf8))
        return Data(digest).base64URLEncodedString()
    }

    /// Creates an RFC 9449 DPoP proof JWT for the given HTTP method, URL, and optional access token/ticket.
    func createProof(
        method: String,
        url: String,
        accessToken: String? = nil,
        now: Date = Date()
    ) throws -> String {
        guard let htu = Self.normalizeHtu(url) else {
            throw DPoPError.invalidURL(url)
        }

        let header: [String: Any] = [
            "typ": "dpop+jwt",
            "alg": "ES256",
            "jwk": publicJWK,
        ]
        var payload: [String: Any] = [
            "htm": method.uppercased(),
            "htu": htu,
            "jti": UUID().uuidString.lowercased(),
            "iat": Int(floor(now.timeIntervalSince1970)),
        ]
        if let accessToken, !accessToken.isEmpty {
            let hash = SHA256.hash(data: Data(accessToken.utf8))
            payload["ath"] = Data(hash).base64URLEncodedString()
        }

        let headerData = try JSONSerialization.data(withJSONObject: header, options: [.sortedKeys])
        let payloadData = try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
        let signingInput = "\(headerData.base64URLEncodedString()).\(payloadData.base64URLEncodedString())"
        let signature = try privateKey.signature(for: Data(signingInput.utf8))
        // CryptoKit ECDSASignature.rawRepresentation is raw 64-byte r || s (JWS ES256 format).
        return "\(signingInput).\(signature.rawRepresentation.base64URLEncodedString())"
    }

    /// Strips query and fragment, matching `@t3tools/shared/dpopCommon`'s `normalizeDpopHtu`.
    static func normalizeHtu(_ rawURL: String) -> String? {
        guard var components = URLComponents(string: rawURL),
              let scheme = components.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              components.host != nil else {
            return nil
        }
        components.scheme = scheme
        components.query = nil
        components.fragment = nil
        if components.path.isEmpty {
            components.path = "/"
        }
        return components.url?.absoluteString
    }
}

enum DPoPError: LocalizedError {
    case invalidURL(String)

    var errorDescription: String? {
        switch self {
        case .invalidURL(let url):
            return "Invalid URL for DPoP proof: \(url)"
        }
    }
}

extension Data {
    func base64URLEncodedString() -> String {
        base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}
