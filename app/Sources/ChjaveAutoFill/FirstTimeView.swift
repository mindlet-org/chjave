import ChjaveKit
import SwiftUI

/// What iOS shows once Chjave is turned on in its settings. The names of the
/// entries are given at once; their sites are inside the encrypted files, so
/// they are read here, once, after Face ID.
struct FirstTimeView: View {
    @Bindable var model: FillModel
    let done: () -> Void

    @State private var isLearning = false
    /// Read once: it asks the keychain.
    @State private var usesFaceID = FaceID.isOn

    var body: some View {
        Group {
            switch model.stage {
            case .opening:
                Color.paper
            case .empty:
                VStack(spacing: 0) {
                    Refusal(title: "No vault yet", text: "Open Chjave once.")
                    Button("OK", action: done)
                        .buttonStyle(.chjave)
                        .padding(20)
                }
            case .ready:
                ready
            }
        }
        .background(Color.paper)
        .task { await model.start() }
        .sheet(isPresented: passphraseShown) {
            PassphraseSheet(model: model)
                .presentationDetents([.medium])
        }
        // The passphrase opened the vault: what waited for it goes on.
        .onChange(of: model.isOpen) { _, isOpen in
            if isOpen, !isLearning { Task { await prepare() } }
        }
    }

    private var ready: some View {
        VStack(alignment: .leading, spacing: 20) {
            Mark(size: 48)
            StepTitle(
                title: "Chjave fills your passwords.",
                text: "To offer the right entry above the keyboard, Chjave reads the site of each one. Once, on this iPhone."
            )
            if let failure = model.failure { Notice(text: failure) }
            Spacer()
            VStack(spacing: 0) {
                Button {
                    Task { await prepare() }
                } label: {
                    if isLearning {
                        ProgressView()
                    } else if usesFaceID {
                        Label {
                            Text("Read the sites")
                        } icon: {
                            Icon(.Icons.faceid)
                        }
                    } else {
                        Text("Read the sites")
                    }
                }
                .buttonStyle(.chjave)
                Button("Later", action: done)
                    .buttonStyle(.textLink)
            }
            .disabled(isLearning)
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func prepare() async {
        isLearning = true
        defer { isLearning = false }
        if await model.learnSites() { done() }
    }

    private var passphraseShown: Binding<Bool> {
        Binding { model.isAskingPassphrase } set: { if !$0 { model.giveUpPassphrase() } }
    }
}
