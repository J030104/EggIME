import Foundation
import Testing
@testable import EggIMECore

private func percentageComposer()->(IMEComposer,URL) {
    let folder=FileManager.default.temporaryDirectory.appendingPathComponent("EggIME-percent-public-\(UUID())")
    var settings=IMESettings();settings.llmRerankerEnabled=false;settings.englishUsageMemoryEnabled=false
    settings.chineseSelectionMemoryEnabled=false;settings.sentenceMemoryEnabled=false
    return (IMEComposer(settings:settings,userDirectory:folder),folder)
}
private func percentageType(_ keys:String,on composer:IMEComposer) {
    for key in keys {_=composer.handle(KeyStroke(.text(String(key)),shift:key.isUppercase || key=="%" || key=="+"))}
}
@Test func percentageNumbersStayLiteralAcrossIntegersDecimalsAndExponents() {
    let (composer,folder)=percentageComposer();defer{try? FileManager.default.removeItem(at:folder)}
    var output="";composer.onCommit={output += $0}
    for number in ["20","5","12.5","0.75","2.4","283","1,250.5","2.4e3","5.4E-2"] {
        for host in [false,true] {
            composer.cancel();output="";percentageType(number+"% ",on:composer)
            if host {composer.commitForHost()} else {_=composer.handle(KeyStroke(.enter))}
            #expect(output==number+"% ","percentage (host=\(host)) \(number)% -> \(output)")
        }
    }
}
@Test func percentageSuffixPreservesChineseEnglishAndExplicitNumericRoutes() {
    let (composer,folder)=percentageComposer();defer{try? FileManager.default.removeItem(at:folder)}
    var output="";composer.onCommit={output += $0}
    for (keys,expected) in [("ji3m/420%2k7","我用20%的"),("283%2k7","283%的"),("2.4e3%2k7","2.4e3%的"),("20%off","20%off"),("Hello20%","Hello20%")] {
        composer.cancel();output="";percentageType(keys,on:composer)
        _=selectExpectedTextWithoutRetyping(composer:composer,expected:expected)
        _=composer.handle(KeyStroke(.enter))
        #expect(output==expected,"numeric percent suffix \(keys) -> \(output)")
    }
    for forced in [false,true] {
      composer.settings.digitRowAlwaysBopomofo=forced
      for route in ["option","keypad","host"] {
        composer.cancel();output="";composer.contextBeforeCursor=""
        if route=="option" {
            for key in "283%" {_=composer.handle(KeyStroke(.text(String(key)),shift:key=="%",option:true))}
        } else if route=="keypad" {
            for (index,key) in "283".enumerated() {_=composer.handle(KeyStroke(.text(String(key)),keyCode:[UInt16(84),91,85][index]))}
            percentageType("%",on:composer)
        } else {
            composer.contextBeforeCursor="使用率20";percentageType("%",on:composer)
        }
        _=composer.handle(KeyStroke(.enter))
        #expect(output==(route=="host" ? "%" : "283%"),"percent literal route \(route): \(output)")
    }
    }
}
@Test func percentageRecoveryHonorsForcedModeAndExplicitChineseSelection() {
    let (composer,folder)=percentageComposer();defer{try? FileManager.default.removeItem(at:folder)}
    var output="";composer.onCommit={output += $0}
    for (forced,chosen,expected) in [(false,false,"283%"),(true,false,"打％"),(false,true,"打％")] {
        composer.cancel();output="";composer.settings.digitRowAlwaysBopomofo=forced
        percentageType("283",on:composer)
        if chosen {
            _=composer.handle(KeyStroke(.down))
            if let candidate=composer.snapshot.candidates.first(where:{$0.text=="打"}) {composer.chooseCandidate(id:candidate.id)}
        }
        percentageType("%",on:composer);_=composer.handle(KeyStroke(.enter))
        #expect(output==expected,"forced=\(forced), manual=\(chosen) -> \(output)")
    }
}
