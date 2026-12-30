import ChjaveCore
import ChjaveKit
import SwiftUI

/// A two-factor code that stays right. Drawn again when the code changes,
/// every 30 seconds for most of them, and not at each second: a list of forty
/// codes then costs nothing between two changes.
struct LiveCode<Content: View>: View {
    /// The `otpauth://` address. The code is nil while there is none.
    let address: String?
    @ViewBuilder let content: (OtpCode?) -> Content

    var body: some View {
        TimelineView(.clock(every: Double(OtpCode.from(address)?.period ?? 30))) { timeline in
            content(OtpCode.from(address, at: timeline.date))
        }
    }
}

/// The seconds a code has left. Its content is drawn at each second, in a
/// place whose size it does not decide: the window around is not laid out
/// again for a number that changes.
struct CodeSeconds<Content: View>: View {
    var period: UInt64 = 30
    var alignment = Alignment.center
    @ViewBuilder let content: (Int) -> Content

    var body: some View {
        Color.clear.overlay(alignment: alignment) {
            TimelineView(.clock()) { timeline in content(OtpCode.secondsLeft(of: period, at: timeline.date)) }
        }
    }
}
