import Foundation
import Testing
@testable import EggIMECore

@Suite(.serialized)
struct VocabularyAndLearningTests {
    private func temporaryFolder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("EggIME-vocabulary-tests-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func fixtureDictionary(_ directory: URL) throws -> URL {
        let resource = directory.appendingPathComponent("Resources")
        let english = resource.appendingPathComponent("English")
        try FileManager.default.createDirectory(at: english, withIntermediateDirectories: true)
        try "alpha\t10000\nalpine\t1000\nalps\t100\nhello\t5000\n".write(to: english.appendingPathComponent("words.tsv"), atomically: true, encoding: .utf8)
        return resource
    }

    @Test func testVocabularyPersistsUnicodeAndDoesNotCallObserversUnderLock() throws {
        let directory = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = VocabularyStore(directory: directory)
        var observed: [String] = []
        let observer = NotificationCenter.default.addObserver(forName: .eggIMEVocabularyChanged, object: store, queue: nil) { _ in
            observed = store.userWords
        }
        defer { NotificationCenter.default.removeObserver(observer) }
        try store.saveUserWords(["  CustomAPI  ", "customapi", "Node.js"])
        #expect((observed) == (["CustomAPI", "Node.js"]))
        try store.saveUserPhrases(["台灣大學", "中文與English", "台灣大學"])
        try store.saveExcludedPhrases(["錯誤詞"])
        let snippet = SnippetEntry(shortcut: "Mail42", text: "您好，\n謝謝您的來信。  ")
        try store.saveSnippets([snippet])
        let reloaded = VocabularyStore(directory: directory)
        #expect((reloaded.userWords) == (["CustomAPI", "Node.js"]))
        #expect((reloaded.userPhrases) == (["台灣大學", "中文與English"]))
        #expect((reloaded.excludedPhrases) == (["錯誤詞"]))
        #expect((reloaded.filteredSnippets("MAI").map(\.text)) == ([snippet.text]))
        #expect((reloaded.snippets.first?.shortcut) == ("mail42"))
        #expect(throws: Error.self) { try store.saveSnippets([SnippetEntry(shortcut: "bad shortcut", text: "文字")]) }
        #expect(throws: Error.self) { try store.saveSnippets([SnippetEntry(shortcut: "valid", text: " \n ")]) }
    }

