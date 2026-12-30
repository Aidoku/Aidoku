import Foundation
import Security

enum ChatGPTIdentity {
    struct Header: Decodable {
        let kid: String
        let alg: String
    }

    struct KeySet: Decodable {
        struct Key: Decodable {
            let kid: String
            let kty: String
            let alg: String
            let use: String
            let n: String
            let e: String
        }
        let keys: [Key]
    }

    // OIDC permits a string or a list. Only the issued client is trusted here.
    struct Audience: Decodable {
        let client: String

        init(from decoder: Decoder) throws {
            let value = try decoder.singleValueContainer()
            if let identifier = try? value.decode(String.self) {
                client = identifier
            } else {
                let identifiers = try value.decode([String].self)
                guard identifiers.count == 1 else { throw PageTranslationError.login }
                client = identifiers[0]
            }
        }
    }

    struct Claims: Decodable {
        let sub: String
        let iss: String
        let aud: Audience
        let azp: String?
        let exp: TimeInterval
        let nonce: String?
    }

    static func verify(_ token: String, keys: Data, client: String, nonce: String?) throws -> String {
        let parts = token.components(separatedBy: ".")
        let decoder = JSONDecoder()
        guard parts.count == 3,
              let header = try? decoder.decode(Header.self, from: decode(parts[0])), header.alg == "RS256",
              let set = try? decoder.decode(KeySet.self, from: keys),
              let key = set.keys.first(where: { $0.kid == header.kid && $0.alg == header.alg && $0.kty == "RSA" && $0.use == "sig" })
        else { throw PageTranslationError.login }

        // Security expects a DER-encoded PKCS #1 public key. All verification is done by Security.
        let bytes = try der(0x30, integer(key.n) + integer(key.e))
        let attributes = [kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeyClass: kSecAttrKeyClassPublic] as CFDictionary
        let message = Data(parts.prefix(2).joined(separator: ".").utf8)
        let signature = try decode(parts[2])
        guard let publicKey = SecKeyCreateWithData(bytes as CFData, attributes, nil),
              SecKeyVerifySignature(publicKey, .rsaSignatureMessagePKCS1v15SHA256, message as CFData, signature as CFData, nil),
              let claims = try? decoder.decode(Claims.self, from: decode(parts[1])),
              claims.iss == ChatGPTAuthorization.issuer, claims.aud.client == client, claims.azp == nil || claims.azp == client,
              claims.exp > Date().timeIntervalSince1970, nonce == nil || claims.nonce == nonce, !claims.sub.isEmpty
        else { throw PageTranslationError.login }
        return claims.sub
    }

    private static func decode(_ value: String) throws -> Data {
        let base = value.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        let padding = String(repeating: "=", count: (4 - base.utf8.count % 4) % 4)
        guard let bytes = Data(base64Encoded: base + padding), !bytes.isEmpty else { throw PageTranslationError.login }
        return bytes
    }

    private static func integer(_ value: String) throws -> Data {
        let bytes = try decode(value)
        guard bytes.count < 8192 else { throw PageTranslationError.login }
        return der(2, bytes[0] >= 128 ? Data([0]) + bytes : bytes)
    }

    private static func der(_ tag: UInt8, _ bytes: Data) -> Data {
        let count = bytes.count
        if count < 128 { return Data([tag, UInt8(count)]) + bytes }
        if count < 256 { return Data([tag, 0x81, UInt8(count)]) + bytes }
        return Data([tag, 0x82, UInt8(count >> 8), UInt8(count & 255)]) + bytes
    }
}
