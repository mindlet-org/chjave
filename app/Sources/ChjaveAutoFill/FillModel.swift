import AuthenticationServices
import ChjaveCore
import ChjaveKit
import LocalAuthentication
import Observation

/// One request of iOS: a site that wants a password or a code, and the
/// entry the person picks for it.
///
/// The entries of the site are shown at once, by name: iOS shows as much
/// above the keyboard. The rest of the vault waits for Face ID. Nothing is
/// decrypted before a choice, and only the entry chosen is.
@MainActor
@Observable
final class FillModel {
    enum Need { case password, code }

    enum Answer {
        case password(user: String, password: String)
        case code(String)
        /// The person gave up.
        case nothing
    }

    /// Who asks.
    enum Page {
        case site(Site)
        /// An app that names no site: only the person knows what it is.
        case unnamed(String?)
        case refused(SiteRefused)
    }

    enum Stage {
        /// The store opens: a blink.
        case opening
        case ready
        /// No vault for AutoFill yet: the app was never opened, or not since
        /// AutoFill exists.
        case empty
    }

    /// The entry says nothing of its site, or the app says nothing of its
    /// own: the person decides.
    struct Doubt: Identifiable {
        let id: String
    }

    let need: Need
    let page: Page
    /// The suggestion tapped above the keyboard: no list then.
    let entry: String?
    private(set) var stage = Stage.opening

    /// The entries of the site.
    private(set) var offers: [SiteOffer] = []
    /// What the search found, in the whole vault. Nil until it answered.
    private(set) var found: [SiteOffer]?
    var query = "" {
        didSet { search() }
    }

    /// The keys are open: Face ID or the passphrase let the person in.
    private(set) var isOpen = false
    /// The entry on its way.
    private(set) var working: String?
    var isAskingPassphrase = false
    var doubt: Doubt?
    var failure: String?

    @ObservationIgnored var answer: (Answer) -> Void = { _ in }
    @ObservationIgnored private let keyring = Keyring()
    @ObservationIgnored private var vault: Vault?
    @ObservationIgnored private var searching: Task<Void, Never>?
    /// The choice that waits for the passphrase.
    @ObservationIgnored private var waiting: (path: String, insists: Bool)?
    /// The screen is gone: what was on its way opens nothing any more.
    @ObservationIgnored private var isClosed = false

    init(_ need: Need, for identifiers: [ASCredentialServiceIdentifier], entry: String? = nil) {
        self.need = need
        self.entry = entry
        page = Self.page(of: identifiers)
    }

    /// Opens the store and finds the entries of the site. Decrypts nothing.
    func start() async {
        guard stage == .opening else { return }
        guard Places.hasStore, Keychain.contains(.secretKey) else {
            stage = .empty
            return
        }
        let site: Site? = if case .site(let site) = page, entry == nil { site } else { nil }
        do {
            let (vault, offers) = try await offMain { [keyring] in
                let vault = try Vault.openNative(
                    storePath: Places.path(Places.store),
                    dataDir: Places.path(Places.data),
                    keyring: keyring,
                    // It never syncs: the app does.
                    access: GitAccess(
                        sshPrivateKey: nil, sshPublicKey: nil, httpsUsername: nil, httpsToken: nil,
                        knownHosts: Places.path(Places.knownHosts), authorName: nil, authorEmail: nil, remotes: []
                    )
                )
                return (vault, try site.map { try vault.siteOffers(site: $0) } ?? [])
            }
            guard !isClosed else { return }
            self.vault = vault
            self.offers = offers.filter(suits)
            Task { await AutoFill.publishIfNone(from: vault) }
        } catch {
            failure = describe(error)
        }
        stage = .ready
    }

    private static func page(of identifiers: [ASCredentialServiceIdentifier]) -> Page {
        let sites = identifiers.filter { $0.type == .URL || $0.type == .domain }.map(\.identifier)
        guard !sites.isEmpty else { return .unnamed(identifiers.first?.displayName) }
        do {
            return .site(try Site(identifiers: sites))
        } catch {
            return .refused(error as? SiteRefused ?? .Malformed)
        }
    }

    /// "github.com", or the name of the app.
    var asker: String? {
        switch page {
        case .site(let site): site.host()
        case .unnamed(let name): name
        case .refused: nil
        }
    }

    // MARK: Looking

    /// An entry known to have no code is of no use to a page that wants one.
    private func suits(_ offer: SiteOffer) -> Bool {
        need == .password || offer.entry.hasOtp != false
    }

    private func search() {
        searching?.cancel()
        guard isOpen, let vault, !query.isEmpty else {
            found = nil
            return
        }
        let (page, query) = (page, query)
        searching = Task {
            // Two letters typed one after the other: the second is enough.
            try? await Task.sleep(for: .milliseconds(60))
            guard !Task.isCancelled else { return }
            let results = await offMain { Self.offers(of: vault, for: page, query: query) }
            // Another letter was typed meanwhile.
            guard !Task.isCancelled else { return }
            found = results.filter(suits)
        }
    }

