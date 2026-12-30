import Foundation

extension String {
    /// Without the spaces around it. Nil when nothing else was there.
    public var nonBlank: String? {
        let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

extension Date {
    /// As the core counts time.
    public var unixSeconds: UInt64 { UInt64(max(0, timeIntervalSince1970)) }

    /// The seconds left at `now` before this moment, as a countdown says them:
    /// 1 until the very end, then 0.
    public func secondsLeft(at now: Date = .now) -> Int { max(Int(timeIntervalSince(now).rounded(.up)), 0) }

    public init(unixSeconds: UInt64) { self.init(timeIntervalSince1970: TimeInterval(unixSeconds)) }
}
