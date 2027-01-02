import ChjaveCore

/// The fields of an entry while a form edits them: what is typed, as it is
/// typed. Nothing is trimmed or built before it is saved.
public struct SecretDraft: Equatable, Sendable {
    public var password = ""
    public var username = ""
    public var url = ""
    /// The `otpauth://` address a site gives, or its secret alone. Empty: no
    /// two-factor code.
    public var otp = ""
    /// The variable of a secret for developers. Empty: none.
    public var env = ""
    /// The day it stops working, "2027-03-01". Empty: none.
    public var expires = ""
    /// The recovery codes the entry has, those used included.
    public var recovery: [RecoveryCode] = []
    /// Codes to add, as the site shows them: pasted whole.
    public var newRecovery = ""
    public var notes = ""
    /// The two-factor setup the entry came with. Chjave may not read it, as a
    /// code that counts instead of following the clock: left alone in the
    /// form, it is written back as it was.
    private var keptOtp: String?

    public init() {}

    public init(_ secret: SecretData) {
        password = secret.password
        username = secret.username ?? ""
        url = secret.url ?? ""
        otp = secret.otpUri ?? ""
        keptOtp = secret.otpUri
        env = secret.env ?? ""
        expires = secret.expires ?? ""
        recovery = secret.recovery
        notes = secret.notes
    }

    public var isDevSecret: Bool { env.nonBlank != nil || expires.nonBlank != nil }

    /// The address the codes come from: as pasted, or built from the secret
    /// alone, named after the entry at `path`. Nil when empty or not valid.
    public func otpAddress(for path: String) -> String? {
        Self.otpAddress(otp, for: path)
    }

    public static func otpAddress(_ text: String, for path: String) -> String? {
        text.nonBlank.flatMap { try? ChjaveCore.otpAddress(text: $0, issuer: FolderTree.name(of: path)) }
    }

    public func otpIsInvalid(for path: String) -> Bool {
        otp.nonBlank != nil && otp != keptOtp && otpAddress(for: path) == nil
    }
    public var envIsInvalid: Bool { env.nonBlank.map { !isVariableName(name: $0) } ?? false }
    public var expiresIsInvalid: Bool { expires.nonBlank.map { !isDay(text: $0) } ?? false }

    /// The codes found in `newRecovery` that the entry lacks: to show before
    /// they are kept, since sites agree on no format.
    public var foundRecovery: [RecoveryCode] { Array(allRecovery.dropFirst(recovery.count)) }

    /// An entry may hold recovery codes and no password.
    public var hasRecovery: Bool { !allRecovery.isEmpty }

    private var allRecovery: [RecoveryCode] {
        newRecovery.isEmpty ? recovery : addRecoveryCodes(codes: recovery, text: newRecovery)
    }

    /// What is written for the entry at `path`.
    public func secret(for path: String) -> SecretData {
        SecretData(
            password: password, username: username.nonBlank, url: url.nonBlank,
            otpUri: otp == keptOtp ? keptOtp : otpAddress(for: path),
            env: env.nonBlank, expires: expires.nonBlank, recovery: allRecovery, notes: notes)
    }
}
