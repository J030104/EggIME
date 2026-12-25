import Foundation
import Testing
@testable import EggIMECore

struct InstallHistoryTests {
    @Test func importsOnlyDatedEggIMEBackupsOnce() throws {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? manager.removeItem(at: root) }
        func backup(_ name: String, _ version: String, id: String = "local.eggime.inputmethod.EggIME") throws {
            let contents = root.appendingPathComponent("Install Backups/\(name).app/Contents")
            try manager.createDirectory(at: contents, withIntermediateDirectories: true)
            let data = try PropertyListSerialization.data(fromPropertyList: [
                "CFBundleIdentifier": id, "CFBundleShortVersionString": version
            ], format: .binary, options: 0)
            try data.write(to: contents.appendingPathComponent("Info.plist"))
        }
        try backup("EggIME-20261225-230741-123", "1.2.5")
        try backup("EggIME-20261102-004119-2535", "0.1.0")
        try backup("EggIME-20261225-230742-124", "9.9.9", id: "other.app")
        try backup("EggIME-20261302-000000-999", "9.8.7")
        try backup("EggIME-unknown", "9.8.6")
        let history = InstallHistory(root: root)
        history.seed(current: "1.2.6")
        try manager.removeItem(at: root.appendingPathComponent("Install Backups"))
        history.seed(current: "1.2.7")
        let events = history.lines()
        try #require(events.count == 3)
        #expect(events[0].contains("1.2.6") && events[0].contains("開始記錄"))
        #expect(events[1].contains("2026-12-25 23:07") && events[1].contains("1.2.5"))
        #expect(events[2].contains("0.1.0") && events[2].contains("備份"))
        #expect(!events.joined().contains("首次安裝"))
    }

    @Test func updatesAndRollbacksAreAppendOnlyAndNewestFirst() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let history = InstallHistory(root: root)
        #expect(history.lines().isEmpty)
        history.record(from: "1.2.6", to: "1.2.7", result: "完成")
        history.record(from: "1.2.7", to: "1.2.5", result: "切換失敗")
        let events = InstallHistory(root: root).lines()
        try #require(events.count == 3)
        #expect(events[0].contains("1.2.7 → 1.2.5") && events[0].contains("切換失敗"))
        #expect(events[1].contains("1.2.6 → 1.2.7") && events[1].contains("完成"))
        #expect(events[2].contains("1.2.6"))
    }
}
