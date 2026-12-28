import ChjaveCore

/// The old lock that stops GnuPG, as its error gives it.
struct KeyringLock: Equatable {
    /// The name of the machine that took it: this Mac, under another name
    /// most often.
    let machine: String
    /// Unix time.
    let since: UInt64

    /// Nil for any other error.
    init?(_ error: any Error) {
        guard case VaultError.KeyringBlocked(let machine, let since) = error else { return nil }
        self.machine = machine
        self.since = since
    }
}
