import ChjaveCore
import ChjaveKit
import SwiftUI

/// The recovery codes of an entry: how many are left, then each one. Its
/// button copies it and crosses it out, in one touch; the box before it
/// crosses out one used elsewhere, or puts it back.
struct RecoveryList: View {
    @Environment(PhoneVault.self) private var vault
    let path: String
    /// The entry on screen: it follows each code crossed out.
    @Binding var secret: SecretData?
    let reveal: Reveal

    @State private var work = Work()

    private var codes: [RecoveryCode] { secret?.recovery ?? [] }

    var body: some View {
        let left = secret?.recoveryLeft ?? 0
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 4) {
                VStack(alignment: .leading, spacing: 6) {
                    SystemLabel("Recovery codes")
                    Text(left == 0 ? "All used: ask the site for a new set." : "\(left) of \(codes.count) left")
                        .font(.inter(17))
                        .foregroundStyle(left == 0 ? Color.danger : .ink)
                }
                Spacer(minLength: 8)
                IconButton(
                    icon: reveal.isOn ? .Icons.eyeoff : .Icons.eye,
                    label: reveal.isOn ? "Hide the recovery codes" : "Reveal the recovery codes"
                ) {
                    reveal.toggle(for: Preferences.revealLifetime)
                }
            }
            ForEach(Array(codes.enumerated()), id: \.offset) { index, code in
                line(code, number: index + 1)
            }
            .disabled(work.isRunning)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
        .failureAlert("Not saved", work)
        Rule()
    }

    private func line(_ code: RecoveryCode, number: Int) -> some View {
        let isUsed = code.used != nil
        return HStack(spacing: 4) {
            Button {
                mark(code, used: !isUsed)
            } label: {
                ZStack {
                    Rectangle().fill(isUsed ? Color.ink : .clear)
                    if isUsed { Icon(.Icons.check, size: 13).foregroundStyle(.paper) }
                }
                .frame(width: 20, height: 20)
                .border(Color.ink, width: 1)
                .frame(width: 32, height: 44, alignment: .leading)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isUsed ? Text("Put code \(number) back") : Text("Cross out code \(number)"))
            value(code, number: number)
            Spacer(minLength: 8)
            if let used = code.used {
                SystemLabel(verbatim: Date(day: used)?.formatted(date: .abbreviated, time: .omitted) ?? used)
            } else {
                IconButton(icon: .Icons.copy, label: "Copy this code and cross it out") {
                    // The copy first: the day it is needed, nothing may come
                    // in between.
                    vault.copy(code.code, as: .recovery, of: path)
                    mark(code, used: true)
                }
            }
        }
        .frame(minHeight: 44)
    }

    private func value(_ code: RecoveryCode, number: Int) -> some View {
        let shown = Text(verbatim: reveal.isOn ? code.code : String(repeating: "•", count: 9))
        return shown
            .font(.mono(16, weight: .regular, relativeTo: .body))
            .strikethrough(code.used != nil)
            .foregroundStyle(code.used == nil ? Color.ink : .tertiaryInk)
            .privacySensitive()
            .accessibilityLabel(reveal.isOn ? shown.speechSpellsOutCharacters() : Text("Code \(number), hidden"))
    }

    private func mark(_ code: RecoveryCode, used: Bool) {
        Task {
            let marked = await work.run { try await vault.markRecoveryCode(code, of: path, used: used) }
            // Locked or changed meanwhile: nothing is put back on screen.
            if let marked, secret != nil { secret = marked }
        }
    }
}
