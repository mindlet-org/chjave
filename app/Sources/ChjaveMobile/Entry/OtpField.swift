import ChjaveCore
import ChjaveKit
import SwiftUI

/// The 2FA code, large enough to read from afar, and the time it has left.
struct OtpField: View {
    @Environment(PhoneVault.self) private var vault
    let uri: String
    let path: String

    var body: some View {
        LiveCode(address: uri) { code in
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .center) {
                    if let code { value(code) } else { unreadable }
                    Spacer(minLength: 8)
                    if let code {
                        IconButton(icon: .Icons.copy, label: "Copy the 2FA code") {
                            vault.copy(code.code, as: .code, of: path)
                        }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 14)
                Rule()
            }
        }
    }

    private func value(_ code: OtpCode) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                SystemLabel("2FA code")
                CodeSeconds(period: code.period, alignment: .trailing) { left in
                    SystemLabel("Expires in \(left) s", color: left <= 5 ? .warning : .secondaryInk)
                }
                // As high as the label beside it.
                .fixedSize(horizontal: false, vertical: true)
            }
            CodeText(code: code)
                .foregroundStyle(.ink)
            CodeBar(period: code.period)
                .padding(.top, 6)
        }
    }

    private var unreadable: some View {
        VStack(alignment: .leading, spacing: 6) {
            SystemLabel("2FA code")
            Text("The two-factor setup of this entry is not valid.")
                .font(.inter(16))
                .foregroundStyle(.danger)
        }
    }
}

/// The digits of a code, in two halves for the eyes and one by one aloud.
struct CodeText: View {
    let code: OtpCode

    var body: some View {
        Text(verbatim: code.spaced)
            .font(.mono(34, weight: .regular, relativeTo: .largeTitle))
            .monospacedDigit()
            .contentTransition(.numericText())
            .accessibilityLabel(Text(verbatim: code.code).speechSpellsOutCharacters())
    }
}

/// The time a code has left, as a bar that empties.
struct CodeBar: View {
    let period: UInt64

    var body: some View {
        CodeSeconds(period: period) { left in ProgressBar(fraction: Double(left) / Double(max(period, 1))) }
            .frame(height: 3)
    }
}
