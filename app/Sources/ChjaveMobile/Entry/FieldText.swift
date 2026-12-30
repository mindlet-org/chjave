import ChjaveCore
import ChjaveKit
import SwiftUI

/// The value of a field, as it may be shown. VoiceOver says that a password is
/// hidden instead of reading its dots, and spells it once it is revealed.
struct FieldText: View {
    let field: EntryField
    let secret: SecretData
    var isRevealed = false

    var body: some View {
        let shown = Text(verbatim: field.display(in: secret, revealed: isRevealed))
        if field == .password, !secret.password.isEmpty {
            shown
                .privacySensitive()
                .accessibilityLabel(isRevealed ? shown.speechSpellsOutCharacters() : Text("Hidden"))
        } else {
            shown
        }
    }
}
