import Foundation
import Testing
@testable import EggIMECore

private func hostComposer()->(IMEComposer,URL) {
    let folder=FileManager.default.temporaryDirectory.appendingPathComponent("EggIME-host-commit-\(UUID())")
    var settings=IMESettings();settings.llmRerankerEnabled=false;settings.englishUsageMemoryEnabled=false
    settings.chineseSelectionMemoryEnabled=false;settings.sentenceMemoryEnabled=false
    return (IMEComposer(settings:settings,userDirectory:folder),folder)
}
private func hostType(_ keys:String,on composer:IMEComposer) {
    for key in keys {_=composer.handle(KeyStroke(.text(String(key))))}
}
// Exercise the explicit external-client boundary, not low-level segment commit.
private func hostFlush(_ composer:IMEComposer) {composer.commitForHost()}

@Test func sixHostBoundariesMatchResolvedEnterWithoutRawLeak() {
    let samples=[("u3ru/","已經"),("su3cl3u3ru/","你好已經"),("EggIMEu3ru/","EggIME已經"),("ru xm4","機率"),("hello","hello"),("3.5kg","3.5kg")]
    let (composer,folder)=hostComposer();defer{try? FileManager.default.removeItem(at:folder)}
    var output="";composer.onCommit={output += $0}
    for (keys,expected) in samples {
        composer.cancel();output="";hostType(keys,on:composer);hostFlush(composer)
        #expect(output==expected,"host boundary \(keys) -> \(output)")
        #expect(!composer.hasComposition)
        let hostOutput=output
        composer.cancel();output="";hostType(keys,on:composer);_=composer.handle(KeyStroke(.enter))
        #expect(output==hostOutput,"Enter and host must resolve the same typed input")
    }
}

@Test func hostBoundaryClosesEnglishPredictionWithoutAcceptingIt() {
    let (composer,folder)=hostComposer();defer{try? FileManager.default.removeItem(at:folder)}
    var output="";composer.onCommit={output += $0}
    hostType("intel",on:composer);_=composer.handle(KeyStroke(.down))
    #expect(composer.snapshot.candidates.contains{$0.text != "intel"})
    hostFlush(composer)
    #expect(output=="intel")
    #expect(composer.snapshot.candidates.isEmpty)
}

