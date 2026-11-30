import Foundation

private enum MemoryDisk {
    static func load<T: Decodable>(_ type: T.Type, from url: URL) -> T? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }
    static func save<T: Encodable>(_ value: T, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try encoder.encode(value).write(to: url, options: .atomic)
    }
    static func decayed(_ score: Double, from updated: TimeInterval, now: TimeInterval, halfLife: TimeInterval) -> Double {
        guard score.isFinite, score > 0, updated.isFinite, now.isFinite else { return 0 }
        return score * exp2(-max(0, now - updated) / halfLife)
    }
    static func increment(_ count: Int) -> Int { count < Int.max ? max(0, count) + 1 : Int.max }
    static func day(_ timestamp: TimeInterval) -> Int { Int(floor(timestamp / 86_400)) }
}

/// An independent store; disabling or resetting it never removes manually entered English words.
final class EnglishUsageMemory {
    private struct Entry: Codable {
        var score: Double
        var updated: TimeInterval
    }
    private let file: URL
    private let clock: () -> Date
    private let lock = NSLock()
    private var entries: [String: Entry]
    private var error: String?

    init(directory: URL, clock: @escaping () -> Date) {
        self.file = directory.appendingPathComponent("english-usage.json")
        self.clock = clock
        entries = MemoryDisk.load([String: Entry].self, from: file) ?? [:]
        entries = entries.filter { !$0.key.isEmpty && $0.value.score.isFinite && $0.value.score >= 0 && $0.value.updated.isFinite }
    }

    func record(_ word: String) {
        let key = word.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !key.isEmpty else { return }
        lock.lock(); defer { lock.unlock() }
        let now = clock().timeIntervalSince1970
        let old = entries[key]
        let score = old.map { MemoryDisk.decayed($0.score, from: $0.updated, now: now, halfLife: 1_814_400) } ?? 0
        entries[key] = Entry(score: score + 1, updated: now)
        if entries.count > 3_000 {
            let retained = entries.sorted { $0.value.updated == $1.value.updated ? $0.key < $1.key : $0.value.updated > $1.value.updated }.prefix(3_000)
            entries = Dictionary(uniqueKeysWithValues: retained.map { ($0.key, $0.value) })
        }
        persist()
    }

    func boosts(for words: [String]) -> [String: Double] {
        lock.lock(); defer { lock.unlock() }
        let now = clock().timeIntervalSince1970
        var result: [String: Double] = [:]
        for word in words {
            guard let entry = entries[word.lowercased()] else { continue }
            let boost = min(3, 0.8 * MemoryDisk.decayed(entry.score, from: entry.updated, now: now, halfLife: 1_814_400))
            if boost > 0 { result[word] = boost }
        }
        return result
    }

    var lastPersistenceError: String? { lock.lock(); defer { lock.unlock() }; return error }
    func reset() { lock.lock(); defer { lock.unlock() }; entries.removeAll(); persist() }
    private func persist() {
        do { try MemoryDisk.save(entries, to: file); error = nil }
        catch { self.error = error.localizedDescription }
    }
}

/// Phrase-selection preferences use a 60-day half-life and require repeated use on two day buckets.
public final class ChineseSelectionMemory {
    private struct Entry: Codable {
        var score: Double
        var updated: TimeInterval
        var lastDay: Int
        var days: Int
        var uses: Int
    }
    private let file: URL
    private let clock: () -> Date
    private let lock = NSLock()
    private var entries: [String: [String: Entry]]
    private var error: String?

    public init(directory: URL = AppPaths.userDirectory, clock: @escaping () -> Date = Date.init) {
        self.file = directory.appendingPathComponent("chinese-selection.json")
        self.clock = clock
        entries = MemoryDisk.load([String: [String: Entry]].self, from: file) ?? [:]
        entries = entries.mapValues { $0.filter { !$0.key.isEmpty && $0.value.score.isFinite && $0.value.updated.isFinite && $0.value.days >= 0 && $0.value.uses >= 0 } }
    }

