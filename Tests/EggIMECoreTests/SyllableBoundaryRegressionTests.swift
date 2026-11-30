import Foundation
import Testing
@testable import EggIMECore

@Test func completedYiFollowedByAnKeepsTwoSyllables() {
    let folder=FileManager.default.temporaryDirectory.appendingPathComponent("EggIME-yi-an-\(UUID())")
    defer { try? FileManager.default.removeItem(at:folder) }
    var settings=IMESettings()
    settings.llmRerankerEnabled=false
    settings.englishUsageMemoryEnabled=false
    settings.chineseSelectionMemoryEnabled=false
    let composer=IMEComposer(settings:settings,userDirectory:folder)
    var trace:[[String:Any]]=[]
    for key in "u30 " {
        _=composer.handle(KeyStroke(.text(String(key))))
        trace.append(["key":String(key),"text":composer.snapshot.text,"readings":composer.engine.state.readings])
    }
    print("YI-AN-BOUNDARY \(trace)")
    #expect(composer.engine.state.readings==["ㄧˇ","ㄢ"],"A completed third-tone syllable followed by first-tone an must not become single yan3: \(trace)")
}

@Test func completedSyllablesDoNotAbsorbLegalFirstToneFollowers() {
    let folder=FileManager.default.temporaryDirectory.appendingPathComponent("EggIME-tone-boundaries-\(UUID())")
    defer { try? FileManager.default.removeItem(at:folder) }
    var settings=IMESettings();settings.llmRerankerEnabled=false;settings.englishUsageMemoryEnabled=false;settings.chineseSelectionMemoryEnabled=false
    let composer=IMEComposer(settings:settings,userDirectory:folder)
    // Each pair also has a valid, conflicting single-syllable interpretation.
    let cases:[(String,[String])]=[
        ("u30 ",["ㄧˇ","ㄢ"]),("u48 ",["ㄧˋ","ㄚ"]),
        ("u6p ",["ㄧˊ","ㄣ"]),("j3; ",["ㄨˇ","ㄤ"]),
        ("m30 ",["ㄩˇ","ㄢ"]),("03vm ",["ㄢˇ","ㄒㄩ"]),
        ("04vm ",["ㄢˋ","ㄒㄩ"]),("u30 5j; ",["ㄧˇ","ㄢ","ㄓㄨㄤ"])
    ]
    for (keys,expected) in cases {
        composer.cancel()
        for key in keys {_=composer.handle(KeyStroke(.text(String(key))))}
        #expect(composer.engine.state.readings==expected,"\(keys) must keep \(expected), got \(composer.engine.state.readings)")
    }
}

@Test func ambiguousSingleSyllableReorderingRemainsAnExplicitCandidate() throws {
    let folder=FileManager.default.temporaryDirectory.appendingPathComponent("EggIME-boundary-choice-\(UUID())")
    defer { try? FileManager.default.removeItem(at:folder) }
    var settings=IMESettings();settings.llmRerankerEnabled=false;settings.englishUsageMemoryEnabled=false;settings.chineseSelectionMemoryEnabled=false
    let composer=IMEComposer(settings:settings,userDirectory:folder)
    for keys in ["03vm ","03vm"] {
        composer.cancel()
        for key in keys {_=composer.handle(KeyStroke(.text(String(key))))}
        _=composer.handle(KeyStroke(.down))
        #expect(composer.engine.state.readings==["ㄢˇ","ㄒㄩ"])
        let candidate=try #require(composer.snapshot.candidates.first(where:{$0.text=="選"}))
        composer.chooseCandidate(id:candidate.id)
        #expect(composer.engine.state.readings==["ㄒㄩㄢˇ"])
        #expect(composer.snapshot.text=="選")
    }
}

@Test func installedPhraseRemainsSelectableWithoutDeletingOrRetyping() {
    let folder=FileManager.default.temporaryDirectory.appendingPathComponent("EggIME-installed-phrase-\(UUID())")
    defer { try? FileManager.default.removeItem(at:folder) }
    var settings=IMESettings();settings.llmRerankerEnabled=false;settings.englishUsageMemoryEnabled=false;settings.chineseSelectionMemoryEnabled=false
    let composer=IMEComposer(settings:settings,userDirectory:folder)
    var output="";composer.onCommit={output += $0}
    for key in "u30 5j; " {_=composer.handle(KeyStroke(.text(String(key))))}
    #expect(composer.engine.state.readings==["ㄧˇ","ㄢ","ㄓㄨㄤ"])
    #expect(selectExpectedTextWithoutRetyping(composer:composer,expected:"已安裝",record:{print("YI-AN-CHOICE \($0)")}))
    _=composer.handle(KeyStroke(.enter))
    #expect(output=="已安裝")
}