    private nonisolated static func offers(of vault: Vault, for page: Page, query: String) -> [SiteOffer] {
        switch page {
        case .site(let site):
            (try? vault.searchOffers(site: site, query: query)) ?? []
        case .unnamed:
            unnamedOffers(among: (try? vault.entries()) ?? [], query: query)
        case .refused:
            []
        }
    }

    private nonisolated static func unnamedOffers(among entries: [Entry], query: String) -> [SiteOffer] {
        EntryIndex(paths: entries.map(\.path)).search(query: query).map {
            SiteOffer(entry: entries[Int($0.index)], fit: .unknown, address: nil)
        }
    }

    // MARK: Choosing

    /// Decrypts the entry chosen, once Face ID agreed, and hands it over.
    /// `insists`: the person was told that nothing says it is for this site.
    func choose(_ path: String, insists: Bool = false) async {
        guard working == nil, let vault else { return }
        failure = nil
        if !isOpen {
            waiting = (path, insists)
            await open()
            return
        }
        working = path
        defer { working = nil }
        do {
            guard let secret = try await read(path, from: vault, insists: insists) else { return }
            // The site is remembered: next time, above the keyboard.
            if insists { await AutoFill.publish(from: vault) }
            switch need {
            case .password:
                // An entry may hold recovery codes and no password.
                guard !secret.password.isEmpty else { throw NothingToCopy.field }
                answer(.password(user: secret.username ?? "", password: secret.password))
            case .code:
                answer(.code(try secret.oneTimeCode().code))
            }
        } catch {
            failure = describe(error)
        }
    }

    /// The secret, if this site may have it.
    private func read(_ path: String, from vault: Vault, insists: Bool) async throws -> SecretData? {
        switch page {
        case .refused:
            return nil
        case .unnamed:
            guard insists else {
                doubt = Doubt(id: path)
                return nil
            }
            return try await offMain { try vault.read(path: path) }
        case .site(let site):
            switch try await offMain({ try vault.readForSite(path: path, site: site, withoutAddress: insists) }) {
            case .allowed(let secret):
                return secret
            case .noAddress:
                doubt = Doubt(id: path)
            case .otherSite(let address):
                failure = String(localized: "\(path) is for \(address), not for \(site.host()). Chjave fills nothing here: this page may be a trap.")
            }
            return nil
        }
    }

    // MARK: Opening

    /// Face ID, or the passphrase when it is off or fails.
    func open() async {
        guard !isOpen, vault != nil, !isAskingPassphrase else { return }
        guard FaceID.isOn else {
            isAskingPassphrase = true
            return
        }
        do {
            let passphrase = try await FaceID.passphrase(reason: String(localized: "Fill from your vault"))
            try await open(passphrase: passphrase)
        } catch let error as LAError where [.userCancel, .appCancel, .systemCancel].contains(error.code) {
            // Not this one, then: opening for something else later must not
            // fill it.
            waiting = nil
            failure = describe(error)
        } catch let error as LAError where error.code == .userFallback {
            isAskingPassphrase = true
        } catch {
            failure = describe(error)
            isAskingPassphrase = true
        }
    }

    /// The way in when Face ID does not work: iOS only offers to try again.
    func askPassphrase() {
        failure = nil
        if let entry { waiting = (entry, false) }
        isAskingPassphrase = true
    }

    /// Closes the passphrase without giving it.
    func giveUpPassphrase() {
        waiting = nil
        isAskingPassphrase = false
    }

    /// With the passphrase as the person typed it: Face ID gives it next time.
    func open(typing passphrase: String) async throws {
        try await open(passphrase: passphrase)
        if isOpen { FaceID.keep(passphrase) }
    }

    /// Throws when the passphrase is not the right one.
    private func open(passphrase: String) async throws {
        guard !isClosed else { return }
        if keyring.secretKeys().isEmpty, let key = try Keychain.read(.secretKey) {
            _ = try keyring.importSecretKeys(data: key)
        }
        try await offMain { [keyring] in try keyring.unlock(passphrase: passphrase) }
        // Closed meanwhile: iOS may keep this process, and the keys with it.
        guard !isClosed else { return keyring.clear() }
        isOpen = true
        isAskingPassphrase = false
        failure = nil
        search()
        if let next = waiting {
            waiting = nil
            await choose(next.path, insists: next.insists)
        }
    }

    // MARK: The first time

    /// Reads the site of every entry, once, and gives them to iOS: they show
    /// above the keyboard from then on. False when the person did not open.
    func learnSites() async -> Bool {
        if !isOpen { await open() }
        guard isOpen, let vault else { return false }
        await AutoFill.update(from: vault, changed: [], isOpen: true)
        return true
    }

    /// Forgets the keys.
    func close() {
        isClosed = true
        searching?.cancel()
        keyring.clear()
        isOpen = false
        vault = nil
    }
}
