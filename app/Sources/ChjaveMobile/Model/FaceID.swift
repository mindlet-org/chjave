import Foundation
import LocalAuthentication

/// Face ID, then the passphrase of the key, which the keychain releases to
/// no one else. The way in for the app and for AutoFill.
enum FaceID {
    static var isOn: Bool {
        Preferences.faceID && Keychain.contains(.passphrase)
    }

    @MainActor
    static func passphrase(reason: String) async throws -> String {
        let context = LAContext()
        context.localizedFallbackTitle = String(localized: "Enter the passphrase")
        try await context.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, localizedReason: reason)
        guard let passphrase = try Keychain.text(.passphrase, context: context) else {
            throw UnlockError.noSavedPassphrase
        }
        Keychain.share(.passphrase, context: context)
        return passphrase
    }

    /// Keeps the passphrase that just opened the key, for who wants Face ID:
    /// it was turned on in the settings, or iOS forgot the passphrase with the
    /// faces it knew.
    static func keep(_ passphrase: String) {
        guard Preferences.faceID else { return }
        try? Keychain.save(passphrase, as: .passphrase)
    }
}

enum UnlockError: Error {
    /// Face ID is on, but the keychain lost the passphrase (new faces).
    case noSavedPassphrase
}
