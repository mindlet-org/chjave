import ChjaveKit
import SwiftUI

/// The window while an old lock stops GnuPG: no key can be read, no entry
/// opened. It says what it is, and offers the one thing that helps.
struct BlockedView: View {
    let setup: SetupModel
    let lock: KeyringLock

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 8) {
                Icon(.Icons.warn, size: 24).foregroundStyle(Color.danger).padding(.bottom, 12)
                SystemLabel(verbatim: "GnuPG")
                Text(.errorKeyringBlockedTitle)
                    .font(Theme.sans(30, weight: .semibold))
                    .kerning(-0.45)
                    .foregroundStyle(Color.ink)
            }
            VStack(alignment: .leading, spacing: 8) {
                Text(.blockedDetail(day: Formats.day(lock.since), machine: lock.machine))
                Text(.blockedSafe)
            }
            .font(Theme.sans(14))
            .foregroundStyle(Color.secondaryInk)
            .lineSpacing(4)
            .padding(.bottom, 8)
            if let failure = setup.failure { Banner(failure) }
            if let activity = setup.activity {
                ActivityCard(activity: activity)
            } else {
                ActionButton(title: .blockedRemove, size: .large, key: "↵", action: setup.removeKeyringLock)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(width: 600, alignment: .leading)
        .padding(.leading, 120)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }
}
