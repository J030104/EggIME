import Foundation
import Testing

private let punctuationReportPhase = ProcessInfo.processInfo.environment["EGGIME_PUNCTUATION_PHASE"] ?? "baseline"
@testable import EggIMECore

private struct PunctuationCoverageDocument: Decodable {
    let fixtures: [PunctuationCoverageFixture]
}
private struct PunctuationCoverageFixture: Decodable {
    let id, group, keyName, text, context, prefixKeys, prefixText, kind, evidence: String
    let keyCode: UInt16
    let shift, option, halfWidth, bopomofoOutput: Bool
    let expected: String?
    let sequence: String?
}
private let punctuationANSIKeyCodes: [Character: UInt16] = [
    "a":0,"s":1,"d":2,"f":3,"h":4,"g":5,"z":6,"x":7,"c":8,"v":9,"b":11,
    "q":12,"w":13,"e":14,"r":15,"y":16,"t":17,"1":18,"2":19,"3":20,"4":21,
    "6":22,"5":23,"=":24,"9":25,"7":26,"-":27,"8":28,"0":29,
    "]":30,"o":31,"u":32,"[":33,"i":34,"p":35,"l":37,"j":38,"'":39,"k":40,
    ";":41,"\\":42,",":43,"/":44,"n":45,"m":46,".":47," ":49,"`":50
]
private let punctuationANSIShiftedBases: [Character:Character] = [
    "~":"`","!":"1","@":"2","#":"3","$":"4","%":"5","^":"6","&":"7","*":"8",
    "(":"9",")":"0","_":"-","+":"=","{":"[","}":"]","|":"\\",":":";","\"":"'","<":",",">":".","?":"/"
]
private func punctuationType(_ keys: String, on composer: IMEComposer) {
    for char in keys {
        let lower = Character(String(char).lowercased())
        let base = punctuationANSIShiftedBases[char] ?? lower
        _ = composer.handle(KeyStroke(.text(String(char)), keyCode:punctuationANSIKeyCodes[base] ?? 0,
                                      shift:char.isUppercase || punctuationANSIShiftedBases[char] != nil))
    }
}

