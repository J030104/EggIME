import Foundation

/// A local, append-only timeline. Backup names describe when a version was
/// set aside, not when it was first installed. No paths or typing data are saved.
public struct InstallHistory: Sendable {
    private struct Entry: Codable {
        let timestamp: String
        let from: String?
        let to: String
        let result: String

        var line: String {
            let versions = from.map { "\($0) → \(to)" } ?? to
            return "\(timestamp)   \(versions)   ·   \(result)"
        }
    }

    private let root: URL
    private var file: URL { root.appendingPathComponent("install-history.jsonl") }
    private static let lock = NSLock()

    public init(root: URL = AppPaths.userDirectory) { self.root = root.resolvingSymlinksInPath() }

    private static func formatter(_ format: String) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = format
        formatter.isLenient = false
        return formatter
    }

    private func backups() -> [Entry] {
        let directory = root.appendingPathComponent("Install Backups", isDirectory: true)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        let parse = Self.formatter("yyyyMMdd-HHmmss")
        let display = Self.formatter("yyyy-MM-dd HH:mm")
        return names.sorted().compactMap { name in
            guard name.range(of: #"^EggIME-[0-9]{8}-[0-9]{6}-[0-9]+\.app$"#, options: .regularExpression) != nil,
                  let time = parse.date(from: String(name.dropFirst(7).prefix(15))) else { return nil }
            let info = directory.appendingPathComponent(name).appendingPathComponent("Contents/Info.plist")
            guard info.resolvingSymlinksInPath().path == info.standardizedFileURL.path,
                  let data = try? Data(contentsOf: info),
                  let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
                  plist["CFBundleIdentifier"] as? String == "local.eggime.inputmethod.EggIME",
                  let version = plist["CFBundleShortVersionString"] as? String,
                  version.range(of: #"^[0-9]+(\.[0-9]+)+$"#, options: .regularExpression) != nil else { return nil }
            return Entry(timestamp: display.string(from: time), from: nil, to: version, result: "舊版備份")
        }
    }

    private func encode(_ entries: [Entry]) throws -> Data {
        let encoder = JSONEncoder()
        var data = Data()
        for entry in entries {
            data.append(try encoder.encode(entry))
            data.append(0x0a)
        }
        return data
    }

    public func seed(current: String, installed: Bool = false) {
        Self.lock.lock()
        defer { Self.lock.unlock() }
        let manager = FileManager.default
        guard !manager.fileExists(atPath: file.path) else { return }
        let initial = Entry(timestamp: Self.formatter("yyyy-MM-dd HH:mm").string(from: Date()),
                            from: nil, to: current, result: installed ? "安裝完成" : "開始記錄時的版本")
        do {
            try manager.createDirectory(at: root, withIntermediateDirectories: true)
            try encode(backups() + [initial]).write(to: file, options: .withoutOverwriting)
        } catch {
            // History is optional. Never block installation or overwrite an existing timeline.
        }
    }

    public func record(from: String, to: String, result: String) {
        seed(current: from)
        Self.lock.lock()
        defer { Self.lock.unlock() }
        let entry = Entry(timestamp: Self.formatter("yyyy-MM-dd HH:mm").string(from: Date()),
                          from: from, to: to, result: result)
        guard file.resolvingSymlinksInPath().path == file.standardizedFileURL.path,
              let handle = try? FileHandle(forWritingTo: file) else { return }
        defer { try? handle.close() }
        do {
            try handle.seekToEnd()
            try handle.write(contentsOf: encode([entry]))
        } catch { return }
    }

    public func lines() -> [String] {
        Self.lock.lock()
        defer { Self.lock.unlock() }
        guard file.resolvingSymlinksInPath().path == file.standardizedFileURL.path,
              let data = try? Data(contentsOf: file) else { return [] }
        let decoder = JSONDecoder()
        return String(decoding: data, as: UTF8.self).split(separator: "\n").reversed().compactMap {
            (try? decoder.decode(Entry.self, from: Data($0.utf8)))?.line
        }
    }
}
