import Foundation
import Testing
@testable import EggIMECore

private func regressionComposer() -> (IMEComposer, URL) {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("EggIME-input-regression-\(UUID())")
    var settings = IMESettings()
    settings.llmRerankerEnabled = false
    settings.englishUsageMemoryEnabled = false
    settings.chineseSelectionMemoryEnabled = false
    settings.sentenceMemoryEnabled = false
    return (IMEComposer(settings: settings, userDirectory: folder), folder)
}

private func regressionType(_ text: String, _ composer: IMEComposer) {
    for char in text { composer.handle(KeyStroke(.text(String(char)))) }
}

@Test func englishArticleAndFollowingSpaceStayLiteral() {
    let (composer, folder) = regressionComposer()
    defer { try? FileManager.default.removeItem(at: folder) }
    var output = ""
    composer.onCommit = { output += $0 }
    for text in ["in a ", "in a something", "a ", "a cat", "a  cat", "I am a student", "give me a hand", "a c d e f q r s w x z "] {
        composer.cancel()
        output = ""
        regressionType(text, composer)
        #expect(output + composer.snapshot.text == text, "Before Enter: \(text)")
        #expect(composer.snapshot.bopomofo.isEmpty)
        composer.handle(KeyStroke(.enter))
        #expect(output == text)
    }
}

@Test func articleSpaceWorksAcrossHostCommitsAndImmediateMode() {
    let (composer, folder) = regressionComposer()
    defer { try? FileManager.default.removeItem(at: folder) }
    var output = ""
    composer.onCommit = { output += $0 }
    for deferred in [false, true] {
        for host in ["in ", "你好 "] {
            composer.cancel()
            composer.settings.deferredSentenceCommit = deferred
            composer.contextBeforeCursor = host
            output = ""
            regressionType("a something", composer)
            composer.commitForHost()
            #expect(output == "a something", "deferred=\(deferred), host=\(host)")
        }
    }
}

@Test func articleFixRetainsFirstToneAndExplicitPhoneticModes() {
    let (composer, folder) = regressionComposer()
    defer { try? FileManager.default.removeItem(at: folder) }
    regressionType("a8 ", composer)
    #expect(composer.engine.state.readings == ["ㄇㄚ"])
    composer.cancel()
    regressionType("u3s ", composer) // Early-tone recovery still joins ㄋ + ㄧˇ.
    #expect(composer.snapshot.text == "你")
    composer.cancel()
    composer.settings.bopomofoOutput = true
    regressionType("a ", composer)
    #expect(composer.snapshot.text == "ㄇ ")
    composer.cancel()
    composer.settings.bopomofoOutput = false
    composer.settings.smartModeEnabled = false
    regressionType("a ", composer)
    #expect(composer.snapshot.text == "ㄇ")
}

@Test func ordinaryEnglishEnterPreservesText() {
    let (composer, folder) = regressionComposer()
    defer { try? FileManager.default.removeItem(at: folder) }
    var output = ""
    composer.onCommit = { output += $0 }
    for englishOnly in [false, true] {
        composer.settings.englishOnly = englishOnly
        for text in ["hello", "test", "chatgpt", "ChatGPT", "English", "API", "openai", "hello world", "MacBook", "abc", "test123"] {
            composer.cancel(); output = ""
            regressionType(text, composer)
            composer.handle(KeyStroke(.enter))
            #expect(output == text, "English \(text), englishOnly=\(englishOnly): \(output)")
            #expect(!composer.hasComposition)
            #expect(!composer.handle(KeyStroke(.enter)))
        }
    }
}

@Test func punctuationDownOffersReplacementRatherThanAppending() throws {
    let (composer, folder) = regressionComposer()
    defer { try? FileManager.default.removeItem(at: folder) }
    for punctuation in [",", ".", "<", ">"] {
        composer.cancel()
        // Some clients send Shift-period as "." with the Shift flag instead of ">".
        composer.settings.holdFinishedSentences = punctuation == "."
        regressionType("su3cl3", composer)
        composer.handle(KeyStroke(.text(punctuation), keyCode: [",", "<"].contains(punctuation) ? 43 : 47,
                                  shift: punctuation != ","))
        let before = composer.snapshot.text
        #expect(composer.handle(KeyStroke(.down)))
        let isComma = before.hasSuffix("，")
        let alternatives = isComma ? ["，", "、", "　", "《", "〈", "＜"] : ["。", "⋯⋯", "　", "・", "·", "．", "》", "〉", "＞"]
        #expect(composer.snapshot.candidates.map(\.text).filter { alternatives.contains($0) } == alternatives)
        let replacement = alternatives[1]
        let candidate = try #require(composer.snapshot.candidates.first { $0.text == replacement })
        composer.chooseCandidate(id: candidate.id)
        #expect(composer.snapshot.text == "你好" + replacement, "Replacing \(before)")
        var output = ""
        composer.onCommit = { output += $0 }
        composer.handle(KeyStroke(.enter))
        #expect(output == "你好" + replacement)
    }
}

