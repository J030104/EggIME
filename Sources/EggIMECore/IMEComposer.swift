import Foundation

/// Owns one host client's composition. Synthetic spacing is derived, never stored as user input.
public final class IMEComposer {
    private struct Segment {
        var piece:TextPiece
        var readings:[String]=[]
        var pinned:[Int:String]=[:]
    }
    private enum CandidateMode {case none,chinese,english,symbols,punctuation,questionPreview,snippets,continuation}
    private enum PunctuationTarget {case leftSegment,leftSegmentSuffix,raw}
    private var punctuationTarget:PunctuationTarget?
    public var settings:IMESettings {didSet {
        if oldValue.meowSensitivity != settings.meowSensitivity {guardState=MeowBouncer(sensitivity:settings.meowSensitivity)}
        if oldValue.chineseSelectionMemoryEnabled != settings.chineseSelectionMemoryEnabled {engine.setPreferenceBoosts(settings.chineseSelectionMemoryEnabled ? chineseMemory.allBoosts() : [:])}
        notify()
    }}
    public var contextBeforeCursor=""
    public var plainMode=false
    public var onCommit:((String)->Void)?
    public var onChange:((CompositionSnapshot)->Void)?
    public var onRerankRequest:(([String],String,Int)->Void)?
    public private(set) var generation=0
    public let engine:ChineseEngine
    private let english:EnglishPredictionEngine
    private let vocabulary:VocabularyStore
    private let chineseMemory:ChineseSelectionMemory
    private let sentenceMemory:SentenceMemory
    private var guardState:MeowBouncer
    private var left:[Segment]=[]
    private var right:[Segment]=[]
    private var raw=""
    private var rawCursor=0
    private var englishIntentLatched=false
    private struct RevisableSyllable {
        let keys:String
        let reading:String
        let cursor:Int
    }
    private var revisableSyllable:RevisableSyllable?
    private struct ReorderedAlternative {
        let readings:[String]
        let cursor:Int
        let mergedReading:String
    }
    private var reorderedAlternative:ReorderedAlternative?
    private var resolvingPhoneticBoundary=false
    private var preparingCommit=false
    private var committingForHost=false
    private var candidateMode:CandidateMode = .none
    private var items:[CandidateItem]=[]
    private var selected=0
    private var expanded=false
    private var snippetFilter=""
    private var aiCandidates:[Int]=[]

    public init(settings:IMESettings=IMESettings(),resourcesURL:URL=AppPaths.resources,userDirectory:URL=AppPaths.userDirectory) {
        self.settings=settings
        engine=ChineseEngine(dataURL:resourcesURL.appendingPathComponent("Data/data.txt"),userPhrasesURL:userDirectory.appendingPathComponent("user-phrases.txt"),excludedURL:userDirectory.appendingPathComponent("excluded-phrases.txt"))
        english=EnglishPredictionEngine(resourceURL:resourcesURL,userDirectory:userDirectory)
        vocabulary=VocabularyStore(directory:userDirectory)
        chineseMemory=ChineseSelectionMemory(directory:userDirectory)
        sentenceMemory=SentenceMemory(directory:userDirectory)
        guardState=MeowBouncer(sensitivity:settings.meowSensitivity)
        if settings.chineseSelectionMemoryEnabled {engine.setPreferenceBoosts(chineseMemory.allBoosts())}
    }
    private var spacing:SpacingPolicy {SpacingPolicy(betweenChineseAndEnglish:settings.autoSpaceBetweenChineseAndEnglish,afterEnglishCompletion:settings.spaceAfterEnglishCompletion)}
    private var phonetic:PhoneticBuffer {PhoneticBuffer(raw)}
    private var isNumeric:Bool {NumericInputPolicy.isLiteralRun(raw,alwaysBopomofo:settings.digitRowAlwaysBopomofo,allowUnorderedBopomofo:settings.bopomofoPriority)}
    private var deliberateEnglish:Bool {settings.englishOnly || phonetic.firstASCIILetterIsUppercase || isNumeric}
    private var phoneticPreviewActive:Bool {
        !raw.isEmpty && settings.bopomofoPriority && !settings.englishOnly && !deliberateEnglish && !englishIntentLatched &&
        !NumericInputPolicy.isNumberWithUnit(raw,allowPartial:true,alwaysBopomofo:settings.digitRowAlwaysBopomofo) &&
        phonetic.allKeysMapped && phonetic.slots.isPlausiblePrefix &&
        (phonetic.strictOrder || !english.isExactWord(raw,includeEngineering:settings.engineeringWords))
    }
    public var hasComposition:Bool {!raw.isEmpty || !engine.state.readings.isEmpty || !left.isEmpty || !right.isEmpty}
    // Keep undecided letters as typed in the host. A phonetic hint can still
    // appear separately until Space or a tone key confirms the reading.
    private var prefersLiteralPreview: Bool {
        guard settings.smartModeEnabled, !plainMode, !raw.isEmpty else { return false }
        let letters = raw.last == "," || raw.last == "." ? raw.dropLast() : raw[...]
        return letters.allSatisfy { $0.isASCII && $0.isLetter }
    }
    private var rawDisplay:String {
        if settings.bopomofoOutput {return phonetic.slots.reading}
        if !prefersLiteralPreview && phoneticPreviewActive {
            return phonetic.slots.reading
        }
        return raw
    }
    private var activePiece:TextPiece? {
        if !raw.isEmpty {
            let state=engine.state
            let prefix=engineText(before:state.cursor)
            let suffix=String(state.text.dropFirst(prefix.count))
            return TextPiece(prefix+rawDisplay+suffix,kind:state.readings.isEmpty ? .english : .chinese)
        }
        let text=engine.state.text
        return text.isEmpty ? nil : TextPiece(text,kind:.chinese)
    }
    private func engineText(before cursor:Int)->String {
        var remaining=cursor;var result=""
        for node in engine.state.nodes {
            if remaining >= node.span {result += node.text;remaining -= node.span}
            else {result += String(node.text.prefix(max(0,remaining)));break}
        }
        return result
    }
    private var englishPredictions:[String] {
        guard !raw.isEmpty,!isNumeric,!settings.bopomofoOutput,settings.smartModeEnabled || settings.englishOnly else {return []}
        return english.predict(prefix:raw,limit:9,includeEngineering:settings.engineeringWords,memoryEnabled:settings.englishUsageMemoryEnabled)
    }
    private func continuations()->[String] {
        let prefix=spacing.join(left.map{$0.piece} + (activePiece.map{[$0]} ?? []))
        var result:[String]=[]
        if settings.sentenceMemoryEnabled {result += sentenceMemory.continuations(prefix:prefix,limit:9)}
        if settings.chinesePredictionEnabled,!engine.state.text.isEmpty {
            for full in engine.associatedPhrases(prefix:engine.state.text,readings:engine.state.readings) {
                let rest=full.hasPrefix(engine.state.text) ? String(full.dropFirst(engine.state.text.count)) : full
                if !rest.isEmpty && !result.contains(rest) {result.append(rest)}
            }
        }
        return Array(result.prefix(9))
    }
    private func outputText(_ text: String) -> String {
        ChineseOutput.convert(text, simplified: settings.simplifiedOutput)
    }
    private func automaticCandidates(_ predictions: [String]) -> [CandidateItem] {
        predictions.prefix(max(0,settings.englishPredictionCount)).enumerated().map {
            CandidateItem(id:$0.offset,text:$0.element,annotation:"英文")
        }
    }
    public var snapshot:CompositionSnapshot {
        let active=activePiece
        let pieces=left.map{$0.piece} + (active.map{[$0]} ?? []) + right.map{$0.piece}
        let text=outputText(spacing.join(pieces))
        var before=left.map{$0.piece}
        if !raw.isEmpty {
            let prefix=String(rawDisplay.prefix(min(rawCursor,rawDisplay.count)))
            let fullPrefix=engineText(before:engine.state.cursor)+prefix
            if !fullPrefix.isEmpty {before.append(TextPiece(fullPrefix,kind:engine.state.readings.isEmpty ? .english : .chinese))}
        } else if !engine.state.readings.isEmpty {
            let prefix=engineText(before:engine.state.cursor)
            if !prefix.isEmpty {before.append(TextPiece(prefix,kind:.chinese))}
        }
        let predictions=englishPredictions
        let suggestion=predictions.first ?? (raw.isEmpty ? continuations().first ?? "" : "")
        let cursorUTF16=text.prefix(spacing.join(before).count).utf16.count
        // Preserve raw candidate identity for selection, pinning and learning.
        let displayItems=(candidateMode == .none ? automaticCandidates(predictions) : items).map { item in
            var display=item
            display.text=outputText(item.text)
            return display
        }
        return CompositionSnapshot(text:text,cursorUTF16:cursorUTF16,prediction:outputText(suggestion),bopomofo:phoneticPreviewActive && (!prefersLiteralPreview || phonetic.strictOrder) ? phonetic.slots.reading : "",candidates:displayItems,selectedCandidate:selected,expanded:expanded,isLocked:guardState.isLocked)
    }
    private func notify() {onChange?(snapshot)}
    private func closeCandidates() {candidateMode = .none;items=[];selected=0;expanded=false;snippetFilter="";reorderedAlternative=nil;punctuationTarget=nil}
    private func resetTracks() {raw="";rawCursor=0;englishIntentLatched=false;revisableSyllable=nil;engine.clear();left=[];right=[];closeCandidates();aiCandidates=[]}
    public func cancel() {generation += 1;resetTracks();notify()}
    public func unlock() {guardState.unlock();notify()}
    public func reloadVocabulary() {english.reloadUserWords();engine.reloadVocabulary();engine.setPreferenceBoosts(settings.chineseSelectionMemoryEnabled ? chineseMemory.allBoosts() : [:]);closeCandidates();notify()}

