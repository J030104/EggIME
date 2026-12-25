import Foundation
import Testing
@testable import EggIMECore

struct SavedVersionsTests {
    private let fm = FileManager.default

    private func makeApp(_ base: URL, _ v: String, build: String = "10",
                         id: String = "local.eggime.inputmethod.EggIME") throws -> URL {
        let app = base.appendingPathComponent(UUID().uuidString + ".app", isDirectory: true)
        let contents = app.appendingPathComponent("Contents", isDirectory: true)
        try fm.createDirectory(at: contents, withIntermediateDirectories: true)
        let info = ["CFBundleIdentifier": id, "CFBundleShortVersionString": v, "CFBundleVersion": build]
        let data = try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
        try data.write(to: contents.appendingPathComponent("Info.plist"))
        return app
    }

    @Test func retentionPinningAndRemoval() throws {
        let base = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: base) }
        let versions = SavedVersions(root: base.appendingPathComponent("versions"))
        let one = try makeApp(base, "1.1.0")
        try versions.save(one, pinned: false)
        let original = try #require(versions.list().first)
        #expect(original.app.pathExtension != "app")
        try versions.save(one, pinned: true)
        try versions.save(one, pinned: false)
        #expect(versions.list().count == 1)
        #expect(throws: UpdateError.self) { try versions.remove(original) }
        try versions.save(makeApp(base, "1.2.0"), pinned: false)
        try versions.save(makeApp(base, "1.2.0", build: "11"), pinned: false)
        try versions.trim(keeping: 1)
        #expect(versions.list().map(\.build) == ["11", "10"])
        try versions.trim(keeping: 0)
        let pinned = try #require(versions.list().first)
        #expect(versions.list().count == 1)
        #expect(pinned.pinned && pinned.version == "1.1.0")
        try versions.remove(pinned)
        #expect(versions.list().isEmpty)
        #expect(fm.fileExists(atPath: one.path))
    }

    @Test func rejectsMalformedBundlesAndEscapingLinks() throws {
        let base = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: base) }
        let root = base.appendingPathComponent("versions")
        let versions = SavedVersions(root: root)
        for invalid in [try makeApp(base, "1.2.3", id: "other"), try makeApp(base, "1.2.x"),
                        try makeApp(base, "1.2.3", build: "../4")] {
            #expect(throws: UpdateError.self) { try versions.save(invalid, pinned: true) }
        }
        let app = try makeApp(base, "1.2.7")
        let outside = base.appendingPathComponent("outside")
        try fm.createDirectory(at: outside, withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: root, withDestinationURL: outside)
        #expect(throws: UpdateError.self) { try versions.save(app, pinned: false) }
        #expect(try fm.contentsOfDirectory(atPath: outside.path).isEmpty)
        try fm.removeItem(at: root)
        try fm.createSymbolicLink(at: app.appendingPathComponent("unsafe"), withDestinationURL: outside)
        #expect(throws: UpdateError.self) { try versions.save(app, pinned: true) }
        #expect(versions.list().isEmpty)
        try fm.removeItem(at: app.appendingPathComponent("unsafe"))
        try fm.createSymbolicLink(atPath: app.appendingPathComponent("link").path,
                                  withDestinationPath: "Contents/Info.plist")
        try versions.save(app, pinned: true)
        let entry = try #require(versions.list().first)
        try fm.moveItem(at: entry.app, to: outside.appendingPathComponent("original"))
        try fm.createSymbolicLink(at: entry.app, withDestinationURL: outside.appendingPathComponent("original"))
        #expect(versions.list().isEmpty)
        #expect(throws: UpdateError.self) { try versions.remove(entry) }
        #expect(fm.fileExists(atPath: outside.appendingPathComponent("original/Contents/Info.plist").path))
    }
}
