import ChjaveCore
import Foundation
import Testing

@testable import ChjaveKit

struct ConflictDraftTests {
    private let mine = Version.at(100, by: "Ada")
    private let theirs = Version.at(200, by: "Camille")

    private func item(_ mine: SecretData?, _ theirs: SecretData?, base: SecretData? = nil) -> ConflictDraft.Item {
        ConflictDraft.Item(
            conflict: Conflict(path: "site", mine: self.mine, theirs: self.theirs, base: base.map { _ in self.mine }),
            mine: mine, theirs: theirs, base: base)
    }

    @Test func aFieldOneSideChangedTakesThatSide() {
        let draft = ConflictDraft([
            item(
                .with(password: "new", username: "old"), .with(password: "old", username: "new"),
                base: .with(password: "old", username: "old"))
        ])
        #expect(draft.lines.map(\.field) == [.password, .username])
        #expect(draft.settlements == [Settlement(path: "site", secret: .with(password: "new", username: "new"))])
        #expect(draft.theirsAuthor == "Camille")
    }

    @Test func otherwiseTheLatestChangeWins() {
        let draft = ConflictDraft([item(.with(password: "a", notes: "same"), .with(password: "b", notes: "same"))])
        #expect(draft.choice(for: .init(path: "site", field: .password)) == .theirs)
        #expect(draft.items[0].sames == [.notes])
        #expect(draft.settlements[0].secret?.password == "b")
    }

    @Test func aCodeUsedOnEitherSideIsUsed() {
        let mine = SecretData.with(password: "a", recovery: [.code("1111", used: "2027-01-02"), .code("2222")])
        let theirs = SecretData.with(password: "b", recovery: [.code("1111"), .code("2222", used: "2027-01-03")])
        let both = [RecoveryCode.code("1111", used: "2027-01-02"), .code("2222", used: "2027-01-03")]
        var draft = ConflictDraft([item(mine, theirs)])
        // The same codes: nobody is asked.
        #expect(draft.lines.map(\.field) == [.password])
        #expect(draft.settlements[0].secret?.recovery == both)
        draft.choose(.mine, for: draft.lines[0])
        #expect(draft.settlements[0].secret?.recovery == both)
    }

    @Test func aDeletedEntryIsKeptUntilSomeoneSaysOtherwise() {
        let line = ConflictDraft.Line(path: "site", field: nil)
        var draft = ConflictDraft([item(nil, .with(password: "b"))])
        #expect(draft.lines == [line])
        #expect(draft.settlements == [Settlement(path: "site", secret: .with(password: "b"))])
        draft.choose(.mine, for: line)
        #expect(draft.settlements == [Settlement(path: "site", secret: nil)])

        let other = ConflictDraft([item(.with(password: "a"), nil)])
        #expect(other.settlements == [Settlement(path: "site", secret: .with(password: "a"))])
    }

    @Test func aChoiceOnlyTouchesItsLine() {
        var draft = ConflictDraft([item(.with(password: "a", username: "x"), .with(password: "b", username: "y"))])
        draft.choose(.mine, for: .init(path: "site", field: .password))
        draft.choose(.mine, for: .init(path: "elsewhere", field: .password))
        #expect(draft.settlements[0].secret == .with(password: "a", username: "y"))
    }
}

struct SyncStateTests {
    private func status(
        upstream: String? = "origin/main", ahead: UInt32 = 0, uncommitted: UInt32 = 0, lastSync: UInt64? = nil
    ) -> SyncStatus {
        SyncStatus(
            isRepository: true, upstream: upstream, remoteUrl: nil, branch: "main", ahead: ahead, behind: 0,
            uncommitted: uncommitted, lastSync: lastSync)
    }

    @Test func spacesAddUpToOneStore() {
        let spaces = [
            Space(folder: "", status: status(upstream: nil, ahead: 1)),
            Space(folder: "vela", status: status(ahead: 2, uncommitted: 1, lastSync: 50)),
            Space(folder: "nordlys", status: status(lastSync: 20)),
        ]
        #expect(spaces.status?.ahead == 3)
        #expect(spaces.status?.uncommitted == 1)
        #expect(spaces.status?.upstream == "origin/main")
        #expect(spaces.status?.lastSync == 20)
        #expect(spaces.folders == ["vela", "nordlys"])
        #expect(spaces.space(of: "vela/clients/aurore") == "vela")
        #expect(spaces.space(of: "velax") == "")
        #expect([Space]().status == nil)
    }

    @Test func theBadgeSaysOneThing() {
        #expect(SyncBadge(nil, .idle) == .localOnly)
        #expect(SyncBadge(status(upstream: nil), .syncing) == .localOnly)
        #expect(SyncBadge(status(), .idle) == .upToDate)
        #expect(SyncBadge(status(ahead: 2), .idle) == .toSend(2))
        #expect(SyncBadge(status(ahead: 2), .offline) == .offline(waiting: 2))
        #expect(SyncBadge(status(), SyncActivity(VaultError.Conflict)) == .conflict)
        #expect(SyncBadge(status(), SyncActivity(CancellationError())) == .failed)
    }

    @Test func theWorstSpaceSpeaksForAll() {
        #expect([SyncActivity.idle, .offline, .conflict, .failed(.NoRemote)].worst == .conflict)
        #expect([SyncActivity.offline, .failed(.NoRemote)].worst == .failed(.NoRemote))
        #expect([SyncActivity]().worst == .idle)
    }

    @Test func newsNamesTheEntriesThatChanged() {
        let news = SyncNews(commits: [
            .said("Edit site: password", in: "vela"), .said("Edit vela/site: password"), .said("Rename mail to post"),
        ])
        #expect(news.changedEntries == ["vela/site", "post"])
        #expect(news.mayConcern("vela/site"))
        #expect(!news.mayConcern("bank"))
    }

    @Test func aChangeThatNamesNoEntryMayConcernAnyOfThem() {
        // What `pass edit` writes, and an import.
        #expect(SyncNews(commits: [.said("Edit password for bank using vim.")]).mayConcern("bank"))
        #expect(SyncNews(commits: [.said("Import 38 entries")]).mayConcern("bank"))
    }
}

struct JournalTests {
    @Test func whatWaitsComesFirstThenEachDay() {
        let day: UInt64 = 86_400
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        let journal = Journal(
            history: [
                .said("Add mail", id: "waits", at: 3 * day + 5),
                .said("Add site", id: "today", by: "Camille", at: 3 * day + 4),
                .said("Add old", id: "yesterday", at: 2 * day),
            ],
            unsent: ["waits"], author: "Ada", calendar: calendar)

        #expect(journal.pending.map(\.id) == ["waits"])
        #expect(journal.days.map { $0.lines.map(\.id) } == [["today"], ["yesterday"]])
        #expect(journal.lines.map(\.isMine) == [true, false, true])
        #expect(journal.pending[0].rowId != journal.pending[0].id)
        #expect(journal.lines[1].change.path == "site")
    }

    @Test func aSpaceThatNeverLeavesSaysSo() {
        let journal = Journal(
            history: [.said("Add vela/site", in: "vela")], unsent: [], author: nil,
            localSpaces: ["vela"])
        #expect(journal.lines.map(\.staysHere) == [true])
        #expect(journal.lines.map(\.isMine) == [false])
    }
}
