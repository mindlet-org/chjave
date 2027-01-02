import ChjaveCore
import ChjaveKit
import Foundation
import Observation
import SwiftUI

/// The vault of the iPhone: the one of the package, opened with OpenPGP and
/// Git in this process, and closed until Face ID or the passphrase.
///
/// It owns the keyring, the OpenPGP keys in memory: one for the life of the
/// app. The setup fills it, unlocking opens it, locking wipes the opened copy.
@MainActor
@Observable
final class PhoneVault: VaultModel {
    enum Stage: Equatable {
        /// No store or no key yet: the first launch.
        case setup
        /// Everything is here; the key waits for Face ID or its passphrase.
        case locked
        case open
    }

    private(set) var stage: Stage
    /// The banner after a copy.
    var notice: CopyNotice?
    /// A 2FA setup another app or a site sent here: it waits for an entry.
    var received: ReceivedCode?
    /// The person's key, as imported.
    private(set) var key: KeyInfo?

    let keyring = Keyring()

    /// Locked with the button of the settings: Face ID then waits to be asked,
    /// or it would open at once what was just closed.
    @ObservationIgnored private(set) var wasLockedByHand = false
    @ObservationIgnored private var leftAt: Date?
    /// The next update of the list sorts it by use again.
    @ObservationIgnored private var sortsByUse = true

    override init() {
        let isReady = Places.hasStore && Keychain.contains(.secretKey)
        stage = isReady ? .locked : .setup
        super.init()
        if isReady {
            loadKey()
            Keychain.share(.secretKey)
        }
    }

    // MARK: Opening

    override func openVault() throws -> Vault {
        guard stage == .open else { throw VaultError.KeyLocked(detail: "the vault is locked") }
        return try openStore()
    }

    /// The logins are those of now: they change with the spaces.
    private func openStore() throws -> Vault {
        try Places.prepare()
        return try Vault.openNative(
            storePath: Places.path(Places.store), dataDir: Places.path(Places.data), keyring: keyring, access: access())
    }

    private func open() throws {
        let before = stage
        stage = .open
        do {
            try reopen()
        } catch {
            stage = before
            throw error
        }
        sortsByUse = true
        Task {
            await reload()
            if !entries.isEmpty { Places.forgetOwn() }
            await synchronize()
        }
    }

    /// Face ID, then the passphrase it releases, then the key.
    func unlockWithFaceID() async throws {
        let passphrase = try await FaceID.passphrase(reason: String(localized: "Open your vault"))
        try await unlock(passphrase: passphrase)
    }

    func unlock(passphrase: String) async throws {
        // iOS started the app in the background, behind the locked screen:
        // the keychain did not give the keys then.
        if keyring.secretKeys().isEmpty { loadKey() }
        try await offMain { [keyring] in try keyring.unlock(passphrase: passphrase) }
        try open()
        wasLockedByHand = false
    }

    /// With the passphrase as the person typed it: Face ID gives it next time.
    func unlock(typing passphrase: String) async throws {
        try await unlock(passphrase: passphrase)
        FaceID.keep(passphrase)
    }

    /// After the setup, with a key it just unlocked.
    func finishSetup() throws {
        // The keyring already holds the key, opened: importing it again
        // would replace it with a locked copy.
        key = keyring.secretKeys().first
        try open()
    }

    // MARK: Locking

    func lock() {
        keyring.lock()
        close()
        notice = nil
        leftAt = nil
        stage = .locked
    }

    func lockByHand() {
        lock()
        wasLockedByHand = true
    }

    /// The app went to the background: the vault locks when it comes back
    /// too late, or at once if the delay is zero.
    func didLeave() {
        wasLockedByHand = false
        guard stage == .open else { return }
        leftAt = .now
        lockIfLeftTooLong()
    }

    func didReturn() {
        lockIfLeftTooLong()
        guard stage == .open, leftAt != nil else { return }
        leftAt = nil
        sortsByUse = true
        Task {
            await refresh()
            await synchronize()
        }
    }

    private func lockIfLeftTooLong() {
        guard let leftAt, Date.now.timeIntervalSince(leftAt) >= Double(Preferences.lockDelay) else { return }
        lock()
    }

    /// Forgets the store, the keys and the settings of this iPhone. Its access
    /// to the repositories, addresses and SSH keys or tokens, can stay for the
    /// next setup: they already know it.
    func erase(keepingAccess: Bool) {
        lock()
        keyring.clear()
        Keychain.deleteAll(keepingAccess: keepingAccess)
        Places.erase()
        Preferences.reset(keepingAccess: keepingAccess)
        key = nil
        received = nil
        stage = .setup
        Task { await AutoFill.forget() }
    }

    // MARK: Reading

