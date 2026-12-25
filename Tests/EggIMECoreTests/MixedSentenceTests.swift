import Foundation
import Testing
@testable import EggIMECore

/// Explicit Mandarin fixtures, independent of the engine's output and its
/// pronunciation guessing. A first-tone syllable ends with a physical space.
private enum MixedInput {
    case chinese(String)
    case literal(String)
    case chinesePeriod
}

private struct MixedCase {
    let name: String
    let input: [MixedInput]
    let expected: String
}

private let mixedCases: [MixedCase] = [
    .init(name: "Chinese EggIME Chinese", input: [.chinese("ㄨㄛˇ ㄩㄥˋ"), .literal("EggIME"), .chinese("ㄕㄨ ㄖㄨˋ ㄓㄨㄥ ㄨㄣˊ")], expected: "我用EggIME輸入中文"),
    .init(name: "Chinese Zing Chinese", input: [.chinese("ㄨㄛˇ ㄩㄥˋ"), .literal("Zing"), .chinese("ㄕㄨ ㄖㄨˋ ㄓㄨㄥ ㄨㄣˊ")], expected: "我用Zing輸入中文"),
    .init(name: "Token report", input: [.chinese("ㄗㄨㄟˋ ㄏㄡˋ ㄏㄨㄟˊ ㄅㄠˋ"), .literal("Token"), .chinese("ㄕˇ ㄩㄥˋ ㄌㄧㄤˋ")], expected: "最後回報Token使用量"),
    .init(name: "macOS at beginning", input: [.literal("macOS"), .chinese("ㄎㄜˇ ㄧˇ ㄕㄨ ㄖㄨˋ ㄓㄨㄥ ㄨㄣˊ")], expected: "macOS可以輸入中文"),
    .init(name: "Hello at beginning", input: [.literal("Hello"), .chinese("ㄋㄧˇ ㄏㄠˇ")], expected: "Hello你好"),
    .init(name: "EggIME at end", input: [.chinese("ㄐㄧㄣ ㄊㄧㄢ ㄘㄜˋ ㄕˋ"), .literal("EggIME")], expected: "今天測試EggIME"),
    .init(name: "Zing at end", input: [.chinese("ㄑㄧㄥˇ ㄒㄩㄢˇ ㄗㄜˊ"), .literal("Zing")], expected: "請選擇Zing"),
    .init(name: "lowercase mac between Chinese", input: [.chinese("ㄨㄛˇ ㄩㄥˋ"), .literal("mac"), .chinese("ㄕㄨ ㄖㄨˋ ㄓㄨㄥ ㄨㄣˊ")], expected: "我用mac輸入中文"),
    .init(name: "Hello then further Chinese", input: [.chinese("ㄕㄨ ㄖㄨˋ"), .literal("Hello"), .chinese("ㄗㄞˋ ㄒㄧㄡ ㄍㄞˇ")], expected: "輸入Hello再修改"),
    .init(name: "two English brands", input: [.literal("EggIME"), .chinese("ㄏㄢˋ"), .literal("Zing"), .chinese("ㄉㄡ ㄎㄜˇ ㄧˇ")], expected: "EggIME和Zing都可以"),
    .init(name: "Chinese comma English exclamation", input: [.chinese("ㄋㄧˇ ㄏㄠˇ"), .literal(",Hello!")], expected: "你好，Hello!"),
    .init(name: "English comma Chinese period", input: [.literal("Hello,"), .chinese("ㄕˋ ㄐㄧㄝˋ"), .chinesePeriod], expected: "Hello,世界。"),
    .init(name: "manual spaces around brand", input: [.chinese("ㄨㄛˇ ㄩㄥˋ"), .literal(" EggIME "), .chinese("ㄕㄨ ㄖㄨˋ ㄓㄨㄥ ㄨㄣˊ")], expected: "我用 EggIME 輸入中文"),
    .init(name: "literal version and Chinese suffix", input: [.literal("EggIME 0.1.0 "), .chinese("ㄎㄜˇ ㄧˇ ㄕㄨ ㄖㄨˋ")], expected: "EggIME 0.1.0 可以輸入"),
]