@Test func everyTraditionalPunctuationShortcutReplacesTheMarkedSymbol() {
    let (composer, folder) = regressionComposer()
    defer { try? FileManager.default.removeItem(at: folder) }
    var output = ""
    composer.onCommit = { output += $0 }
    for (key, code, choices) in [
        ("<", UInt16(43), ["，", "、", "　", "《", "〈", "＜"]),
        (">", UInt16(47), ["。", "⋯⋯", "　", "・", "·", "．", "》", "〉", "＞"])
    ] {
        for (index, expected) in choices.enumerated() {
            composer.cancel()
            output = ""
            composer.handle(KeyStroke(.text(key), keyCode: code, shift: true))
            composer.handle(KeyStroke(.down))
            composer.handle(KeyStroke(.text(String(index + 1))))
            #expect(output.isEmpty)
            composer.handle(KeyStroke(.enter))
            #expect(output == expected)
        }
    }
}

@Test func punctuationReplacementCanCancelAndRetainsFollowingText() throws {
    let (composer, folder) = regressionComposer()
    defer { try? FileManager.default.removeItem(at: folder) }
    regressionType("su3cl3", composer)
    composer.handle(KeyStroke(.text("<"), keyCode: 43, shift: true))
    composer.handle(KeyStroke(.down))
    #expect(composer.snapshot.candidates.contains { $0.text == "、" })
    composer.handle(KeyStroke(.escape))
    #expect(composer.snapshot.text == "你好，")
    regressionType("su3cl3", composer)
    for _ in 0..<3 { composer.handle(KeyStroke(.left)) }
    composer.handle(KeyStroke(.right)) // Caret after the comma, before the Chinese suffix.
    composer.handle(KeyStroke(.down))
    let candidate = try #require(composer.snapshot.candidates.first { $0.text == "、" })
    let before = composer.snapshot.text
    composer.chooseCandidate(id: candidate.id)
    #expect(composer.snapshot.text == before.replacingOccurrences(of: "，", with: "、"))
}

@Test func decimalDownDoesNotOfferPunctuationReplacement() {
    let (composer, folder) = regressionComposer()
    defer { try? FileManager.default.removeItem(at: folder) }
    regressionType("123.45", composer)
    composer.handle(KeyStroke(.down))
    #expect(!composer.snapshot.candidates.contains { $0.text == "、" })
    #expect(composer.snapshot.text == "123.45")
}

@Test func punctuationKeyboardSelectionAndHostBoundaryPreserveIntent() {
    let (composer, folder) = regressionComposer()
    defer { try? FileManager.default.removeItem(at: folder) }
    var output = ""
    composer.onCommit = { output += $0 }
    for hostBoundary in [false, true] {
        composer.cancel(); output = ""
        regressionType("su3cl3", composer)
        composer.handle(KeyStroke(.text("<"), keyCode: 43, shift: true))
        composer.handle(KeyStroke(.down)) // Open at comma.
        composer.handle(KeyStroke(.down)) // Enumeration comma.
        if hostBoundary {
            composer.commitForHost() // Highlight alone is not a selection.
            #expect(output == "你好，")
        } else {
            composer.handle(KeyStroke(.enter)) // Accept replacement only.
            #expect(output.isEmpty)
            #expect(composer.snapshot.text == "你好、")
            composer.handle(KeyStroke(.enter))
            #expect(output == "你好、")
        }
    }
}