    /// Sorted by use only when the vault opens or the app comes back: in
    /// between, an entry just opened does not jump to the top under the
    /// finger. Those the list does not show yet (created, renamed, received)
    /// come first: they are the ones in mind.
    override func arrange(_ fresh: [Entry]) -> [Entry] {
        guard !sortsByUse, !entries.isEmpty else {
            sortsByUse = fresh.isEmpty
            return fresh
        }
        let place = Dictionary(entries.enumerated().map { ($1.path, $0) }, uniquingKeysWith: { first, _ in first })
        let known = fresh.compactMap { entry in place[entry.path].map { (entry, $0) } }.sorted { $0.1 < $1.1 }
        return fresh.filter { place[$0.path] == nil } + known.map(\.0)
    }

    /// Looking at an entry is not using it: a copy is.
    override func read(_ path: String) async throws -> SecretData {
        let secret = try await super.read(path)
        // The core just learnt whether it has a two-factor code.
        Task { await refresh() }
        return secret
    }

    /// The name this iPhone signs its changes with: the one of the key, as
    /// `openNative` gives it to Git. Your changes made here carry it.
    override func author() async -> String? {
        if let key { return key.name }
        return await super.author()
    }

    // MARK: Copying

    /// Copies a field of an entry, decrypting it first.
    func copy(_ kind: CopyNotice.Kind, of path: String) async throws {
        let secret = try await read(path)
        let value =
            switch kind {
            case .password: secret.password
            case .username: secret.username ?? ""
            case .address: secret.url ?? ""
            case .code: try secret.oneTimeCode().code
            // Only where it is crossed out as well: on the entry itself.
            case .recovery: ""
            case .notes: secret.notes
            }
        guard !value.isEmpty else { throw kind == .username ? NothingToCopy.username : .field }
        copy(value, as: kind, of: path)
    }

    /// Copies a value already decrypted, and remembers that the entry was used.
    func copy(_ value: String, as kind: CopyNotice.Kind, of path: String) {
        let delay = Preferences.clipboardDelay
        Clipboard.copy(value, for: delay)
        notice = CopyNotice(kind: kind, path: path, until: .now.addingTimeInterval(Double(delay)))
        AccessibilityNotification.Announcement(kind.title).post()
        Task { await markUsed(path) }
    }

    func clearClipboard() {
        Clipboard.clear()
        notice = nil
    }

    // MARK: Syncing

    /// Started in the app, a sync finishes even if the person leaves it: iOS
    /// gives the time a push needs.
    override func synchronize() async {
        let time = BackgroundTime("sync")
        defer { time.giveBack() }
        await super.synchronize()
    }

    override func didSynchronize(_ results: [SpaceSync], with vault: Vault) {
        // Erased while the network answered: iOS must not learn it again.
        guard stage != .setup else { return }
        let changed = results.received.changedEntries
        let isOpen = stage == .open
        Task {
            await AutoFill.update(from: vault, changed: changed, isOpen: isOpen)
            // It learns which entries have a two-factor code: the list says it.
            if stage == .open { await refresh() }
        }
    }

    /// While the vault is locked, in the background: receives and sends
    /// without decrypting anything. The SSH key stays readable after the
    /// first unlock of the iPhone.
    func synchronizeInBackground() async {
        // Nobody came back to be locked out: the keys do not wait for it.
        lockIfLeftTooLong()
        if stage == .open { return await synchronize() }
        guard stage == .locked, let vault = try? openStore(),
            let results = try? await offMain({ try vault.syncSpaces() })
        else { return }
        await AutoFill.update(from: vault, changed: results.received.changedEntries, isOpen: false)
    }

    // MARK: The way in

    /// How the store and its spaces reach their remotes, from the keychain
    /// and the settings.
    func access() -> GitAccess {
        let sshKey = try? Keychain.text(.sshKey)
        return GitAccess(
            sshPrivateKey: sshKey,
            sshPublicKey: sshKey.flatMap { try? sshPublicKey(privateKey: $0).publicKey },
            httpsUsername: Preferences.httpsUser.isEmpty ? nil : Preferences.httpsUser,
            httpsToken: try? Keychain.text(.httpsToken),
            knownHosts: Places.path(Places.knownHosts),
            authorName: key?.name,
            authorEmail: key.map { $0.email ?? "" },
            remotes: Preferences.spaceLogins.map(\.access)
        )
    }

    /// Reads the key from the keychain into the keyring, still locked.
    private func loadKey() {
        guard let data = try? Keychain.read(.secretKey) else { return }
        key = (try? keyring.importSecretKeys(data: data))?.first
        for fingerprint in Keychain.people() {
            guard let person = try? Keychain.read(.person(fingerprint)) else { continue }
            _ = try? keyring.importPublicKeys(data: person)
        }
    }
}

/// The time iOS gives to finish something once the person left the app. It is
/// given back at the end, or when iOS asks for it: an app that keeps it is
/// stopped, with the vault half way through a sync.
@MainActor
private final class BackgroundTime {
    private var id = UIBackgroundTaskIdentifier.invalid

    init(_ name: String) {
        id = UIApplication.shared.beginBackgroundTask(withName: name) { [weak self] in self?.giveBack() }
    }

    func giveBack() {
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
    }
}
