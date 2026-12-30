import SwiftUI

/// When a view that counts down is drawn again: at `anchor`, and every
/// `step` seconds before and after it.
///
/// Two countdowns with the same anchor change at the same moment and show the
/// same number, whenever each one came on screen. `.periodic(from: .now)`
/// starts when its view does: two of them are up to a second apart.
struct Ticks: TimelineSchedule {
    let anchor: Date
    let step: TimeInterval

    func entries(from start: Date, mode: TimelineScheduleMode) -> some Sequence<Date> {
        let first = (start.timeIntervalSince(anchor) / step).rounded(.down)
        return (0...).lazy.map { anchor.addingTimeInterval((first + Double($0)) * step) }
    }
}

extension TimelineSchedule where Self == Ticks {
    /// Every `step` seconds of the clock: the two-factor codes follow it, and
    /// change every 30 seconds of it.
    static func clock(every step: TimeInterval = 1) -> Ticks { Ticks(anchor: Date(timeIntervalSince1970: 0), step: step) }

    /// Each second left before `end`.
    static func countdown(to end: Date) -> Ticks { Ticks(anchor: end, step: 1) }
}