    private func frozenChinese()->Segment? {
        let state=engine.state
        guard !state.readings.isEmpty else {return nil}
        var pinned:[Int:String]=[:];var start=0
        for node in state.nodes {if node.pinned {pinned[start]=node.text};start += node.span}
        return Segment(piece:TextPiece(state.text,kind:.chinese),readings:state.readings,pinned:pinned)
    }
    private func freezeChinese(intoRight:Bool=false) {
        revisableSyllable=nil
        guard let segment=frozenChinese() else {return}
        if intoRight {right.insert(segment,at:0)} else {left.append(segment)}
        engine.clear()
    }
    private func freezeEnglish(acceptedByTab:Bool=false, recordUsage:Bool=true) {
        guard !raw.isEmpty else {return}
        freezeChineseForEnglish()
        left.append(Segment(piece:TextPiece(raw,kind:.english,acceptedByTab:acceptedByTab)))
        if recordUsage && settings.englishUsageMemoryEnabled && raw.contains(where:{$0.isLetter}) {english.recordUse(raw)}
        raw="";rawCursor=0;englishIntentLatched=false
    }
    private func freezeChineseForEnglish() {
        revisableSyllable=nil
        let state=engine.state
        guard let whole=frozenChinese() else {return}
        let cursor=state.cursor
        if cursor==state.readings.count {left.append(whole)}
        else if cursor==0 {right.insert(whole,at:0)}
        else {
            let prefix=engineText(before:cursor)
            let suffix=String(state.text.dropFirst(prefix.count))
            var leftPins:[Int:String]=[:],rightPins:[Int:String]=[:]
            var start=0
            for node in state.nodes {
                if node.pinned {
                    if start+node.span<=cursor {leftPins[start]=node.text}
                    else if start>=cursor {rightPins[start-cursor]=node.text}
                    else {
                        for (offset,char) in node.text.enumerated() where offset<node.span {
                            let location=start+offset
                            if location<cursor {leftPins[location]=String(char)} else {rightPins[location-cursor]=String(char)}
                        }
                    }
                }
                start += node.span
            }
            left.append(Segment(piece:TextPiece(prefix,kind:.chinese),readings:Array(state.readings.prefix(cursor)),pinned:leftPins))
            right.insert(Segment(piece:TextPiece(suffix,kind:.chinese),readings:Array(state.readings.dropFirst(cursor)),pinned:rightPins),at:0)
        }
        engine.clear()
    }
    private func appendLiteral(_ text:String,kind:TextPieceKind = .literal) {
        // Literal insertion must honor the visible caret just like a reading.
        // Reuse the existing Chinese split/pin logic, and preserve an English
        // raw suffix on the right instead of moving the whole raw run left.
        let tail = !raw.isEmpty && rawCursor<raw.count ? String(raw.dropFirst(rawCursor)) : ""
        if !tail.isEmpty {raw=String(raw.prefix(rawCursor));rawCursor=raw.count;if raw.isEmpty {englishIntentLatched=false}}
        freezeEnglish();freezeChineseForEnglish()
        if !tail.isEmpty {right.insert(Segment(piece:TextPiece(tail,kind:.english)),at:0)}
        left.append(Segment(piece:TextPiece(text,kind:kind)))
    }
    public func commit() {
        generation += 1
        if settings.bopomofoOutput,!raw.isEmpty {
            left.append(Segment(piece:TextPiece(phonetic.slots.reading,kind:.literal)));raw="";rawCursor=0
        } else {freezeEnglish()}
        freezeChinese()
        let text=spacing.join((left+right).map{$0.piece})
        if !text.isEmpty {
            if settings.sentenceMemoryEnabled {sentenceMemory.record(text)}
            onCommit?(outputText(text))
        }
        resetTracks();notify()
    }
    /// Host focus changes must resolve the same pending phonetics as Enter,
    /// without treating a highlighted candidate as a user selection.
    public func commitForHost() {
        guard !committingForHost else {return}
        committingForHost=true
        defer {committingForHost=false}
        closeCandidates()
        _=preparePendingForCommit()
        // Even invalid pending input must leave the disappearing client intact:
        // low-level commit preserves its literal keys instead of dropping them.
        commit()
    }
    private func preparePendingForCommit()->Bool {
        let previous=preparingCommit
        preparingCommit=true
        defer {preparingCommit=previous}
        guard !settings.bopomofoOutput, !prefersLiteralPreview else {return true}
        if settings.smartModeEnabled && !raw.isEmpty && !settings.englishOnly,
           phonetic.hasExplicitTone || revisableSyllable != nil ||
           (!engine.state.readings.isEmpty && !deliberateEnglish && !englishIntentLatched && phonetic.strictOrder && !english.isExactWord(raw,includeEngineering:settings.engineeringWords)) {
            _=resolvePhoneticBoundary()
        }
        if !settings.smartModeEnabled && !raw.isEmpty && !settings.englishOnly {
            _=finishTone(nil)
            return raw.isEmpty
        }
        return true
    }
    private func finishIfImmediate() {if !settings.deferredSentenceCommit && !preparingCommit {commit()}}

