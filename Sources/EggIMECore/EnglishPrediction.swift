import Foundation

public final class EnglishPredictionEngine {
    private struct Entry {
        let word: String
        let key: String
        let frequency: Int
    }

    private let entries: [Entry]
    private let vocabulary: VocabularyStore
    private let usage: EnglishUsageMemory
    private let lock = NSLock()
    private var customWords: [String] = []
    private var customKeys = Set<String>()
    private var customRevision: String?

    /// These are an independently curated command vocabulary, not extracted Zing resources.
    public static let engineeringWords = """
    git github gitlab docker podman kubernetes kubectl k8s helm terraform ansible nginx apache redis postgresql mysql sqlite mongodb elasticsearch kafka rabbitmq grafana prometheus linux ubuntu debian bash zsh ssh scp
    sftp rsync curl wget grep rg sed awk find ls cd pwd mkdir rmdir rm cp mv cat less head tail touch chmod chown sudo tar gzip unzip zip ping dig lsof ps top kill
    brew apt npm npx pnpm yarn bun node nodejs python python3 pip pip3 uv poetry conda rust cargo rustc go java javac gradle maven swift swiftc clang gcc cmake make ninja
    javascript typescript graphql protobuf grpc http https json yaml toml sql api
    """.split(whereSeparator: \.isWhitespace).map(String.init)

    private static let engineeringKeys = Set(engineeringWords)
    private static let spellings: [String: String] = [
        "i": "I", "iphone": "iPhone", "ipad": "iPad", "ios": "iOS", "macos": "macOS",
        "javascript": "JavaScript", "typescript": "TypeScript", "github": "GitHub", "gitlab": "GitLab",
        "postgresql": "PostgreSQL", "mysql": "MySQL", "sqlite": "SQLite", "mongodb": "MongoDB",
        "graphql": "GraphQL", "grpc": "gRPC", "json": "JSON", "yaml": "YAML", "toml": "TOML",
        "http": "HTTP", "https": "HTTPS", "html": "HTML", "xml": "XML", "css": "CSS",
        "sql": "SQL", "api": "API", "sdk": "SDK", "url": "URL", "pdf": "PDF",
        "cpu": "CPU", "gpu": "GPU", "ram": "RAM", "ssd": "SSD", "usb": "USB",
        "openai": "OpenAI", "chatgpt": "ChatGPT", "wifi": "WiFi", "linux": "Linux",
        "ubuntu": "Ubuntu", "debian": "Debian", "android": "Android", "windows": "Windows"
    ]

    public init(resourceURL: URL = AppPaths.resources, userDirectory: URL = AppPaths.userDirectory,
                clock: @escaping () -> Date = Date.init) {
        vocabulary = VocabularyStore(directory: userDirectory)
        usage = EnglishUsageMemory(directory: userDirectory, clock: clock)
        entries = Self.loadDictionary(resourceURL: resourceURL)
        reloadUserWords()
    }

    public var dictionaryWordCount: Int { entries.count }
    public var lastMemoryError: String? { usage.lastPersistenceError }

    public func predict(prefix: String, limit: Int = 9, includeEngineering: Bool = false,
                        memoryEnabled: Bool = true) -> [String] {
        guard !prefix.isEmpty, limit > 0 else { return [] }
        refreshUserWordsIfNeeded()
        let key = prefix.lowercased()
        lock.lock()
        let userWords = customWords
        lock.unlock()
        var result: [String] = []
        var seen = Set<String>()
        for word in userWords where word.lowercased().hasPrefix(key) {
            if seen.insert(word.lowercased()).inserted { result.append(render(word, for: prefix, custom: true)) }
            if result.count >= limit { return result }
        }

        var matches: [Entry] = []
        var index = lowerBound(key)
        while index < entries.count, entries[index].key.hasPrefix(key), matches.count < 4_000 {
            matches.append(entries[index])
            index += 1
        }
        if includeEngineering {
            matches.append(contentsOf: Self.engineeringWords.filter { $0.hasPrefix(key) }.map {
                Entry(word: $0, key: $0, frequency: 12_711)
            })
        }
        let boosts = memoryEnabled ? usage.boosts(for: matches.map(\.word)) : [:]
        let ranked = matches.enumerated().sorted { a, b in
            if !boosts.isEmpty {
                let scoreA = log10(Double(max(a.element.frequency, 1))) + (boosts[a.element.word] ?? 0)
                let scoreB = log10(Double(max(b.element.frequency, 1))) + (boosts[b.element.word] ?? 0)
                if scoreA != scoreB { return scoreA > scoreB }
            } else if a.element.frequency != b.element.frequency {
                return a.element.frequency > b.element.frequency
            }
            return a.offset < b.offset
        }
        for item in ranked {
            guard seen.insert(item.element.key).inserted else { continue }
            result.append(render(item.element.word, for: prefix, custom: false))
            if result.count >= limit { break }
        }
        return result
    }

