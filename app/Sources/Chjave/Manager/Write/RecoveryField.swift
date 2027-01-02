import ChjaveCore
import ChjaveKit
import SwiftUI

/// The recovery codes of an account, in both forms: those it has, summed up
/// on one line, and a field where the whole page of the site is pasted. What
/// was found in it shows before it is saved: sites agree on no format.
struct RecoveryField<ID: Hashable>: View {
    let label: LocalizedStringResource
    @Binding var draft: SecretDraft
    var lines = 3
    let id: ID
    var focus: FocusState<ID?>.Binding

    var body: some View {
        let found = draft.foundRecovery
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    SystemLabel(label)
                    InfoButton(.recoveryHelp)
                }
                if !draft.recovery.isEmpty { kept }
                TextArea(
                    label: label, text: $draft.newRecovery, prompt: .recoveryPrompt, mono: true, showsLabel: false,
                    lines: lines, id: id, focus: focus)
            }
            if !found.isEmpty {
                preview(found)
                if !draft.recovery.isEmpty {
                    Text(.recoveryNewSet)
                        .font(Theme.sans(12))
                        .foregroundStyle(Color.secondaryInk)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else if draft.newRecovery.nonBlank != nil {
                Text(.recoveryFoundNone).font(Theme.sans(12)).foregroundStyle(Color.secondaryInk)
            }
        }
    }

    private var kept: some View {
        let left = draft.recovery.count { $0.used == nil }
        return HStack(spacing: 10) {
            Icon(.Icons.check).foregroundStyle(Color.ink)
            Text(.recoveryLeft(left: left, total: draft.recovery.count))
                .font(Theme.sans(14))
                .foregroundStyle(Color.ink)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            if left > 0, left < draft.recovery.count {
                ActionButton(title: .recoveryRemoveUsed, kind: .ghost, size: .small) {
                    draft.recovery.removeAll { $0.used != nil }
                }
            }
            ActionButton(title: .recoveryRemoveAll, kind: .danger, size: .small) { draft.recovery = [] }
        }
        .padding(.leading, 12)
        .padding(.trailing, 6)
        .padding(.vertical, 5)
        .background(Color.surface)
        .border(Color.hairline, width: 1)
    }

    private func preview(_ found: [RecoveryCode]) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Icon(.Icons.check, size: 13).foregroundStyle(Color.ink).padding(.top, 2)
            Text(.recoveryFound(count: found.count))
                .font(Theme.sans(13))
                .foregroundStyle(Color.ink)
                .fixedSize()
            // Apart from each other, so that one cut in two shows.
            Text(verbatim: found.map(\.code).joined(separator: "   "))
                .font(Theme.mono(12, weight: .regular))
                .foregroundStyle(Color.secondaryInk)
                .lineLimit(4)
                .padding(.top, 1)
        }
        .accessibilityElement(children: .combine)
    }
}
