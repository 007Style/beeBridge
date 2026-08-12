import Foundation
import CryptoKit
import CommonCrypto

// MARK: - HiveAuthenticator

/// AES-GCM challenge/response handshake for Hive membership authentication.
/// Key derivation: PBKDF2(password, salt, 100_000 iterations, SHA-256) → 32-byte key.
/// The derived key NEVER leaves the local machine.
final class HiveAuthenticator {

    // MARK: - Key Derivation

    /// Derives a 256-bit symmetric key from the Hive password and a random salt.
    /// - Parameters:
    ///   - password: The Hive password (UTF-8 string).
    ///   - salt: A random 16-byte salt. Transmitted in plaintext with the challenge.
    /// - Returns: 32-byte derived key, or nil if derivation fails.
    static func deriveKey(password: String, salt: Data) -> SymmetricKey? {
        guard let passwordData = password.data(using: .utf8) else { return nil }
        var derivedKeyBytes = [UInt8](repeating: 0, count: 32)
        let result = salt.withUnsafeBytes { saltPtr in
            passwordData.withUnsafeBytes { passPtr in
                CCKeyDerivationPBKDF(
                    CCPBKDFAlgorithm(kCCPBKDF2),
                    passPtr.baseAddress?.assumingMemoryBound(to: Int8.self),
                    passwordData.count,
                    saltPtr.baseAddress?.assumingMemoryBound(to: UInt8.self),
                    salt.count,
                    CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),
                    100_000,
                    &derivedKeyBytes,
                    32
                )
            }
        }
        guard result == kCCSuccess else { return nil }
        return SymmetricKey(data: Data(derivedKeyBytes))
    }

    // MARK: - Challenge Construction (Central side)

    /// Builds the initial auth frame sent by the Central.
    /// Frame layout: [16-byte salt][12-byte nonce][AES-GCM(key, nonce, "HELLO")]
    static func buildChallenge(password: String) throws -> Data {
        let salt = randomBytes(count: 16)
        guard let key = deriveKey(password: password, salt: salt) else {
            throw AuthError.keyDerivationFailed
        }
        let nonce = AES.GCM.Nonce()
        let sealed = try AES.GCM.seal("HELLO".data(using: .utf8)!, using: key, nonce: nonce)
        var frame = Data()
        frame.append(salt)
        frame.append(nonce.withUnsafeBytes { Data($0) })
        frame.append(sealed.ciphertext)
        frame.append(sealed.tag)
        return frame
    }

    // MARK: - Challenge Verification + Response Construction (Peripheral side)

    /// Verifies a challenge frame from the Central and builds the response.
    /// Returns nil if authentication fails (wrong password or malformed frame).
    static func verifyChallenge(_ frame: Data, password: String) throws -> Data {
        guard frame.count >= 16 + 12 else { throw AuthError.malformedFrame }
        let salt   = frame[0..<16]
        let nonce  = frame[16..<28]
        let ciphertextAndTag = frame[28...]

        guard ciphertextAndTag.count >= 16 else { throw AuthError.malformedFrame }
        let tag        = ciphertextAndTag.suffix(16)
        let ciphertext = ciphertextAndTag.dropLast(16)

        guard let key = deriveKey(password: password, salt: Data(salt)) else {
            throw AuthError.keyDerivationFailed
        }
        let gcmNonce  = try AES.GCM.Nonce(data: Data(nonce))
        let sealedBox = try AES.GCM.SealedBox(nonce: gcmNonce,
                                               ciphertext: Data(ciphertext),
                                               tag: Data(tag))
        let plain = try AES.GCM.open(sealedBox, using: key)
        guard plain == "HELLO".data(using: .utf8) else { throw AuthError.badPassword }

        // Build response: AES-GCM("OK" + original nonce bytes)
        let responseNonce = AES.GCM.Nonce()
        var responsePayload = "OK".data(using: .utf8)!
        responsePayload.append(contentsOf: nonce)
        let responseSeal = try AES.GCM.seal(responsePayload, using: key, nonce: responseNonce)
        var response = Data()
        let salt2 = Data(salt) // same salt for key reuse
        response.append(salt2)
        response.append(responseNonce.withUnsafeBytes { Data($0) })
        response.append(responseSeal.ciphertext)
        response.append(responseSeal.tag)
        return response
    }

    // MARK: - Response Verification (Central side)

    /// Verifies the Peripheral's response. Returns true on successful auth.
    static func verifyResponse(_ response: Data, originalNonce: Data, password: String) throws -> Bool {
        guard response.count >= 16 + 12 else { throw AuthError.malformedFrame }
        let salt   = response[0..<16]
        let nonce  = response[16..<28]
        let ciphertextAndTag = response[28...]
        guard ciphertextAndTag.count >= 16 else { throw AuthError.malformedFrame }
        let tag        = ciphertextAndTag.suffix(16)
        let ciphertext = ciphertextAndTag.dropLast(16)

        guard let key = deriveKey(password: password, salt: Data(salt)) else {
            throw AuthError.keyDerivationFailed
        }
        let gcmNonce  = try AES.GCM.Nonce(data: Data(nonce))
        let sealedBox = try AES.GCM.SealedBox(nonce: gcmNonce,
                                               ciphertext: Data(ciphertext),
                                               tag: Data(tag))
        let plain = try AES.GCM.open(sealedBox, using: key)
        let okPrefix = "OK".data(using: .utf8)!
        guard plain.prefix(okPrefix.count) == okPrefix else { throw AuthError.badPassword }
        let echoedNonce = plain.dropFirst(okPrefix.count)
        return Data(echoedNonce) == originalNonce
    }

    // MARK: - Helpers

    static func randomBytes(count: Int) -> Data {
        var bytes = [UInt8](repeating: 0, count: count)
        _ = SecRandomCopyBytes(kSecRandomDefault, count, &bytes)
        return Data(bytes)
    }
}

// MARK: - AuthError

enum AuthError: Error, LocalizedError {
    case keyDerivationFailed
    case malformedFrame
    case badPassword

    var errorDescription: String? {
        switch self {
        case .keyDerivationFailed: return "Key derivation failed"
        case .malformedFrame:      return "Malformed auth frame"
        case .badPassword:         return "Wrong Hive password"
        }
    }
}