    public func record(reading: String, value: String) {
        guard reading.contains("-"), !value.isEmpty else { return }
        lock.lock(); defer { lock.unlock() }
        let now = clock().timeIntervalSince1970
        let day = MemoryDisk.day(now)
        var choices = entries[reading] ?? [:]
        for key in Array(choices.keys) where key != value {
            guard var entry = choices[key] else { continue }
            entry.score = max(0, decayed(entry, now: now) - 1)
            entry.updated = now
            entry.uses = max(0, entry.uses - 1)
            choices[key] = entry
        }
        var selected = choices[value] ?? Entry(score: 0, updated: now, lastDay: day, days: 0, uses: 0)
        selected.score = decayed(selected, now: now) + 1
        selected.updated = now
        selected.uses = MemoryDisk.increment(selected.uses)
        if selected.days == 0 || selected.lastDay != day { selected.days = MemoryDisk.increment(selected.days) }
        selected.lastDay = day
        choices[value] = selected
        entries[reading] = choices
        trimIfNeeded(now: now)
        persist()
    }

    public func boosts(reading: String) -> [String: Double] {
        lock.lock(); defer { lock.unlock() }
        let now = clock().timeIntervalSince1970
        return activeBoosts(choices: entries[reading] ?? [:], now: now)
    }

    /// Takes one clock snapshot so every reading uses the same decay instant.
    public func allBoosts() -> [String: [String: Double]] {
        lock.lock(); defer { lock.unlock() }
        let now = clock().timeIntervalSince1970
        var result: [String: [String: Double]] = [:]
        for (reading, choices) in entries where !reading.isEmpty {
            let boosts = activeBoosts(choices: choices, now: now)
            if !boosts.isEmpty { result[reading] = boosts }
        }
        return result
    }

    private func activeBoosts(choices: [String: Entry], now: TimeInterval) -> [String: Double] {
        var result: [String: Double] = [:]
        for (word, entry) in choices {
            let score = decayed(entry, now: now)
            if entry.uses >= 3 && entry.days >= 2 && score >= 1 {
                result[word] = min(0.9, 0.3 + 0.1 * max(score - 3, 0))
            }
        }
        return result
    }

    public var lastPersistenceError: String? { lock.lock(); defer { lock.unlock() }; return error }
    public func reset() { lock.lock(); defer { lock.unlock() }; entries.removeAll(); persist() }

    private func decayed(_ entry: Entry, now: TimeInterval) -> Double {
        MemoryDisk.decayed(entry.score, from: entry.updated, now: now, halfLife: 5_184_000)
    }
    private func trimIfNeeded(now: TimeInterval) {
        guard entries.values.reduce(0, { $0 + $1.count }) > 3_000 else { return }
        let groups = entries.sorted {
            let a = $0.value.values.map { decayed($0, now: now) }.max() ?? 0
            let b = $1.value.values.map { decayed($0, now: now) }.max() ?? 0
            return a == b ? $0.key < $1.key : a > b
        }
        var retained: [String: [String: Entry]] = [:]
        var count = 0
        for group in groups {
            if count >= 3_000 { break }
            retained[group.key] = group.value
            count += group.value.count
        }
        entries = retained
    }
    private func persist() {
        do { try MemoryDisk.save(entries, to: file); error = nil }
        catch { self.error = error.localizedDescription }
    }
}

/// Whole-sentence recall. The string interface stores no inferred pronunciation metadata.
public final class SentenceMemory {
    private struct Entry: Codable {
        var text: String
        var score: Double
        var updated: TimeInterval
        var lastDay: Int
        var days: Int
        var uses: Int
    }
    private struct Unit {
        let text: String
        let word: Bool
        let end: String.Index
    }
    private let file: URL
    private let clock: () -> Date
    private let lock = NSLock()
    private var entries: [String: Entry]
    private var error: String?

    public init(directory: URL = AppPaths.userDirectory, clock: @escaping () -> Date = Date.init) {
        self.file = directory.appendingPathComponent("sentences.json")
        self.clock = clock
        entries = MemoryDisk.load([String: Entry].self, from: file) ?? [:]
        entries = entries.filter { !$0.value.text.isEmpty && $0.value.score.isFinite && $0.value.updated.isFinite && $0.value.days >= 0 && $0.value.uses >= 0 }
    }

