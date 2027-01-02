import ChjaveCore
import Foundation

extension SecretData {
    /// How many recovery codes still work.
    public var recoveryLeft: Int { recovery.count { $0.used == nil } }

    /// The one to use now. Nil when none is left.
    public var nextRecovery: RecoveryCode? { recovery.first { $0.used == nil } }
}

extension Date {
    /// "2027-01-02", where the person is: the day a recovery code is used.
    public var day: String {
        formatted(Date.ISO8601FormatStyle(timeZone: .current).year().month().day())
    }

    /// The day written "2027-01-02", to say it in words. Nil when it is not
    /// one.
    public init?(day: String) {
        guard let date = try? Date(day, strategy: Date.ISO8601FormatStyle(timeZone: .current).year().month().day())
        else { return nil }
        self = date
    }
}
