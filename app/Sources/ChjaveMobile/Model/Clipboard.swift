import SwiftUI
import UniformTypeIdentifiers

/// Copies a secret to the clipboard of this iPhone only.
///
/// `localOnly`: Universal Clipboard never sends it to a Mac or an iPad.
/// `expirationDate`: iOS itself empties it after the delay, even if Chjave
/// was quit in the meantime.
enum Clipboard {
    static func copy(_ value: String, for seconds: Int) {
        UIPasteboard.general.setItems(
            [[UTType.utf8PlainText.identifier: value]],
            options: [
                .localOnly: true,
                .expirationDate: Date.now.addingTimeInterval(TimeInterval(seconds)),
            ]
        )
    }

    static func clear() {
        UIPasteboard.general.items = []
    }
}

/// What the banner says after a copy: what is in the clipboard, of which
/// entry, until when. Never the value itself.
struct CopyNotice: Equatable, Identifiable {
    enum Kind {
        case password, code, recovery, username, address, notes

        /// "Password copied": in the banner, and aloud.
        var title: String {
            switch self {
            case .password: String(localized: "Password copied")
            case .code: String(localized: "2FA code copied")
            case .recovery: String(localized: "Recovery code copied and crossed out")
            case .username: String(localized: "Username copied")
            case .address: String(localized: "Address copied")
            case .notes: String(localized: "Notes copied")
            }
        }
    }

    let id = UUID()
    let kind: Kind
    let path: String
    let until: Date
}
