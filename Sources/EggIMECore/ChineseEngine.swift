import Foundation
import EggEngineBridge

public struct ChineseEngineNode: Codable, Equatable {
    public var text: String
    public var reading: String
    public var span: Int
    public var pinned: Bool
    public init(text: String, reading: String, span: Int, pinned: Bool) {
        self.text = text; self.reading = reading; self.span = span; self.pinned = pinned
    }
}

public struct ChineseEngineState: Codable, Equatable {
    public var readings: [String]
    public var cursor: Int
    public var nodes: [ChineseEngineNode]
    public var text: String { nodes.map(\.text).joined() }
    public init(readings: [String] = [], cursor: Int = 0, nodes: [ChineseEngineNode] = []) {
        self.readings = readings; self.cursor = cursor; self.nodes = nodes
    }
}

public struct EngineCandidate: Codable, Equatable {
    public var text: String
    public var reading: String
    public var index: Int
    public init(text: String, reading: String, index: Int) {
        self.text = text; self.reading = reading; self.index = index
    }
}

public final class ChineseEngine {
    private let handle: OpaquePointer?
    private let lock = NSLock()

    public init(dataURL: URL, userPhrasesURL: URL? = nil, excludedURL: URL? = nil) {
        handle = dataURL.path.withCString { dataPath in
            if let userPhrasesURL {
                return userPhrasesURL.path.withCString { userPath in
                    if let excludedURL {
                        return excludedURL.path.withCString { HEEngineCreate(dataPath, userPath, $0) }
                    }
                    return HEEngineCreate(dataPath, userPath, nil)
                }
            }
            if let excludedURL {
                return excludedURL.path.withCString { HEEngineCreate(dataPath, nil, $0) }
            }
            return HEEngineCreate(dataPath, nil, nil)
        }
    }

    deinit { HEEngineDestroy(handle) }

    private func synchronized<T>(_ operation: () -> T) -> T {
        lock.lock(); defer { lock.unlock() }
        return operation()
    }

    private func decode<T: Decodable>(_ pointer: UnsafeMutablePointer<CChar>?, as: T.Type) -> T? {
        guard let pointer else { return nil }
        defer { HEEngineFreeString(pointer) }
        let data = Data(bytes: pointer, count: strlen(pointer))
        return try? JSONDecoder().decode(T.self, from: data)
    }

    public var isReady: Bool { synchronized { HEEngineIsReady(handle) != 0 } }
    public var state: ChineseEngineState {
        synchronized { decode(HEEngineCopyStateJSON(handle), as: ChineseEngineState.self) ?? ChineseEngineState() }
    }
    public func canRead(_ reading: String) -> Bool {
        synchronized { reading.withCString { HEEngineCanRead(handle, $0) != 0 } }
    }
    @discardableResult public func insert(_ reading: String) -> Bool {
        synchronized { reading.withCString { HEEngineInsert(handle, $0) != 0 } }
    }
    public func clear() { synchronized { HEEngineClear(handle) } }
    public func moveCursor(to position: Int) {
        synchronized { HEEngineMoveCursor(handle, Int32(clamping: position)) }
    }
    public func backspace() -> Bool { synchronized { HEEngineBackspace(handle) != 0 } }
    public func deleteForward() -> Bool { synchronized { HEEngineDeleteForward(handle) != 0 } }
    public func candidates() -> [EngineCandidate] {
        synchronized { decode(HEEngineCopyCandidatesJSON(handle), as: [EngineCandidate].self) ?? [] }
    }
    public func selectCandidate(at index: Int, pinned: Bool = true) -> Bool {
        synchronized { HEEngineSelectCandidate(handle, Int32(clamping: index), pinned ? 1 : 0) != 0 }
    }
    public func lookup(_ reading: String, limit: Int = 100) -> [EngineCandidate] {
        synchronized {
            reading.withCString {
                decode(HEEngineCopyLookupJSON(handle, $0, Int32(clamping: limit)), as: [EngineCandidate].self) ?? []
            }
        }
    }
    public func associatedPhrases(prefix: String, readings: [String]) -> [String] {
        synchronized {
            guard let data = try? JSONEncoder().encode(readings), let json = String(data: data, encoding: .utf8) else { return [] }
            return prefix.withCString { prefixPointer in
                json.withCString { decode(HEEngineCopyAssociatedJSON(handle, prefixPointer, $0), as: [String].self) ?? [] }
            }
        }
    }
    public func restore(readings: [String], pinned: [Int: String], cursor: Int) {
        synchronized {
            let payload = RestorePayload(readings: readings, pinned: Dictionary(uniqueKeysWithValues: pinned.map { (String($0.key), $0.value) }), cursor: cursor)
            guard let data = try? JSONEncoder().encode(payload), let json = String(data: data, encoding: .utf8) else { return }
            json.withCString { _ = HEEngineRestoreJSON(handle, $0) }
        }
    }
    public func reloadVocabulary() { synchronized { HEEngineReloadVocabulary(handle) } }
    public func setPreferenceBoosts(_ boosts: [String: [String: Double]]) {
        synchronized {
            guard let data = try? JSONEncoder().encode(boosts), let json = String(data: data, encoding: .utf8) else { return }
            json.withCString { _ = HEEngineSetPreferenceBoostsJSON(handle, $0) }
        }
    }

    // Diagnostics are kept out of the public typing interface; no personal phrase text is logged.
    var diagnostics: [String] {
        synchronized { decode(HEEngineCopyDiagnosticsJSON(handle), as: [String].self) ?? [] }
    }
    private struct RestorePayload: Encodable {
        let readings: [String]
        let pinned: [String: String]
        let cursor: Int
    }
}
