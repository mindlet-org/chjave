import ChjaveCore
import ChjaveKit
import SwiftUI

/// The recovery codes of an entry: how many are left, then each one. The
/// icon at its end copies it and crosses it out, in one gesture; the box
/// before it crosses out one used elsewhere, or puts it back.
struct RecoveryBlock: View {
    let model: ManagerModel
    let codes: [RecoveryCode]

    private var detail: DetailModel { model.detail }

    var body: some View {
        let isRevealed = detail.recoveryReveal.isOn
        VStack(alignment: .leading, spacing: 10) {
            // On one line, or on two when the column is narrow.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 20) {
                    words
                    Spacer(minLength: 0)
                    actions
                }
                VStack(alignment: .leading, spacing: 10) {
                    words
                    actions
                }
            }
            LazyVGrid(columns: columns, alignment: .leading, spacing: 0) {
                ForEach(Array(codes.enumerated()), id: \.offset) { index, code in
                    RecoveryLine(model: model, number: index + 1, code: code, isRevealed: isRevealed)
                }
            }
            .disabled(detail.marking.isRunning)
            if let failure = detail.marking.failure { Banner(failure) }
        }
        .padding(.vertical, 13)
    }

    private var left: Int { codes.count { $0.used == nil } }

    private var words: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                SystemLabel(.detailRecovery)
                if let until = detail.recoveryReveal.until {
                    TimelineView(.countdown(to: until)) { timeline in
                        SystemLabel(.detailPasswordClear(seconds: until.secondsLeft(at: timeline.date)), color: .ink)
                    }
                }
            }
            .frame(height: 16)
            summary
        }
    }

    private var actions: some View {
        let isRevealed = detail.recoveryReveal.isOn
        return HStack(spacing: 18) {
            RowAction(
                label: isRevealed ? .detailHide : .detailReveal, key: "⌘⇧R",
                icon: isRevealed ? .Icons.eyeoff : .Icons.eye
            ) { detail.toggleRecoveryReveal() }
            if left > 0 {
                RowAction(label: .recoveryUse, key: "⌘⇧U", icon: .Icons.copy) { model.useRecoveryCode() }
            }
        }
        .fixedSize()
    }

    private var summary: some View {
        Text(left == 0 ? .recoveryAllUsed : .recoveryLeft(left: left, total: codes.count))
            .font(Theme.sans(15))
            .foregroundStyle(left == 0 ? Color.danger : Color.ink)
            .lineLimit(1)
            .frame(height: 22)
    }

    /// Side by side, unless one is a phrase.
    private var columns: [GridItem] {
        let longest = codes.map(\.code.count).max() ?? 0
        return longest > 20 ? [GridItem(.flexible())] : [GridItem(.adaptive(minimum: 220), spacing: 24)]
    }
}

/// One code, masked until asked for, crossed out with its day once used.
private struct RecoveryLine: View {
    let model: ManagerModel
    let number: Int
    let code: RecoveryCode
    let isRevealed: Bool

    var body: some View {
        HStack(spacing: 8) {
            Button { model.markRecoveryCode(code, used: !isUsed) } label: {
                CheckMark(isOn: isUsed).frame(width: 20, height: 28, alignment: .leading).contentShape(Rectangle())
            }
            .buttonStyle(PressedStyle())
            .help(Text(isUsed ? .recoveryPutBack : .recoveryCrossOut))
            .accessibilityLabel(Text(isUsed ? .recoveryPutBack : .recoveryCrossOut))
            value
            if let day {
                Text(verbatim: day).font(Theme.sans(12)).foregroundStyle(Color.secondaryInk).lineLimit(1).fixedSize()
            }
            Spacer(minLength: 0)
            if !isUsed {
                Button { model.useRecoveryCode(code) } label: {
                    Icon(.Icons.copy).foregroundStyle(Color.secondaryInk).frame(width: 28, height: 28, alignment: .trailing).contentShape(Rectangle())
                }
                .buttonStyle(PressedStyle())
                .help(Text(.recoveryUseHelp))
                .accessibilityLabel(Text(.recoveryUseHelp))
            }
        }
        .frame(minHeight: 28)
    }

    private var isUsed: Bool { code.used != nil }

    /// "2 Jan 2027", or as written when it is not a day.
    private var day: String? {
        code.used.map { used in Date(day: used).map { Formats.shortDay($0.unixSeconds) } ?? used }
    }

    private var value: some View {
        Text(verbatim: isRevealed ? code.code : String(repeating: "•", count: 9))
            .font(isRevealed ? Theme.mono(13.5) : Theme.sans(14))
            .kerning(isRevealed ? 0 : 2)
            .strikethrough(isUsed)
            .foregroundStyle(isUsed ? Color.tertiaryInk : Color.ink)
            .lineLimit(isRevealed ? 3 : 1)
            .textSelection(.enabled)
            .accessibilityLabel(isRevealed ? Text(verbatim: code.code).speechSpellsOutCharacters() : Text(spoken))
    }

    private var spoken: LocalizedStringResource {
        day.map { .recoveryNumberUsed(number: number, day: $0) } ?? .recoveryNumber(number: number)
    }
}
