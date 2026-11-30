import Foundation
import Testing
@testable import EggIMECore

private struct ChineseSentenceFixture: Sendable, CustomStringConvertible {
    let text: String
    let readings: String
    var description: String { text }
    var syllables: [String] { readings.split(separator: " ").map(String.init) }
}

// These are reference sentences from the conversation, with manually reviewed
// Mandarin pronunciations. Expected words are never taken from engine output.
private let continuousChineseFixtures: [ChineseSentenceFixture] = [
    .init(text: "我會接著確認它能否實際輸入", readings: "ㄨㄛˇ ㄏㄨㄟˋ ㄐㄧㄝ ㄓㄜ˙ ㄑㄩㄝˋ ㄖㄣˋ ㄊㄚ ㄋㄥˊ ㄈㄡˇ ㄕˊ ㄐㄧˋ ㄕㄨ ㄖㄨˋ"),
    .init(text: "選字清單也會縮小", readings: "ㄒㄩㄢˇ ㄗˋ ㄑㄧㄥ ㄉㄢ ㄧㄝˇ ㄏㄨㄟˋ ㄙㄨㄛ ㄒㄧㄠˇ"),
    .init(text: "數字需要獨立判斷", readings: "ㄕㄨˋ ㄗˋ ㄒㄩ ㄧㄠˋ ㄉㄨˊ ㄌㄧˋ ㄆㄢˋ ㄉㄨㄢˋ"),
    .init(text: "最後也會回報累計使用量", readings: "ㄗㄨㄟˋ ㄏㄡˋ ㄧㄝˇ ㄏㄨㄟˋ ㄏㄨㄟˊ ㄅㄠˋ ㄌㄟˇ ㄐㄧˋ ㄕˇ ㄩㄥˋ ㄌㄧㄤˋ"),
    .init(text: "已經出現了", readings: "ㄧˇ ㄐㄧㄥ ㄔㄨ ㄒㄧㄢˋ ㄌㄜ˙"),
    .init(text: "我會再測連續輸入與中英混打", readings: "ㄨㄛˇ ㄏㄨㄟˋ ㄗㄞˋ ㄘㄜˋ ㄌㄧㄢˊ ㄒㄩˋ ㄕㄨ ㄖㄨˋ ㄩˇ ㄓㄨㄥ ㄧㄥ ㄏㄨㄣˋ ㄉㄚˇ"),
    .init(text: "不會改動你原本開著的文件", readings: "ㄅㄨˋ ㄏㄨㄟˋ ㄍㄞˇ ㄉㄨㄥˋ ㄋㄧˇ ㄩㄢˊ ㄅㄣˇ ㄎㄞ ㄓㄜ˙ ㄉㄜ˙ ㄨㄣˊ ㄐㄧㄢˋ"),
    .init(text: "我不會把一次成功當作修好", readings: "ㄨㄛˇ ㄅㄨˋ ㄏㄨㄟˋ ㄅㄚˇ ㄧ ㄘˋ ㄔㄥˊ ㄍㄨㄥ ㄉㄤˋ ㄗㄨㄛˋ ㄒㄧㄡ ㄏㄠˇ"),
    .init(text: "我會反覆測試完整的按鍵流程", readings: "ㄨㄛˇ ㄏㄨㄟˋ ㄈㄢˇ ㄈㄨˋ ㄘㄜˋ ㄕˋ ㄨㄢˊ ㄓㄥˇ ㄉㄜ˙ ㄢˋ ㄐㄧㄢˋ ㄌㄧㄡˊ ㄔㄥˊ"),
    .init(text: "直接按空白完成一聲", readings: "ㄓˊ ㄐㄧㄝ ㄢˋ ㄎㄨㄥ ㄅㄞˊ ㄨㄢˊ ㄔㄥˊ ㄧ ㄕㄥ"),
    .init(text: "日期與編號也要保留", readings: "ㄖˋ ㄑㄧˊ ㄩˇ ㄅㄧㄢ ㄏㄠˋ ㄧㄝˇ ㄧㄠˋ ㄅㄠˇ ㄌㄧㄡˊ"),
    .init(text: "讓它更接近原本的緊湊程度", readings: "ㄖㄤˋ ㄊㄚ ㄍㄥˋ ㄐㄧㄝ ㄐㄧㄣˋ ㄩㄢˊ ㄅㄣˇ ㄉㄜ˙ ㄐㄧㄣˇ ㄘㄡˋ ㄔㄥˊ ㄉㄨˋ"),
    .init(text: "我會補上瀏覽器試打", readings: "ㄨㄛˇ ㄏㄨㄟˋ ㄅㄨˇ ㄕㄤˋ ㄌㄧㄡˊ ㄌㄢˇ ㄑㄧˋ ㄕˋ ㄉㄚˇ"),
    .init(text: "先前的情況目前尚未重現", readings: "ㄒㄧㄢ ㄑㄧㄢˊ ㄉㄜ˙ ㄑㄧㄥˊ ㄎㄨㄤˋ ㄇㄨˋ ㄑㄧㄢˊ ㄕㄤˋ ㄨㄟˋ ㄔㄨㄥˊ ㄒㄧㄢˋ"),
]

private func daqianKeys(for syllable: String) throws -> String {
    let reverse = Dictionary(uniqueKeysWithValues: PhoneticBuffer.map.map { (Character($0.value.symbol), $0.key) })
    var keys = ""
    for symbol in syllable {
        let key = try #require(reverse[symbol], "Unmapped reference phoneme: \(symbol)")
        keys.append(key)
    }
    if !syllable.contains(where: { "ˊˇˋ˙".contains($0) }) { keys.append(" ") }
    return keys
}

@Test(.serialized, arguments: continuousChineseFixtures)
private func continuousChineseKeepsEveryCompletedSyllable(_ fixture: ChineseSentenceFixture) throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("EggIME-sentence-\(UUID())")
    defer { try? FileManager.default.removeItem(at: folder) }
    var settings = IMESettings()
    settings.llmRerankerEnabled = false
    settings.englishUsageMemoryEnabled = false
    settings.chineseSelectionMemoryEnabled = false
    settings.sentenceMemoryEnabled = false
    let composer = IMEComposer(settings: settings, userDirectory: folder)
    var output = ""
    composer.onCommit = { output += $0 }
    var entered: [String] = []
    for syllable in fixture.syllables {
        for key in try daqianKeys(for: syllable) {
            _ = composer.handle(KeyStroke(.text(String(key))))
        }
        entered.append(syllable)
        // This catches routing/latching failures at their first bad syllable,
        // independently of whether the language model chose a homophone.
        #expect(composer.engine.state.readings == entered,
                "Sentence: \(fixture.text); stopped after: \(syllable); visible: \(composer.snapshot.text)")
        #expect(!composer.snapshot.text.contains(where: { $0.isASCII }),
                "Raw key leakage: \(fixture.text) -> \(composer.snapshot.text)")
    }
    #expect(selectExpectedTextWithoutRetyping(composer:composer,expected:fixture.text),
            "Reference wording must be reachable by candidate selection without retyping")
    _ = composer.handle(KeyStroke(.enter))
    #expect(!composer.hasComposition)
    #expect(output.count == fixture.text.count,
            "Lost/extra characters: \(fixture.text) -> \(output)")
    #expect(!output.contains(where: { $0.isASCII }),
            "Raw key leakage after commit: \(fixture.text) -> \(output)")
    // Exact reference wording is required after permitted homophone selection.
    #expect(output == fixture.text, "Reference wording: \(fixture.text); actual: \(output)")
}