@Test func hostBoundaryPreservesConfirmedChineseAndIgnoresUnconfirmedHighlight() {
    let (composer,folder)=hostComposer();defer{try? FileManager.default.removeItem(at:folder)}
    var output="";composer.onCommit={output += $0}
    for confirmed in [false,true] {
        composer.cancel();output="";hostType("su3",on:composer);_=composer.handle(KeyStroke(.down))
        if confirmed,let choice=composer.snapshot.candidates.first(where:{$0.text=="妳"}) {
            composer.chooseCandidate(id:choice.id);_=composer.handle(KeyStroke(.down))
        }
        let actualComposition=composer.snapshot.text
        _=composer.handle(KeyStroke(.down)) // Highlight a different item, but do not select it.
        hostFlush(composer)
        #expect(output==actualComposition)
        if confirmed {#expect(output=="妳")}
    }
}

@Test func hostBoundaryPreservesOutputModesAndInvalidPendingText() {
    let (composer,folder)=hostComposer();defer{try? FileManager.default.removeItem(at:folder)}
    var output="";composer.onCommit={output += $0}
    composer.settings.bopomofoOutput=true
    hostType("su3",on:composer);hostFlush(composer);#expect(output=="ㄋㄧˇ")
    composer.settings.bopomofoOutput=false;composer.settings.englishOnly=true;output=""
    hostType("u3ru/",on:composer);hostFlush(composer);#expect(output=="u3ru/")
    composer.settings.englishOnly=false;composer.settings.simplifiedOutput=true;output=""
    hostType("u3ru/",on:composer);hostFlush(composer)
    let hostOutput=output;output="";hostType("u3ru/",on:composer);_=composer.handle(KeyStroke(.enter))
    #expect(hostOutput=="已经")
    #expect(output==hostOutput)
    composer.settings.simplifiedOutput=false;composer.settings.smartModeEnabled=false;output=""
    hostType("zz",on:composer);hostFlush(composer)
    #expect(output=="zz");#expect(!composer.hasComposition)
}

@Test func outputScriptAppliesToDictionaryCandidatesCompositionAndCommit() throws {
    let (composer,folder)=hostComposer();defer{try? FileManager.default.removeItem(at:folder)}
    var output=""
    composer.onCommit={output += $0}

    hostType("eji6",on:composer) // ㄍㄨㄛˊ, with 國 and 国 in the bundled dictionary.
    _=composer.handle(KeyStroke(.down))
    let source=try #require(composer.engine.candidates().first{$0.text=="国"})
    #expect(!composer.snapshot.candidates.contains{$0.text=="国"})
    let candidate=try #require(composer.snapshot.candidates.first{$0.id==source.index})
    #expect(candidate.text=="國")
    composer.chooseCandidate(id:candidate.id)
    #expect(composer.snapshot.text=="國")
    #expect(composer.snapshot.cursorUTF16==1)
    hostFlush(composer)
    #expect(output=="國")

    output=""
    composer.settings.simplifiedOutput=true
    hostType("eji6",on:composer)
    _=composer.handle(KeyStroke(.down))
    let traditional=try #require(composer.engine.candidates().first{$0.text=="國"})
    #expect(!composer.snapshot.candidates.contains{$0.text=="國"})
    let simplified=try #require(composer.snapshot.candidates.first{$0.id==traditional.index})
    #expect(simplified.text=="国")
    composer.chooseCandidate(id:simplified.id)
    #expect(composer.snapshot.text=="国")
    _=composer.handle(KeyStroke(.enter))
    #expect(output=="国")

    output=""
    composer.settings.simplifiedOutput=false
    hostType("au6",on:composer) // ㄇㄧˊ, with a simplified character macOS leaves unchanged.
    _=composer.handle(KeyStroke(.down))
    let rareSource=try #require(composer.engine.candidates().first{$0.text=="㟜"})
    #expect(composer.snapshot.candidates.first{$0.id==rareSource.index}?.text=="𡾱")
    composer.chooseCandidate(id:rareSource.index)
    #expect(composer.snapshot.text=="𡾱")
    #expect(composer.snapshot.cursorUTF16==2)
    hostFlush(composer)
    #expect(output=="𡾱")
}

@Test func outputScriptConvertsSavedShortcutsAndPreservesOtherText() throws {
    let (composer,folder)=hostComposer();defer{try? FileManager.default.removeItem(at:folder)}
    let original="🧪API 3.5：皇后说头发、面包和發展"
    let snippets=VocabularyStore(directory:folder)
    try snippets.saveSnippets([SnippetEntry(shortcut:"sample",text:original)])
    var output=""
    composer.onCommit={output += $0}
    composer.settings.backtickBehavior=1
    hostType("`",on:composer)
    let candidate=try #require(composer.snapshot.candidates.first)
    #expect(candidate.text=="🧪API 3.5：皇后說頭髮、麵包和發展")
    composer.settings.simplifiedOutput=true
    #expect(composer.snapshot.candidates.first?.text=="🧪API 3.5：皇后说头发、面包和发展")
    composer.chooseCandidate(id:candidate.id)
    #expect(output=="🧪API 3.5：皇后说头发、面包和发展")
    #expect(snippets.snippets.first?.text==original)
}

@Test func hostBoundaryCallbackMayReenterWithoutDuplicatingText() {
    let (composer,folder)=hostComposer();defer{try? FileManager.default.removeItem(at:folder)}
    var output="";var callbacks=0
    composer.onCommit={text in output += text;callbacks += 1;hostFlush(composer)}
    hostType("u3ru/",on:composer);hostFlush(composer)
    #expect(output=="已經");#expect(callbacks==1)
    hostFlush(composer);#expect(callbacks==1)
}

@Test func externalCommandControlOptionAndTabFlushPendingPhonetics() {
    let (composer,folder)=hostComposer();defer{try? FileManager.default.removeItem(at:folder)}
    var output="";composer.onCommit={output += $0}
    let strokes=[KeyStroke(.text("a"),command:true),KeyStroke(.text("a"),control:true),KeyStroke(.text("e"),option:true),KeyStroke(.tab)]
    for stroke in strokes {
        composer.cancel();output="";hostType("u3ru/",on:composer)
        let consumed=composer.handle(stroke)
        #expect(!consumed)
        #expect(output=="已經")
        #expect(!composer.hasComposition)
    }
}

@Test func hostBoundaryInImmediateModeEmitsOneCommitAfterPendingResolution() {
    let (composer,folder)=hostComposer();defer{try? FileManager.default.removeItem(at:folder)}
    composer.settings.deferredSentenceCommit=false
    var output="";var callbacks=0
    composer.onCommit={output += $0;callbacks += 1}
    hostType("3su",on:composer)
    #expect(output.isEmpty)
    hostFlush(composer)
    #expect(output=="你");#expect(callbacks==1)
    #expect(!composer.hasComposition)
}

@Test func markedForwardDeleteAtEveryCaret() {
    let (c,dir)=hostComposer();defer {try? FileManager.default.removeItem(at:dir)}
    c.settings.rightArrowAcceptsPrediction=false
    let del=KeyStroke(.deleteForward,keyCode:117)
    #expect(!c.handle(del))
    for keys in ["su3cl3","Hello","su3cl3,","Hello(","su3cl3`","Hello`su3cl3","su3cl3`Hello","abc`def","su3`cl3","👩‍💻`🙂"] {
        c.cancel();hostType(keys,on:c)
        let original=c.snapshot.text
        for distance in 0...original.count {
            c.cancel();hostType(keys,on:c)
            for _ in 0..<distance {_=c.handle(KeyStroke(.left))}
            var expected=original
            let offset=original.count-distance
            let caret=original.prefix(offset).utf16.count
            #expect(c.snapshot.cursorUTF16==caret,"\(keys) left \(distance)")
            for _ in 0...distance {
                let active = !expected.isEmpty
                if expected.count>offset {expected.remove(at:expected.index(expected.startIndex,offsetBy:offset))}
                let handled=c.handle(del)
                #expect(handled==active,"\(keys) at \(offset)")
                #expect(c.snapshot.text==expected,"\(keys) at \(offset)")
                #expect(c.snapshot.cursorUTF16==caret,"\(keys) at \(offset)")
            }
        }
    }
}

@Test func asciiGraveAndTildeInMarkedText() {
    let (c,dir)=hostComposer();defer {try? FileManager.default.removeItem(at:dir)}
    for keys in ["`","```","~","Hello`","su3cl3`"] {
        c.cancel();hostType(keys,on:c)
        #expect(c.snapshot.text==keys.replacingOccurrences(of:"su3cl3",with:"你好"))
    }
}

@Test func shiftReturnCommitsBeforeClientNewline() {
    let (c,dir)=hostComposer();defer {try? FileManager.default.removeItem(at:dir)}
    var commits=[String]();c.onCommit={commits.append($0)}
    for prediction in [true,false] {
        c.settings.chinesePredictionEnabled=prediction
        for keys in ["","su3cl3","Hello","su3cl3`","u3ru/","su3cl3Hello"] {
            for menu in [false,true] {
                c.cancel();commits=[];hostType(keys,on:c)
                if menu && !keys.isEmpty {_=c.handle(KeyStroke(.down))}
                let visible=c.snapshot.text
                let handled=c.handle(KeyStroke(.enter,keyCode:36,shift:true))
                #expect(!handled)
                #expect(!c.hasComposition)
                #expect(commits==(keys.isEmpty ? [] : [keys=="u3ru/" ? "已經" : visible]))
                #expect(!c.handle(KeyStroke(.enter,keyCode:36,shift:true)))
                #expect(commits.count==(keys.isEmpty ? 0 : 1))
            }
        }
    }
}