@Test func firstToneFollowersSurviveEveryCompletionExit() {
    let folder=FileManager.default.temporaryDirectory.appendingPathComponent("EggIME-boundary-exits-\(UUID())")
    defer { try? FileManager.default.removeItem(at:folder) }
    var settings=IMESettings();settings.llmRerankerEnabled=false;settings.englishUsageMemoryEnabled=false;settings.chineseSelectionMemoryEnabled=false
    let composer=IMEComposer(settings:settings,userDirectory:folder)
    var output="";composer.onCommit={output += $0}
    for exit in ["space","down","enter","host","comma"] {
        composer.cancel();output=""
        for key in "u30" {_=composer.handle(KeyStroke(.text(String(key))))}
        switch exit {
        case "space":_=composer.handle(KeyStroke(.text(" ")))
        case "down":_=composer.handle(KeyStroke(.down))
        case "enter":_=composer.handle(KeyStroke(.enter))
        case "host":composer.commitForHost()
        default:_=composer.handle(KeyStroke(.text("<"),keyCode:43,shift:true))
        }
        let result=output+composer.snapshot.text
        #expect(result.hasPrefix("以安") || result.hasPrefix("已安"),"\(exit) merged or lost syllables: \(result)")
        #expect(!result.contains("演"))
    }
}

@Test func explicitReorderingPreservesPinnedTextToTheRight() throws {
    let folder=FileManager.default.temporaryDirectory.appendingPathComponent("EggIME-boundary-pins-\(UUID())")
    defer { try? FileManager.default.removeItem(at:folder) }
    var settings=IMESettings();settings.llmRerankerEnabled=false;settings.englishUsageMemoryEnabled=false;settings.chineseSelectionMemoryEnabled=false
    let composer=IMEComposer(settings:settings,userDirectory:folder)
    for key in "03" {_=composer.handle(KeyStroke(.text(String(key))))}
    _=composer.handle(KeyStroke(.down))
    let right=try #require(composer.snapshot.candidates.first(where:{$0.text=="俺"}))
    composer.chooseCandidate(id:right.id)
    _=composer.handle(KeyStroke(.home))
    for key in "03vm " {_=composer.handle(KeyStroke(.text(String(key))))}
    _=composer.handle(KeyStroke(.down))
    let merged=try #require(composer.snapshot.candidates.first(where:{$0.text=="選" && $0.id<0}))
    composer.chooseCandidate(id:merged.id)
    #expect(composer.engine.state.readings==["ㄒㄩㄢˇ","ㄢˇ"])
    #expect(composer.engine.state.cursor==1)
    #expect(composer.engine.state.nodes.last?.text=="俺")
    #expect(composer.engine.state.nodes.last?.pinned==true)
}

@Test func dismissedReorderingCannotChangeLaterComposition() throws {
    let folder=FileManager.default.temporaryDirectory.appendingPathComponent("EggIME-boundary-stale-\(UUID())")
    defer { try? FileManager.default.removeItem(at:folder) }
    var settings=IMESettings();settings.llmRerankerEnabled=false;settings.englishUsageMemoryEnabled=false;settings.chineseSelectionMemoryEnabled=false
    let composer=IMEComposer(settings:settings,userDirectory:folder)
    for key in "03vm " {_=composer.handle(KeyStroke(.text(String(key))))}
    _=composer.handle(KeyStroke(.down))
    let stale=try #require(composer.snapshot.candidates.first(where:{$0.id<0}))
    _=composer.handle(KeyStroke(.escape))
    _=composer.handle(KeyStroke(.text("X")))
    let text=composer.snapshot.text
    let readings=composer.engine.state.readings
    composer.chooseCandidate(id:stale.id)
    #expect(composer.snapshot.text==text)
    #expect(composer.engine.state.readings==readings)
    #expect(composer.snapshot.text.hasSuffix("X"))
}
