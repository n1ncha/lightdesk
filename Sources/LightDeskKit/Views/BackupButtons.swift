import SwiftUI
import UniformTypeIdentifiers

/// A backup file as the Files app sees it.
struct BackupFile: FileDocument {
    static let readableContentTypes: [UTType] = [.json]
    let data: Data

    init(data: Data) { self.data = data }

    init(configuration: ReadConfiguration) throws {
        guard let contents = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        data = contents
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

/// Saves the whole show to a file, and brings one back.
struct BackupButtons: View {
    @Environment(AppModel.self) private var model
    @State private var file: BackupFile?
    @State private var isExporting = false
    @State private var isImporting = false
    @State private var isListing = false
    @State private var found: Show?
    @State private var message: String?

    var body: some View {
        HStack {
            Button { startBackup() } label: { Label("Save backup", systemImage: "square.and.arrow.up") }
                .fileExporter(isPresented: $isExporting, document: file, contentType: .json, defaultFilename: fileName) { result in
                    switch result {
                    case .success: message = model.show.songs.contains { $0.audioFile != nil }
                        ? "Backup saved. Music files aren't in it, so keep them in Files too." : "Backup saved."
                    case .failure(let error): message = "The backup wasn't saved. \(error.localizedDescription)"
                    }
                }
                .alert("Backup", isPresented: isPresented($message)) {
                    Button("OK") {}
                } message: {
                    Text(message ?? "")
                }
            Button { isImporting = true } label: { Label("Restore backup", systemImage: "arrow.counterclockwise") }
                .fileImporter(isPresented: $isImporting, allowedContentTypes: [.json]) { result in
                    read(result)
                }
                .alert("Restore this backup?", isPresented: isPresented($found)) {
                    Button("Restore", role: .destructive) {
                        if let found { model.restore(found) }
                    }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text(summary)
                }
            Button { isListing = true } label: { Label("Automatic backups", systemImage: "clock.arrow.circlepath") }
                .sheet(isPresented: $isListing) { AutoBackupSheet() }
        }
        .buttonStyle(.bordered)
    }

    private var fileName: String {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM-dd HH.mm"
        return "LightDesk backup \(format.string(from: Date()))"
    }

    private var summary: String {
        guard let found else { return "" }
        return "It has \(found.scenes.count) scenes, \(found.songs.count) songs and \(found.fixtures.count) lights. They will replace the \(model.show.scenes.count) scenes, \(model.show.songs.count) songs and \(model.show.fixtures.count) lights in the app now."
    }

    private func isPresented<T>(_ value: Binding<T?>) -> Binding<Bool> {
        Binding(get: { value.wrappedValue != nil }, set: { if !$0 { value.wrappedValue = nil } })
    }

    private func startBackup() {
        do {
            file = BackupFile(data: try model.state.show.backupData())
            isExporting = true
        } catch {
            message = "The backup couldn't be made. \(error.localizedDescription)"
        }
    }

    private func read(_ result: Result<URL, Error>) {
        do {
            let url = try result.get()
            // Files outside the app can only be read between these two calls.
            let hasAccess = url.startAccessingSecurityScopedResource()
            defer { if hasAccess { url.stopAccessingSecurityScopedResource() } }
            found = try Show(backup: Data(contentsOf: url))
        } catch {
            message = "That file couldn't be opened as a LightDesk backup. Nothing was changed."
        }
    }
}