/// Expectations are fixed in a reviewed JSON matrix before the first baseline.
/// Each fixture resets its state, types once, optionally chooses a homophone,
/// then presses Enter. No fixture contains a deletion, retyping or engine restore.
@Test func punctuationCoverageMatrix() throws {
    let package = URL(fileURLWithPath:#filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    let verification = package.appendingPathComponent("Verification")
    let fixtureURL = verification.appendingPathComponent("punctuation-coverage-fixtures.json")
    let fixtures = try JSONDecoder().decode(PunctuationCoverageDocument.self, from:Data(contentsOf:fixtureURL)).fixtures
    #expect(fixtures.count == 248)
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("EggIME-punctuation-public-\(UUID())")
    defer { try? FileManager.default.removeItem(at:folder) }
    var settings = IMESettings()
    settings.llmRerankerEnabled=false; settings.englishUsageMemoryEnabled=false
    settings.chineseSelectionMemoryEnabled=false; settings.sentenceMemoryEnabled=false
    let composer = IMEComposer(settings:settings,userDirectory:folder)
    var output = ""
    composer.onCommit = { output += $0 }
    var rows: [[String:Any]] = []
    var exactPassed=0, exactFailed=0, symbolPassed=0, symbolFailed=0
    for fixture in fixtures {
        composer.cancel(); output=""
        settings.backtickBehavior = fixture.kind == "symbolList" ? 0 : IMESettings().backtickBehavior
        settings.halfWidthPunctuation=fixture.halfWidth
        settings.bopomofoOutput=fixture.bopomofoOutput
        composer.settings=settings
        punctuationType(fixture.prefixKeys,on:composer)
        if let sequence=fixture.sequence {
            punctuationType(sequence,on:composer)
        } else {
            _ = composer.handle(KeyStroke(.text(fixture.text),keyCode:fixture.keyCode,
                                          shift:fixture.shift,option:fixture.option))
        }
        let initial=composer.snapshot
        let before=output+initial.text
        var actions: [String] = []
        var passed: Bool? = nil
        if fixture.kind == "symbolList" {
            passed = output.isEmpty && initial.text == fixture.prefixText && !initial.candidates.isEmpty
            if passed == true { symbolPassed += 1 } else { symbolFailed += 1 }
            #expect(passed == true,"\(fixture.id): expected preserved prefix and an open symbol list, observed \(before), candidates=\(initial.candidates.count)")
        } else {
            if fixture.kind == "exact", let expected=fixture.expected,
               before != expected, output.isEmpty, !composer.snapshot.text.isEmpty {
                _ = selectExpectedTextWithoutRetyping(composer:composer,expected:expected,record:{actions.append($0)})
            }
            _ = composer.handle(KeyStroke(.enter,keyCode:36))
            if fixture.kind == "exact", let expected=fixture.expected {
                passed = output == expected && !composer.hasComposition
                if passed == true { exactPassed += 1 } else { exactFailed += 1 }
                #expect(passed == true,"\(fixture.id): expected \(expected), observed \(output), remaining=\(composer.snapshot.text)")
            }
        }
        var row: [String:Any] = ["id":fixture.id,"group":fixture.group,"kind":fixture.kind,
            "initialText":before,"initialCandidates":initial.candidates.map(\.text),
            "selectionActions":actions,"output":output,"remainingComposition":composer.snapshot.text,
            "noBackspace":true,"noRetyping":true,"physicalKeyCode":fixture.keyCode,
            "eventText":fixture.text,"shift":fixture.shift,"option":fixture.option]
        if let expected=fixture.expected { row["expected"]=expected }
        if let passed { row["pass"]=passed }
        else { row["status"]="observed-undefined-contract" }
        rows.append(row)
    }
    let report: [String:Any] = ["phase":"punctuation coverage \(punctuationReportPhase)",
        "nativePhysicalInputVerified":false,"fixtures":fixtures.count,"exactPassed":exactPassed,
        "exactFailed":exactFailed,"symbolListPassed":symbolPassed,"symbolListFailed":symbolFailed,
        "undefinedObservations":fixtures.filter{$0.kind=="observe"}.count,
        "metricDefinition":"Only exact and symbol-list assertions count as pass/fail. Undefined standalone phonetic-final/Shift-tilde intent cells are observations. Candidate homophone choices allowed; no deletion/retyping.",
        "results":rows]
    try JSONSerialization.data(withJSONObject:report,options:[.prettyPrinted,.sortedKeys])
        .write(to:verification.appendingPathComponent("punctuation-coverage-core-\(punctuationReportPhase).json"),options:.atomic)
}

private struct MacHan4Document: Decodable { let fixtures: [MacHan4Fixture] }
private struct MacHan4Fixture: Decodable {
    struct Segment: Decodable { let keys, text: String; let chinese: Bool }
    let id, expected: String
    let segments: [Segment]
}

@Test func punctuationCoverageMacHan4PreservesTypedReadingAndSpaces() throws {
    let package = URL(fileURLWithPath:#filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    let verification=package.appendingPathComponent("Verification")
    let fixtures=try JSONDecoder().decode(MacHan4Document.self,from:Data(contentsOf:verification.appendingPathComponent("mac-han4-fixtures.json"))).fixtures
    let folder=FileManager.default.temporaryDirectory.appendingPathComponent("EggIME-mac-han4-public-\(UUID())")
    defer {try? FileManager.default.removeItem(at:folder)}
    var settings=IMESettings();settings.llmRerankerEnabled=false;settings.englishUsageMemoryEnabled=false
    settings.chineseSelectionMemoryEnabled=false;settings.sentenceMemoryEnabled=false
    let composer=IMEComposer(settings:settings,userDirectory:folder)
    #expect(composer.engine.lookup("ㄏㄢˋ").contains{$0.text=="和"},"Bundled public dictionary must provide the user's ㄏㄢˋ reading of 和")
    var output="";composer.onCommit={output += $0}
    var rows:[[String:Any]]=[]
    for fixture in fixtures {
        composer.cancel();output=""
        var expectedPrefix="", traces:[[String:Any]]=[], selections:[String]=[]
        for segment in fixture.segments {
            punctuationType(segment.keys,on:composer);expectedPrefix += segment.text
            var trace:[String:Any]=["keys":segment.keys,"expectedPrefix":expectedPrefix,"beforeSelection":output+composer.snapshot.text]
            if segment.chinese {
                _=composer.handle(KeyStroke(.down,keyCode:125))
                trace["afterDown"]=output+composer.snapshot.text
                trace["candidates"]=composer.snapshot.candidates.map(\.text)
                if output+composer.snapshot.text != expectedPrefix {
                    if let candidate=composer.snapshot.candidates.first(where:{$0.text=="和"}) {
                        selections.append("chooseCandidate id=\(candidate.id), text=和, reading=\(candidate.reading)")
                        composer.chooseCandidate(id:candidate.id)
                    }
                }
                // Escape is used only to close a real open list; it never
                // clears a composition when the list is absent.
                if !composer.snapshot.candidates.isEmpty {_=composer.handle(KeyStroke(.escape,keyCode:53))}
                _=composer.handle(KeyStroke(.end,keyCode:119))
            }
            traces.append(trace)
        }
        _=composer.handle(KeyStroke(.enter,keyCode:36))
        let passed=output==fixture.expected && !composer.hasComposition
        #expect(passed,"\(fixture.id): expected \(fixture.expected), got \(output), pending=\(composer.snapshot.text)")
        rows.append(["id":fixture.id,"expected":fixture.expected,"output":output,"pass":passed,"traces":traces,
                     "selectionActions":selections,"noBackspace":true,"noRetyping":true])
    }
    let report:[String:Any]=["fixtures":fixtures.count,"passed":rows.filter{$0["pass"] as? Bool == true}.count,
        "reading":"ㄏㄢˋ","keys":"c04","nativePhysicalInputVerified":false,"results":rows]
    try JSONSerialization.data(withJSONObject:report,options:[.prettyPrinted,.sortedKeys])
        .write(to:verification.appendingPathComponent("mac-han4-core-\(punctuationReportPhase).json"),options:.atomic)
}

private struct PunctuationContextGuardDocument: Decodable { let fixtures: [PunctuationContextGuardFixture] }
private struct PunctuationContextGuardFixture: Decodable {
    let id, expected: String
    let englishOnly: Bool
    let segments: [MacHan4Fixture.Segment]
}
@Test func punctuationCoverageEnglishTokensAndPairedDelimiterWidth() throws {
    let package=URL(fileURLWithPath:#filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    let verification=package.appendingPathComponent("Verification")
    let fixtures=try JSONDecoder().decode(PunctuationContextGuardDocument.self,from:Data(contentsOf:verification.appendingPathComponent("punctuation-context-guard-fixtures.json"))).fixtures
    let folder=FileManager.default.temporaryDirectory.appendingPathComponent("EggIME-punctuation-context-\(UUID())")
    defer {try? FileManager.default.removeItem(at:folder)}
    var settings=IMESettings();settings.llmRerankerEnabled=false;settings.englishUsageMemoryEnabled=false
    settings.chineseSelectionMemoryEnabled=false;settings.sentenceMemoryEnabled=false
    let composer=IMEComposer(settings:settings,userDirectory:folder)
    var output="";composer.onCommit={output += $0}
    var rows:[[String:Any]]=[]
    for fixture in fixtures {
        composer.cancel();output="";settings.englishOnly=fixture.englishOnly;composer.settings=settings
        var expectedPrefix="", traces:[[String:Any]]=[], selections:[String]=[]
        for segment in fixture.segments {
            punctuationType(segment.keys,on:composer);expectedPrefix += segment.text
            traces.append(["keys":segment.keys,"beforeSelection":output+composer.snapshot.text,"expectedPrefix":expectedPrefix])
            if segment.chinese,output.isEmpty,composer.snapshot.text != expectedPrefix {
                _=selectExpectedTextWithoutRetyping(composer:composer,expected:expectedPrefix,record:{selections.append($0)})
            }
        }
        _=composer.handle(KeyStroke(.enter,keyCode:36))
        let passed=output==fixture.expected && !composer.hasComposition
        #expect(passed,"\(fixture.id): expected \(fixture.expected), observed \(output), pending=\(composer.snapshot.text)")
        rows.append(["id":fixture.id,"expected":fixture.expected,"output":output,"pass":passed,
                     "traces":traces,"selectionActions":selections,"noBackspace":true,"noRetyping":true])
    }
    let report:[String:Any]=["fixtures":fixtures.count,"passed":rows.filter{$0["pass"] as? Bool == true}.count,
        "nativePhysicalInputVerified":false,"results":rows]
    try JSONSerialization.data(withJSONObject:report,options:[.prettyPrinted,.sortedKeys])
        .write(to:verification.appendingPathComponent("punctuation-context-guard-core-\(punctuationReportPhase).json"),options:.atomic)
}

@Test func punctuationCoverageLatinToneIdentifiersAndExplicitLiteralModes() {
    let folder=FileManager.default.temporaryDirectory.appendingPathComponent("EggIME-punctuation-literal-protection-\(UUID())")
    defer {try? FileManager.default.removeItem(at:folder)}
    var settings=IMESettings();settings.llmRerankerEnabled=false;settings.englishUsageMemoryEnabled=false
    settings.chineseSelectionMemoryEnabled=false;settings.sentenceMemoryEnabled=false
    let composer=IMEComposer(settings:settings,userDirectory:folder)
    var output="";composer.onCommit={output += $0}
    for keys in ["hello3","A123","HTTP404","Zing3","Peru3","Fiji3","intel3","mac3"] {
        composer.cancel();output="";punctuationType(keys,on:composer)
        _=composer.handle(KeyStroke(.enter,keyCode:36))
        #expect(output==keys,"Complete English words and identifiers must stay literal: \(keys) -> \(output)")
    }
    for mode in ["englishOnly","capsLock"] {
        settings.englishOnly=mode=="englishOnly";composer.settings=settings
        for glyph in "'\\|_=+@#$%^&*" {
            composer.cancel();output=""
            let base=punctuationANSIShiftedBases[glyph] ?? glyph
            _=composer.handle(KeyStroke(.text(String(glyph)),keyCode:punctuationANSIKeyCodes[base] ?? 0,
                                        shift:punctuationANSIShiftedBases[glyph] != nil,capsLock:mode=="capsLock"))
            _=composer.handle(KeyStroke(.enter,keyCode:36))
            #expect(output==String(glyph),"\(mode) must preserve ASCII \(glyph), observed \(output)")
        }
    }
}

private struct PendingPunctuationDocument: Decodable { let fixtures: [PendingPunctuationFixture] }
private struct PendingPunctuationFixture: Decodable {
    let id, prefixKeys, prefixText, text, expected, kind: String
    let keyCode: UInt16
    let shift: Bool
}
@Test func punctuationCoveragePendingFirstToneResolvesBeforeLiteralExit() throws {
    let package=URL(fileURLWithPath:#filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    let verification=package.appendingPathComponent("Verification")
    let fixtures=try JSONDecoder().decode(PendingPunctuationDocument.self,from:Data(contentsOf:verification.appendingPathComponent("pending-phonetic-punctuation-fixtures.json"))).fixtures
    let folder=FileManager.default.temporaryDirectory.appendingPathComponent("EggIME-pending-punctuation-\(UUID())")
    defer {try? FileManager.default.removeItem(at:folder)}
    var settings=IMESettings();settings.llmRerankerEnabled=false;settings.englishUsageMemoryEnabled=false
    settings.chineseSelectionMemoryEnabled=false;settings.sentenceMemoryEnabled=false
    let composer=IMEComposer(settings:settings,userDirectory:folder)
    var output="";composer.onCommit={output += $0}
    var rows:[[String:Any]]=[]
    for fixture in fixtures {
        composer.settings.backtickBehavior = fixture.kind == "symbolList" ? 0 : IMESettings().backtickBehavior
        composer.cancel();output="";punctuationType(fixture.prefixKeys+"u3ru/",on:composer)
        let pendingBeforeExit=composer.snapshot.text
        _=composer.handle(KeyStroke(.text(fixture.text),keyCode:fixture.keyCode,shift:fixture.shift))
        let afterExit=output+composer.snapshot.text
        let beforeCandidates=composer.snapshot.candidates.map(\.text)
        var selections:[String]=[]
        let passed:Bool
        if fixture.kind=="symbolList" {
            passed=output.isEmpty && composer.snapshot.text==fixture.expected && !beforeCandidates.isEmpty
        } else {
            if output.isEmpty,composer.snapshot.text != fixture.expected {
                _=selectExpectedTextWithoutRetyping(composer:composer,expected:fixture.expected,record:{selections.append($0)})
            }
            _=composer.handle(KeyStroke(.enter,keyCode:36))
            passed=output==fixture.expected && !composer.hasComposition
        }
        #expect(passed,"\(fixture.id): expected \(fixture.expected), after exit=\(afterExit), committed=\(output)")
        rows.append(["id":fixture.id,"expected":fixture.expected,"pendingBeforeExit":pendingBeforeExit,
                     "afterExit":afterExit,"output":output,"pass":passed,"initialCandidates":beforeCandidates,
                     "selectionActions":selections,"noBackspace":true,"noRetyping":true])
    }
    let report:[String:Any]=["fixtures":fixtures.count,"passed":rows.filter{$0["pass"] as? Bool == true}.count,
        "nativePhysicalInputVerified":false,"results":rows]
    try JSONSerialization.data(withJSONObject:report,options:[.prettyPrinted,.sortedKeys])
        .write(to:verification.appendingPathComponent("pending-phonetic-punctuation-core-\(punctuationReportPhase).json"),options:.atomic)
}

@Test func punctuationCoveragePairsFollowVisibleCaretAfterEditing() throws {
    let package=URL(fileURLWithPath:#filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    let verification=package.appendingPathComponent("Verification")
    let fixtures:[(String,String,String,[KeyAction],String,String,Bool)]=[
        ("host-ascii-opening","Hello(","",[],"su3cl3)","你好)",false),
        ("host-fullwidth-opening","你好（","",[],"mac)","mac）",false),
        ("nested-families","","su3cl3([mac",[],"])","你好（「mac」）",false),
        ("cancel-discards-opening","","Hello(",[.escape],"su3cl3)","你好）",false),
        ("backspace-opening","","Hello(",[.backspace],"su3cl3)","Hello你好）",false),
        ("delete-opening-at-caret","","Hello(",[.left,.deleteForward],"su3cl3)","Hello你好）",false),
        ("backspace-close-keeps-opener","","su3cl3(mac)",[.backspace],")","你好（mac）",false),
        ("insert-before-existing-close","","su3cl3(mac)",[.left],")","你好（mac））",false),
        ("future-opener-does-not-shadow-host","Hello(","su3cl3(",[.left],")","你好)（",false),
        ("host-opening-width-over-half-mode","你好（","",[],"mac)","mac）",true)
    ]
    let folder=FileManager.default.temporaryDirectory.appendingPathComponent("EggIME-punctuation-editing-\(UUID())")
    defer {try? FileManager.default.removeItem(at:folder)}
    var settings=IMESettings();settings.llmRerankerEnabled=false;settings.englishUsageMemoryEnabled=false
    settings.chineseSelectionMemoryEnabled=false;settings.sentenceMemoryEnabled=false
    let composer=IMEComposer(settings:settings,userDirectory:folder)
    var output="";composer.onCommit={output += $0}
    var rows:[[String:Any]]=[]
    for (id,context,setup,actions,suffix,expected,half) in fixtures {
        composer.cancel();output="";composer.contextBeforeCursor=context
        settings.halfWidthPunctuation=half;composer.settings=settings
        punctuationType(setup,on:composer)
        for action in actions {_=composer.handle(KeyStroke(action))}
        let beforeSuffix=composer.snapshot
        punctuationType(suffix,on:composer)
        _=composer.handle(KeyStroke(.enter,keyCode:36))
        let passed=output==expected
        #expect(passed,"\(id): expected \(expected), got \(output)")
        rows.append(["id":id,"hostContext":context,"beforeSuffix":beforeSuffix.text,
                     "cursorUTF16":beforeSuffix.cursorUTF16,"expected":expected,"output":output,"pass":passed,
                     "editingGuard":true])
    }
    let report:[String:Any]=["fixtures":fixtures.count,"passed":rows.filter{$0["pass"] as? Bool == true}.count,
        "policy":"Explicit editing guards intentionally use Backspace/Delete/cancel. They are separate from no-deletion acceptance sentences.",
        "nativePhysicalInputVerified":false,"results":rows]
    try JSONSerialization.data(withJSONObject:report,options:[.prettyPrinted,.sortedKeys])
        .write(to:verification.appendingPathComponent("punctuation-pair-editing-core-\(punctuationReportPhase).json"),options:.atomic)
}
