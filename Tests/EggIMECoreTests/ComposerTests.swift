import Foundation
import Testing
@testable import EggIMECore

private func composeFixture() -> (IMEComposer,URL) {
    let directory=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    var settings=IMESettings();settings.llmRerankerEnabled=false;settings.englishUsageMemoryEnabled=false;settings.chineseSelectionMemoryEnabled=false
    return (IMEComposer(settings:settings,userDirectory:directory),directory)
}
private func type(_ keys:String,on composer:IMEComposer) {
    for key in keys {_=composer.handle(KeyStroke(.text(String(key))))}
}

@Test func phraseGridRetainsConsecutiveSyllables() throws {
    let (composer,folder)=composeFixture();defer{try? FileManager.default.removeItem(at:folder)}
    #expect(composer.engine.isReady)
    type("su3cl3",on:composer)
    #expect(composer.engine.state.readings==["ㄋㄧˇ","ㄏㄠˇ"])
    #expect(composer.snapshot.text=="你好")
    var committed="";composer.onCommit={committed += $0}
    #expect(composer.handle(KeyStroke(.enter)))
    #expect(committed=="你好")
    #expect(!composer.hasComposition)
}

@Test func alreadyPhraseCompletesWithFirstToneSpace() throws {
    let (composer,folder)=composeFixture();defer{try? FileManager.default.removeItem(at:folder)}
    var output="";composer.onCommit={output += $0}
    type("u3ru/ ",on:composer)
    #expect(composer.engine.state.readings==["ㄧˇ","ㄐㄧㄥ"])
    #expect(composer.snapshot.text=="已經")
    _=composer.handle(KeyStroke(.enter))
    #expect(output=="已經")
    #expect(!composer.hasComposition)
}

@Test func enterCompletesPendingFirstToneAfterChinese() throws {
    let (composer,folder)=composeFixture();defer{try? FileManager.default.removeItem(at:folder)}
    var output="";composer.onCommit={output += $0}
    type("u3ru/",on:composer)
    _=composer.handle(KeyStroke(.enter))
    #expect(output=="已經")
    #expect(!composer.hasComposition)
}

@Test func digitRowCompletesBopomofoBeforeNumericFallback() throws {
    let (composer,folder)=composeFixture();defer{try? FileManager.default.removeItem(at:folder)}
    var output="";composer.onCommit={output += $0}
    type("283",on:composer)
    #expect(composer.engine.state.readings==["ㄉㄚˇ"])
    _=composer.handle(KeyStroke(.enter))
    #expect(output=="打")
}

@Test func literalNumberRoutesStayLiteral() throws {
    for sample in ["2026/10/15","1,000.25","A123456789","P4","O7","hello3"] {
        let (composer,folder)=composeFixture();defer{try? FileManager.default.removeItem(at:folder)}
        var output="";composer.onCommit={output += $0}
        type(sample,on:composer)
        _=composer.handle(KeyStroke(.enter))
        #expect(output==sample)
    }
    for mode in ["option","keypad","english"] {
        let (composer,folder)=composeFixture();defer{try? FileManager.default.removeItem(at:folder)}
        var output="";composer.onCommit={output += $0}
        composer.settings.englishOnly = mode == "english"
        for char in "283" {
            _=composer.handle(KeyStroke(.text(String(char)),keyCode:mode == "keypad" ? 83 : 0,option:mode == "option"))
        }
        _=composer.handle(KeyStroke(.enter))
        #expect(output=="283")
    }
}
@Test func mixedRawEnglishHasNoDefaultBoundarySpace() throws {
    let (composer,folder)=composeFixture();defer{try? FileManager.default.removeItem(at:folder)}
    var output="";composer.onCommit={output += $0}
    type("su3cl3Hello",on:composer)
    _=composer.handle(KeyStroke(.enter))
    #expect(output=="你好Hello")
}
@Test func mixedSpacingCanBeEnabled() throws {
    let (composer,folder)=composeFixture();defer{try? FileManager.default.removeItem(at:folder)}
    composer.settings.autoSpaceBetweenChineseAndEnglish=true
    var output="";composer.onCommit={output += $0}
    type("su3cl3Hello",on:composer)
    _=composer.handle(KeyStroke(.enter))
    #expect(output=="你好 Hello")
}
@Test func unorderedToneAndBackspaceRemainEditable() throws {
    let (composer,folder)=composeFixture();defer{try? FileManager.default.removeItem(at:folder)}
    type("x7k",on:composer)
    #expect(composer.engine.state.readings==["ㄌㄜ˙"])
    #expect(composer.handle(KeyStroke(.backspace)))
    #expect(!composer.hasComposition)
}
@Test func cursorInsertionPreservesRightHandChinese() throws {
    let (composer,folder)=composeFixture();defer{try? FileManager.default.removeItem(at:folder)}
    type("su3cl3",on:composer)
    _=composer.handle(KeyStroke(.left))
    type("X",on:composer)
    var output="";composer.onCommit={output += $0}
    _=composer.handle(KeyStroke(.enter))
    #expect(output=="你X好")
}
@Test func plainModeShowsCandidatesAndCommitsSelection() throws {
    let (composer,folder)=composeFixture();defer{try? FileManager.default.removeItem(at:folder)}
    composer.plainMode=true
    var output="";composer.onCommit={output += $0}
    type("su3",on:composer)
    #expect(!composer.snapshot.candidates.isEmpty)
    let first=try #require(composer.snapshot.candidates.first)
    composer.chooseCandidate(id:first.id)
    #expect(output==first.text)
    #expect(!composer.hasComposition)
}