    public func isExactWord(_ word: String, includeEngineering: Bool = false) -> Bool {
        guard !word.isEmpty else { return false }
        refreshUserWordsIfNeeded()
        let key = word.lowercased()
        lock.lock()
        let userMatch = customKeys.contains(key)
        lock.unlock()
        if userMatch || (includeEngineering && Self.engineeringKeys.contains(key)) { return true }
        let index = lowerBound(key)
        return index < entries.count && entries[index].key == key
    }

    public func hasWord(withPrefix prefix: String, includeEngineering: Bool = false) -> Bool {
        guard !prefix.isEmpty else { return false }
        refreshUserWordsIfNeeded()
        let key = prefix.lowercased()
        lock.lock()
        let userMatch = customWords.contains { $0.lowercased().hasPrefix(key) }
        lock.unlock()
        if userMatch || (includeEngineering && Self.engineeringWords.contains(where: { $0.hasPrefix(key) })) { return true }
        let index = lowerBound(key)
        return index < entries.count && entries[index].key.hasPrefix(key)
    }

    public func recordUse(_ word: String) { usage.record(word) }
    public func resetUsageMemory() { usage.reset() }

    public func reloadUserWords() {
        let before = userFileRevision()
        let words = vocabulary.userWords
        let revision = userFileRevision()
        lock.lock(); defer { lock.unlock() }
        customWords = words
        customKeys = Set(words.map { $0.lowercased() })
        customRevision = before == revision ? revision : nil
    }

    private func refreshUserWordsIfNeeded() {
        let revision = userFileRevision()
        lock.lock()
        let changed = customRevision != revision
        lock.unlock()
        if changed { reloadUserWords() }
    }

    private func userFileRevision() -> String {
        guard let values = try? FileManager.default.attributesOfItem(atPath: vocabulary.userWordsURL.path) else { return "absent" }
        let modified = (values[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        return "\(modified)|\(values[.size] ?? "")|\(values[.systemFileNumber] ?? "")"
    }

    private func lowerBound(_ key: String) -> Int {
        var low = 0, high = entries.count
        while low < high {
            let middle = low + (high - low) / 2
            if entries[middle].key < key { low = middle + 1 } else { high = middle }
        }
        return low
    }

    private func render(_ word: String, for prefix: String, custom: Bool) -> String {
        if custom {
            if word != word.lowercased() { return word }
        } else if let fixed = Self.spellings[word.lowercased()] { return fixed }
        guard prefix.first?.isUppercase == true, let first = word.first else { return word }
        return String(first).uppercased() + word.dropFirst()
    }

    private static func loadDictionary(resourceURL: URL) -> [Entry] {
        let url = resourceURL.appendingPathComponent("English/words.tsv")
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        var words: [String: Entry] = [:]
        words.reserveCapacity(300_000)
        for line in text.split(whereSeparator: \.isNewline) {
            let parts = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard parts.count == 2, !parts[0].isEmpty, let frequency = Int(parts[1]), frequency > 0 else { continue }
            let word = String(parts[0])
            let key = word.lowercased()
            if let previous = words[key], previous.frequency >= frequency { continue }
            words[key] = Entry(word: word, key: key, frequency: frequency)
        }
        return words.values.sorted { $0.key < $1.key }
    }
}
