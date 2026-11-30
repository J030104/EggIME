import Foundation
import Testing
@testable import EggIMECore

private func scientificComposer() -> (IMEComposer,URL) {
    let folder=FileManager.default.temporaryDirectory.appendingPathComponent("EggIME-scientific-public-\(UUID())")
    var settings=IMESettings();settings.llmRerankerEnabled=false;settings.englishUsageMemoryEnabled=false
    settings.chineseSelectionMemoryEnabled=false;settings.sentenceMemoryEnabled=false
    return (IMEComposer(settings:settings,userDirectory:folder),folder)
}
private func scientificType(_ keys:String,on composer:IMEComposer) {
    for key in keys {_=composer.handle(KeyStroke(.text(String(key)),shift:key.isUppercase || key=="+"))}
}
private let scientificSamples=["2.4e3","5.4e-2","2.4E+3","7e5","8E-4","123.45e+6","0.75E2","1e0","1,250.5E-2"]

@Test func scientificNumbersKeepMantissaExponentAndExponentSignLiteral() {
    let (composer,folder)=scientificComposer();defer{try? FileManager.default.removeItem(at:folder)}
    var output="";composer.onCommit={output += $0}
    for number in scientificSamples {
        for host in [false,true] {
            composer.cancel();output="";scientificType(number,on:composer)
            if host {composer.commitForHost()} else {_=composer.handle(KeyStroke(.enter))}
            #expect(output==number,"scientific grammar must retain \(number) (host=\(host)), got \(output)")
            #expect(!composer.hasComposition)
        }
    }
}

@Test func scientificNumbersSplitFromFollowingChineseQuantifiersWithoutRetyping() {
    let (composer,folder)=scientificComposer();defer{try? FileManager.default.removeItem(at:folder)}
    var output="";composer.onCommit={output += $0}
    for number in ["2.4e3","5.4e-2","7E+5","0.75E2"] {
        composer.cancel();output="";scientificType("ji3m/4"+number+"ek4",on:composer)
        let expected="我用"+number+"個"
        _=selectExpectedTextWithoutRetyping(composer:composer,expected:expected)
        _=composer.handle(KeyStroke(.enter))
        #expect(output==expected,"scientific number + ㄍㄜˋ must preserve numeric prefix: \(output)")
    }
}

@Test func forcedDigitRowPhoneticsOverrideEveryNumberUnitGuard() {
    let samples=[("3ms","ㄋㄩˇ","女"),("3pm","ㄩㄣˇ","允"),("6pm","ㄩㄣˊ","雲")]
    let (composer,folder)=scientificComposer();defer{try? FileManager.default.removeItem(at:folder)}
    var output="";composer.onCommit={output += $0}
    for (keys,reading,expected) in samples {
        for forced in [false,true] {
            composer.cancel();output="";composer.settings.digitRowAlwaysBopomofo=forced
            scientificType(keys,on:composer);_=composer.handle(KeyStroke(.down))
            if forced {
                #expect(composer.engine.state.readings==[reading],"forced mode \(keys): \(composer.snapshot.text)")
                if let choice=composer.snapshot.candidates.first(where:{$0.text==expected}) {composer.chooseCandidate(id:choice.id)}
                else if !composer.snapshot.candidates.isEmpty {_=composer.handle(KeyStroke(.escape))}
            }
            _=composer.handle(KeyStroke(.enter))
            #expect(output==(forced ? expected : keys),"forced=\(forced) \(keys) -> \(output)")
        }
    }
}

