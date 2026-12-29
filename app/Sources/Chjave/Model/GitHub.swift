import AppKit
import ChjaveCore
import ChjaveKit
import Observation

/// What the sheets of a space ask GitHub, through its `gh` program.
enum GitHub {
    static func state() async throws -> GitHubState {
        try await offMain { try githubState() }
    }

    static func invitations() async throws -> [GitHubInvitation] {
        try await offMain { try githubInvitations() }
    }

    static func members(of repository: String) async throws -> [GitHubMember] {
        try await offMain { try githubMembers(repository: repository) }
    }

    static func invite(_ login: String, to repository: String) async throws {
        try await offMain { try githubInvite(repository: repository, login: login) }
    }

    static func remove(_ login: String, from repository: String) async throws {
        try await offMain { try githubRemove(repository: repository, login: login) }
    }

    /// Accepts an invitation. Gives the address of the repository.
    static func accept(_ invitation: GitHubInvitation) async throws -> String {
        try await offMain { try githubAccept(id: invitation.id, repository: invitation.repository) }
    }
}

/// Signing in to GitHub without leaving for the terminal: a code to paste on
/// a page of GitHub, in the browser. Its program keeps the session: Chjave
/// sees no password.
@MainActor
@Observable
final class GitHubSignInModel {
    /// The code to paste, for as long as GitHub waits for it.
    private(set) var code: String?
    private(set) var isStarting = false
    private(set) var failure: Failure?

    private let clipboard: ClipboardModel
    private var current: GitHubSignIn?
    private var isClosed = false

    init(clipboard: ClipboardModel) {
        self.clipboard = clipboard
    }

    /// Asks for a code, opens the page, and waits for the person. True once
    /// they are signed in.
    func start() async -> Bool {
        guard !isStarting, current == nil else { return false }
        failure = nil
        isStarting = true
        defer {
            current = nil
            code = nil
            isStarting = false
        }
        do {
            let signIn = try await offMain { try GitHubSignIn.start() }
            // The sheet was closed meanwhile: forgetting it ends it.
            guard !isClosed else { return false }
            current = signIn
            code = signIn.code()
            isStarting = false
            clipboard.copyCode(signIn.code())
            openPage()
            if try await offMain({ try signIn.wait() }) { return true }
            if !isClosed {
                failure = Failure(
                    label: .errorLabelGeneric, title: .spaceGithubSignInRefusedTitle,
                    detail: .spaceGithubSignInRefusedDetail)
            }
        } catch {
            failure = Failure(error)
        }
        return false
    }

    func openPage() {
        guard let address = current?.address(), let page = URL(string: address) else { return }
        #if DEBUG
            // Automated checks leave the browser alone.
            if ProcessInfo.processInfo.environment["CHJAVE_DEFAULTS_SUITE"] != nil { return }
        #endif
        NSWorkspace.shared.open(page)
    }

    /// The sheet left the screen: nobody waits any more.
    func close() {
        isClosed = true
        current?.cancel()
    }
}
