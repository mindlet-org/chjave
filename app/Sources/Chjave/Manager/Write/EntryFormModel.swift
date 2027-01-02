import ChjaveCore
import ChjaveKit
import CoreGraphics
import Foundation
import Observation

/// An entry being edited: a copy of its fields, changed freely until saved.
@MainActor
@Observable
final class EntryFormModel: EntryForm {
    let entry: Entry
    /// True when the form shows the variable and the expiry.
    let isDevSecret: Bool
    /// True while the address of the code is being typed or pasted, in
    /// place of the line that sums up the current setup.
    var isEditingOtp: Bool

    /// What the form was opened on: only what differs from it is saved.
    let opened: SecretData
    /// Opened to add recovery codes: the keyboard starts there.
    let addsRecovery: Bool

    init(entry: Entry, secret: SecretData, addsRecovery: Bool = false) {
        self.entry = entry
        isDevSecret = secret.isDevSecret || entry.isDevSecret
        isEditingOtp = secret.otpUri?.nonBlank == nil
        opened = secret
        self.addsRecovery = addsRecovery
        super.init(path: entry.path, draft: SecretDraft(secret))
    }

    var passwordChanged: Bool { password.text != opened.password }

    /// Changing the name moves the entry.
    var pathChanged: Bool { trimmedPath != entry.path }

    var pathIsValid: Bool { isValidPath(path: trimmedPath) }

    var canSave: Bool {
        isFilled && !otpIsInvalid && pathIsValid && !draft.envIsInvalid && !draft.expiresIsInvalid
    }

    /// Reads a QR code, then sums it up on one line.
    override func readQr(_ image: CGImage?) async -> Bool {
        let isRead = await super.readQr(image)
        if isRead { isEditingOtp = false }
        return isRead
    }

    func removeOtp() {
        draft.otp = ""
        isEditingOtp = true
    }
}