    @Test func testEnglishFrequencyLearningDecayAndExplicitOptOut() throws {
        let directory = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: directory) }
        let resources = try fixtureDictionary(directory)
        var time: TimeInterval = 0
        let engine = EnglishPredictionEngine(resourceURL: resources, userDirectory: directory, clock: { Date(timeIntervalSince1970: time) })
        #expect((engine.predict(prefix: "al", limit: 3)) == (["alpha", "alpine", "alps"]))
        for _ in 0..<4 { engine.recordUse("ALPS") }
        #expect((engine.predict(prefix: "al", limit: 1)) == (["alps"]))
        #expect((engine.predict(prefix: "al", limit: 1, memoryEnabled: false)) == (["alpha"]))
        let reloaded = EnglishPredictionEngine(resourceURL: resources, userDirectory: directory, clock: { Date(timeIntervalSince1970: time) })
        #expect((reloaded.predict(prefix: "al", limit: 1)) == (["alps"]))
        time = 1_814_400
        #expect((engine.predict(prefix: "al", limit: 1)) == (["alpha"]))
        #expect((engine.lastMemoryError) == nil)
    }

    @Test func testUserEnglishWordsRemainFirstWithLearningOffAndReloadWithoutRestart() throws {
        let directory = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: directory) }
        let engine = EnglishPredictionEngine(resourceURL: try fixtureDictionary(directory), userDirectory: directory)
        let store = VocabularyStore(directory: directory)
        #expect((engine.predict(prefix: "al", limit: 1)) == (["alpha"]))
        try store.saveUserWords(["AlfredCustom", "Alpha", "alpha"])
        #expect((engine.predict(prefix: "al", limit: 2, memoryEnabled: false)) == (["AlfredCustom", "Alpha"]))
        #expect(engine.isExactWord("ALFREDCUSTOM"))
        #expect((engine.predict(prefix: "al", limit: 8).filter { $0.lowercased() == "alpha" }.count) == (1))
        engine.resetUsageMemory()
        #expect((store.userWords) == (["AlfredCustom", "Alpha"]))
    }

    @Test func testEngineeringLayerHasRealCandidatesAndCaseInsensitiveExactLookup() throws {
        let directory = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: directory) }
        let engine = EnglishPredictionEngine(resourceURL: try fixtureDictionary(directory), userDirectory: directory)
        #expect((EnglishPredictionEngine.engineeringWords.count) == (108))
        #expect(!(engine.isExactWord("KUBECTL")))
        #expect(engine.isExactWord("KUBECTL", includeEngineering: true))
        #expect(engine.predict(prefix: "kube", includeEngineering: false).isEmpty)
        #expect(engine.predict(prefix: "kube", includeEngineering: true).contains("kubectl"))
        #expect((engine.predict(prefix: "grap", includeEngineering: true).first) == ("GraphQL"))
        #expect(engine.predict(prefix: "", limit: 9).isEmpty)
        #expect(engine.predict(prefix: "al", limit: 0).isEmpty)
    }

    @Test func testExternalInPlaceWordEditReloadsWithinSameSecond() throws {
        let directory = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: directory) }
        let wordFile = directory.appendingPathComponent("user-words.txt")
        try Data("AlphaCustom\n".utf8).write(to: wordFile)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 100.1)], ofItemAtPath: wordFile.path)
        let engine = EnglishPredictionEngine(resourceURL: try fixtureDictionary(directory), userDirectory: directory)
        #expect(engine.isExactWord("AlphaCustom"))
        try Data("OtherCustom\n".utf8).write(to: wordFile)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 100.2)], ofItemAtPath: wordFile.path)
        #expect(engine.isExactWord("OtherCustom"))
        #expect(!engine.isExactWord("AlphaCustom"))
    }

    @Test func testShippedDictionaryContainsRealVocabularyAndFrequencyOrder() throws {
        let directory = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: directory) }
        let engine = EnglishPredictionEngine(userDirectory: directory)
        #expect((engine.dictionaryWordCount) > (200_000))
        #expect(engine.isExactWord("intelligence"))
        #expect((engine.predict(prefix: "intel", limit: 1, memoryEnabled: false).first?.lowercased()) == ("intelligence"))
        #expect(!(engine.isExactWord("zzzzznotarealenglishword")))
    }

    @Test func testChineseLearningNeedsTwoDaysAndCompetitorsLosePreference() throws {
        let directory = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: directory) }
        var time: TimeInterval = 0
        let memory = ChineseSelectionMemory(directory: directory, clock: { Date(timeIntervalSince1970: time) })
        let reading = "ㄓㄨㄥ-ㄨㄣˊ"
        for _ in 0..<3 { memory.record(reading: reading, value: "中文") }
        #expect(memory.boosts(reading: reading).isEmpty)
        time = 86_400
        memory.record(reading: reading, value: "中文")
        let boost = try #require(memory.boosts(reading: reading)["中文"])
        #expect((boost) > (0.39))
        #expect((boost) < (0.4))
        let reloaded = ChineseSelectionMemory(directory: directory, clock: { Date(timeIntervalSince1970: time) })
        #expect((reloaded.boosts(reading: reading)["中文"]) == (boost))
        memory.record(reading: reading, value: "中聞")
        memory.record(reading: reading, value: "中聞")
        #expect((memory.boosts(reading: reading)["中文"]) == nil)
        #expect((memory.boosts(reading: reading)["中聞"]) == nil)
        for _ in 0..<5 { memory.record(reading: "ㄓㄨㄥ", value: "中") }
        #expect(memory.boosts(reading: "ㄓㄨㄥ").isEmpty)
    }

    @Test func testAllChineseBoostsMatchIndividualReadingsAndOmitInactiveGroups() throws {
        let directory = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: directory) }
        var time: TimeInterval = 0
        let memory = ChineseSelectionMemory(directory: directory, clock: { Date(timeIntervalSince1970: time) })
        let choices = ["ㄓㄨㄥ-ㄨㄣˊ": "中文", "ㄊㄞˊ-ㄨㄢ": "台灣"]
        for (reading, value) in choices {
            for _ in 0..<3 { memory.record(reading: reading, value: value) }
        }
        #expect(memory.allBoosts().isEmpty)
        time = 86_400
        for (reading, value) in choices { memory.record(reading: reading, value: value) }
        memory.record(reading: "ㄧ-ㄘˋ", value: "一次")
        let all = memory.allBoosts()
        #expect(Set(all.keys) == Set(choices.keys))
        for reading in choices.keys { #expect(all[reading] == memory.boosts(reading: reading)) }
        #expect(all["ㄧ-ㄘˋ"] == nil)
        time += 120 * 86_400
        #expect(memory.allBoosts().isEmpty)
        for reading in choices.keys { #expect(memory.boosts(reading: reading).isEmpty) }
    }

    @Test func testMemoryResetDoesNotRemoveManualVocabulary() throws {
        let directory = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: directory) }
        let vocabulary = VocabularyStore(directory: directory)
        try vocabulary.saveUserPhrases(["手動加入的詞"])
        try vocabulary.saveUserWords(["MyCustomWord"])
        let chinese = ChineseSelectionMemory(directory: directory)
        let sentences = SentenceMemory(directory: directory)
        chinese.reset()
        sentences.reset()
        #expect((vocabulary.userPhrases) == (["手動加入的詞"]))
        #expect((vocabulary.userWords) == (["MyCustomWord"]))
        #expect(ChineseSelectionMemory(directory: directory).boosts(reading: "測-試").isEmpty)
        #expect((chinese.lastPersistenceError) == nil)
        #expect((sentences.lastPersistenceError) == nil)
    }

    @Test func testSentenceRecallReturnsSuffixAndLearnsAfterThirdUse() throws {
        let directory = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: directory) }
        var time: TimeInterval = 0
        let memory = SentenceMemory(directory: directory, clock: { Date(timeIntervalSince1970: time) })
        memory.record("今天天氣很好。")
        memory.record("今天天氣很好。")
        #expect(memory.continuations(prefix: "今天", limit: 3).isEmpty)
        memory.record("今天天氣很好。")
        #expect((memory.continuations(prefix: "今天", limit: 3)) == (["天氣很好。"]))
        #expect(memory.continuations(prefix: "今", limit: 3).isEmpty)
        #expect(memory.continuations(prefix: "今天天氣很好。", limit: 3).isEmpty)
        let reloaded = SentenceMemory(directory: directory, clock: { Date(timeIntervalSince1970: time) })
        #expect((reloaded.continuations(prefix: "今天", limit: 1)) == (["天氣很好。"]))
        time = 120 * 86_400
        #expect(memory.continuations(prefix: "今天", limit: 3).isEmpty)
    }

    @Test func testSentenceRecallKeepsEnglishCaseAndWordBoundarySpacing() throws {
        let directory = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: directory) }
        let memory = SentenceMemory(directory: directory)
        for _ in 0..<3 { memory.record("Hello world again.") }
        #expect((memory.continuations(prefix: "hello WORLD", limit: 3)) == ([" again."]))
        #expect((memory.continuations(prefix: "hello world ", limit: 3)) == (["again."]))
        #expect(memory.continuations(prefix: "hello wor", limit: 3).isEmpty)
        for _ in 0..<3 { memory.record("我😀喜歡你") }
        #expect((memory.continuations(prefix: "我😀", limit: 3)) == (["喜歡你"]))
    }
}