@Test func forcedDigitRowStillHonorsOptionKeypadAndEnglishLiteralExits() {
    let (composer,folder)=scientificComposer();defer{try? FileManager.default.removeItem(at:folder)}
    composer.settings.digitRowAlwaysBopomofo=true
    var output="";composer.onCommit={output += $0}
    for route in ["option","keypad","english"] {
        composer.cancel();output="";composer.settings.englishOnly=route=="english"
        if route=="english" {scientificType("3ms",on:composer)}
        else {
            let keypad:[UInt16]=[84,91,85]
            for (index,key) in "283".enumerated() {_=composer.handle(KeyStroke(.text(String(key)),keyCode:route=="keypad" ? keypad[index] : 0,option:route=="option"))}
        }
        _=composer.handle(KeyStroke(.enter))
        #expect(output==(route=="english" ? "3ms" : "283"))
    }
}

@Test func scientificLiteralBackspaceNeverResurrectsProvisionalChinese() {
    let (composer,folder)=scientificComposer();defer{try? FileManager.default.removeItem(at:folder)}
    for number in ["2.4e3","5.4E-2","7e+5"] {
        composer.cancel();scientificType("su3cl3"+number,on:composer)
        #expect(composer.snapshot.text=="你好"+number)
        for _ in number {_=composer.handle(KeyStroke(.backspace))}
        #expect(composer.snapshot.text=="你好","clear visible scientific suffix without ghost text: \(composer.snapshot.text)")
    }
}

@Test func scientificRecoveryNeverOverwritesAnExplicitChineseChoiceOrAnAbandonedExponent() {
    let (composer,folder)=scientificComposer();defer{try? FileManager.default.removeItem(at:folder)}
    var output="";composer.onCommit={output += $0}
    scientificType("2.4",on:composer);_=composer.handle(KeyStroke(.down))
    if let chosen=composer.snapshot.candidates.first(where:{$0.text=="豆"}) {composer.chooseCandidate(id:chosen.id)}
    #expect(composer.snapshot.text=="豆")
    scientificType("E3",on:composer);_=composer.handle(KeyStroke(.enter))
    #expect(output=="豆E3")
    composer.cancel();scientificType("2.4ek ",on:composer)
    #expect(composer.engine.state.readings==["ㄉㄡˋ","ㄍㄜ"],"an incomplete exponent that becomes a valid next syllable must not turn the prior Chinese into digits")
}

@Test func scientificNotationOverlapsWithChinesePhrases() {
    let (composer, folder) = scientificComposer()
    defer { try? FileManager.default.removeItem(at: folder) }
    var output = ""
    composer.onCommit = { output += $0 }
    for (keys, expected) in [
        ("284e94", "大概"), ("284e93", "大改"), ("56e03", "質感"),
        ("203e03", "膽敢"), ("193e03", "百感"), ("284e04", "大幹"),
        ("2.4e0 ", "豆乾"), ("196e0 ", "白乾"), ("584e0 ", "榨乾"),
        ("53e03", "只敢"), (".3e03", "偶感"), ("284e94g4", "大概是"),
        ("284E94", "284E94"), ("284e+94", "284e+94"),
        ("284e9", "284e9"), ("284e99", "284e99"), ("284e9%", "284e9%"),
        ("284e9kg", "284e9kg"), ("2.4e8", "2.4e8")
    ] {
        for host in [false, true] {
            composer.cancel()
            output = ""
            scientificType(keys, on: composer)
            if host { composer.commitForHost() } else { _ = composer.handle(KeyStroke(.enter)) }
            #expect(output == expected, "keys=\(keys), host=\(host)")
        }
    }
}

@Test func rareScientificOverlapRemainsSelectableAtItsNormalRank() throws {
    let (composer, folder) = scientificComposer()
    defer { try? FileManager.default.removeItem(at: folder) }
    scientificType("204e93", on: composer)
    #expect(composer.engine.state.readings == ["ㄉㄢˋ", "ㄍㄞˇ"])
    composer.handle(KeyStroke(.down))
    let candidate = try #require(composer.snapshot.candidates.first { $0.text == "憚改" })
    composer.chooseCandidate(id: candidate.id)
    var output = ""
    composer.onCommit = { output += $0 }
    composer.handle(KeyStroke(.enter))
    #expect(output == "憚改")
}