@Test func englishCompletionAndFocusChangesDoNotDropText() throws {
    let (composer, folder) = regressionComposer()
    defer { try? FileManager.default.removeItem(at: folder) }
    var output = ""
    composer.onCommit = { output += $0 }
    for simplified in [false, true] {
        composer.settings.simplifiedOutput = simplified
        for route in ["enter", "tab", "candidate", "focus"] {
            composer.cancel(); output = ""
            regressionType("intel", composer)
            var expected = "intel"
            if route == "tab" {
                expected = composer.snapshot.prediction
                #expect(!expected.isEmpty)
                composer.handle(KeyStroke(.tab))
            } else if route == "candidate" {
                composer.handle(KeyStroke(.down))
                expected = try #require(composer.snapshot.candidates.first).text
                composer.handle(KeyStroke(.enter))
            }
            if route == "focus" { composer.commitForHost() }
            else { composer.handle(KeyStroke(.enter)) }
            #expect(output == expected)
            #expect(!composer.hasComposition)
            composer.commitForHost()
            #expect(output == expected) // Later blur must neither duplicate nor clear.
        }
    }
}

@Test func apostrophesKeepEnglishWordInMarkedText() {
    let (composer, folder) = regressionComposer()
    defer { try? FileManager.default.removeItem(at: folder) }
    var output = ""
    composer.onCommit = { output += $0 }
    for word in ["it's", "it’s", "It's", "don't", "we're", "I'll", "they've", "I'm", "she'd"] {
        for prefix in ["", "你好"] {
            composer.cancel()
            output = ""
            if !prefix.isEmpty { regressionType("su3cl3", composer) }
            regressionType(word, composer)
            #expect(composer.snapshot.text == prefix + word)
            #expect(composer.snapshot.bopomofo.isEmpty)
            #expect(output.isEmpty)
            composer.handle(KeyStroke(.text(" ")))
            #expect(composer.snapshot.text == prefix + word + " ")
            composer.handle(KeyStroke(.enter))
            #expect(output == prefix + word + " ")
        }
    }
}

