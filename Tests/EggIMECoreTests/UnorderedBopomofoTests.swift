import Foundation
import Testing
@testable import EggIMECore

private func unorderedComposer() -> (IMEComposer,URL) {
    let folder=FileManager.default.temporaryDirectory.appendingPathComponent("EggIME-unordered-test-\(UUID())")
    var settings=IMESettings()
    settings.llmRerankerEnabled=false;settings.englishUsageMemoryEnabled=false
    settings.chineseSelectionMemoryEnabled=false;settings.sentenceMemoryEnabled=false
    return (IMEComposer(settings:settings,userDirectory:folder),folder)
}
private func unorderedType(_ keys:String,on composer:IMEComposer) {
    for key in keys {_=composer.handle(KeyStroke(.text(String(key))))}
}
private func permutations(_ keys:String)->[String] {
    if keys.isEmpty {return [""]}
    var results=Set<String>()
    let characters=Array(keys)
    for index in characters.indices {
        var rest=characters;let first=rest.remove(at:index)
        for tail in permutations(String(rest)) {results.insert(String(first)+tail)}
    }
    return results.sorted()
}
private func sampledPermutations(_ keys:String)->[String] {
    let all=permutations(keys)
    precondition(all.count<=24)
    return [keys]+all.filter{$0 != keys}
}

@Test func unorderedUniqueCategorySyllablesRemainSelectableWithoutDeletion() {
    let fixtures:[(String,String,String,Bool)]=[
        ("你","su3","ㄋㄧˇ",false),("已","u3","ㄧˇ",false),("經","ru/","ㄐㄧㄥ",true),
        ("打","283","ㄉㄚˇ",false),("用","m/4","ㄩㄥˋ",false),("選","vm03","ㄒㄩㄢˇ",false),
        ("機","ru","ㄐㄧ",true),("率","xm4","ㄌㄩˋ",false),("小","vul3","ㄒㄧㄠˇ",false),
        ("字","y4","ㄗˋ",false),("了","xk7","ㄌㄜ˙",false)]
    let (composer,folder)=unorderedComposer();defer{try? FileManager.default.removeItem(at:folder)}
    var output="";composer.onCommit={output += $0}
    for (expected,keys,reading,firstTone) in fixtures {
        for permutation in sampledPermutations(keys) {
            composer.cancel();output=""
            // ur is also a dictionary-known English word. Smart mode now
            // preserves untoned reordered English (as with on + Space);
            // explicit phonetic mode must still accept this permutation.
            composer.settings.smartModeEnabled = permutation != "ur"
            unorderedType(permutation,on:composer)
            if firstTone {unorderedType(" ",on:composer)}
            // Down is an ordinary user completion/selection action, never a
            // deletion or a replacement of the input supplied by this fixture.
            _=composer.handle(KeyStroke(.down))
            if let candidate=composer.snapshot.candidates.first(where:{$0.text==expected}) {composer.chooseCandidate(id:candidate.id)}
            else if !composer.snapshot.candidates.isEmpty {_=composer.handle(KeyStroke(.escape))}
            // Ambiguous tone boundaries default to separate legal syllables;
            // the same target reading remains reachable by normal selection.
            #expect(composer.engine.state.readings==[reading],"\(expected): \(permutation) -> \(composer.snapshot.text)")
            _=composer.handle(KeyStroke(.enter))
            #expect(output==expected,"\(keys) permuted as \(permutation) -> \(output)")
            #expect(!composer.hasComposition)
        }
    }
}

@Test func earlyToneCanBeExtendedAtBoundaryWithoutMergingNormalNextSyllable() {
    let (composer,folder)=unorderedComposer();defer{try? FileManager.default.removeItem(at:folder)}
    for (keys,expectedReadings) in [("u3s ",["ㄋㄧˇ"]),("m4x ",["ㄌㄩˋ"]),("u3ru/ ",["ㄧˇ","ㄐㄧㄥ"])] {
        composer.cancel();unorderedType(keys,on:composer)
        #expect(composer.engine.state.readings==expectedReadings,"\(keys) -> \(composer.snapshot.text)")
    }
}

