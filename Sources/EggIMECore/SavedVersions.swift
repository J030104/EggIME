import Foundation

/// Private copies only. The installer must recheck the signature after restoring
/// Payload to a temporary EggIME.app and before changing the active installation.
public struct SavedVersions: Sendable {
    public struct Entry: Sendable {
        public let app: URL
        public let version: String
        public let build: String
        public let pinned: Bool
        fileprivate let savedAt: Date
    }

    private struct Record: Codable {
        let savedAt: Date
        let pinned: Bool
    }

    private let root: URL
    private var fm: FileManager { .default }

    public init(root: URL = AppPaths.userDirectory.appendingPathComponent("Saved Versions", isDirectory: true)) {
        self.root = root.standardizedFileURL
    }

    private func checkPath(_ url: URL) throws {
        var cursor = url
        guard cursor.isFileURL, cursor.path != "/" else { throw UpdateError.package }
        while cursor.path != "/" {
            // macOS uses these system aliases in temporary directory URLs.
            if cursor.path == "/var" || cursor.path == "/tmp" { break }
            if (try? fm.destinationOfSymbolicLink(atPath: cursor.path)) != nil { throw UpdateError.package }
            cursor.deleteLastPathComponent()
        }
    }

    private func identity(_ app: URL) throws -> (String, String) {
        let info = app.appendingPathComponent("Contents/Info.plist")
        try checkPath(info)
        let data = try Data(contentsOf: info)
        guard let plist = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              plist["CFBundleIdentifier"] as? String == "local.eggime.inputmethod.EggIME",
              let version = plist["CFBundleShortVersionString"] as? String,
              let build = plist["CFBundleVersion"] as? String,
              version.range(of: #"^[0-9]+\.[0-9]+\.[0-9]+\z"#, options: .regularExpression) != nil,
              build.range(of: #"^[0-9]+(\.[0-9]+)*\z"#, options: .regularExpression) != nil
        else { throw UpdateError.package }
        return (version, build)
    }

    private func entry(in folder: URL) throws -> Entry {
        guard UUID(uuidString: folder.lastPathComponent) != nil else { throw UpdateError.package }
        let metadata = folder.appendingPathComponent("saved.json")
        try checkPath(metadata)
        let record = try JSONDecoder().decode(Record.self, from: Data(contentsOf: metadata))
        let app = folder.appendingPathComponent("Payload", isDirectory: true)
        let (version, build) = try identity(app)
        return Entry(app: app, version: version, build: build, pinned: record.pinned, savedAt: record.savedAt)
    }

    public func list() -> [Entry] {
        guard (try? checkPath(root)) != nil,
              let folders = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)
        else { return [] }
        return folders.compactMap { try? entry(in: $0) }.sorted { $0.savedAt > $1.savedAt }
    }

    public func save(_ app: URL, pinned: Bool) throws {
        try checkPath(root)
        let (version, build) = try identity(app)
        let source = app.resolvingSymlinksInPath().path + "/"
        guard !root.resolvingSymlinksInPath().path.hasPrefix(source), root.path != app.path else { throw UpdateError.package }
        try fm.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        if let existing = list().first(where: { $0.version == version && $0.build == build }) {
            let metadata = existing.app.deletingLastPathComponent().appendingPathComponent("saved.json")
            let record = Record(savedAt: Date(), pinned: pinned || existing.pinned)
            try JSONEncoder().encode(record).write(to: metadata, options: .atomic)
            return
        }

        let id = UUID().uuidString
        let staging = root.appendingPathComponent(".staging-" + id, isDirectory: true)
        try fm.createDirectory(at: staging, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: staging) }
        let payload = staging.appendingPathComponent("Payload", isDirectory: true)
        try fm.copyItem(at: app, to: payload)
        // Preserve the runtime's relative library links but reject links that
        // escape the saved copy, including links that point back to the source.
        let base = payload.resolvingSymlinksInPath().path + "/"
        var failure: Error?
        guard let items = fm.enumerator(at: payload, includingPropertiesForKeys: [.isSymbolicLinkKey],
                                      errorHandler: { _, error in failure = error; return false })
        else { throw UpdateError.package }
        for case let url as URL in items {
            guard try url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == true else { continue }
            let target = try fm.destinationOfSymbolicLink(atPath: url.path)
            guard !target.hasPrefix("/"), fm.fileExists(atPath: url.path),
                  url.resolvingSymlinksInPath().path.hasPrefix(base) else { throw UpdateError.package }
        }
        if let failure { throw failure }
        let record = Record(savedAt: Date(), pinned: pinned)
        try JSONEncoder().encode(record).write(to: staging.appendingPathComponent("saved.json"), options: .atomic)
        try fm.moveItem(at: staging, to: root.appendingPathComponent(id, isDirectory: true))
    }

    public func trim(keeping: Int) throws {
        try checkPath(root)
        guard keeping >= 0 else { throw UpdateError.package }
        for old in list().filter({ !$0.pinned }).dropFirst(keeping) { try remove(old) }
    }

    public func remove(_ entry: Entry) throws {
        try checkPath(root)
        guard let current = list().first(where: { $0.app == entry.app }),
              current.version == entry.version, current.build == entry.build,
              current.pinned == entry.pinned, current.savedAt == entry.savedAt else { throw UpdateError.package }
        try fm.removeItem(at: current.app.deletingLastPathComponent())
    }
}
