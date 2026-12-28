import ChjaveCore
import ChjaveKit
import SwiftUI

/// A 2FA setup that came from outside: iOS opens Chjave with the
/// `otpauth://` address of a site, when the person chose it in the settings
/// under "Set Up Codes In".
struct ReceivedCode: Identifiable {
    let id = UUID()
    let uri: String
}

/// Where the code goes: an entry the vault has, found by the name of the
/// site, or a new one. Then the code of the moment, which the site asks for.
struct ReceivedCodeView: View {
    @Environment(PhoneVault.self) private var vault
    @Environment(\.dismiss) private var dismiss
    let received: ReceivedCode

    @State private var query = ""
    @State private var hasSuggested = false
    /// Where it was added.
    @State private var destination: String?
    /// An entry that has a code already.
    @State private var replacing: String?
    @State private var isCreating = false
    @State private var saving = Work()

    var body: some View {
        NavigationStack {
            Group {
                if let code = OtpCode.from(received.uri) {
                    if let destination { added(to: destination) } else { choice(code) }
                } else {
                    ContentUnavailableView(
                        "This is not a 2FA setup", image: "Icons/warn",
                        description: Text("Chjave understands the codes that change every 30 seconds.")
                    )
                }
            }
            .background(Color.paper)
            .navigationTitle("Add a 2FA code")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if destination == nil {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel", role: .cancel) { dismiss() }
                    }
                }
            }
        }
        .sheet(isPresented: $isCreating) {
            EntryEditor(mode: .new(draft)) { destination = $0 }
        }
        .failureAlert("Not saved", saving)
        .interactiveDismissDisabled(saving.isRunning)
    }

    // MARK: Choosing

    private func choice(_ code: OtpCode) -> some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 4) {
                    SystemLabel("Recognized")
                    Text(verbatim: EntryField.otpName(received.uri))
                        .font(.inter(20, weight: .semibold, relativeTo: .title3))
                        .foregroundStyle(.ink)
                }
                .padding(.vertical, 6)
                .listRowBackground(Color.paper)
                Button {
                    isCreating = true
                } label: {
                    Label {
                        Text("New entry")
                    } icon: {
                        Icon(.Icons.plus)
                    }
                    .font(.inter(17))
                    .foregroundStyle(.ink)
                }
                .listRowBackground(Color.paper)
            }
            Section {
                ForEach(hits, id: \.entry.path) { hit in
                    Button {
                        Task { await add(to: hit.entry.path) }
                    } label: {
                        EntryRow(hit: hit)
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(Color.paper)
                }
            } header: {
                SystemLabel("Add to an entry")
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: Text("Search an entry"))
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        .disabled(saving.isRunning)
        // The vault may have opened just now, its names still on their way.
        .onChange(of: vault.entries, initial: true) { suggest(code) }
        .confirmationDialog(
            Text("Replace the 2FA code of \(replacing ?? "")?"),
            isPresented: Binding { replacing != nil } set: { if !$0 { replacing = nil } },
            titleVisibility: .visible,
            presenting: replacing
        ) { path in
            Button("Replace", role: .destructive) { Task { await add(to: path, replaces: true) } }
        } message: { _ in
            Text("The Git history keeps the old one.")
        }
    }

    private var hits: [SearchHit] {
        guard query.nonBlank != nil else {
            return vault.entries.map { SearchHit(entry: $0, namePositions: [], folderPositions: []) }
        }
        return searchEntries(entries: vault.entries, query: query)
    }

    /// Searches the name of the site, once, when that finds something.
    private func suggest(_ code: OtpCode) {
        guard !hasSuggested, !vault.entries.isEmpty else { return }
        hasSuggested = true
        guard query.isEmpty, let issuer = code.issuer?.nonBlank,
            !searchEntries(entries: vault.entries, query: issuer).isEmpty
        else { return }
        query = issuer
    }

    /// The new entry, with what the site said of itself.
    private var draft: EntryDraft {
        let code = OtpCode.from(received.uri)
        var draft = EntryDraft()
        draft.name = (code?.issuer?.nonBlank ?? "").lowercased().replacing("/", with: "-")
        draft.fields.username = code?.account?.nonBlank ?? ""
        draft.fields.otp = received.uri
        return draft
    }

    private func add(to path: String, replaces: Bool = false) async {
        await saving.completes {
            var draft = EntryDraft(path: path, secret: try await vault.read(path))
            guard replaces || draft.fields.otp.nonBlank == nil else {
                replacing = path
                return
            }
            draft.fields.otp = received.uri
            try await vault.update(path, draft.secret, movingTo: path)
            destination = path
        }
    }

    // MARK: Added

    private func added(to path: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            StepTitle(title: "Added to \(FolderTree.name(of: path)).", text: "Type this code on the site to finish.")
                .padding(20)
            Rule()
            OtpField(uri: received.uri, path: path)
            Spacer()
            Button("Done") { dismiss() }
                .buttonStyle(.chjave)
                .padding(20)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
