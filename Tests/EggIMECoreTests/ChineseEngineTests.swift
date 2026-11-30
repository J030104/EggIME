import Foundation
import Testing
@testable import EggIMECore

@Suite(.serialized)
struct ChineseEngineTests {
    private var dataURL: URL { AppPaths.resources.appendingPathComponent("Data/data.txt") }
    private func engine() -> ChineseEngine { ChineseEngine(dataURL: dataURL) }
    private func temporaryFolder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("eggime-chinese-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @Test func testDictionaryCompositionAndInvalidReading() {
        let engine = engine()
        #expect(engine.isReady)
        #expect(engine.canRead("ㄋㄧˇ"))
        #expect(!(engine.canRead("not-a-reading")))
        #expect(!(engine.insert("not-a-reading")))
        #expect(engine.state.readings.isEmpty)
        #expect(engine.insert("ㄋㄧˇ"))
        #expect(engine.insert("ㄏㄠˇ"))
        #expect(engine.state.text == "你好")
        #expect(engine.state.readings == ["ㄋㄧˇ", "ㄏㄠˇ"])
        #expect(engine.state.cursor == 2)
        #expect(engine.state.nodes.first?.span == 2)
    }

    @Test func testMultiCharacterCandidateOverrideAndPinnedRestore() throws {
        let engine = engine()
        engine.restore(readings: ["ㄋㄧㄢˊ", "ㄓㄨㄥ"], pinned: [:], cursor: 2)
        let choices = engine.candidates()
        let choice = try #require(choices.first { $0.text == "年中" && $0.reading == "ㄋㄧㄢˊ-ㄓㄨㄥ" })
        #expect(engine.selectCandidate(at: choice.index))
        #expect(engine.state.text == "年中")
        let node = try #require(engine.state.nodes.first)
        #expect(node.span == 2)
        #expect(node.pinned)
        #expect(!(engine.selectCandidate(at: -1)))
        #expect(!(engine.selectCandidate(at: 100_000)))

        let fresh = self.engine()
        fresh.restore(readings: engine.state.readings, pinned: [0: "年中"], cursor: 1)
        #expect(fresh.state.text == "年中")
        #expect(fresh.state.cursor == 1)
        #expect(fresh.state.nodes == engine.state.nodes)
    }

    @Test func testSingleCharacterOverrideSurvivesFurtherComposition() throws {
        let engine = engine()
        #expect(engine.insert("ㄋㄧˇ"))
        let selected = try #require(engine.candidates().first { $0.text == "妳" })
        #expect(engine.selectCandidate(at: selected.index))
        #expect(engine.insert("ㄏㄠˇ"))
        #expect(engine.state.text == "妳好")
        #expect(engine.state.nodes.first?.pinned == true)
        #expect(engine.state.nodes.first?.span == 1)
    }

    @Test func testSuggestedOverrideDoesNotBecomeManualPin() throws {
        let engine = engine()
        engine.restore(readings: ["ㄋㄧㄢˊ", "ㄓㄨㄥ"], pinned: [:], cursor: 2)
        var choice = try #require(engine.candidates().first { $0.text == "年中" && $0.reading == "ㄋㄧㄢˊ-ㄓㄨㄥ" })
        #expect(engine.selectCandidate(at: choice.index, pinned: false))
        #expect(engine.state.text == "年中")
        #expect(engine.state.nodes.allSatisfy { !$0.pinned })
        choice = try #require(engine.candidates().first { $0.text == "年中" && $0.reading == "ㄋㄧㄢˊ-ㄓㄨㄥ" })
        #expect(engine.selectCandidate(at: choice.index))
        #expect(engine.state.nodes.first?.pinned ?? false)
        choice = try #require(engine.candidates().first { $0.text == "年中" && $0.reading == "ㄋㄧㄢˊ-ㄓㄨㄥ" })
        #expect(engine.selectCandidate(at: choice.index, pinned: false))
        #expect(engine.state.nodes.allSatisfy { !$0.pinned })
    }