    @discardableResult public func handle(_ key:KeyStroke)->Bool {
        generation += 1
        defer {notify()}
        if settings.meowBouncerEnabled && guardState.record(keyCode:key.keyCode,isRepeat:key.isRepeat,timestamp:key.timestamp) {return true}
        if key.command {if hasComposition {commitForHost()};return false}
        if settings.englishOnly && settings.englishPassThrough {if hasComposition {commitForHost()};return false}
        // Confirm the displayed composition once, leaving the modified Return
        // to the client (e.g. insert a newline in a chat field).
        if key.shift, key.action == .enter {
            if hasComposition {commitForHost()} else {closeCandidates()}
            return false
        }
        if candidateMode == .questionPreview && (key.control || key.option) { closeCandidates() }
        if key.control {
            if case .text("\\")=key.action {showSymbols();return true}
            if case .text(let text)=key.action,let full=Self.fullPunctuation[text] {appendLiteral(full);finishIfImmediate();return true}
            if hasComposition {commitForHost()};return false
        }
        if key.option {
            if settings.optionLiteralOutput,case .text(let text)=key.action,text.allSatisfy({$0.isASCII && !$0.isLetter}) {appendLiteral(text);finishIfImmediate();return true}
            if hasComposition {commitForHost()};return false
        }
        // The question-mark menu is visible without taking over normal typing.
        // Arrow navigation explicitly activates regular candidate selection.
        if candidateMode == .questionPreview {
            switch key.action {
            case .down, .up, .escape:
                candidateMode = .punctuation
                return handleCandidateKey(key)
            case .text(let text) where !key.shift && text.count == 1 && text.first?.isNumber == true:
                if let index = settings.candidateKeys.firstIndex(of: Character(text)) {
                    let offset = settings.candidateKeys.distance(from: settings.candidateKeys.startIndex, to: index)
                    if items.indices.contains(offset) { chooseCandidate(id: items[offset].id); return true }
                }
            default: break
            }
            closeCandidates()
        }
        if candidateMode != .none {return handleCandidateKey(key)}
        // Alternatives are local to the completed boundary. New typing or
        // editing must never resurrect an older phonetic interpretation.
        switch key.action {
        case .down,.up:break
        default:reorderedAlternative=nil
        }
        let numericKeypad:Set<UInt16>=[65,67,69,75,78,81,82,83,84,85,86,87,88,89,91,92]
        if numericKeypad.contains(key.keyCode),case .text(let text)=key.action {appendLiteral(text);finishIfImmediate();return true}
        switch key.action {
        case .text(let text):
            if key.shift && (key.keyCode == 43 || key.keyCode == 47 || text == "<" || text == ">") {
                if !raw.isEmpty {_=resolvePhoneticBoundary()}
                appendLiteral(key.keyCode == 43 || text == "<" ? "，" : "。")
                finishIfImmediate();return true
            }
            if text == " " {return handleSpace()}
            if text == "`" || text == "~" {
                resolvePendingBeforeLiteralPunctuation()
                switch settings.backtickBehavior {
                case 2:appendLiteral(text);finishIfImmediate()
                case 1:showSnippets()
                default:showSymbols()
                }
                return true
            }
            for character in text {
                if candidateMode == .questionPreview { closeCandidates() }
                handleCharacter(character,capsLock:key.capsLock)
            }
            return true
        case .enter:
            guard hasComposition else {return false}
            if !preparePendingForCommit() {return true}
            commit();return true
        case .tab:
            if !raw.isEmpty,let prediction=englishPredictions.first {
                raw=prediction;rawCursor=raw.count;freezeEnglish(acceptedByTab:true);finishIfImmediate();return true
            }
            if raw.isEmpty {let rest=continuations();if let first=rest.first {appendLiteral(first,kind:.chinese);return true}}
            if hasComposition {commitForHost()};return false
        case .down:
            if showPunctuationCandidates() {return true}
            _ = acceptPhraseOverScientificNumber(tone: nil)
            if !raw.isEmpty && !settings.englishOnly,
               !english.isExactWord(raw,includeEngineering:settings.engineeringWords) || phonetic.hasExplicitTone || revisableSyllable != nil {
                _=resolvePhoneticBoundary()
            }
            revisableSyllable=nil
            if !raw.isEmpty {showEnglishCandidates()} else {showChineseCandidates()}
            return hasComposition || candidateMode != .none
        case .up:
            revisableSyllable=nil
            if raw.isEmpty && !engine.state.readings.isEmpty && settings.upArrowCyclesCandidates {
                let candidates=engine.candidates()
                if let next=candidates.firstIndex(where:{$0.text == engine.state.nodes.last?.text}),candidates.count>1 {_=engine.selectCandidate(at:(next+1)%candidates.count)}
                else if candidates.count>1 {_=engine.selectCandidate(at:1)}
                return true
            }
            showChineseCandidates();return hasComposition || candidateMode != .none
        case .backspace:return backspace()
        case .deleteForward:return deleteForward()
        case .left:return moveLeft()
        case .right:
            if settings.rightArrowAcceptsPrediction && !raw.isEmpty && rawCursor==raw.count,let first=englishPredictions.first {raw=first;freezeEnglish(acceptedByTab:true);finishIfImmediate();return true}
            return moveRight()
        case .home:
            revisableSyllable=nil
            if !raw.isEmpty {rawCursor=0;return true}
            if !engine.state.readings.isEmpty {engine.moveCursor(to:0);return true}
            return false
        case .end:
            revisableSyllable=nil
            if !raw.isEmpty {rawCursor=raw.count;return true}
            if !engine.state.readings.isEmpty {engine.moveCursor(to:engine.state.readings.count);return true}
            return false
        case .escape:
            if !hasComposition {return false}
            if settings.escClearsComposition {resetTracks()}
            else if !raw.isEmpty {raw="";rawCursor=0;englishIntentLatched=false}
            return true
        case .pageUp,.pageDown:return false
        }
    }
    private func handleSpace()->Bool {
        if acceptPhraseOverScientificNumber(tone: nil) { return true }
        if !raw.isEmpty {
            if settings.loneIIsEnglish && raw == "i" && engine.state.readings.isEmpty && left.isEmpty {freezeEnglish();appendLiteral(" ");finishIfImmediate();return true}
            if settings.bopomofoOutput {let symbols=phonetic.slots.reading;raw="";rawCursor=0;appendLiteral(symbols);finishIfImmediate();return true}
            let literalSeparator = prefersLiteralPreview && (raw.last == "." || raw.last == ",") &&
                (raw == "," || !phonetic.strictOrder)
            if !literalSeparator,
               resolvePhoneticBoundary() {return true}
            if !settings.smartModeEnabled && !settings.englishOnly {return true}
            freezeEnglish();appendLiteral(" ");finishIfImmediate();return true
        }
        if settings.spaceOpensCandidates && !engine.state.readings.isEmpty {showChineseCandidates();return true}
        if hasComposition {appendLiteral(" ");finishIfImmediate();return true}
        return false
    }
    /// ASCII punctuation does not erase the English context immediately
    /// before it (for example the colon before a Windows path separator).
    /// Stop at Chinese text/fullwidth symbols; no remembered language state is
    /// introduced, and an active Chinese reading does not inherit this context.
    private var hasTrailingEnglishPunctuationContext:Bool {
        guard engine.state.readings.isEmpty else {return false}
        for segment in left.reversed() {
            if segment.piece.kind == .english {return true}
            guard segment.piece.kind == .literal,!segment.piece.text.isEmpty,
                  segment.piece.text.allSatisfy({$0.isASCII && !$0.isLetter && !$0.isNumber}) else {return false}
        }
        return false
    }
    private func resolvePendingBeforeLiteralPunctuation() {
        guard !raw.isEmpty,rawCursor==raw.count,!settings.englishOnly,!settings.bopomofoOutput else {return}
        // An untoned fragment following English punctuation remains English
        // (for example a URL query name before '='); an active Chinese grid
        // or an explicit tone still provides a phonetic completion boundary.
        if prefersLiteralPreview || (hasTrailingEnglishPunctuationContext && !phonetic.hasExplicitTone) {return}
        _=resolvePhoneticBoundary()
    }
    private var visibleTextBeforeCaret:String {
        let visible=snapshot
        let ns=visible.text as NSString
        return contextBeforeCursor+ns.substring(to:min(ns.length,max(0,visible.cursorUTF16)))
    }
    private var chineseContextBeforeCaret: Bool {
        for scalar in visibleTextBeforeCaret.unicodeScalars.reversed() {
            if CharacterSet.newlines.contains(scalar) { return false }
            if SpacingPolicy.isCJK(scalar) || "，。？！；：「」『』、".unicodeScalars.contains(scalar) { return true }
            if CharacterSet.alphanumerics.contains(scalar) { return false }
        }
        return false
    }

