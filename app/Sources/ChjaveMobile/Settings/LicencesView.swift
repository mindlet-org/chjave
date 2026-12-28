import ChjaveKit
import SwiftUI

/// The licences Chjave owes: its own, those of the typefaces and of the
/// libraries inside the core. The texts travel with the app.
struct LicencesView: View {
    var body: some View {
        Form {
            Section {
                text(verbatim: "Chjave", detail: "GNU GPL 3.0", file: "LICENSE")
                text("Typefaces", detail: "SIL Open Font License 1.1", file: "OFL.txt")
                text("Libraries", detail: "OpenSSL, libgit2, rPGP…", file: "Libraries.txt")
            }
        }
        .scrollContentBackground(.hidden)
        .background(Color.paper)
        .navigationTitle("Licences")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func text(_ title: LocalizedStringKey, detail: String, file: String) -> some View {
        row(Text(title), detail: detail, file: file)
    }

    private func text(verbatim title: String, detail: String, file: String) -> some View {
        row(Text(verbatim: title), detail: detail, file: file)
    }

    private func row(_ title: Text, detail: String, file: String) -> some View {
        NavigationLink {
            LicenceText(title: title, file: file)
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                title.font(.inter(17))
                Text(verbatim: detail)
                    .font(.inter(14))
                    .foregroundStyle(.secondaryInk)
            }
        }
    }
}

/// One text, whole. Cut in paragraphs, so that only those in sight are drawn:
/// the libraries fill hundreds of pages.
private struct LicenceText: View {
    let title: Text
    let file: String
    @State private var paragraphs: [String] = []

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                ForEach(paragraphs.indices, id: \.self) { index in
                    Text(verbatim: paragraphs[index])
                        .font(.mono(11, weight: .regular))
                        .foregroundStyle(.ink)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(20)
        }
        .background(Color.paper)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            let file = file
            paragraphs = (try? await offMain { try Self.read(file) }) ?? []
        }
    }

    private nonisolated static func read(_ file: String) throws -> [String] {
        guard let url = Bundle.main.url(forResource: file, withExtension: nil) else { return [] }
        return try String(contentsOf: url, encoding: .utf8)
            .components(separatedBy: "\n\n")
            .map { $0.trimmingCharacters(in: .newlines) }
            .filter { !$0.isEmpty }
    }
}