    @Test func testPreferenceBoostChangesDefaultWithoutManualPin() {
        let engine = engine()
        let reading = "ㄋㄧㄢˊ-ㄓㄨㄥ"
        engine.restore(readings: ["ㄋㄧㄢˊ", "ㄓㄨㄥ"], pinned: [:], cursor: 1)
        let baseline = engine.state
        #expect(baseline.text == "年終")
        engine.setPreferenceBoosts([reading: ["年中": 0.5]])
        #expect(engine.state.text == "年中")
        #expect(engine.state.readings == baseline.readings)
        #expect(engine.state.cursor == 1)
        #expect(engine.state.nodes.allSatisfy { !$0.pinned })
        #expect(engine.lookup(reading).first?.text == "年中")
        engine.setPreferenceBoosts([:])
        #expect(engine.state == baseline)
        #expect(engine.lookup(reading).first?.text == "年終")
        engine.setPreferenceBoosts([reading: ["年中": .nan]])
        #expect(engine.state == baseline)
    }

    @Test func testPreferenceBoostRebuildPreservesManualPinsAndCursor() {
        let engine = engine()
        engine.restore(readings: ["ㄋㄧˇ", "ㄏㄠˇ"], pinned: [0: "妳"], cursor: 1)
        let before = engine.state
        engine.setPreferenceBoosts(["ㄋㄧˇ": ["你": 0.9], "ㄋㄧˇ-ㄏㄠˇ": ["你好": 0.9]])
        #expect(engine.state == before)
        #expect(engine.state.text == "妳好")
        #expect(engine.state.nodes.first?.pinned == true)
        engine.restore(readings: ["ㄋㄧㄢˊ", "ㄓㄨㄥ"], pinned: [0: "年終"], cursor: 2)
        engine.setPreferenceBoosts(["ㄋㄧㄢˊ-ㄓㄨㄥ": ["年中": 0.5]])
        #expect(engine.state.text == "年終")
        #expect(engine.state.nodes.first?.pinned == true)
        #expect(engine.state.cursor == 2)
    }

    @Test func testCursorInsertionAndBothDeletionDirections() {
        let engine = engine()
        engine.restore(readings: ["ㄋㄧˇ", "ㄏㄠˇ", "ㄇㄚ˙"], pinned: [:], cursor: 1)
        #expect(engine.insert("ㄉㄜ˙"))
        #expect(engine.state.readings == ["ㄋㄧˇ", "ㄉㄜ˙", "ㄏㄠˇ", "ㄇㄚ˙"])
        #expect(engine.state.cursor == 2)
        #expect(engine.backspace())
        #expect(engine.state.readings == ["ㄋㄧˇ", "ㄏㄠˇ", "ㄇㄚ˙"])
        #expect(engine.state.cursor == 1)
        #expect(engine.deleteForward())
        #expect(engine.state.readings == ["ㄋㄧˇ", "ㄇㄚ˙"])
        #expect(engine.state.cursor == 1)
        engine.moveCursor(to: -10)
        #expect(engine.state.cursor == 0)
        #expect(!(engine.backspace()))
        engine.moveCursor(to: 100)
        #expect(engine.state.cursor == 2)
        #expect(!(engine.deleteForward()))
        engine.clear()
        #expect(engine.state == ChineseEngineState())
    }

    @Test func testInvalidRestoreIsAtomicAndStateIsCodable() throws {
        let engine = engine()
        engine.restore(readings: ["ㄋㄧˇ", "ㄏㄠˇ"], pinned: [:], cursor: 2)
        let before = engine.state
        engine.restore(readings: ["ㄋㄧˇ", "invalid"], pinned: [:], cursor: 0)
        #expect(engine.state == before)
        let decoded = try JSONDecoder().decode(ChineseEngineState.self, from: JSONEncoder().encode(before))
        #expect(decoded == before)
        #expect(decoded.text == "你好")
    }

    @Test func testLookupAndAssociatedPhrases() {
        let engine = engine()
        #expect(engine.lookup("ㄋㄧˇ", limit: 1).count == 1)
        #expect(engine.lookup("ㄋㄧˇ", limit: 0).isEmpty)
        #expect(engine.lookup("ㄋㄧˇ").contains { $0.text == "妳" })
        #expect(engine.lookup("ㄋㄧˇ-ㄏㄠˇ").contains { $0.text == "你好" })
        #expect(engine.associatedPhrases(prefix: "輸", readings: ["ㄕㄨ"]).contains("輸入法"))
        #expect(engine.associatedPhrases(prefix: "", readings: []).isEmpty)
    }

