import Foundation

public enum VocabularyStoreError: LocalizedError {
    case invalidSnippetShortcut(String)
    case emptySnippet
    public var errorDescription: String? {
        switch self {
        case .invalidSnippetShortcut(let value):
            return "快捷鍵「\(value)」須為 1–16 個半形英文字母或數字。"
        case .emptySnippet:
            return "快捷文字的內容不可留白。"
        }
    }
}

/// The editable vocabulary is deliberately separate from learned preferences.
public final class VocabularyStore {
    public let directory: URL
    private let fileManager: FileManager
    private let lock = NSLock()

    public init(directory: URL = AppPaths.userDirectory, fileManager: FileManager = .default) {
        self.directory = directory
        self.fileManager = fileManager
    }

    public var snippets: [SnippetEntry] {
        lock.lock(); defer { lock.unlock() }
        guard let data = try? Data(contentsOf: file("snippets.json")),
              let decoded = try? JSONDecoder().decode([SnippetEntry].self, from: data) else { return [] }
        return decoded
    }

    public func saveSnippets(_ entries: [SnippetEntry]) throws {
        var cleaned: [SnippetEntry] = []
        for var entry in entries {
            entry.shortcut = entry.shortcut.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !entry.shortcut.isEmpty, entry.shortcut.count <= 16,
                  entry.shortcut.utf8.allSatisfy({ (48...57).contains($0) || (97...122).contains($0) }) else {
                throw VocabularyStoreError.invalidSnippetShortcut(entry.shortcut)
            }
            guard !entry.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw VocabularyStoreError.emptySnippet
            }
            cleaned.append(entry)
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(cleaned)
        try write(data, to: "snippets.json")
    }

    public func filteredSnippets(_ filter: String) -> [SnippetEntry] {
        let key = filter.lowercased()
        return snippets.filter { key.isEmpty || $0.shortcut.lowercased().hasPrefix(key) }
    }

    public var userWords: [String] { readLines("user-words.txt") }
    public var userPhrases: [String] { readLines("user-phrases.txt") }
    public var excludedPhrases: [String] { readLines("excluded-phrases.txt") }

    public func saveUserWords(_ words: [String]) throws { try saveLines(words, to: "user-words.txt", ignoreCase: true) }
    public func saveUserPhrases(_ phrases: [String]) throws { try saveLines(phrases, to: "user-phrases.txt") }
    public func saveExcludedPhrases(_ phrases: [String]) throws { try saveLines(phrases, to: "excluded-phrases.txt") }

    public var userWordsURL: URL { file("user-words.txt") }
    private func file(_ name: String) -> URL { directory.appendingPathComponent(name) }

    private func readLines(_ name: String) -> [String] {
        lock.lock(); defer { lock.unlock() }
        guard let text = try? String(contentsOf: file(name), encoding: .utf8) else { return [] }
        return Self.normalizedLines([text], ignoreCase: name == "user-words.txt")
    }

    private func saveLines(_ lines: [String], to name: String, ignoreCase: Bool = false) throws {
        let normalized = Self.normalizedLines(lines, ignoreCase: ignoreCase)
        let text = normalized.isEmpty ? "" : normalized.joined(separator: "\n") + "\n"
        try write(Data(text.utf8), to: name)
    }

    private static func normalizedLines(_ lines: [String], ignoreCase: Bool) -> [String] {
        var seen = Set<String>()
        return lines.flatMap { $0.components(separatedBy: .newlines) }.compactMap { line in
            let value = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !value.isEmpty else { return nil }
            let key = ignoreCase ? value.lowercased() : value
            return seen.insert(key).inserted ? value : nil
        }
    }

    private func write(_ data: Data, to name: String) throws {
        lock.lock()
        do {
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
            try data.write(to: file(name), options: .atomic)
            lock.unlock()
        } catch {
            lock.unlock()
            throw error
        }
        NotificationCenter.default.post(name: .eggIMEVocabularyChanged, object: self)
    }
}

public extension Notification.Name {
    static let eggIMEVocabularyChanged = Notification.Name("EggIMEVocabularyChanged")
}
