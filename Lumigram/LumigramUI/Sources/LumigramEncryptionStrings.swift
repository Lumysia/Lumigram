import Foundation
import LumigramText

extension LumigramStrings {
    /// Why a secret key couldn't be imported, by the core's error code.
    func importFailed(_ code: String) -> String {
        switch code {
        case "wrongPassphrase":
            return self[.importWrongPassphrase]
        case "notASecretKey", "malformed":
            return self[.importNotSecretKey]
        case "multipleKeys":
            return self[.importMultipleKeys]
        case "noEncryptionKey":
            return self[.importNoEncryptionKey]
        case "noSigningKey":
            return self[.importNoSigningKey]
        case "expired":
            return self[.importExpired]
        case "revoked":
            return self[.importRevoked]
        case "weakHash":
            return self[.importWeakHash]
        default:
            return self[.importFailed]
        }
    }

    /// Why a message couldn't be decrypted, by the core's error code.
    func notDecrypted(_ code: String) -> String {
        switch code {
        case "notForUs":
            return self[.decryptNotForUs]
        case "integrityFailure":
            return self[.decryptChanged]
        case "noKey":
            return self[.decryptNoKey]
        case "tooLarge", "unsupported", "malformed":
            return self[.decryptUnsupported]
        default:
            return self[.decryptFailed]
        }
    }
}