    private func acceptLiteralPercentageSuffix(_ character:Character)->Bool {
        guard character=="%" else {return false}
        if !settings.digitRowAlwaysBopomofo,rawCursor==raw.count,NumericInputPolicy.isCompleteNumber(raw) {
            raw.append(character);rawCursor=raw.count;return true
        }
        // Keypad/Option digits and already committed host numbers have no
        // provisional reading. Their existing ASCII context stays literal even
        // when digit-row phonetics is forced; mapped phonetic previews contain
        // no ASCII number suffix and cannot take this explicit-literal path.
        if NumericInputPolicy.hasNumberSuffix(visibleTextBeforeCaret) {
            appendLiteral("%");finishIfImmediate();return true
        }
        return false
    }
    /// Derive delimiter width from text before the actual caret, including the
    /// bounded host prefix. No hidden stack survives edits/cancel/navigation.
    private func matchingVisibleClosingPunctuation(for key:String)->String? {
        if key == "\"" {
            var open = false
            for char in visibleTextBeforeCaret {
                if char == "“" { open = true }
                else if char == "”" || char.isNewline { open = false }
            }
            return open ? "”" : nil
        }
        let closingFamilies:[String:Int]=[")":0,"]":1,"}":2,">":3]
        guard let wanted=closingFamilies[key] else {return nil}
        let opening:[Character:(Int,String)]=[
            "(":(0,")"),"（":(0,"）"),"[":(1,"]"),"「":(1,"」"),
            "{":(2,"}"),"『":(2,"』"),"<":(3,">"),"〈":(3,"〉")]
        let closing:[Character:Int]=[")":0,"）":0,"]":1,"」":1,"}":2,"』":2,">":3,"〉":3]
        var unmatched:[(Int,String)]=[]
        for char in visibleTextBeforeCaret {
            if let entry=opening[char] {unmatched.append(entry)}
            else if let family=closing[char],unmatched.last?.0==family {unmatched.removeLast()}
        }
        guard let last=unmatched.last,last.0==wanted else {return nil}
        return last.1
    }
    private func handleCharacter(_ char:Character,capsLock:Bool) {
        let value=String(char)
        if settings.bopomofoOutput {
            appendLiteral(PhoneticBuffer.map[char]?.symbol ?? value)
            finishIfImmediate();return
        }
        if (char == "'" || char == "’"), settings.smartModeEnabled || settings.englishOnly,
           rawCursor > 0, raw.prefix(rawCursor).allSatisfy({ $0.isASCII && $0.isLetter }) {
            raw.insert(char, at: raw.index(raw.startIndex, offsetBy: rawCursor))
            rawCursor += 1
            return
        }
        // A fresh tone cannot extend an already toned syllable. It starts a
        // new unit/run, so 我把 + 3.5kg must not recover 把's numeric keys183.
        if raw.isEmpty,PhoneticBuffer.map[char]?.category == .tone,
           let previous=revisableSyllable,PhoneticBuffer(previous.keys).hasExplicitTone {
            revisableSyllable=nil
        }
        if PhoneticBuffer.map[char]?.category == .tone, acceptPhraseOverScientificNumber(tone: char) { return }
        if recoverNumericContinuation(adding:char) {return}
        if acceptLiteralPercentageSuffix(char) {return}
        if !settings.digitRowAlwaysBopomofo,rawCursor==raw.count,NumericInputPolicy.acceptsScientificContinuation(raw,adding:char) {
            var keys=Array(raw);keys.insert(char,at:min(rawCursor,keys.count));raw=String(keys);rawCursor += 1
            return
        }
        // Keep separators inside a number/date/version run. Freezing each part
        // would lose the numeric context and turn the final 0 into ㄢ at Space.
        if !settings.digitRowAlwaysBopomofo, raw.first?.isNumber == true,
           raw.allSatisfy({$0.isNumber || ".,/-".contains($0)}), ".,/-".contains(char) {
            var keys=Array(raw);keys.insert(char,at:min(rawCursor,keys.count))
            raw=String(keys);rawCursor += 1;return
        }
        if !settings.englishOnly && !capsLock,let phoneme=PhoneticBuffer.map[char],phoneme.category == .tone,!raw.isEmpty {
            if finishTone(char) {return}
        }
        if char == "？", !settings.englishOnly, !capsLock {
            appendLiteral(value)
            _ = showPunctuationCandidates(previewQuestion: true)
            return
        }
        if let punctuation=Self.fullPunctuation[value] {
            let next=PhoneticBuffer(raw+value)
            let wholeReading = next.allKeysMapped && next.slots.isPlausiblePrefix && !(english.isExactWord(raw,includeEngineering:settings.engineeringWords) && !phonetic.strictOrder)
            let extendsPrevious = revisableSyllable.map { previous -> Bool in
                let combined=PhoneticBuffer(previous.keys+value)
                return combined.hasUniqueCategories && combined.slots.isPlausiblePrefix && engine.canRead(combined.slots.reading)
            } ?? false
            let followsChineseText = raw.isEmpty && (char == "," || char == ".") && chineseContextBeforeCaret
            let leadingFinal = (!followsChineseText || extendsPrevious) && raw.isEmpty && PhoneticBuffer.map[char]?.category == .final && left.last?.piece.kind != .english && (engine.state.readings.isEmpty || extendsPrevious)
            // The period key also starts ㄡ after a completed reading (配 + 偶).
            // Shift-period is handled explicitly before phonetic input.
            let startsOu = char == "." && raw.isEmpty && chineseContextBeforeCaret
            let canBeReading = !settings.englishOnly && !capsLock && !isNumeric && (startsOu || leadingFinal || (!raw.isEmpty && (wholeReading || hasPhoneticTail(continuingWith:char))))
            if !canBeReading {
                resolvePendingBeforeLiteralPunctuation()
                let englishContext = settings.englishOnly || capsLock || !raw.isEmpty || (settings.smartModeEnabled && !plainMode && !chineseContextBeforeCaret)
                let paired = !settings.englishOnly && !capsLock ? matchingVisibleClosingPunctuation(for:value) : nil
                let output=paired ?? (settings.halfWidthPunctuation || englishContext ? value : punctuation)
                appendLiteral(output)
                if char == "?", !settings.englishOnly, !capsLock {
                    _ = showPunctuationCandidates(previewQuestion: true)
                    return
                }
                if !settings.holdFinishedSentences && ["。","？"].contains(output) {commit()} else {finishIfImmediate()}
                return
            }
        }
        if !char.isASCII {appendLiteral(value,kind:SpacingPolicy.isCJK(char.unicodeScalars.first!) ? .chinese : .literal);finishIfImmediate();return}
        var characters=Array(raw)
        characters.insert(char,at:min(rawCursor,characters.count));raw=String(characters);rawCursor += 1
        if !phonetic.strictOrder && english.isExactWord(raw,includeEngineering:settings.engineeringWords) {englishIntentLatched=true}
        let pendingMappedTone = phonetic.allKeysMapped && phonetic.hasUniqueCategories && phonetic.hasExplicitTone && !phonetic.slots.hasSyllable
        if (deliberateEnglish && !pendingMappedTone) || (!phonetic.strictOrder && !englishPredictions.isEmpty && !phonetic.slots.isPlausiblePrefix && !pendingMappedTone) {freezeChineseForEnglish()}
        let pendingNumberUnit=NumericInputPolicy.isNumberWithUnit(raw,allowPartial:true,alwaysBopomofo:settings.digitRowAlwaysBopomofo)
        // A leading tone is not an end marker. Hold it until an explicit
        // boundary or a later tone, which may instead delimit 3 + 個 (3ek4).
        let leadingTone=phonetic.keys.first.flatMap{PhoneticBuffer.map[$0]}?.category == .tone
        if !settings.englishOnly && !deliberateEnglish && !pendingNumberUnit && !leadingTone && phonetic.hasExplicitTone && phonetic.hasUniqueCategories && phonetic.slots.isPlausiblePrefix {
            _=finishTone(nil,allowFirstTone:false)
        }
    }
    private func finishTone(_ toneKey:Character?,allowFirstTone:Bool=true)->Bool {
        var buffer=phonetic
        if let toneKey=toneKey {buffer.append(toneKey)}
        guard !settings.englishOnly else {return false}
        if NumericInputPolicy.isNumberWithUnit(buffer.rawText,alwaysBopomofo:settings.digitRowAlwaysBopomofo) {return false}
        if NumericInputPolicy.isLiteralRun(buffer.rawText,alwaysBopomofo:settings.digitRowAlwaysBopomofo,allowUnorderedBopomofo:settings.bopomofoPriority) {return false}
        // Resolve a complete ordered syllable as a whole before attempting an
        // English/numeric prefix split (cjo4 is 會, not literal cj plus 欸).
        if let reading=buffer.orderedReading, !isNumeric,
           !buffer.firstASCIILetterIsUppercase,!englishIntentLatched,
           buffer.slots.isPlausiblePrefix,engine.canRead(reading),
           allowFirstTone || buffer.hasExplicitTone {
            return acceptReading(reading,sourceKeys:buffer.rawText)
        }
        if toneKey != nil, repairEarlyTone(before: buffer) { return true }
        if resumeAfterMistypedPrefix(buffer) { return true }
        // Explicit phonetic completion also accepts a unique-category reordered
        // syllable. It precedes broad English/digit guesses; uppercase, English
        // mode and repeated-category numeric runs still have literal exits.
        // An untoned complete English word such as on must not become ㄙㄟ
        // at Space. An explicit tone still confirms reordered phonetic input,
        // even if an earlier prefix happened to match an English word.
        if settings.bopomofoPriority,buffer.allKeysMapped,buffer.hasUniqueCategories,
           (!settings.smartModeEnabled || plainMode || buffer.hasExplicitTone ||
            !english.isExactWord(buffer.rawText,includeEngineering:settings.engineeringWords)),
           !buffer.firstASCIILetterIsUppercase,buffer.slots.isPlausiblePrefix,
           allowFirstTone || buffer.hasExplicitTone,engine.canRead(buffer.slots.reading) {
            return acceptReading(buffer.slots.reading,sourceKeys:buffer.rawText)
        }
        if toneKey == nil, raw.last?.isNumber == true {
            let word=String(raw.dropLast())
            let wordPhonetic=PhoneticBuffer(word)
            if english.isExactWord(word,includeEngineering:settings.engineeringWords),
               wordPhonetic.firstASCIILetterIsUppercase || !wordPhonetic.strictOrder {return false}
        }
        if settings.smartModeEnabled, english.isExactWord(raw,includeEngineering:settings.engineeringWords),
           buffer.firstASCIILetterIsUppercase || !buffer.strictOrder {
            // Protect a complete English word such as Peru before trying suffixes.
            // A tone digit immediately after a complete English word is a suffix,
            // not permission to reinterpret the word's own final letters.
            return false
        }
        // A full, explicitly toned syllable after a known English word is
        // stronger evidence than an overlapping word followed by digits:
        // mac + c04 must be considered before the weaker macc + 04 guess.
        // Complete-English-word guards above still protect Peru3 and hello3.
        if buffer.hasExplicitTone,
           acceptPhoneticSuffix(toneKey:toneKey,allowFirstTone:allowFirstTone,strongEnglishTail:true) {return true}
        if let prefix=NumericInputPolicy.alphanumericPrefix(buffer.rawText),
           english.isExactWord(prefix,includeEngineering:settings.engineeringWords) ||
           prefix.last?.isUppercase == true || prefix.allSatisfy(\.isUppercase) {return false}
        if buffer.hasExplicitTone || toneKey == nil {
            if acceptPhoneticSuffix(toneKey:toneKey,allowFirstTone:allowFirstTone,strongEnglishTail:false) {return true}
        }
        guard buffer.allKeysMapped,!isNumeric,!buffer.firstASCIILetterIsUppercase,!englishIntentLatched else {return false}
        if raw.first?.isNumber == true, raw.contains(where:{$0.isASCII && $0.isLetter}),
           !buffer.strictOrder,!settings.digitRowAlwaysBopomofo {return false}
        let reading:String
        if settings.bopomofoPriority {reading=buffer.slots.reading}
        else {guard let ordered=buffer.orderedReading else {return false};reading=ordered}
        guard buffer.slots.isPlausiblePrefix,engine.canRead(reading) else {return false}
        return acceptReading(reading,sourceKeys:buffer.rawText)
    }
    /// Two tones delimit two syllables even if the first tone arrived one
    /// key early (vm30 + su3). Waiting for the second tone also keeps 03mv
    /// available as a single reordered syllable.
    private func repairEarlyTone(before buffer: PhoneticBuffer) -> Bool {
        guard settings.bopomofoPriority, rawCursor == raw.count,
              let previous = revisableSyllable, previous.cursor == engine.state.cursor,
              let orphan = buffer.keys.first, buffer.keys.count >= 3,
              previous.keys.last.flatMap({ PhoneticBuffer.map[$0]?.category }) == .tone,
              [.medial, .final].contains(PhoneticBuffer.map[orphan]?.category),
              PhoneticBuffer.map[buffer.keys[1]]?.category == .initial else { return false }
        let extended = PhoneticBuffer(previous.keys + String(orphan))
        let tail = PhoneticBuffer(String(buffer.keys.dropFirst()))
        guard extended.hasUniqueCategories, extended.slots.isCompleteSyllable,
              tail.strictOrder, tail.slots.isCompleteSyllable,
              engine.canRead(extended.slots.reading), engine.canRead(tail.slots.reading),
              engine.backspace() else { return false }
        guard engine.insert(extended.slots.reading) else {
            _ = engine.insert(previous.reading)
            return false
        }
        if acceptReading(tail.slots.reading, sourceKeys: tail.rawText) { return true }
        _ = engine.backspace()
        _ = engine.insert(previous.reading)
        return false
    }

