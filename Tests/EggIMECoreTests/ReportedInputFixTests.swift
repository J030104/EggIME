import Foundation
import Testing
@testable import EggIMECore

private func reportedComposer() -> (IMEComposer, URL) {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    var settings = IMESettings()
    settings.llmRerankerEnabled = false
    settings.englishUsageMemoryEnabled = false
    settings.chineseSelectionMemoryEnabled = false
    settings.sentenceMemoryEnabled = false
    return (IMEComposer(settings: settings, userDirectory: directory), directory)
}

private func reportedType(_ text: String, _ composer: IMEComposer) {
    for key in text { composer.handle(KeyStroke(.text(String(key)))) }
}

@Test func reportedOnSpaceStaysEnglishAcrossBoundaries() {
    let (composer, directory) = reportedComposer()
    defer { try? FileManager.default.removeItem(at: directory) }
    var output = ""
    composer.onCommit = { output += $0 }
    for deferred in [false, true] {
        composer.settings.deferredSentenceCommit = deferred
        for context in ["", "中文", "English "] {
            for input in ["on ", "on the table", "turn on ", "on  ", "ur "] {
                composer.cancel(); output = ""; composer.contextBeforeCursor = context
                // Immediate mode returns an unhandled space to the host once
                // composition is committed; model that normal host insertion.
                for key in input {
                    if !composer.handle(KeyStroke(.text(String(key)))) { output += String(key) }
                }
                #expect(output + composer.snapshot.text == input, "context=\(context), deferred=\(deferred), input=\(input)")
                #expect(composer.engine.state.readings.isEmpty)
                composer.commitForHost()
                #expect(output == input)
            }
        }
    }
}

@Test func reportedSymbolsKeepCurrentFirstAndBothWidths() throws {
    let (composer, directory) = reportedComposer()
    defer { try? FileManager.default.removeItem(at: directory) }
    var output = ""
    composer.onCommit = { output += $0 }
    for (key, half, full, code) in [
        (":", ":", "：", UInt16(41)), ("(", "(", "（", 25), (")", ")", "）", 29),
        ("!", "!", "！", 18), ("@", "@", "＠", 19), ("#", "#", "＃", 20),
        ("$", "$", "＄", 21), ("%", "%", "％", 23), ("^", "^", "＾", 22),
        ("&", "&", "＆", 26), ("*", "*", "＊", 28), ("_", "_", "＿", 27),
        ("=", "=", "＝", 24), ("+", "+", "＋", 24), ("|", "|", "｜", 42),
        ("{", "{", "『", 33), ("}", "}", "』", 30)
    ] {
        for prefix in ["", "hello", "su3cl3"] {
            for halfWidth in [false, true] {
                composer.cancel(); output = ""; composer.settings.halfWidthPunctuation = halfWidth
                reportedType(prefix, composer)
                let before = composer.snapshot.text
                composer.handle(KeyStroke(.text(key), keyCode: code, shift: true))
                let current = String(composer.snapshot.text.dropFirst(before.count))
                composer.handle(KeyStroke(.down))
                #expect(composer.snapshot.candidates.first?.text == current)
                #expect(composer.snapshot.selectedCandidate == 0)
                #expect(Set(composer.snapshot.candidates.map(\.text)).count == composer.snapshot.candidates.count)
                let other = current == half ? full : half
                let candidate = try #require(composer.snapshot.candidates.first { $0.text == other })
                composer.chooseCandidate(id: candidate.id)
                #expect(composer.snapshot.text == before + other)
                composer.handle(KeyStroke(.down))
                #expect(composer.snapshot.candidates.first?.text == other)
                let original = try #require(composer.snapshot.candidates.first { $0.text == current })
                composer.chooseCandidate(id: original.id)
                composer.handle(KeyStroke(.enter))
                #expect(output == before + current)
            }
        }
    }
}

@Test func reportedOnFixRetainsExplicitPhoneticsAndOrderedFirstTone() {
    let (composer, directory) = reportedComposer()
    defer { try? FileManager.default.removeItem(at: directory) }
    reportedType("a8 ", composer)
    #expect(composer.engine.state.readings == ["ㄇㄚ"])
    composer.cancel()
    reportedType("u3s ", composer)
    #expect(composer.snapshot.text == "你")
    composer.cancel(); composer.settings.smartModeEnabled = false
    reportedType("on ", composer)
    #expect(composer.engine.state.readings == ["ㄙㄟ"])
    composer.cancel(); composer.settings.smartModeEnabled = true
    composer.plainMode = true
    reportedType("on ", composer)
    #expect(composer.engine.state.readings == ["ㄙㄟ"])
}

@Test func reportedWidthChoicesBeyondFirstPageReplaceAtCaret() throws {
    let (composer, directory) = reportedComposer()
    defer { try? FileManager.default.removeItem(at: directory) }
    reportedType("su3cl3", composer)
    composer.handle(KeyStroke(.text(">"), keyCode: 47, shift: true))
    reportedType("su3cl3", composer)
    for _ in 0..<3 { composer.handle(KeyStroke(.left)) }
    composer.handle(KeyStroke(.right))
    composer.handle(KeyStroke(.down))
    let choices = composer.snapshot.candidates.map(\.text)
    let index = try #require(choices.firstIndex(of: "."))
    #expect(index >= 9)
    for _ in 0..<index { composer.handle(KeyStroke(.down)) }
    composer.handle(KeyStroke(.enter))
    #expect(composer.snapshot.text == "你好.你好")
    composer.handle(KeyStroke(.down))
    #expect(composer.snapshot.candidates.first?.text == ".")
    let full = try #require(composer.snapshot.candidates.first { $0.text == "。" })
    composer.chooseCandidate(id: full.id)
    #expect(composer.snapshot.text == "你好。你好")
}

@Test func widthMenusKeepPhoneticSlashSeparateFromChosenLiteralSlash() throws {
    let (composer, directory) = reportedComposer()
    defer { try? FileManager.default.removeItem(at: directory) }
    for smart in [false, true] {
        composer.cancel(); composer.settings.smartModeEnabled = smart
        reportedType("/", composer)
        #expect(composer.snapshot.text == "ㄥ")
        composer.handle(KeyStroke(.down))
        #expect(!composer.snapshot.candidates.contains { $0.text == "/" || $0.text == "／" })
    }
    composer.cancel(); composer.settings.smartModeEnabled = true
    reportedType("÷", composer)
    composer.handle(KeyStroke(.down))
    let slash = try #require(composer.snapshot.candidates.first { $0.text == "/" })
    composer.chooseCandidate(id: slash.id)
    composer.handle(KeyStroke(.down))
    #expect(composer.snapshot.candidates.first?.text == "/")
    let full = try #require(composer.snapshot.candidates.first { $0.text == "／" })
    composer.chooseCandidate(id: full.id)
    #expect(composer.snapshot.text == "／")
}