@Suite(.serialized)
struct MeowBouncerTests {
    @Test func testBurstThresholdsAndExactHalfSecondBoundary() {
        for (sensitivity, count) in [(0, 10), (1, 15), (2, 25)] {
            let bouncer = MeowBouncer(sensitivity: sensitivity)
            for _ in 0..<(count - 1) { #expect(!(bouncer.record(keyCode: 0, isRepeat: false, timestamp: 0))) }
            #expect(bouncer.record(keyCode: 0, isRepeat: false, timestamp: 0.5))
            bouncer.unlock()
            #expect(!(bouncer.record(keyCode: 0, isRepeat: false, timestamp: 0.51)))
            let outsideWindow = MeowBouncer(sensitivity: sensitivity)
            for _ in 0..<(count - 1) { _ = outsideWindow.record(keyCode: 0, isRepeat: false, timestamp: 0) }
            #expect(!(outsideWindow.record(keyCode: 0, isRepeat: false, timestamp: 0.5001)))
        }
    }

    @Test func testNavigationDoesNotCountAndDeleteHasShorterRepeatFuse() {
        let bouncer = MeowBouncer(sensitivity: 0)
        for _ in 0..<30 {
            for code in MeowBouncer.safeKeyCodes { #expect(!(bouncer.record(keyCode: code, isRepeat: false, timestamp: 0))) }
        }
        #expect(bouncer.record(keyCode: 0x33, isRepeat: true, timestamp: 1))
        bouncer.unlock()
        bouncer.sensitivity = 1
        for timestamp in [0.0, 0.5, 1.0] { #expect(!(bouncer.record(keyCode: 0x75, isRepeat: true, timestamp: timestamp))) }
        #expect(bouncer.record(keyCode: 0x75, isRepeat: true, timestamp: 1.5))
    }

    @Test func testRepeatGapAndOrdinaryKeyResetTheHoldTimer() {
        let bouncer = MeowBouncer(sensitivity: 0)
        for timestamp in [0.0, 0.4, 0.8] { #expect(!(bouncer.record(keyCode: 0, isRepeat: true, timestamp: timestamp))) }
        #expect(!(bouncer.record(keyCode: 0, isRepeat: true, timestamp: 1.31)))
        #expect(!(bouncer.record(keyCode: 1, isRepeat: false, timestamp: 1.4)))
        for timestamp in [1.5, 1.9, 2.3, 2.7] { #expect(!(bouncer.record(keyCode: 0, isRepeat: true, timestamp: timestamp))) }
        #expect(bouncer.record(keyCode: 0, isRepeat: true, timestamp: 3.0))
        bouncer.sensitivity = 99
        #expect((bouncer.sensitivity) == (1))
    }
}