@Test func pendingAlreadyReadingOpensWholePhraseCandidatesWithoutHostCommit() {
    let (composer,folder)=unorderedComposer();defer{try? FileManager.default.removeItem(at:folder)}
    var committed="";composer.onCommit={committed += $0}
    for keys in ["u3ru/","u3ru/ "] {
        composer.cancel();committed="";unorderedType(keys,on:composer)
        _=composer.handle(KeyStroke(.down))
        #expect(composer.engine.state.readings==["ㄧˇ","ㄐㄧㄥ"])
        #expect(composer.snapshot.candidates.contains{$0.text=="已經"})
        #expect(committed.isEmpty)
    }
    composer.cancel();committed="";unorderedType("u3ru/",on:composer)
    _=composer.handle(KeyStroke(.enter));#expect(committed=="已經")
    composer.cancel();committed="";unorderedType("ru xm4",on:composer)
    _=composer.handle(KeyStroke(.down))
    #expect(composer.snapshot.candidates.contains{$0.text=="機率"})
    #expect(committed.isEmpty)
}

@Test func twentyLiteralAndMixedBoundariesSurviveUnorderedRouting() {
    let samples:[(String,String)]=[
        ("Hellosu3cl3","Hello你好"),("su3cl3Hello","你好Hello"),
        ("Tokeng3","Token使"),("EggIMEc04","EggIME和"),("Zing2. ","Zing都"),
        ("Helloy94","Hello再"),("su3cl3macsu3","你好mac你"),("2026su06","2026年"),
        ("2026","2026"),("123","123"),("60kg","60kg"),("A123456789","A123456789"),
        ("P4","P4"),("hello3","hello3"),("1,000.25","1,000.25"),
        ("2026/11/02","2026/11/02"),("hello,","hello,")]
    let (composer,folder)=unorderedComposer();defer{try? FileManager.default.removeItem(at:folder)}
    var output="";composer.onCommit={output += $0}
    for (keys,expected) in samples {
        composer.cancel();output="";unorderedType(keys,on:composer)
        if composer.snapshot.text != expected {_=selectExpectedTextWithoutRetyping(composer:composer,expected:expected)}
        _=composer.handle(KeyStroke(.enter))
        #expect(output==expected,"boundary \(keys) -> \(output)")
    }
    for (text,keyCode,expected) in [("<",UInt16(43),"Hello，"),(">",UInt16(47),"Hello。")] {
        composer.cancel();output="";unorderedType("Hello",on:composer)
        _=composer.handle(KeyStroke(.text(text),keyCode:keyCode,shift:true))
        _=composer.handle(KeyStroke(.enter));#expect(output==expected)
    }
    composer.cancel();output=""
    for key in "283" {_=composer.handle(KeyStroke(.text(String(key)),option:true))}
    _=composer.handle(KeyStroke(.enter));#expect(output=="283")
}

@Test func adjacentTyposCannotBlockFollowingChineseInTheSameComposition() {
    let (composer, folder) = unorderedComposer()
    defer { try? FileManager.default.removeItem(at: folder) }
    var committed = ""
    composer.onCommit = { committed += $0 }
    for original in ["284e94", "su3cl3", "vm03", "ji3m/4", "ru/ xm4"] {
        for index in 0..<(original.count - 1) {
            var keys = Array(original)
            keys.swapAt(index, index + 1)
            for prefix in ["", "ji3"] {
                composer.cancel()
                committed = ""
                unorderedType(prefix + String(keys) + "su3cl3", on: composer)
                let text = composer.snapshot.text
                #expect(text.hasSuffix("你好"), "keys=\(prefix)\(String(keys)): \(text)")
                #expect(committed.isEmpty)
            }
        }
    }
}
