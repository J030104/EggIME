import Foundation
import Testing
@testable import EggIMECore

private func structuredComposer()->(IMEComposer,URL) {
    let folder=FileManager.default.temporaryDirectory.appendingPathComponent("EggIME-structured-number-\(UUID())")
    var settings=IMESettings();settings.llmRerankerEnabled=false
    settings.englishUsageMemoryEnabled=false;settings.chineseSelectionMemoryEnabled=false;settings.sentenceMemoryEnabled=false
    return (IMEComposer(settings:settings,userDirectory:folder),folder)
}
private func structuredType(_ keys:String,on composer:IMEComposer) {
    for key in keys {_=composer.handle(KeyStroke(.text(String(key))))}
}

@Test func laterNumericSeparatorRecoversOnlyAnUnconfirmedNumericOriginSyllable() {
    let (composer,folder)=structuredComposer();defer{try? FileManager.default.removeItem(at:folder)}
    var output="";composer.onCommit={output += $0}
    for sample in ["2.4.1","2.4.1.8","283.5","2830.5","2/3/25","2/32/10","2.42.1"] {
        composer.cancel();output="";structuredType(sample,on:composer)
        _=composer.handle(KeyStroke(.enter))
        #expect(output==sample,"ordinary structured number \(sample) -> \(output)")
    }
    composer.cancel();output="";structuredType("2.4",on:composer)
    #expect(composer.engine.state.readings==["ㄉㄡˋ"])
    #expect(composer.snapshot.text != "2.4")
}

@Test func repeatedDigitRowSyllableSurvivesNumericSeparatorRecovery() {
    let (composer, folder) = structuredComposer()
    defer { try? FileManager.default.removeItem(at: folder) }
    var output = ""
    composer.onCommit = { output += $0 }

    structuredType("2/32/", on: composer)
    #expect(composer.engine.state.readings == ["ㄉㄥˇ"])
    #expect(composer.snapshot.text == "等ㄉㄥ")
    structuredType("3", on: composer)
    #expect(composer.engine.state.readings == ["ㄉㄥˇ", "ㄉㄥˇ"])
    _ = composer.handle(KeyStroke(.enter))
    #expect(output == "等等")
}

@Test func decimalAndGroupedUnitsAllowOrdinaryChineseTail() {
    let (composer,folder)=structuredComposer();defer{try? FileManager.default.removeItem(at:folder)}
    var output="";composer.onCommit={output += $0}
    for (keys,expected) in [("3.5kg2k7","3.5kg的"),("1,000.25kg2k7","1,000.25kg的"),("60kg2k7","60kg的"),("3.5kg1l ","3.5kg包"),("ji31833.5kg2k7","我把3.5kg的")] {
        composer.cancel();output="";structuredType(keys,on:composer)
        _=composer.handle(KeyStroke(.enter))
        #expect(output==expected,"number/unit/Chinese \(keys) -> \(output)")
    }
}

@Test func choosingNumericSoundWordConfirmsItBeforeFurtherPunctuation() {
    let (composer,folder)=structuredComposer();defer{try? FileManager.default.removeItem(at:folder)}
    var output="";composer.onCommit={output += $0}
    structuredType("2.4",on:composer)
    _=composer.handle(KeyStroke(.down))
    let candidate=composer.snapshot.candidates.first{$0.text=="豆"}
    #expect(candidate != nil)
    if let candidate {composer.chooseCandidate(id:candidate.id)}
    structuredType(".1",on:composer)
    _=composer.handle(KeyStroke(.enter))
    #expect(output.hasPrefix("豆"))
    #expect(!output.contains("2.4"))
}
