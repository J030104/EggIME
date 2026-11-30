import Foundation
import Testing
@testable import EggIMECore

private struct NumericRouteFixture: Sendable, CustomTestStringConvertible {
    let label: String
    let keys: String
    let expected: String
    var testDescription: String { label }
}

private let numericRouteFixtures: [NumericRouteFixture] = [
    .init(label: "大概 with consecutive fourth tones", keys: "284e94", expected: "大概"),
    .init(label: "row 283 is ㄉㄚˇ", keys: "283", expected: "打"),
    .init(label: "打字 uses two consecutive tones", keys: "283y4", expected: "打字"),
    .init(label: "我打字 retains digit-row Chinese", keys: "ji3283y4", expected: "我打字"),
    .init(label: "unambiguous integer", keys: "123", expected: "123"),
    .init(label: "year number", keys: "2026", expected: "2026"),
    .init(label: "slash date", keys: "2026/10/15", expected: "2026/10/15"),
    .init(label: "hyphen date", keys: "2026-10-15", expected: "2026-10-15"),
    .init(label: "decimal with grouping", keys: "1,000.25", expected: "1,000.25"),
    .init(label: "fractional number", keys: "0.5", expected: "0.5"),
    .init(label: "decimal digits include tone keys", keys: "123.456", expected: "123.456"),
    .init(label: "IPv4 address", keys: "192.168.1.1", expected: "192.168.1.1"),
    .init(label: "uppercase identifier", keys: "A123456789", expected: "A123456789"),
    .init(label: "short identifier P4", keys: "P4", expected: "P4"),
    .init(label: "short identifier O7", keys: "O7", expected: "O7"),
    .init(label: "number with kg", keys: "60kg", expected: "60kg"),
    .init(label: "number with pm", keys: "3pm", expected: "3pm"),
    .init(label: "English with version number", keys: "macOS26", expected: "macOS26"),
    .init(label: "Chinese followed by year", keys: "ji3m/42026", expected: "我用2026"),
    .init(label: "year followed by Chinese unit 年", keys: "2026su06", expected: "2026年"),
    .init(label: "numeric amount followed by Chinese unit 個", keys: "3ek4", expected: "3個"),
    .init(label: "Chinese numeric Chinese phrase", keys: "ji3m/43ek4", expected: "我用3個"),
]

/// These are desired input behaviors, not snapshots copied from current output.
/// The row is intentionally ambiguous: explicit Option/keypad routes below must
/// always be available when the user needs a literal 283 instead of 打.
@Suite(.serialized)
struct NumericRoutingTests {
    private func fixture() -> (IMEComposer, URL) {
        var settings = IMESettings()
        settings.llmRerankerEnabled = false
        settings.englishUsageMemoryEnabled = false
        settings.chineseSelectionMemoryEnabled = false
        settings.sentenceMemoryEnabled = false
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("EggIME-numeric-\(UUID())")
        return (IMEComposer(settings: settings, userDirectory: directory), directory)
    }

    private func type(_ text: String, on composer: IMEComposer) {
        for key in text { _ = composer.handle(KeyStroke(.text(String(key)))) }
    }

    @Test(arguments: numericRouteFixtures)
    private func realNumericRoutes(_ sample: NumericRouteFixture) {
        let (composer, directory) = fixture()
        defer { try? FileManager.default.removeItem(at: directory) }
        var output = ""
        composer.onCommit = { output += $0 }
        type(sample.keys, on: composer)
        _ = composer.handle(KeyStroke(.enter))
        #expect(output == sample.expected, "\(sample.label): keys=\(sample.keys)")
        #expect(!composer.hasComposition)
    }

    @Test(arguments: ["option", "keypad", "english"])
    func explicitLiteralNumbers(_ route: String) {
        let (composer, directory) = fixture()
        defer { try? FileManager.default.removeItem(at: directory) }
        composer.settings.englishOnly = route == "english"
        var output = ""
        composer.onCommit = { output += $0 }
        let codes: [UInt16] = [84, 91, 85] // keypad 2, 8, 3
        for (index, key) in "283".enumerated() {
            _ = composer.handle(KeyStroke(.text(String(key)), keyCode: route == "keypad" ? codes[index] : 0, option: route == "option"))
        }
        _ = composer.handle(KeyStroke(.enter))
        #expect(output == "283")
    }

    @Test func numericDateCanBeCorrectedWithoutConvertingItsTail() {
        let (composer, directory) = fixture()
        defer { try? FileManager.default.removeItem(at: directory) }
        var output = ""
        composer.onCommit = { output += $0 }
        type("2026/10/15", on: composer)
        _ = composer.handle(KeyStroke(.backspace))
        type("4", on: composer)
        _ = composer.handle(KeyStroke(.enter))
        #expect(output == "2026/10/14")
    }

    @Test func unfinishedDigitRowSyllableRemainsEditable() {
        let (composer, directory) = fixture()
        defer { try? FileManager.default.removeItem(at: directory) }
        var output = ""
        composer.onCommit = { output += $0 }
        type("28", on: composer)
        _ = composer.handle(KeyStroke(.backspace))
        type("83", on: composer)
        _ = composer.handle(KeyStroke(.enter))
        #expect(output == "打")
    }

    @Test func alwaysBopomofoDisablesNumericGuessAndAllowsToneBeforeFinal() {
        let (composer, directory) = fixture()
        defer { try? FileManager.default.removeItem(at: directory) }
        composer.settings.digitRowAlwaysBopomofo = true
        var output = ""
        composer.onCommit = { output += $0 }
        type("238", on: composer) // ㄉ, ˇ, ㄚ — allowed unordered Bopomofo
        _ = composer.handle(KeyStroke(.enter))
        #expect(output == "打")
        #expect(!NumericInputPolicy.isLiteralRun("2026", alwaysBopomofo: true))
        #expect(NumericInputPolicy.isLiteralRun("2026", alwaysBopomofo: false))
    }

    @Test func explicitLiteralRoutesRemainLiteralWhenAlwaysBopomofoIsEnabled() {
        let (composer, directory) = fixture()
        defer { try? FileManager.default.removeItem(at: directory) }
        composer.settings.digitRowAlwaysBopomofo = true
        var output = ""
        composer.onCommit = { output += $0 }
        for key in "2026/10/15" { _ = composer.handle(KeyStroke(.text(String(key)), option: true)) }
        _ = composer.handle(KeyStroke(.enter))
        #expect(output == "2026/10/15")
    }
}