@Test func englishPrefixIsPreservedWhenChineseTailFinishes() throws {
    let (composer,folder)=composeFixture();defer{try? FileManager.default.removeItem(at:folder)}
    var output="";composer.onCommit={output += $0}
    type("su3cl3macsu3",on:composer)
    _=composer.handle(KeyStroke(.enter))
    #expect(output=="你好mac你")
}

@Test func literalPunctuationNeverDisappearsIntoPhoneticSlots() throws {
    let (composer,folder)=composeFixture();defer{try? FileManager.default.removeItem(at:folder)}
    var output="";composer.onCommit={output += $0}
    type("20% ",on:composer)
    _=composer.handle(KeyStroke(.enter))
    #expect(output=="20% ")
}

@Test func englishWordAndDigitRemainEnglish() throws {
    let (composer,folder)=composeFixture();defer{try? FileManager.default.removeItem(at:folder)}
    var output="";composer.onCommit={output += $0}
    type("hello3",on:composer)
    _=composer.handle(KeyStroke(.enter))
    #expect(output=="hello3")
}

@Test func bopomofoOutputKeepsEverySymbolInOrder() throws {
    let (composer,folder)=composeFixture();defer{try? FileManager.default.removeItem(at:folder)}
    composer.settings.bopomofoOutput=true
    var output="";composer.onCommit={output += $0}
    type("1qaz",on:composer)
    _=composer.handle(KeyStroke(.enter))
    #expect(output=="ㄅㄆㄇㄈ")
}

@Test func tabCompletionBoundaryIsSeparatelyOptional() throws {
    for enabled in [false,true] {
        let (composer,folder)=composeFixture();defer{try? FileManager.default.removeItem(at:folder)}
        composer.settings.spaceAfterEnglishCompletion=enabled
        var output="";composer.onCommit={output += $0}
        type("intel",on:composer)
        let predicted=composer.snapshot.prediction
        #expect(!predicted.isEmpty)
        _=composer.handle(KeyStroke(.tab))
        type("World",on:composer)
        _=composer.handle(KeyStroke(.enter))
        #expect(output==predicted+(enabled ? " " : "")+"World")
    }
}

@Test func numericKeypadIsLiteralInChineseMode() throws {
    let (composer,folder)=composeFixture();defer{try? FileManager.default.removeItem(at:folder)}
    var output="";composer.onCommit={output += $0}
    _=composer.handle(KeyStroke(.text("1"),keyCode:83))
    _=composer.handle(KeyStroke(.text("2"),keyCode:84))
    _=composer.handle(KeyStroke(.enter,keyCode:76))
    #expect(output=="12")
}
