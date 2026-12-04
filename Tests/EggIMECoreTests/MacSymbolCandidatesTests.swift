import Foundation
import Testing
@testable import EggIMECore

private struct MacSymbolOracle: Decodable {
    struct Direct: Decodable { let input, buffer: String; let candidates: [String] }
    struct Choice: Decodable { let input, choice, inputBuffer: String; let candidatesAfterConfirmation: [String] }
    let directInput: [Direct]
    let confirmedChoices: [Choice]
}
private let macSymbolKeyCodes: [String: UInt16] = ["{":33, "}":30, "|":42, ":":41, "\"":39, "!":18, "@":19, "#":20, "$":21, "%":23, "^":22, "&":26, "*":28, "(":25, ")":29, "_":27, "+":24, "=":24]
private func symbolComposer() -> (IMEComposer, URL) {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    var settings = IMESettings()
    settings.llmRerankerEnabled = false
    settings.englishUsageMemoryEnabled = false
    settings.chineseSelectionMemoryEnabled = false
    settings.sentenceMemoryEnabled = false
    return (IMEComposer(settings: settings, userDirectory: directory), directory)
}
private func symbolType(_ text: String, _ composer: IMEComposer) {
    for key in text {
        let value = String(key)
        composer.handle(KeyStroke(.text(value), keyCode: macSymbolKeyCodes[value] ?? 0,
                                  shift: macSymbolKeyCodes[value] != nil && value != "="))
    }
}
private func symbolOracle() throws -> MacSymbolOracle {
    let package = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    return try JSONDecoder().decode(MacSymbolOracle.self, from: Data(contentsOf: package.appendingPathComponent("Verification/mac-symbol-fixtures.json")))
}

@Test func reportedShiftSymbolsHaveDownArrowCandidates() {
    let (composer, directory) = symbolComposer()
    defer { try? FileManager.default.removeItem(at: directory) }
    for text in ["{", "}", "|", ":", "\""] {
        composer.cancel()
        symbolType("su3cl3" + text, composer)
        let marked = composer.snapshot.text
        composer.handle(KeyStroke(.down, keyCode: 125))
        #expect(!composer.snapshot.candidates.isEmpty, "\(text): marked=\(marked), ↓ candidates=\(composer.snapshot.candidates.map(\.text))")
    }
}

