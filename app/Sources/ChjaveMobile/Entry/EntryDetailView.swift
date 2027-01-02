import ChjaveCore
import ChjaveKit
import SwiftUI

/// Everything an account holds, on one screen: password, username, address,
/// 2FA code, recovery codes, notes. Each line copies with one touch; the two most frequent
/// copies sit under the thumb.
struct EntryDetailView: View {
    @Environment(PhoneVault.self) private var vault
    @Environment(\.dismiss) private var dismiss
    /// Where the entry is: it changes when the entry is renamed or moved.
    @State private var path: String

    @State private var secret: SecretData?
    @State private var failure: String?
    @State private var reveal = Reveal()
    /// Apart from the password: looking for a code does not show it.
    @State private var recoveryReveal = Reveal()
    @State private var isEditing = false
    /// Wide enough for its two words, at any size of text.
    @ScaledMetric private var codeWidth = 130.0

    init(path: String) {
        _path = State(initialValue: path)
    }

    var body: some View {
        Group {
            if let secret {
                fields(secret)
            } else if let failure {
                ContentUnavailableView {
                    Label("Cannot open this entry", image: "Icons/warn")
                } description: {
                    Text(failure)
                }
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(Color.paper)
        .navigationTitle(Text(verbatim: name))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                VStack(spacing: 1) {
                    if !folder.isEmpty {
                        SystemLabel(verbatim: folder)
                    }
                    Text(verbatim: name)
                        .font(.inter(17, weight: .semibold, relativeTo: .headline))
                        .foregroundStyle(.ink)
                }
            }
            if secret != nil {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Edit") { isEditing = true }
                }
            }
        }
        .sheet(isPresented: $isEditing) {
            if let secret {
                EntryEditor(mode: .edit(path: path, secret: secret)) { newPath in
                    guard !newPath.isEmpty else {
                        dismiss()
                        return
                    }
                    path = newPath
                    Task { await load() }
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if let secret {
                actions(secret)
            }
        }
        .task { await load() }
        .onChange(of: vault.news) { _, news in
            // Changed on another device, renamed or deleted there.
            guard let news, news.mayConcern(path) || vault.entry(at: path) == nil else { return }
            Task { await load() }
        }
        .whenLeft {
            reveal.hide()
            recoveryReveal.hide()
        }
    }

    private func load() async {
        do {
            secret = try await vault.read(path)
            failure = nil
        } catch {
            // What was there before may no longer be true.
            secret = nil
            failure =
                if case VaultError.KeyMissing = error, vault.waitingKey(in: vault.space(of: folder)) != nil {
                    String(localized: "Someone in the space has to check your key first: call them.")
                } else {
                    describe(error)
                }
        }
    }

    // MARK: Fields

    private func fields(_ secret: SecretData) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                FieldRow(label: "Password") {
                    FieldText(field: .password, secret: secret, isRevealed: reveal.isOn)
                        .font(.mono(17, weight: .regular, relativeTo: .body))
                        .foregroundStyle(.ink)
                } trailing: {
                    // An entry may hold recovery codes and no password.
                    if !secret.password.isEmpty {
                        IconButton(icon: reveal.isOn ? .Icons.eyeoff : .Icons.eye, label: reveal.isOn ? "Hide the password" : "Reveal the password") {
                            reveal.toggle(for: Preferences.revealLifetime)
                        }
                        IconButton(icon: .Icons.copy, label: "Copy the password") {
                            vault.copy(secret.password, as: .password, of: path)
                        }
                    }
                }
                if let username = secret.username?.nonBlank {
                    FieldRow(label: "Username") {
                        Text(verbatim: username)
                            .font(.inter(17))
                            .foregroundStyle(.ink)
                            .textSelection(.enabled)
                    } trailing: {
                        IconButton(icon: .Icons.copy, label: "Copy the username") {
                            vault.copy(username, as: .username, of: path)
                        }
                    }
                }
                if let url = secret.url?.nonBlank {
                    FieldRow(label: "Address") {
                        Text(verbatim: url)
                            .font(.inter(17))
                            .foregroundStyle(.ink)
                            .lineLimit(2)
                    } trailing: {
                        if let link = Self.link(url) {
                            Link(destination: link) {
                                Icon(.Icons.ext)
                                    .foregroundStyle(.ink)
                                    .frame(width: 44, height: 44)
                            }
                            .accessibilityLabel(Text("Open the site"))
                        }
                        IconButton(icon: .Icons.copy, label: "Copy the address") {
                            vault.copy(url, as: .address, of: path)
                        }
                    }
                }
                if let uri = secret.otpUri?.nonBlank {
                    OtpField(uri: uri, path: path)
                }
                if !secret.recovery.isEmpty {
                    RecoveryList(path: path, secret: $secret, reveal: recoveryReveal)
                }
                if !secret.notes.isEmpty {
                    FieldRow(label: "Notes") {
                        Text(verbatim: secret.notes)
                            .font(.inter(16))
                            .foregroundStyle(.ink)
                    } trailing: {
                        // Copied by hand, they would leave for the Mac and
                        // stay: they often hold secrets.
                        IconButton(icon: .Icons.copy, label: "Copy the notes") {
                            vault.copy(secret.notes, as: .notes, of: path)
                        }
                    }
                }
                NavigationLink(value: Route.history(path)) {
                    HStack(spacing: 12) {
                        Icon(.Icons.history)
                        Text("History")
                            .font(.inter(17))
                        Spacer()
                        Icon(.Icons.right, size: 14)
                            .foregroundStyle(.tertiaryInk)
                    }
                    .foregroundStyle(.ink)
                    .padding(.horizontal, 20)
                    .frame(minHeight: 52)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                Rule()
                HStack {
                    SystemLabel(verbatim: "\(path).gpg", color: .tertiaryInk)
                    Spacer()
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 16)
            }
        }
    }

    private func actions(_ secret: SecretData) -> some View {
        HStack(spacing: 8) {
            Button("Copy the password") {
                vault.copy(secret.password, as: .password, of: path)
            }
            .buttonStyle(.chjave)
            .disabled(secret.password.isEmpty)
            if OtpCode.from(secret.otpUri) != nil {
                Button("2FA code") {
                    if let code = OtpCode.from(secret.otpUri) {
                        vault.copy(code.code, as: .code, of: path)
                    }
                }
                .buttonStyle(.chjave(.secondary))
                .frame(maxWidth: codeWidth)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .background(Color.paper)
        .overlay(alignment: .top) { Rule() }
    }

    private var name: String { FolderTree.name(of: path) }
    private var folder: String { FolderTree.parent(of: path) }

    /// "github.com" opens as "https://github.com".
    static func link(_ address: String) -> URL? {
        let trimmed = address.trimmingCharacters(in: .whitespaces)
        if trimmed.contains("://") { return URL(string: trimmed) }
        return URL(string: "https://\(trimmed)")
    }
}