@Test func pendingLettersStayEnglishUntilAPhoneticBoundary() {
    let (composer, folder) = regressionComposer()
    defer { try? FileManager.default.removeItem(at: folder) }
    for (keys, expected) in [("su", "su"), ("su3", "你"), ("ji3ep", "我ep"), ("ji3ep ", "我跟")] {
        composer.cancel()
        regressionType(keys, composer)
        #expect(composer.snapshot.text == expected)
        if keys == "su" { #expect(composer.snapshot.bopomofo == "ㄋㄧ") }
        var output = ""
        composer.onCommit = { output += $0 }
        composer.handle(KeyStroke(.enter))
        #expect(output == expected)
    }
}

@Test func commonPunctuationFollowsLanguageAtTheCaret() {
    let (composer, folder) = regressionComposer()
    defer { try? FileManager.default.removeItem(at: folder) }
    var output = ""
    composer.onCommit = { output += $0 }
    for (key, code, shift, chinese) in [(".", UInt16(47), false, "。"), (",", UInt16(43), false, "，"), ("?", UInt16(44), true, "？"), ("!", UInt16(18), true, "！")] {
        for (host, keys, expected) in [
            ("", "", key), ("", "hello", "hello" + key), ("", "it's", "it's" + key),
            ("", "hi", "hi" + key), ("", "su3cl3", "你好" + chinese),
            ("", "su3cl3hi", "你好hi" + key), ("", "hellosu3cl3", "hello你好" + chinese),
            ("English", "", key), ("中文", "", chinese), ("中文 English", "", key),
            ("English 中文", "", chinese)
        ] {
            output = ""
            composer.cancel()
            composer.contextBeforeCursor = host
            regressionType(keys, composer)
            composer.handle(KeyStroke(.text(key), keyCode: code, shift: shift))
            if key == "." && expected.hasSuffix("。") {
                #expect(composer.snapshot.bopomofo == "ㄡ")
                composer.handle(KeyStroke(.backspace))
                composer.handle(KeyStroke(.text(">"), keyCode: 47, shift: true))
            }
            #expect(output + composer.snapshot.text == expected, "host=\(host), keys=\(keys), key=\(key)")
            composer.handle(KeyStroke(.enter))
            #expect(output == expected)
        }
    }
}

@Test func punctuationAndSpacesSurviveContinuousSentences() {
    let (composer, folder) = regressionComposer()
    defer { try? FileManager.default.removeItem(at: folder) }
    for (keys, expected) in [
        ("well, it's fine. really? yes!", "well, it's fine. really? yes!"),
        ("hi, can you help?", "hi, can you help?"),
        ("su3cl3,su3cl3>su3cl3?su3cl3!", "你好，你好。你好？你好！"),
        ("su3cl3hi, it's fine!", "你好hi, it's fine!")
    ] {
        composer.cancel()
        var output = ""
        composer.onCommit = { output += $0 }
        for key in keys {
            composer.handle(KeyStroke(.text(String(key)), shift: key == ">"))
        }
        composer.handle(KeyStroke(.enter))
        #expect(output == expected)
    }
}

@Test func directQuestionMarkOffersBothWidthsWithoutInterruptingTyping() {
    let (composer, folder) = regressionComposer()
    defer { try? FileManager.default.removeItem(at: folder) }
    var output = ""
    composer.onCommit = { output += $0 }
    for (host, key, preferred, alternate) in [("", "?", "?", "？"), ("中文", "?", "？", "?"), ("", "？", "？", "?")] {
        for route in ["enter", "second", "click", "arrow", "space", "repeat", "blur"] {
            composer.cancel()
            composer.contextBeforeCursor = host
            output = ""
            composer.handle(KeyStroke(.text(key), keyCode: 44, shift: true))
            #expect(composer.snapshot.candidates.map(\.text) == [preferred, alternate])
            #expect(output.isEmpty)
            switch route {
            case "second": composer.handle(KeyStroke(.text("2")))
            case "arrow":
                composer.handle(KeyStroke(.down))
                composer.handle(KeyStroke(.enter))
            case "click":
                if let second = composer.snapshot.candidates.last { composer.chooseCandidate(id: second.id) }
            case "space": composer.handle(KeyStroke(.text(" "), keyCode: 49))
            case "repeat": composer.handle(KeyStroke(.text("?"), keyCode: 44, shift: true))
            case "blur": composer.commitForHost()
            default: break
            }
            composer.handle(KeyStroke(.enter))
            let expected = ["second", "click", "arrow"].contains(route) ? alternate : preferred + (route == "space" ? " " : route == "repeat" ? preferred : "")
            #expect(output == expected, "\(host) \(route)")
        }
    }
}

@Test func englishCommaSpacePreservesBothKeystrokes() {
    let (composer, folder) = regressionComposer()
    defer { try? FileManager.default.removeItem(at: folder) }
    var output = ""
    composer.onCommit = { output += $0 }
    for (host, prefix) in [("", ""), ("hello", ""), ("", "hi"), ("", "a"), ("", "you"), ("", "I"), ("", "hello"), ("", "it's")] {
        composer.cancel()
        composer.contextBeforeCursor = host
        output = ""
        regressionType(prefix, composer)
        composer.handle(KeyStroke(.text(","), keyCode: 43))
        composer.handle(KeyStroke(.text(" "), keyCode: 49))
        #expect(output + composer.snapshot.text == prefix + ", ", "host=\(host), prefix=\(prefix)")
        regressionType("next", composer)
        composer.handle(KeyStroke(.enter))
        #expect(output == prefix + ", next")
    }
}

@Test func spouseStartsNewOuSyllableAfterChinese() {
    let (composer, folder) = regressionComposer()
    defer { try? FileManager.default.removeItem(at: folder) }
    var output = ""
    composer.onCommit = { output += $0 }
    regressionType("qo4", composer)
    composer.handle(KeyStroke(.text("."), keyCode: 47))
    #expect(composer.snapshot.bopomofo == "ㄡ")
    regressionType("3", composer)
    #expect(composer.engine.state.readings == ["ㄆㄟˋ", "ㄡˇ"])
    composer.handle(KeyStroke(.text(">"), keyCode: 47, shift: true))
    composer.handle(KeyStroke(.enter))
    #expect(output == "配偶。")
}

@Test func legacyShiftModeCannotRestoreEnglishOnly() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: url) }
    try #"{"englishOnly":true,"shiftShortcut":1,"halfWidthPunctuation":true}"#.write(to:url,atomically:true,encoding:.utf8)
    let store = SettingsStore(url:url)
    #expect(!store.value.englishOnly)
    #expect(store.value.halfWidthPunctuation)
    store.update { $0.englishOnly = true }
    #expect(SettingsStore(url:url).value.englishOnly)
}