    /// Keep a mistyped prefix editable while a fresh, ordered syllable
    /// starts a new Chinese grid. Do not learn those literal keys as English.
    private func resumeAfterMistypedPrefix(_ buffer: PhoneticBuffer) -> Bool {
        guard settings.smartModeEnabled, rawCursor == raw.count,
              !buffer.firstASCIILetterIsUppercase, !buffer.hasUniqueCategories,
              let last = buffer.keys.last else { return false }
        let stem = PhoneticBuffer.map[last]?.category == .tone ? buffer.keys.dropLast() : buffer.keys[...]
        guard let boundary = stem.lastIndex(where: { PhoneticBuffer.map[$0]?.category == .tone }) else { return false }
        let tail = PhoneticBuffer(String(buffer.keys[(boundary + 1)...]))
        let prefix = String(stem[...boundary])
        guard tail.strictOrder, tail.slots.isCompleteSyllable, engine.canRead(tail.slots.reading),
              prefix.contains(where: { $0.isLetter }), !NumericInputPolicy.isScientificNumber(prefix) else { return false }
        raw = prefix
        rawCursor = raw.count
        freezeEnglish(recordUsage: false)
        return acceptReading(tail.slots.reading, sourceKeys: tail.rawText)
    }
    /// Shares the existing suffix insertion path. Strong mode requires a
    /// dictionary-known English prefix plus at least two ordered phonemes and
    /// an explicit tone; weak mode retains the original single-phoneme/numeric
    /// suffix behavior after identifier and complete-word protection.
    private func acceptPhoneticSuffix(toneKey:Character?,allowFirstTone:Bool,strongEnglishTail:Bool)->Bool {
        let characters=Array(raw)
        guard characters.count>2 else {return false}
        for split in 1..<characters.count {
            let prefix=String(characters.prefix(split))
            let knownEnglish=english.isExactWord(prefix,includeEngineering:settings.engineeringWords)
            let numericPrefix=NumericInputPolicy.isLiteralPrefix(prefix,alwaysBopomofo:settings.digitRowAlwaysBopomofo)
            if strongEnglishTail {
                guard knownEnglish else {continue}
            } else {
                guard prefix.count>=2 || prefix.first?.isUppercase==true || numericPrefix,
                      knownEnglish || prefix.first?.isUppercase==true || numericPrefix else {continue}
                if numericPrefix && PhoneticBuffer(raw+(toneKey.map{String($0)} ?? "")).strictOrder {continue}
            }
            var tail=PhoneticBuffer(String(characters.dropFirst(split)))
            if let toneKey=toneKey {tail.append(toneKey)}
            let syllableCount=tail.keys.filter{PhoneticBuffer.map[$0]?.category != .tone}.count
            guard tail.allKeysMapped,tail.strictOrder,tail.slots.isPlausiblePrefix,
                  allowFirstTone || tail.hasExplicitTone,
                  syllableCount >= (strongEnglishTail ? 2 : 1),
                  !strongEnglishTail || tail.hasExplicitTone,
                  engine.canRead(tail.slots.reading) else {continue}
            // A third syllable can disambiguate an apparent exponent:
            // 204e03 + rm,6 is 但 + 感覺 even though 但感 is not a word.
            if numericPrefix, acceptPhraseOverScientificNumber(tone: nil, prefix: prefix, following: tail) {return true}
            raw=prefix;rawCursor=raw.count;freezeEnglish()
            guard engine.insert(tail.slots.reading) else {return false}
            closeCandidates()
            revisableSyllable = !resolvingPhoneticBoundary && settings.deferredSentenceCommit && !plainMode ? RevisableSyllable(keys:tail.rawText,reading:tail.slots.reading,cursor:engine.state.cursor) : nil
            if plainMode {showChineseCandidates()} else {finishIfImmediate();requestRerank()}
            return true
        }
        return false
    }
    private func acceptReading(_ reading:String,sourceKeys:String)->Bool {
        guard engine.insert(reading) else {return false}
        raw="";rawCursor=0;englishIntentLatched=false;closeCandidates()
        revisableSyllable = !resolvingPhoneticBoundary && settings.deferredSentenceCommit && !plainMode ? RevisableSyllable(keys:sourceKeys,reading:reading,cursor:engine.state.cursor) : nil
        if plainMode {showChineseCandidates();return true}
        finishIfImmediate();requestRerank()
        return true
    }
    /// Lowercase e is also ㄍ. An explicit tone (including Space for first
    /// tone) or a candidate request can complete a dictionary phrase after
    /// the numeric parser has provisionally combined both syllables.
    private func acceptPhraseOverScientificNumber(tone: Character?, prefix: String? = nil, following: PhoneticBuffer? = nil) -> Bool {
        let number = prefix ?? raw
        guard !settings.englishOnly, rawCursor == raw.count,
              let marker = number.firstIndex(of: "e"), NumericInputPolicy.isScientificNumber(number) else { return false }
        let first = PhoneticBuffer(String(number[..<marker]))
        var second = PhoneticBuffer(String(number[marker...]))
        if let tone { second.append(tone) }
        guard first.hasExplicitTone, first.slots.isCompleteSyllable,
              first.strictOrder || (settings.bopomofoPriority && first.hasUniqueCategories),
              second.strictOrder, second.slots.isCompleteSyllable,
              engine.canRead(second.slots.reading) else { return false }
        if let following {
            guard second.hasExplicitTone, following.slots.isCompleteSyllable,
                  engine.canRead(second.slots.reading + "-" + following.slots.reading) else { return false }
        } else if !engine.canRead(first.slots.reading + "-" + second.slots.reading) { return false }
        guard engine.insert(first.slots.reading) else { return false }
        if let following {
            if engine.insert(second.slots.reading) {
                if acceptReading(following.slots.reading, sourceKeys: following.rawText) { return true }
                _ = engine.backspace()
            }
        } else if acceptReading(second.slots.reading, sourceKeys: second.rawText) { return true }
        _ = engine.backspace()
        return false
    }
    /// A digit row syllable can later reveal itself as a number: 2.4 remains
    /// ㄉㄡˋ until another separator makes 2.4.1, or a complete unit makes 2.4kg.
    /// Recovery touches only the last unconfirmed reading still in this grid.
    private func recoverNumericContinuation(adding character:Character)->Bool {
        guard !settings.englishOnly,!plainMode,settings.deferredSentenceCommit,
              !settings.digitRowAlwaysBopomofo,let previous=revisableSyllable,
              previous.keys.first?.isNumber == true,
              previous.keys.allSatisfy({$0.isNumber || ".,/-".contains($0)}),
              engine.state.cursor==previous.cursor,engine.state.readings.last==previous.reading,
              rawCursor==raw.count else {return false}
        let nextKeys=raw+String(character)
        let recovered=previous.keys+nextKeys
        var structured=(".,/-".contains(character) || raw.last.map{".,/-".contains($0)} == true)
            && NumericInputPolicy.isStructuredNumericPrefix(recovered)
        if structured,!raw.isEmpty {
            // A separator can be the final of a new syllable (2/3 + 2/3).
            // Give that syllable a chance to finish before reclaiming the
            // previous reading. A nonphonetic next digit still recovers the run.
            let next=PhoneticBuffer(nextKeys)
            let validOrder=next.strictOrder || (settings.bopomofoPriority && next.hasUniqueCategories)
            if validOrder,next.slots.isCompleteSyllable,
               !next.hasExplicitTone || engine.canRead(next.slots.reading) {
                structured=false
            }
        }
        let scientific=NumericInputPolicy.isScientificNumber(recovered)
        if !scientific,NumericInputPolicy.isScientificPrefix(recovered) {
            // Hold a possible exponent without erasing the provisional Chinese
            // reading. Only complete exponent syntax proves numeric intent;
            // e + k can still become the next ordinary Chinese syllable.
            raw.append(character);rawCursor=raw.count;return true
        }
        guard structured || scientific || NumericInputPolicy.isNumberWithUnit(recovered,alwaysBopomofo:settings.digitRowAlwaysBopomofo),engine.backspace() else {return false}
        raw=recovered;rawCursor=raw.count;englishIntentLatched=false;revisableSyllable=nil;closeCandidates()
        return true
    }
    private func resolvePhoneticBoundary()->Bool {
        guard !raw.isEmpty,!settings.englishOnly else {return false}
        resolvingPhoneticBoundary=true
        defer {resolvingPhoneticBoundary=false}
        // A completed, separately legal next syllable wins over cross-boundary
        // reordering: u3 + 0 + Space is yi3/an1, not yan3. A conflicting single
        // syllable remains an explicit candidate instead of silently eating a
        // completed word. Incomplete initials can still recover an early tone.
        var mergedReading:String?
        if settings.bopomofoPriority,let previous=revisableSyllable,
           engine.state.cursor==previous.cursor,engine.state.readings.last==previous.reading,
           rawCursor==raw.count {
            let combined=PhoneticBuffer(previous.keys+raw)
            if combined.allKeysMapped,combined.hasUniqueCategories,
               !combined.firstASCIILetterIsUppercase,combined.slots.isPlausiblePrefix,
               engine.canRead(combined.slots.reading) {mergedReading=combined.slots.reading}
        }
        let before=engine.state
        if phonetic.slots.isCompleteSyllable,finishTone(nil) {
            let after=engine.state
            if let mergedReading,after.cursor==before.cursor+1,
               after.readings.count==before.readings.count+1 {
                reorderedAlternative=ReorderedAlternative(readings:after.readings,cursor:after.cursor,mergedReading:mergedReading)
            }
            revisableSyllable=nil
            return true
        }
        if let mergedReading,engine.backspace() {
                if engine.insert(mergedReading) {
                    raw="";rawCursor=0;englishIntentLatched=false;revisableSyllable=nil;closeCandidates()
                    requestRerank()
                    return true
                }
                if before.cursor>0 {_=engine.insert(before.readings[before.cursor-1])}
        }
        // Dictionary entries for standalone initials (a -> ㄇ) are symbols,
        // not completed syllables. In smart mode keep an untoned fragment
        // literal, while retaining early-tone recovery above and explicit
        // phonetic modes. Space can then remain an ordinary word separator.
        if settings.smartModeEnabled,!plainMode,phonetic.allKeysMapped,
           !phonetic.hasExplicitTone,!phonetic.slots.isCompleteSyllable {return false}
        if finishTone(nil) {revisableSyllable=nil;return true}
        return false
    }
    private func hasPhoneticTail(continuingWith character:Character)->Bool {
        if english.isExactWord(raw,includeEngineering:settings.engineeringWords) {return false}
        let keys=Array(raw)
        guard keys.count>1 else {return false}
        for split in 1..<keys.count {
            let prefix=String(keys.prefix(split))
            let numeric=NumericInputPolicy.isLiteralPrefix(prefix,alwaysBopomofo:settings.digitRowAlwaysBopomofo)
            guard english.isExactWord(prefix,includeEngineering:settings.engineeringWords) || prefix.first?.isUppercase == true || numeric else {continue}
            let tail=PhoneticBuffer(String(keys.dropFirst(split))+String(character))
            if tail.allKeysMapped && tail.strictOrder && tail.slots.isPlausiblePrefix {return true}
        }
        return false
    }
    private func backspace()->Bool {
        revisableSyllable=nil
        if !raw.isEmpty {
            if rawCursor==0 {
                if engine.state.cursor>0 {return engine.backspace()}
                return true
            }
            if rawCursor==raw.count && !prefersLiteralPreview && phoneticPreviewActive {
                var buffer=phonetic
                _=buffer.removeLastVisibleSlot()
                raw=buffer.rawText;rawCursor=raw.count
            } else {
                var characters=Array(raw);characters.remove(at:rawCursor-1);rawCursor -= 1;raw=String(characters)
            }
            if raw.isEmpty {englishIntentLatched=false}
            return true
        }
        if !engine.state.readings.isEmpty {return engine.backspace()}
        guard let segment=left.popLast() else {return false}
        if !segment.readings.isEmpty {engine.restore(readings:segment.readings,pinned:segment.pinned,cursor:segment.readings.count);_=engine.backspace()}
        else {raw=segment.piece.text;rawCursor=raw.count;englishIntentLatched=segment.piece.kind == .english;if !raw.isEmpty {raw.removeLast();rawCursor -= 1};if raw.isEmpty {englishIntentLatched=false}}
        return true
    }
    private func deleteForward()->Bool {
        revisableSyllable=nil
        if !raw.isEmpty && rawCursor<raw.count {var c=Array(raw);c.remove(at:rawCursor);raw=String(c);if raw.isEmpty {englishIntentLatched=false};return true}
        if !engine.state.readings.isEmpty && engine.state.cursor<engine.state.readings.count {return engine.deleteForward()}
        // At the marked end, never let the host delete unmarked text.
        // Edit the parked suffix in place. Thawing it can replace the live
        // engine or raw buffer on the left side of the caret.
        guard !right.isEmpty else {return hasComposition}
        var segment=right.removeFirst()
        if !segment.piece.text.isEmpty {segment.piece.text.removeFirst()}
        if !segment.readings.isEmpty {
            segment.readings.removeFirst()
            var pins=[Int:String]()
            for (start,text) in segment.pinned {
                if start>0 {pins[start-1]=text}
                else if text.count>1 {pins[0]=String(text.dropFirst())}
            }
            segment.pinned=pins
        }
        if !segment.piece.text.isEmpty {right.insert(segment,at:0)}
        return true
    }
    private func thaw(_ segment:Segment,atEnd:Bool) {
        if !segment.readings.isEmpty {engine.restore(readings:segment.readings,pinned:segment.pinned,cursor:atEnd ? segment.readings.count : 0)}
        else {raw=segment.piece.text;rawCursor=atEnd ? raw.count : 0;englishIntentLatched=segment.piece.kind == .english}
    }
    private func parkActive(intoRight:Bool) {
        if !raw.isEmpty {
            let segment=Segment(piece:TextPiece(raw,kind:.english));if intoRight {right.insert(segment,at:0)} else {left.append(segment)}
            raw="";rawCursor=0;englishIntentLatched=false
        }
        freezeChinese(intoRight:intoRight)
    }
    private func moveLeft()->Bool {
        revisableSyllable=nil
        if !raw.isEmpty && rawCursor>0 {rawCursor -= 1;return true}
        if !raw.isEmpty {
            guard rawDisplay==raw, !left.isEmpty || engine.state.cursor>0 else {return true}
            right.insert(Segment(piece:TextPiece(raw,kind:.english)),at:0)
            raw="";rawCursor=0;englishIntentLatched=false
        }
        if !engine.state.readings.isEmpty && engine.state.cursor>0 {engine.moveCursor(to:engine.state.cursor-1);return true}
        guard !left.isEmpty else {return hasComposition}
        parkActive(intoRight:true)
        var segment=left.removeLast()
        if segment.readings.isEmpty,segment.piece.kind == .literal {
            // Confirmed symbols must remain literal when the caret crosses
            // them; thawing '-' would reinterpret the chosen glyph as ㄦ.
            let prefix=String(segment.piece.text.dropLast())
            var crossed=segment;crossed.piece.text=String(segment.piece.text.suffix(1))
            right.insert(crossed,at:0)
            if !prefix.isEmpty {segment.piece.text=prefix;left.append(segment)}
            return true
        }
        thaw(segment,atEnd:true)
        if !raw.isEmpty {rawCursor=max(0,rawCursor-1)} else {engine.moveCursor(to:max(0,engine.state.cursor-1))}
        return true
    }
    private func moveRight()->Bool {
        revisableSyllable=nil
        if !raw.isEmpty && rawCursor<raw.count {rawCursor += 1;return true}
        if !raw.isEmpty {
            guard rawDisplay==raw, !right.isEmpty || engine.state.cursor<engine.state.readings.count else {return true}
            freezeEnglish(recordUsage:false)
        }
        if !engine.state.readings.isEmpty && engine.state.cursor<engine.state.readings.count {engine.moveCursor(to:engine.state.cursor+1);return true}
        guard !right.isEmpty else {return hasComposition}
        parkActive(intoRight:false)
        var segment=right.removeFirst()
        if segment.readings.isEmpty,segment.piece.kind == .literal {
            let suffix=String(segment.piece.text.dropFirst())
            var crossed=segment;crossed.piece.text=String(segment.piece.text.prefix(1))
            left.append(crossed)
            if !suffix.isEmpty {segment.piece.text=suffix;right.insert(segment,at:0)}
            return true
        }
        thaw(segment,atEnd:false)
        if !raw.isEmpty {rawCursor=min(raw.count,1)} else {engine.moveCursor(to:min(engine.state.readings.count,1))}
        return true
    }
    private func showChineseCandidates() {
        guard !engine.state.readings.isEmpty else {return}
        items=engine.candidates().map{CandidateItem(id:$0.index,text:$0.text,reading:$0.reading)}
        if let alternative=validReorderedAlternative {
            items += engine.lookup(alternative.mergedReading).enumerated().map {
                CandidateItem(id: -1-$0.offset,text:$0.element.text,reading:$0.element.reading,annotation:"同字亂序")
            }
        }
        if !items.isEmpty {candidateMode = .chinese;selected=0;expanded=false}
    }
    private var validReorderedAlternative:ReorderedAlternative? {
        guard raw.isEmpty,let alternative=reorderedAlternative else {return nil}
        let state=engine.state
        guard state.readings==alternative.readings,state.cursor==alternative.cursor,state.cursor>=2 else {return nil}
        let replaced=(state.cursor-2)..<state.cursor
        var start=0
        for node in state.nodes {
            if node.pinned,replaced.overlaps(start..<(start+node.span)) {return nil}
            start += node.span
        }
        return alternative
    }
    private func selectReorderedAlternative(_ alternative:ReorderedAlternative,item:CandidateItem)->Bool {
        let original=engine.state
        guard original.readings==alternative.readings,original.cursor==alternative.cursor else {return false}
        let start=original.cursor-2
        var pins:[Int:String]=[:];var restoredPins:[Int:String]=[:];var index=0
        for node in original.nodes {
            if node.pinned {
                restoredPins[index]=node.text
                pins[index>=original.cursor ? index-1 : index]=node.text
            }
            index += node.span
        }
        var readings=original.readings
        readings.replaceSubrange(start..<original.cursor,with:[alternative.mergedReading])
        engine.restore(readings:readings,pinned:pins,cursor:start+1)
        // The candidate API targets the reading at the caret in the middle
        // of a grid; only the end position implicitly targets its left side.
        engine.moveCursor(to:start)
        if engine.state.readings==readings,
           let candidate=engine.candidates().first(where:{$0.text==item.text && $0.reading==alternative.mergedReading}),
           engine.selectCandidate(at:candidate.index) {
            engine.moveCursor(to:start+1)
            return true
        }
        engine.restore(readings:original.readings,pinned:restoredPins,cursor:original.cursor)
        return false
    }
    private func showEnglishCandidates() {
        items=englishPredictions.enumerated().map{CandidateItem(id:$0.offset,text:$0.element,annotation:"英文")}
        if !items.isEmpty {candidateMode = .english;selected=0;expanded=false}
    }
    /// Only replace an uncommitted punctuation character immediately before
    /// the caret. Never reinterpret punctuation inside an English/numeric run.
    private func showPunctuationCandidates(previewQuestion: Bool = false)->Bool {
        guard engine.state.readings.isEmpty else {return false}
        let current:String
        if raw.isEmpty,let last=left.last,last.piece.kind == .literal,
           Self.punctuationAlternatives(for:last.piece.text) != nil {
            punctuationTarget = .leftSegment
            current=last.piece.text
        } else if raw.isEmpty,let last=left.last,last.piece.kind == .literal,
                  last.piece.text.count > 1,let suffix=last.piece.text.last,
                  Self.punctuationAlternatives(for:String(suffix)) != nil {
            punctuationTarget = .leftSegmentSuffix
            current=String(suffix)
        } else if rawCursor==raw.count,raw != "-",rawDisplay==raw,Self.punctuationAlternatives(for:raw) != nil {
            punctuationTarget = .raw
            current=raw
        } else {return false}
        let alternatives=Self.punctuationAlternatives(for:current)!
        items=alternatives.enumerated().map{CandidateItem(id:$0.offset,text:$0.element,annotation:$0.element == "　" ? "全形空格" : "標點")}
        candidateMode = previewQuestion ? .questionPreview : .punctuation
        selected=0
        expanded=false
        return true
    }
    /// Retain the native family's relative order, with the visible symbol
    /// first and width alternatives available in every language context.
    private static func punctuationAlternatives(for current:String)->[String]? {
        guard current.count == 1 else {return nil}
        let other=["，","。","、","；","：","？","！","…","—",",",".",";",":","?","!"]
        let key=fullPunctuation[current] ?? current
        let native:[String]
        if let family=macSymbolCandidates[current] ?? macSymbolCandidates[key] {native=family}
        else {
            switch key {
            case "?", "？": return [current, current == "?" ? "？" : "?"]
            case "，": native=["，","、","　","《","〈","＜"]
            case "。": native=["。","⋯⋯","　","・","·","．","》","〉","＞"]
            default:
                if other.contains(current) {native=other}
                else if fullPunctuation[current] != nil {native=[key]}
                else if let width=punctuationWidthAlternatives(current).first {
                    native=macSymbolCandidates[width] ?? [width]
                } else {return nil}
            }
        }
        var result:[String]=[]
        for symbol in [current]+native+([current]+native).flatMap(punctuationWidthAlternatives) {
            if !result.contains(symbol) {result.append(symbol)}
        }
        return result
    }
    private static func punctuationWidthAlternatives(_ symbol:String)->[String] {
        guard symbol.unicodeScalars.count == 1,let scalar=symbol.unicodeScalars.first else {return []}
        var result:[String]=[]
        // Only punctuation/symbol widths; native Shift-family digit choices
        // must not introduce ordinary numeric runs into this replacement menu.
        if !CharacterSet.alphanumerics.contains(scalar) {
            if (0x21...0x7E).contains(scalar.value) {result.append(String(UnicodeScalar(scalar.value+0xFEE0)!))}
            else if (0xFF01...0xFF5E).contains(scalar.value) {result.append(String(UnicodeScalar(scalar.value-0xFEE0)!))}
        }
        // Chinese key equivalents (for example 『 / {) are separate from
        // Unicode width pairs (｛ / {), and both remain selectable.
        result += fullPunctuation.keys.sorted().filter {fullPunctuation[$0] == symbol}
        if symbol == "”" {result.append("\"")}
        if symbol == "　" {result.append(" ")}
        if symbol == " " {result.append("　")}
        return result
    }
    private func showSymbols() {
        items=["，","。","、","；","：","？","！","「","」","（","）","《","》","〈","〉","【","】","…","—","℃","㎞","㎡","±","×","÷","←","→","↑","↓","☆","★"].enumerated().map{CandidateItem(id:$0.offset,text:$0.element)}
        candidateMode = .symbols;selected=0;expanded=false
    }
    private func showSnippets() {
        candidateMode = .snippets;snippetFilter="";refreshSnippets()
    }
    private func refreshSnippets() {
        items=vocabulary.filteredSnippets(snippetFilter).enumerated().map{CandidateItem(id:$0.offset,text:$0.element.text,annotation:$0.element.shortcut)}
        selected=0;expanded=false
    }
    private func handleCandidateKey(_ key:KeyStroke)->Bool {
        let count=max(1,items.count),per=max(4,settings.candidateKeys.count)
        switch key.action {
        case .escape:closeCandidates();return true
        case .tab:
            if items.count>per {expanded.toggle()};return true
        case .up:selected=max(0,selected-1);return true
        case .down:selected=min(items.count-1,selected+1);return true
        case .left:selected=max(0,selected-(expanded ? per : per));return true
        case .right:selected=min(items.count-1,selected+per);if items.count>per {expanded=true};return true
        case .pageUp:selected=max(0,selected-per*(expanded ? settings.expandedColumns : 1));return true
        case .pageDown:selected=min(items.count-1,selected+per*(expanded ? settings.expandedColumns : 1));return true
        case .enter:if items.indices.contains(selected) {chooseCandidate(id:items[selected].id)};return true
        case .deleteForward:
            closeCandidates();return deleteForward()
        case .backspace:
            if candidateMode == .snippets && !snippetFilter.isEmpty {snippetFilter.removeLast();refreshSnippets();return true}
            closeCandidates();return backspace()
        case .text(let text):
            if (text == "`" || text == "~") && (candidateMode == .snippets || candidateMode == .symbols) {
                if candidateMode == .snippets {showSymbols()} else {showSnippets()};return true
            }
            if candidateMode == .snippets && !key.shift && text.allSatisfy({$0.isASCII && ($0.isLetter || $0.isNumber)}) {
                if snippetFilter.count<16 {snippetFilter += text;refreshSnippets()};return true
            }
            if candidateMode == .symbols && !key.shift && text.allSatisfy({$0.isASCII && $0.isLetter}) {
                candidateMode = .snippets;snippetFilter=text;refreshSnippets();return true
            }
            if text == " " {selected=min(count-1,selected+per*(expanded ? settings.expandedColumns : 1));return true}
            var selection=text
            if key.shift {let shifted=["!":"1","@":"2","#":"3","$":"4","%":"5","^":"6","&":"7","*":"8","(":"9"];selection=shifted[text] ?? text}
            if let c=selection.first,selection.count==1,let offset=Array(settings.candidateKeys).firstIndex(of:c) {
                let index=(selected/per)*per+offset
                if items.indices.contains(index) {chooseCandidate(id:items[index].id)}
                return true
            }
            closeCandidates();if plainMode {commit()};return handle(key)
        default:closeCandidates();if plainMode {commit()};return handle(key)
        }
    }
    public func chooseCandidate(id:Int) {
        generation += 1
        let candidates=candidateMode == .none ? automaticCandidates(englishPredictions) : items
        guard let item=candidates.first(where:{$0.id==id}) else {return}
        revisableSyllable=nil
        let mode=candidateMode
        let alternative=validReorderedAlternative
        let punctuation=punctuationTarget
        closeCandidates()
        switch mode {
        case .chinese:
            let selected = id>=0 ? engine.selectCandidate(at:id) : alternative.map{selectReorderedAlternative($0,item:item)} ?? false
            if selected,settings.chineseSelectionMemoryEnabled {
                chineseMemory.record(reading:item.reading,value:item.text)
                engine.setPreferenceBoosts(chineseMemory.allBoosts())
            }
            if plainMode {commit()}
        case .english,.none:
            raw=item.text;rawCursor=raw.count;freezeEnglish(acceptedByTab:true);finishIfImmediate()
        case .symbols:appendLiteral(item.text);finishIfImmediate()
        case .questionPreview, .punctuation:
            switch punctuation {
            case .leftSegment:
                if !left.isEmpty {left[left.count-1].piece.text=item.text}
            case .leftSegmentSuffix:
                if !left.isEmpty {left[left.count-1].piece.text = String(left[left.count-1].piece.text.dropLast()) + item.text}
            case .raw:
                raw="";rawCursor=0;englishIntentLatched=false
                left.append(Segment(piece:TextPiece(item.text,kind:.literal)))
            case nil:break
            }
            finishIfImmediate()
        case .snippets:appendLiteral(item.text);commit()
        case .continuation:appendLiteral(item.text,kind:.chinese);finishIfImmediate()
        }
        notify()
    }
    private func requestRerank() {
        aiCandidates=[]
        let state=engine.state
        guard settings.llmRerankerEnabled,state.cursor==state.readings.count,(2...30).contains(state.readings.count),raw.isEmpty else {return}
        let candidates=engine.candidates()
        var sentences=[state.text]
        aiCandidates=[-1]
        var pinRanges:[Range<Int>]=[];var index=0
        for node in state.nodes {if node.pinned {pinRanges.append(index..<(index+node.span))};index += node.span}
        for candidate in candidates {
            guard sentences.count<17,!candidate.reading.hasPrefix("_"),candidate.text.unicodeScalars.allSatisfy(SpacingPolicy.isCJK) else {continue}
            let span=candidate.reading.split(separator:"-").count
            let start=state.readings.count-span
            guard start>=0,!pinRanges.contains(where:{$0.overlaps(start..<state.readings.count)}) else {continue}
            let sentence=engineText(before:start)+candidate.text
            if !sentences.contains(sentence) {sentences.append(sentence);aiCandidates.append(candidate.index)}
        }
        guard sentences.count>1 else {return}
        let context=String((contextBeforeCursor+spacing.join(left.map{$0.piece})).suffix(120))
        onRerankRequest?(sentences,context,generation)
    }
    public func applyRerank(scores:[Double],generation:Int) {
        guard generation==self.generation,candidateMode == .none,raw.isEmpty,scores.count==aiCandidates.count,scores.allSatisfy(\.isFinite),let maximum=scores.enumerated().max(by:{$0.element<$1.element}),maximum.offset>0,maximum.element>scores[0]+0.25 else {return}
        let candidate=aiCandidates[maximum.offset]
        guard candidate>=0 else {return}
        _=engine.selectCandidate(at:candidate,pinned:false);notify()
    }
    /// Observed from macOS 26.6.2 Traditional Zhuyin; the current symbol
    /// determines both candidate order and family after a replacement.
    /// Verification/mac-symbol-fixtures.json records the native-engine results.
    private static let macSymbolCandidates: [String: [String]] = [
        "『": ["『", "「", "【", "〖", "〔", "［", "｛"],
        "「": ["「", "『", "【", "〖", "〔", "［", "｛"],
        "【": ["【", "「", "『", "〖"],
        "〖": ["〖", "「", "『", "【"],
        "〔": ["〔", "［", "｛"],
        "［": ["［", "〔", "｛"],
        "｛": ["｛", "〔", "［"],
        "』": ["』", "」", "】", "〗", "〕", "］", "｝"],
        "」": ["」", "』", "】", "〗", "〕", "］", "｝"],
        "】": ["】", "」", "』", "〗"],
        "〗": ["〗", "」", "』", "】"],
        "〕": ["〕", "］", "｝"],
        "］": ["］", "〕", "｝"],
        "｝": ["｝", "〕", "］"],
        "｜": ["｜", "＼"],
        "＼": ["＼", "｜"],
        "：": ["：", "；"],
        "；": ["；", "："],
        "“": ["“", "”", "\"", "〃", "々"],
        "”": ["”", "“", "\"", "〃", "々"],
        "\"": ["\"", "“", "”", "〃", "々"],
        "〃": ["〃", "々", "“", "”", "\""],
        "々": ["々", "〃", "“", "”", "\""],
        "！": ["！", "１"],
        "＠": ["＠", "２"],
        "＃": ["＃", "３"],
        "＄": ["＄", "４"],
        "％": ["％", "５"],
        "＾": ["＾", "６"],
        "＆": ["＆", "７"],
        "＊": ["＊", "８", "×"],
        "×": ["×", "＊"],
        "（": ["（", "９"],
        "）": ["）", "０"],
        "－": ["－", "＿", "—", "-", "−"],
        "＿": ["＿", "——", "－", "-", "−"],
        "—": ["—", "＿", "－", "-", "−"],
        "-": ["-", "＿", "—", "－", "−"],
        "−": ["−", "＿", "—", "－", "-"],
        "＝": ["＝", "＋", "×", "÷"],
        "＋": ["＋", "＝", "×", "÷"],
        "÷": ["÷", "/", "／", "？"],
        "{": ["『", "「", "【", "〖", "〔", "［", "｛"],
        "}": ["』", "」", "】", "〗", "〕", "］", "｝"],
        "|": ["｜", "＼"],
        ":": ["：", "；"],
        "!": ["！", "１"],
        "@": ["＠", "２"],
        "#": ["＃", "３"],
        "$": ["＄", "４"],
        "%": ["％", "５"],
        "^": ["＾", "６"],
        "&": ["＆", "７"],
        "*": ["＊", "８", "×"],
        "(": ["（", "９"],
        ")": ["）", "０"],
        "_": ["＿", "——", "－", "-", "−"],
        "=": ["＝", "＋", "×", "÷"],
        "+": ["＋", "＝", "×", "÷"],
    ]
    private static let fullPunctuation:[String:String] = [
        ",":"，",".":"。","?":"？","!":"！",":":"：",";":"；","[":"「","]":"」",
        "{":"『","}":"』","(":"（",")":"）","<":"〈",">":"〉",
        "'":"、","\"":"“","\\":"、","|":"｜","_":"＿","=":"＝","+":"＋",
        "@":"＠","#":"＃","$":"＄","%":"％","^":"＾","&":"＆","*":"＊"
    ]
}