    public func record(_ sentence: String) {
        let text = sentence.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Self.units(text).count >= 3 else { return }
        lock.lock(); defer { lock.unlock() }
        let now = clock().timeIntervalSince1970
        let day = MemoryDisk.day(now)
        let key = text.lowercased()
        var entry = entries[key] ?? Entry(text: text, score: 0, updated: now, lastDay: day, days: 0, uses: 0)
        entry.text = text
        entry.score = decayed(entry, now: now) + 1
        entry.updated = now
        entry.uses = MemoryDisk.increment(entry.uses)
        if entry.days == 0 || entry.lastDay != day { entry.days = MemoryDisk.increment(entry.days) }
        entry.lastDay = day
        entries[key] = entry
        if entries.count > 1_000 {
            let retained = entries.sorted {
                let a = decayed($0.value, now: now), b = decayed($1.value, now: now)
                return a == b ? $0.key < $1.key : a > b
            }.prefix(1_000)
            entries = Dictionary(uniqueKeysWithValues: retained.map { ($0.key, $0.value) })
        }
        persist()
    }

    /// Returns the remaining suffix, preserving the learned sentence's spacing and punctuation.
    public func continuations(prefix: String, limit: Int = 3) -> [String] {
        guard limit > 0 else { return [] }
        let prefixUnits = Self.units(prefix)
        guard prefixUnits.count >= 2 else { return [] }
        lock.lock(); defer { lock.unlock() }
        let now = clock().timeIntervalSince1970
        var matches: [(String, Double, TimeInterval)] = []
        for entry in entries.values {
            let score = decayed(entry, now: now)
            guard entry.uses >= 3, entry.days >= 1, score >= 1 else { continue }
            let units = Self.units(entry.text)
            guard units.count > prefixUnits.count else { continue }
            let matchesPrefix = zip(prefixUnits, units).allSatisfy { a, b in
                a.word == b.word && (a.word ? a.text.lowercased() == b.text.lowercased() : a.text == b.text)
            }
            guard matchesPrefix else { continue }
            var end = units[prefixUnits.count - 1].end
            // Whitespace already typed after the last matched unit has been consumed too.
            if let last = prefixUnits.last {
                for character in prefix[last.end...] {
                    guard character.isWhitespace, end < entry.text.endIndex, entry.text[end].isWhitespace else { break }
                    end = entry.text.index(after: end)
                }
            }
            let suffix = String(entry.text[end...])
            if !suffix.isEmpty { matches.append((suffix, score, entry.updated)) }
        }
        matches.sort {
            if $0.1 != $1.1 { return $0.1 > $1.1 }
            if $0.2 != $1.2 { return $0.2 > $1.2 }
            return $0.0 < $1.0
        }
        var seen = Set<String>()
        return matches.compactMap { seen.insert($0.0).inserted ? $0.0 : nil }.prefix(limit).map { $0 }
    }

    public var lastPersistenceError: String? { lock.lock(); defer { lock.unlock() }; return error }
    public func reset() { lock.lock(); defer { lock.unlock() }; entries.removeAll(); persist() }
    private func decayed(_ entry: Entry, now: TimeInterval) -> Double {
        MemoryDisk.decayed(entry.score, from: entry.updated, now: now, halfLife: 5_184_000)
    }
    private func persist() {
        do { try MemoryDisk.save(entries, to: file); error = nil }
        catch { self.error = error.localizedDescription }
    }
    private static func units(_ text: String) -> [Unit] {
        var result: [Unit] = []
        var wordStart: String.Index?
        var index = text.startIndex
        func appendWord(endingAt end: String.Index) {
            if let start = wordStart {
                result.append(Unit(text: String(text[start..<end]), word: true, end: end))
                wordStart = nil
            }
        }
        while index < text.endIndex {
            let character = text[index]
            let next = text.index(after: index)
            let letterOrDigit = character.isASCII && (character.isLetter || character.isNumber)
            let internalConnector = (character == "'" || character == "-") && wordStart != nil && next < text.endIndex && text[next].isASCII && text[next].isLetter
            if letterOrDigit || internalConnector {
                if wordStart == nil { wordStart = index }
            } else {
                appendWord(endingAt: index)
                if !character.isWhitespace { result.append(Unit(text: String(character), word: false, end: next)) }
            }
            index = next
        }
        appendWord(endingAt: text.endIndex)
        return result
    }
}
