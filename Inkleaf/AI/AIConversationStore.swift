import Foundation

struct AIConversationStore {
    private let rootDirectory: URL?

    /// An injected root stands in for Documents/Notebooks, not for an individual notebook.
    init(rootDirectory: URL? = nil) {
        self.rootDirectory = rootDirectory
    }

    func load(notebookID: UUID) -> [AIConversation] {
        guard let data = try? Data(contentsOf: fileURL(for: notebookID)),
              let conversations = try? JSONDecoder().decode([AIConversation].self, from: data) else {
            return []
        }
        return conversations
    }

    func save(_ conversations: [AIConversation], notebookID: UUID, isReadOnlyDocument: Bool) throws {
        guard !isReadOnlyDocument else { return }
        let file = fileURL(for: notebookID)
        let data = try JSONEncoder().encode(conversations)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: file, options: .atomic)
    }

    func fileURL(for notebookID: UUID) -> URL {
        let directory = rootDirectory?.appendingPathComponent("\(notebookID.uuidString).inkleaf", isDirectory: true)
            ?? NotebookStore.directory(for: notebookID)
        return directory.appendingPathComponent("ai_sessions.json")
    }
}
