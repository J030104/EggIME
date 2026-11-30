import Foundation
import Testing
@testable import EggIMECore

private struct MarkedArrowCase {
    let name: String
    let keys: String
    let downCompletion: MarkedDownCompletion?

    init(name: String, keys: String, downCompletion: MarkedDownCompletion? = nil) {
        self.name = name
        self.keys = keys
        self.downCompletion = downCompletion
    }
}

private struct MarkedDownCompletion {
    let text: String
    let readings: [String]
    let candidateText: String
    let candidateReading: String
    var protectedPrefix: String = ""
}

private let markedArrowCases: [MarkedArrowCase] = [
    .init(name: "completed Chinese", keys: "su3cl3"),
    .init(name: "unfinished first-tone syllable", keys: "ru/", downCompletion: .init(text: "經", readings: ["ㄐㄧㄥ"], candidateText: "經", candidateReading: "ㄐㄧㄥ")),
    .init(name: "Chinese followed by unfinished first tone", keys: "u3ru/", downCompletion: .init(text: "已經", readings: ["ㄧˇ", "ㄐㄧㄥ"], candidateText: "已經", candidateReading: "ㄧˇ-ㄐㄧㄥ")),
    .init(name: "Chinese followed by English", keys: "su3cl3Hello"),
    .init(name: "Chinese English and unfinished syllable", keys: "su3cl3Helloru/", downCompletion: .init(text: "你好Hello經", readings: ["ㄐㄧㄥ"], candidateText: "經", candidateReading: "ㄐㄧㄥ", protectedPrefix: "你好Hello")),
]

private func markedArrowFixture() -> (IMEComposer, URL) {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("marked-arrows-\(UUID())")
    var settings = IMESettings()
    settings.llmRerankerEnabled = false
    settings.englishUsageMemoryEnabled = false
    settings.chineseSelectionMemoryEnabled = false
    settings.sentenceMemoryEnabled = false
    // Test candidate navigation separately from intentional same-sound cycling.
    settings.upArrowCyclesCandidates = false
    return (IMEComposer(settings: settings, userDirectory: root), root)
}

private func markedArrowType(_ keys: String, into composer: IMEComposer) {
    for key in keys { _ = composer.handle(KeyStroke(.text(String(key)))) }
}

struct MarkedArrowTests {
    @Test(arguments: 0..<(markedArrowCases.count * 2))
    func arrowsKeepPendingTextAndRemainOwnedByIME(index: Int) {
        let sample = markedArrowCases[index / 2]
        let action: KeyAction = index.isMultiple(of: 2) ? .up : .down
        let (composer, root) = markedArrowFixture()
        defer { try? FileManager.default.removeItem(at: root) }
        markedArrowType(sample.keys, into: composer)
        let before = composer.snapshot.text
        #expect(composer.hasComposition)
        #expect(!before.isEmpty)
        var emittedTexts: [String] = []
        var committed = ""
        composer.onChange = { emittedTexts.append($0.text) }
        composer.onCommit = { committed += $0 }

        let handled = composer.handle(KeyStroke(action))

        #expect(handled, "\(sample.name): an unhandled arrow lets the host move the insertion point while composition is pending")
        if action == .down, let completion = sample.downCompletion {
            // Down now deliberately completes a pending first-tone syllable
            // before showing Chinese candidates. Assert each exact transition,
            // rather than allowing arbitrary changes to the marked text.
            #expect(composer.snapshot.text == completion.text,
                    "\(sample.name): Down must finish the known pending syllable without losing surrounding text")
            #expect(composer.engine.state.readings == completion.readings)
            #expect(composer.snapshot.candidates.contains(where: {
                $0.text == completion.candidateText && $0.reading == completion.candidateReading
            }), "\(sample.name): Down must expose the specified complete Chinese candidate")
            #expect(composer.snapshot.bopomofo.isEmpty,
                    "\(sample.name): the completed syllable must not remain as a pending phonetic preview")
            if !completion.protectedPrefix.isEmpty {
                #expect(composer.snapshot.text.hasPrefix(completion.protectedPrefix))
                #expect(emittedTexts.allSatisfy { $0.hasPrefix(completion.protectedPrefix) },
                        "\(sample.name): completing the syllable must retain the Chinese and English prefix in every update")
            }
        } else {
            #expect(composer.snapshot.text == before, "\(sample.name): opening candidate navigation must keep the complete marked text")
        }
        #expect(composer.hasComposition)
        #expect(committed.isEmpty, "\(sample.name): navigation must not commit pending text")
        #expect(!emittedTexts.contains(""), "\(sample.name): no transient empty snapshot may erase the host's marked text")
    }

    @Test func candidateUpDownKeepsMarkedTextUntilSelection() throws {
        let (composer, root) = markedArrowFixture()
        defer { try? FileManager.default.removeItem(at: root) }
        markedArrowType("su3cl3", into: composer)
        let before = composer.snapshot.text
        #expect(composer.handle(KeyStroke(.down)))
        #expect(!composer.snapshot.candidates.isEmpty)
        let actions: [KeyAction] = [.down, .down, .up, .up, .down, .up]
        for action in actions {
            #expect(composer.handle(KeyStroke(action)))
            #expect(composer.snapshot.text == before)
            #expect(composer.hasComposition)
        }
    }

    @Test func defaultUpArrowCycleNeverDropsTheWholeComposition() {
        let (composer, root) = markedArrowFixture()
        defer { try? FileManager.default.removeItem(at: root) }
        composer.settings.upArrowCyclesCandidates = true
        markedArrowType("su3cl3", into: composer)
        let beforeCount = composer.snapshot.text.count
        var committed = ""
        composer.onCommit = { committed += $0 }
        for _ in 0..<8 {
            #expect(composer.handle(KeyStroke(.up)))
            #expect(composer.snapshot.text.count == beforeCount)
            #expect(composer.hasComposition)
            #expect(committed.isEmpty)
        }
    }
}