    @Test func testPlainTextVocabularyExplicitReadingsExclusionAndReload() throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let user = folder.appendingPathComponent("user-phrases.txt")
        let excluded = folder.appendingPathComponent("excluded-phrases.txt")
        try "測試貓\n測試狗 ㄘㄜˋ-ㄕˋ-ㄍㄡˇ\n".write(to: user, atomically: true, encoding: .utf8)
        try "妳\n".write(to: excluded, atomically: true, encoding: .utf8)
        let engine = ChineseEngine(dataURL: dataURL, userPhrasesURL: user, excludedURL: excluded)
        #expect(engine.lookup("ㄘㄜˋ-ㄕˋ-ㄇㄠ").contains { $0.text == "測試貓" })
        #expect(engine.lookup("ㄘㄜˋ-ㄕˋ-ㄍㄡˇ").contains { $0.text == "測試狗" })
        #expect(!(engine.lookup("ㄋㄧˇ").contains { $0.text == "妳" }))
        engine.restore(readings: ["ㄋㄧˇ", "ㄏㄠˇ"], pinned: [0: "你好"], cursor: 1)
        try "你好貓\n".write(to: user, atomically: true, encoding: .utf8)
        try "".write(to: excluded, atomically: true, encoding: .utf8)
        engine.reloadVocabulary()
        #expect(!(engine.lookup("ㄘㄜˋ-ㄕˋ-ㄇㄠ").contains { $0.text == "測試貓" }))
        #expect(engine.lookup("ㄋㄧˇ-ㄏㄠˇ-ㄇㄠ").contains { $0.text == "你好貓" })
        #expect(engine.lookup("ㄋㄧˇ").contains { $0.text == "妳" })
        #expect(engine.state.text == "你好")
        #expect(engine.state.cursor == 1)
        #expect(engine.state.nodes.first?.pinned ?? false)
    }

    @Test func testUninferableUserPhraseIsReportedWithoutChangingFile() throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let user = folder.appendingPathComponent("user-phrases.txt")
        let original = "hello@example.com\n"
        try original.write(to: user, atomically: true, encoding: .utf8)
        let engine = ChineseEngine(dataURL: dataURL, userPhrasesURL: user)
        #expect(engine.diagnostics.contains { $0.contains("line 1") && $0.contains("no inferable") })
        #expect(try String(contentsOf: user, encoding: .utf8) == original)
    }

    @Test func testDateTimeMacrosAndUnknownTokenPreservation() throws {
        let engine = engine()
        let today = engine.lookup("ㄐㄧㄣ-ㄊㄧㄢ").map(\.text)
        #expect(today.contains { $0.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil })
        #expect(today.contains { $0.hasPrefix("民國") && $0.contains("年") && $0.contains("月") })
        #expect(!(today.contains { $0.hasPrefix("MACRO@") }))
        let now = engine.lookup("ㄒㄧㄢˋ-ㄗㄞˋ").map(\.text)
        #expect(now.contains { $0.range(of: #"^\d{2}:\d{2}"#, options: .regularExpression) != nil })

        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let custom = folder.appendingPathComponent("data.txt")
        try "# format org.openvanilla.mcbopomofo.sorted\nㄘㄜˋ MACRO@FUTURE_TEST_TOKEN -8\n".write(to: custom, atomically: true, encoding: .utf8)
        let future = ChineseEngine(dataURL: custom)
        #expect(future.lookup("ㄘㄜˋ").first?.text == "MACRO@FUTURE_TEST_TOKEN")
        #expect(future.diagnostics.contains { $0.contains("MACRO@FUTURE_TEST_TOKEN") })
    }

    @Test func testMissingModelFailsClosed() throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let missing = ChineseEngine(dataURL: folder.appendingPathComponent("missing.txt"))
        #expect(!(missing.isReady))
        #expect(!(missing.canRead("ㄋㄧˇ")))
        #expect(!(missing.insert("ㄋㄧˇ")))
        #expect(missing.lookup("ㄋㄧˇ").isEmpty)
        #expect(missing.candidates().isEmpty)
        #expect(missing.state.text == "")
    }
}