private func mixedFixture() -> (IMEComposer, URL) {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("mixed-\(UUID())")
    var settings = IMESettings()
    settings.llmRerankerEnabled = false
    settings.englishUsageMemoryEnabled = false
    settings.chineseSelectionMemoryEnabled = false
    settings.sentenceMemoryEnabled = false
    return (IMEComposer(settings: settings, userDirectory: root), root)
}

private func mixedType(_ keys: String, into composer: IMEComposer) {
    for key in keys { _ = composer.handle(KeyStroke(.text(String(key)))) }
}

private func mixedKeys(_ readings: String) -> String {
    // Deliberately declared locally rather than using PhoneticBuffer.map: a
    // broken production keyboard map must fail these fixtures as well.
    let symbols = Array("ㄅㄆㄇㄈㄉㄊㄋㄌㄍㄎㄏㄐㄑㄒㄓㄔㄕㄖㄗㄘㄙㄧㄨㄩㄚㄛㄜㄝㄞㄟㄠㄡㄢㄣㄤㄥㄦˊˇˋ˙")
    let keys = Array("1qaz2wsxedcrfv5tgbyhnujm8ik,9ol.0p;/-6347")
    let mapping = Dictionary(uniqueKeysWithValues: zip(symbols, keys))
    return readings.split(separator: " ").map { syllable in
        let tone = syllable.last.map { "ˊˇˋ˙".contains($0) } ?? false
        return String(syllable.map { mapping[$0]! }) + (tone ? "" : " ")
    }.joined()
}

struct MixedSentenceTests {
    @Test(arguments: 0..<mixedCases.count)
    func continuousMixedSentence(index: Int) {
        let sample = mixedCases[index]
        let (composer, root) = mixedFixture()
        defer { try? FileManager.default.removeItem(at: root) }
        var output = ""
        composer.onCommit = { output += $0 }
        for item in sample.input {
            switch item {
            case .chinese(let readings): mixedType(mixedKeys(readings), into: composer)
            case .chinesePeriod: composer.handle(KeyStroke(.text(">"), keyCode: 47, shift: true))
            case .literal(let text): mixedType(text, into: composer)
            }
        }
        #expect(sample.expected.hasPrefix(output), "An automatically committed sentence must preserve the expected prefix")
        let pending=String(sample.expected.dropFirst(output.count))
        #expect(selectExpectedTextWithoutRetyping(composer:composer,expected:pending),
                "\(sample.name): target must be reachable by candidate selection without retyping")
        _ = composer.handle(KeyStroke(.enter))
        #expect(output == sample.expected, "\(sample.name): unexpected mixed-input output")
        #expect(!composer.hasComposition, "\(sample.name): composition remained after Enter")
    }

    @Test func deletingAnEnglishWordMustRestoreChineseInput() {
        let (composer, root) = mixedFixture()
        defer { try? FileManager.default.removeItem(at: root) }
        var output = ""
        composer.onCommit = { output += $0 }
        mixedType(mixedKeys("ㄋㄧˇ ㄏㄠˇ") + "mac", into: composer)
        for _ in 0..<3 { _ = composer.handle(KeyStroke(.backspace)) }
        mixedType(mixedKeys("ㄋㄧˇ"), into: composer)
        _ = composer.handle(KeyStroke(.enter))
        #expect(output == "你好你")
        #expect(!composer.hasComposition)
    }

    @Test func correctingEnglishInsideMixedSentenceKeepsChinesePrefix() {
        let (composer, root) = mixedFixture()
        defer { try? FileManager.default.removeItem(at: root) }
        var output = ""
        composer.onCommit = { output += $0 }
        mixedType(mixedKeys("ㄋㄧˇ ㄏㄠˇ") + "Hellp", into: composer)
        _ = composer.handle(KeyStroke(.backspace))
        mixedType("o", into: composer)
        _ = composer.handle(KeyStroke(.enter))
        #expect(output == "你好Hello")
    }

    @Test func insertingEnglishBetweenChineseCharactersKeepsBothSides() {
        let (composer, root) = mixedFixture()
        defer { try? FileManager.default.removeItem(at: root) }
        var output = ""
        composer.onCommit = { output += $0 }
        mixedType(mixedKeys("ㄋㄧˇ ㄏㄠˇ"), into: composer)
        _ = composer.handle(KeyStroke(.left))
        mixedType("Hello", into: composer)
        _ = composer.handle(KeyStroke(.enter))
        #expect(output == "你Hello好")
    }
}