@Test func symbolMenusMatchNativeMacOrderAndReplaceEveryChoice() throws {
    let oracle = try symbolOracle()
    let (composer, directory) = symbolComposer()
    defer { try? FileManager.default.removeItem(at: directory) }
    var output = ""
    composer.onCommit = { output += $0 }
    for fixture in oracle.directInput.prefix(5) {
        for prefix in ["", "su3cl3", "hello"] {
            for halfWidth in [false, true] {
                for (index, expected) in fixture.candidates.enumerated() {
                    composer.cancel(); output = ""
                    composer.settings.halfWidthPunctuation = halfWidth
                    symbolType(prefix, composer)
                    let before = composer.snapshot.text
                    symbolType(fixture.input, composer)
                    let current = composer.snapshot.text
                    if prefix == "su3cl3", !halfWidth { #expect(current == before + fixture.buffer) }
                    composer.handle(KeyStroke(.down))
                    // The current width leads; native alternatives retain their
                    // relative order before the extra width choices.
                    let choices = fixture.input == "\"" && !current.hasSuffix("“")
                        ? ["\"", "“", "”", "〃", "々"] : fixture.candidates
                    #expect(composer.snapshot.candidates.map(\.text).filter { choices.contains($0) } == choices)
                    #expect(composer.snapshot.candidates.first?.text == String(current.suffix(1)))
                    let chosen = choices[index]
                    let candidate = try #require(composer.snapshot.candidates.first { $0.text == chosen })
                    composer.chooseCandidate(id: candidate.id)
                    #expect(composer.snapshot.text == before + chosen, "\(fixture.input) choice \(expected), prefix=\(prefix), half=\(halfWidth)")
                    composer.handle(KeyStroke(.enter))
                    #expect(output == before + chosen)
                    #expect(!composer.hasComposition)
                }
            }
        }
    }
}

@Test func confirmedSymbolMenusFollowNativeReordering() throws {
    let (composer, directory) = symbolComposer()
    defer { try? FileManager.default.removeItem(at: directory) }
    for fixture in try symbolOracle().confirmedChoices {
        composer.cancel()
        symbolType("su3cl3" + fixture.input, composer)
        composer.handle(KeyStroke(.down))
        let choice = try #require(composer.snapshot.candidates.first { $0.text == fixture.choice })
        composer.chooseCandidate(id: choice.id)
        #expect(composer.snapshot.text == "你好" + fixture.inputBuffer)
        composer.handle(KeyStroke(.down))
        #expect(composer.snapshot.candidates.map(\.text).filter { fixture.candidatesAfterConfirmation.contains($0) } == fixture.candidatesAfterConfirmation)
    }
}

@Test func symbolMenusCancelAndHostCommitPreserveOriginal() throws {
    let (composer, directory) = symbolComposer()
    defer { try? FileManager.default.removeItem(at: directory) }
    var output = ""
    composer.onCommit = { output += $0 }
    for fixture in try symbolOracle().directInput.prefix(5) {
        for hostBoundary in [false, true] {
            composer.cancel(); output = ""
            symbolType("su3cl3" + fixture.input, composer)
            let original = composer.snapshot.text
            composer.handle(KeyStroke(.down)); composer.handle(KeyStroke(.down))
            if hostBoundary {
                composer.commitForHost()
                #expect(output == original)
            } else {
                composer.handle(KeyStroke(.escape))
                #expect(composer.snapshot.text == original)
                #expect(composer.snapshot.candidates.isEmpty)
                composer.handle(KeyStroke(.down)); composer.handle(KeyStroke(.down))
                composer.handle(KeyStroke(.enter))
                #expect(output.isEmpty)
                #expect(composer.snapshot.text == "你好" + fixture.candidates[1])
                composer.handle(KeyStroke(.enter))
                #expect(output == "你好" + fixture.candidates[1])
            }
        }
    }
}

@Test func symbolReplacementUsesCaretAndPreservesSuffix() throws {
    let (composer, directory) = symbolComposer()
    defer { try? FileManager.default.removeItem(at: directory) }
    for fixture in try symbolOracle().directInput.prefix(5) {
        composer.cancel()
        symbolType("su3cl3" + fixture.input + "su3cl3", composer)
        for _ in 0..<3 { composer.handle(KeyStroke(.left)) }
        composer.handle(KeyStroke(.right))
        composer.handle(KeyStroke(.down))
        #expect(composer.snapshot.candidates.map(\.text).filter { fixture.candidates.contains($0) } == fixture.candidates)
        let last = try #require(composer.snapshot.candidates.last)
        composer.chooseCandidate(id: last.id)
        #expect(composer.snapshot.text == "你好" + last.text + "你好")
    }
}

@Test func chineseDoubleQuotesPairFromVisibleTextAndHostContext() {
    let (composer, directory) = symbolComposer()
    defer { try? FileManager.default.removeItem(at: directory) }
    symbolType("su3cl3\"\"\"\"", composer)
    #expect(composer.snapshot.text == "你好“”“”")
    composer.cancel()
    symbolType("su3cl3\"hello\"", composer)
    #expect(composer.snapshot.text == "你好“hello”")
    composer.cancel()
    composer.contextBeforeCursor = "中文“hello"
    symbolType("\"", composer)
    #expect(composer.snapshot.text == "”")
    composer.cancel()
    composer.contextBeforeCursor = "中文"
    symbolType("\"", composer)
    composer.handle(KeyStroke(.backspace))
    symbolType("\"", composer)
    #expect(composer.snapshot.text == "“")
    for host in ["中文“”", "中文“\n中文"] {
        composer.cancel(); composer.contextBeforeCursor = host
        symbolType("\"", composer)
        #expect(composer.snapshot.text == "“")
    }
    composer.cancel(); composer.settings.halfWidthPunctuation = true
    composer.contextBeforeCursor = "中文“hello"
    symbolType("\"", composer)
    #expect(composer.snapshot.text == "”") // Match the visible opener's width.
}

@Test func symbolChangesPreserveEnglishAndLiteralModes() {
    let (composer, directory) = symbolComposer()
    defer { try? FileManager.default.removeItem(at: directory) }
    var output = ""
    composer.onCommit = { output += $0 }
    for englishOnly in [false, true] {
        composer.settings.englishOnly = englishOnly
        for text in ["{\"key\":\"value\"}", "hello|world", "https://example.com", "hello \"world\"", "it's"] {
            composer.cancel(); output = ""
            symbolType(text, composer)
            composer.handle(KeyStroke(.enter))
            #expect(output == text)
        }
    }
    composer.settings.englishOnly = false
    for text in ["{", "}", "|", ":", "\""] {
        composer.cancel(); output = ""
        composer.contextBeforeCursor = "中文"
        composer.handle(KeyStroke(.text(text), keyCode: macSymbolKeyCodes[text]!, shift: true, option: true))
        composer.handle(KeyStroke(.enter))
        #expect(output == text)
    }
}

private func numberSymbolOracle() throws -> MacSymbolOracle {
    let package = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    return try JSONDecoder().decode(MacSymbolOracle.self, from: Data(contentsOf: package.appendingPathComponent("Verification/mac-number-symbol-fixtures.json")))
}

@Test func numberRowSymbolsOfferEveryNativeChoice() throws {
    let (composer, directory) = symbolComposer()
    defer { try? FileManager.default.removeItem(at: directory) }
    var output = ""
    composer.onCommit = { output += $0 }
    for fixture in try numberSymbolOracle().directInput where fixture.input != "-" {
        for (index, chosen) in fixture.candidates.enumerated() {
            composer.cancel(); output = ""
            symbolType("su3cl3" + fixture.input, composer)
            #expect(composer.snapshot.text == "你好" + fixture.buffer, "\(fixture.input) default")
            composer.handle(KeyStroke(.down))
            #expect(composer.snapshot.candidates.map(\.text).filter { fixture.candidates.contains($0) } == fixture.candidates, "\(fixture.input)")
            composer.handle(KeyStroke(.text(String(index + 1))))
            #expect(composer.snapshot.text == "你好" + chosen)
            composer.handle(KeyStroke(.enter))
            #expect(output == "你好" + chosen)
        }
    }
}

@Test func numberRowSelectedSymbolsReopenNativeFamilies() throws {
    let (composer, directory) = symbolComposer()
    defer { try? FileManager.default.removeItem(at: directory) }
    for fixture in try numberSymbolOracle().confirmedChoices {
        // '-' is a Zhuyin ㄦ key; request its symbol family via Shift+-.
        composer.cancel()
        symbolType("su3cl3" + (fixture.input == "-" ? "_" : fixture.input), composer)
        composer.handle(KeyStroke(.down))
        if fixture.input == "-" {
            let minus = try #require(composer.snapshot.candidates.first { $0.text == "－" })
            composer.chooseCandidate(id: minus.id); composer.handle(KeyStroke(.down))
        }
        let choice = try #require(composer.snapshot.candidates.first { $0.text == fixture.choice })
        composer.chooseCandidate(id: choice.id)
        #expect(composer.snapshot.text == "你好" + fixture.inputBuffer)
        composer.handle(KeyStroke(.down))
        // Two em dashes remain one typed segment; ↓ targets the last glyph.
        let expected = fixture.choice == "——" ? ["—", "＿", "－", "-", "−"] : fixture.candidatesAfterConfirmation
        #expect(composer.snapshot.candidates.map(\.text).filter { expected.contains($0) } == expected, "\(fixture.choice)")
        if fixture.choice == "——" {
            composer.handle(KeyStroke(.text("2")))
            #expect(composer.snapshot.text == "你好—＿")
        }
    }
}

@Test func numberRowChangesPreserveZhuyinAndNumericInput() {
    let (composer, directory) = symbolComposer()
    defer { try? FileManager.default.removeItem(at: directory) }
    composer.settings.smartModeEnabled = false
    symbolType("-", composer)
    #expect(composer.snapshot.bopomofo == "ㄦ")
    composer.handle(KeyStroke(.down))
    #expect(!composer.snapshot.candidates.contains { $0.text == "－" })
    composer.cancel(); composer.settings.smartModeEnabled = true
    var output = ""
    composer.onCommit = { output += $0 }
    for text in ["1234567890", "10%", "-12.5", "1e-3", "hello_world", "user@example.com"] {
        composer.cancel(); output = ""
        symbolType(text, composer)
        composer.handle(KeyStroke(.enter))
        #expect(output == text)
    }
}

@Test func confirmedDashSymbolsKeepLiteralIntentAcrossCaretMoves() throws {
    let (composer, directory) = symbolComposer()
    defer { try? FileManager.default.removeItem(at: directory) }
    for chosen in ["——", "-"] {
        composer.cancel()
        symbolType("su3cl3_", composer)
        composer.handle(KeyStroke(.down))
        let choice = try #require(composer.snapshot.candidates.first { $0.text == chosen })
        composer.chooseCandidate(id: choice.id)
        composer.handle(KeyStroke(.left)); composer.handle(KeyStroke(.right))
        #expect(composer.snapshot.text == "你好" + chosen)
        composer.handle(KeyStroke(.down))
        let expected = chosen == "——" ? ["—", "＿", "－", "-", "−"] : ["-", "＿", "—", "－", "−"]
        #expect(composer.snapshot.candidates.map(\.text).filter { expected.contains($0) } == expected)
        let replacement = try #require(composer.snapshot.candidates.first { $0.text == "＿" })
        composer.chooseCandidate(id: replacement.id)
        #expect(composer.snapshot.text == (chosen == "——" ? "你好—＿" : "你好＿"))
    }
}
