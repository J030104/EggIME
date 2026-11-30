import Foundation
import Testing
@testable import EggIMECore

struct SettingsTests {
    @Test func outputScriptDefaultsToTraditionalAndPersistsExplicitChoice() throws {
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer {try? FileManager.default.removeItem(at:folder)}
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        let url=folder.appendingPathComponent("settings.json")
        try Data(#"{"smartModeEnabled":true}"#.utf8).write(to:url)
        let store=SettingsStore(url:url)
        #expect(!store.value.simplifiedOutput)
        store.update{$0.simplifiedOutput=true}
        #expect(SettingsStore(url:url).value.simplifiedOutput)
        store.reset()
        #expect(!SettingsStore(url:url).value.simplifiedOutput)
    }

    @Test func testSpacingDefaultsAndPersistence() throws {
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer {try? FileManager.default.removeItem(at:folder)}
        let url=folder.appendingPathComponent("settings.json")
        let store=SettingsStore(url:url)
        #expect(!store.value.autoSpaceBetweenChineseAndEnglish)
        #expect(!store.value.spaceAfterEnglishCompletion)
        store.update{$0.autoSpaceBetweenChineseAndEnglish=true}
        #expect(SettingsStore(url:url).value.autoSpaceBetweenChineseAndEnglish)
        #expect(!SettingsStore(url:url).value.spaceAfterEnglishCompletion)
        store.reset()
        #expect(!SettingsStore(url:url).value.autoSpaceBetweenChineseAndEnglish)
    }
}
