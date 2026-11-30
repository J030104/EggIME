import Foundation
import Testing
@testable import EggIMECore

private struct InvisiblePhoneticFixture: Sendable, CustomStringConvertible {
    let keys: String
    let visible: String
    var description: String { "\(keys) -> \(visible)" }
}

private let invisiblePhoneticFixtures: [InvisiblePhoneticFixture] = [
    .init(keys: "sssssss", visible: "ㄋ"),
    .init(keys: "sffdddf", visible: "ㄑ"),
    .init(keys: "uuujjjmmm", visible: "ㄩ"),
    .init(keys: "kkklllooo", visible: "ㄟ"),
    .init(keys: "fmfmfm", visible: "ㄑㄩ"),
    .init(keys: "ukukuk", visible: "ㄧㄜ"),
    .init(keys: "kkkuuufff", visible: "ㄑㄧㄜ"),
    .init(keys: "fffkkkuuu", visible: "ㄑㄧㄜ"),
]

private func invisibleFixture(englishOnly: Bool = false) -> (IMEComposer, URL) {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("EggIME-visible-delete-\(UUID())")
    var settings = IMESettings()
    settings.llmRerankerEnabled = false
    settings.englishUsageMemoryEnabled = false
    settings.chineseSelectionMemoryEnabled = false
    settings.sentenceMemoryEnabled = false
    settings.englishOnly = englishOnly
    return (IMEComposer(settings: settings, userDirectory: folder), folder)
}

private func invisibleType(_ keys: String, on composer: IMEComposer) {
    for key in keys { _ = composer.handle(KeyStroke(.text(String(key)))) }
}

// Real symptom: display is a short set of replaced phonetic slots, while
// backspace walks a much longer, invisible raw key history. A complete literal
// representation is also valid, provided its preview and editing agree. This
// tests representation integrity; classification parity with Zing is separate.
@Test(.serialized, arguments: invisiblePhoneticFixtures)
private func visiblePhoneticsDeleteWithoutHiddenHistory(_ fixture: InvisiblePhoneticFixture) throws {
    for prefix in ["", "你好"] {
        let (composer, folder) = invisibleFixture()
        defer { try? FileManager.default.removeItem(at: folder) }
        var output = ""
        composer.onCommit = { output += $0 }
        if !prefix.isEmpty { invisibleType("su3cl3", on: composer) }
        let prefixReadings = composer.engine.state.readings
        invisibleType(fixture.keys, on: composer)
        let initial = composer.snapshot
        let literal = initial.text == prefix + fixture.keys && initial.bopomofo.isEmpty
        let phonetic = initial.text == prefix + fixture.visible && initial.bopomofo == fixture.visible
        #expect(literal || phonetic,
                "Only complete literal text with no phonetic preview, or the complete known phonetic slots with a matching preview, is valid")
        #expect(composer.hasComposition)
        #expect(composer.engine.state.readings == prefixReadings)
        guard literal || phonetic else { continue }

        // Fix the budget before editing. Never derive a new allowance from an
        // intermediate rendering, which could hide truncation or resurrection.
        let initialVisible = literal ? fixture.keys : fixture.visible
        let deletionBudget = initialVisible.count
        var previousVisible = initialVisible
        for press in 0..<deletionBudget {
            _ = composer.handle(KeyStroke(.backspace))
            let snapshot = composer.snapshot
            #expect(snapshot.text.hasPrefix(prefix), "Backspace dropped the preceding text")
            #expect(composer.engine.state.readings == prefixReadings,
                    "Backspace must not delete the preceding Chinese phrase")
            let remainingVisible = String(snapshot.text.dropFirst(prefix.count))
            if literal {
                let expected = String(fixture.keys.dropLast(press + 1))
                #expect(snapshot.text == prefix + expected,
                        "Literal editing must delete exactly one visible character without changing the remaining letters")
                let possibleReading = PhoneticBuffer(remainingVisible).orderedReading
                #expect(snapshot.bopomofo.isEmpty || snapshot.bopomofo == possibleReading,
                        "A secondary hint may describe only the literal letters still visible")
            } else {
                // Slot editing can remove the last-entered category. Whatever
                // category is removed, no covered raw history may return.
                let previousCharacters = Array(previousVisible)
                let legalRemainders = previousCharacters.indices.map { index in
                    var characters = previousCharacters
                    characters.remove(at: index)
                    return String(characters)
                }
                #expect(legalRemainders.contains(remainingVisible),
                        "Each Backspace must remove one visible slot without resurrecting or reordering hidden history")
                #expect(snapshot.bopomofo == remainingVisible,
                        "The phonetic preview and the visible composition must agree after every deletion")
            }
            previousVisible = remainingVisible
        }
        #expect(composer.snapshot.text == prefix,
                "The fixed initial budget of \(deletionBudget) visible characters left hidden content: \(composer.snapshot.text)")
        #expect(composer.snapshot.bopomofo.isEmpty,
                "A deleted/replaced phoneme must not reappear from raw history")
        // Committing must not expose an invisible prefix as old ASCII keys.
        _ = composer.handle(KeyStroke(.enter))
        #expect(output == prefix, "Hidden raw history leaked at commit: \(output)")
        #expect(!composer.hasComposition)
    }
}

@Test(.serialized, arguments: ["hello", "mac", "Token"])
private func explicitEnglishDeletionPreservesEveryLiteralLetter(_ word: String) throws {
    let (composer, folder) = invisibleFixture(englishOnly: word != "Token")
    defer { try? FileManager.default.removeItem(at: folder) }
    invisibleType(word, on: composer)
    #expect(composer.snapshot.text == word)
    var remaining = word
    while !remaining.isEmpty {
        remaining.removeLast()
        _ = composer.handle(KeyStroke(.backspace))
        #expect(composer.snapshot.text == remaining,
                "Literal English must retain per-letter editing")
    }
    #expect(!composer.hasComposition)
}
