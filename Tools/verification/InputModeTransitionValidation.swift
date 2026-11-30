import Foundation
import EggIMECore

// Compile with the unchanged App/InputModeTransition.swift. This harness never
// creates NSApplication or an IMK server, posts keys, or reads personal settings.
private final class TestClient {
    let name: String
    var received: [String] = []
    init(_ name: String) { self.name = name }
}

private final class Session {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("EggIME-mode-transition-\(UUID())")
    let composer: IMEComposer
    let a = TestClient("A"), b = TestClient("B")
    var current: TestClient?
    var events: [String] = []

    init() {
        var settings = IMESettings()
        settings.llmRerankerEnabled = false
        settings.englishUsageMemoryEnabled = false
        settings.chineseSelectionMemoryEnabled = false
        settings.sentenceMemoryEnabled = false
        composer = IMEComposer(settings: settings, userDirectory: folder)
        current = a
        composer.onCommit = { [weak self] text in
            guard let self else { return }
            self.events.append("output:\(self.current?.name ?? "nil"):\(text)")
            self.current?.received.append(text)
        }
    }
    deinit { try? FileManager.default.removeItem(at: folder) }
    func type(_ keys: String) {
        for key in keys { _ = composer.handle(KeyStroke(.text(String(key)))) }
    }
    @discardableResult
    func sync(plain: Bool, incoming: TestClient?) -> Bool {
        let decision = InputModeTransition(currentPlainMode: composer.plainMode, requestedPlainMode: plain, currentClient: current, incomingClient: incoming)
        return decision.apply(
            commitOldClient: { self.events.append("commit:\(self.current?.name ?? "nil")"); self.composer.commitForHost() },
            assignIncomingClient: { self.events.append("assign:\(incoming?.name ?? "nil")"); self.current = incoming },
            assignMode: { self.events.append("mode:\(plain)"); self.composer.plainMode = plain },
            overrideKeyboard: { self.events.append("override:\(self.current?.name ?? "nil")") }
        )
    }
}

@main
struct InputModeTransitionValidation {
    static func main() throws {
        var results: [[String: Any]] = []
        func record(_ name: String, _ checks: [String: Bool], _ details: [String: Any]) {
            let passed = checks.values.allSatisfy { $0 }
            results.append(["name": name, "passed": passed, "checks": checks, "details": details])
            print("MODE-TRANSITION \(passed ? "PASS" : "FAIL") \(name)")
        }
        do {
            let s = Session()
            s.type("u")
            let before = s.composer.snapshot, generation = s.composer.generation
            let applied = s.sync(plain: false, incoming: s.a)
            let after = s.composer.snapshot
            let noEffects = s.events.isEmpty
            let generationUnchanged = s.composer.generation == generation
            s.type("3ru/ ")
            _ = s.composer.handle(KeyStroke(.enter))
            record("same mode synchronization inside an unfinished syllable", [
                "duplicateIsNoOp": !applied && noEffects,
                "pendingTextAndCursorPreserved": after.text == before.text && after.bopomofo == before.bopomofo && after.cursorUTF16 == before.cursorUTF16,
                "generationPreserved": generationUnchanged,
                "consecutiveKeysCompletePhrase": s.a.received == ["已經"] && !s.composer.hasComposition
            ], ["keys": "u -> same-mode synchronization -> 3ru/Space Enter", "output": s.a.received])
        }
        do {
            let s = Session()
            s.type("su3cl3")
            _ = s.composer.handle(KeyStroke(.down))
            _ = s.composer.handle(KeyStroke(.down))
            let before = s.composer.snapshot, readings = s.composer.engine.state.readings, generation = s.composer.generation
            let beforeCandidates = before.candidates.map { "\($0.id):\($0.text):\($0.reading)" }
            let applied = [s.sync(plain: false, incoming: s.a), s.sync(plain: false, incoming: s.a)]
            let after = s.composer.snapshot
            record("duplicate synchronization preserves phrase and open candidates", [
                "duplicatesAreNoOps": applied.allSatisfy { !$0 } && s.events.isEmpty,
                "compositionPreserved": after.text == before.text && s.composer.hasComposition && s.composer.engine.state.readings == readings,
                "candidatesAndHighlightPreserved": !beforeCandidates.isEmpty && beforeCandidates == after.candidates.map { "\($0.id):\($0.text):\($0.reading)" } && after.selectedCandidate == before.selectedCandidate,
                "generationPreserved": s.composer.generation == generation
            ], ["text": after.text, "candidateCount": after.candidates.count, "selectedCandidate": after.selectedCandidate])
        }
        do {
            let s = Session(); s.type("u3ru/")
            let applied = s.sync(plain: true, incoming: s.a)
            record("real mode change commits once to the old client", [
                "transitionApplied": applied,
                "oldClientReceivedWholePhraseOnce": s.a.received == ["已經"] && s.b.received.isEmpty,
                "orderedEffects": s.events == ["commit:A", "output:A:已經", "mode:true", "override:A"],
                "modeChangedWithoutClientReassignment": s.composer.plainMode && s.current === s.a
            ], ["events": s.events])
        }
        do {
            let s = Session(); s.type("u")
            let before = s.composer.snapshot, generation = s.composer.generation
            let applied = s.sync(plain: false, incoming: s.b)
            let after = s.composer.snapshot
            let preserved = !applied && s.events.isEmpty && s.current === s.a && s.composer.generation == generation
                && after.text == before.text && after.bopomofo == before.bopomofo && after.cursorUTF16 == before.cursorUTF16
            s.type("3ru/ "); _ = s.composer.handle(KeyStroke(.enter))
            record("same mode with a different sender proxy preserves unfinished syllable", [
                "sameModeIsNoOpRegardlessOfProxyIdentity": preserved,
                "consecutiveKeysReachOriginalClient": s.a.received == ["已經"] && s.b.received.isEmpty && s.current === s.a
            ], ["keys": "u -> same-mode different sender -> 3ru/Space Enter", "events": s.events])
        }
        do {
            let s = Session(); s.type("u")
            let before = s.composer.snapshot, generation = s.composer.generation
            let applied = s.sync(plain: false, incoming: nil)
            let after = s.composer.snapshot
            let preserved = !applied && s.events.isEmpty && s.current === s.a && s.composer.generation == generation
                && after.text == before.text && after.bopomofo == before.bopomofo && after.cursorUTF16 == before.cursorUTF16
            s.type("3ru/ "); _ = s.composer.handle(KeyStroke(.enter))
            record("same mode with nil sender preserves unfinished syllable", [
                "sameModeNilSenderIsNoOp": preserved,
                "consecutiveKeysReachOriginalClient": s.a.received == ["已經"] && s.current === s.a
            ], ["keys": "u -> same-mode nil sender -> 3ru/Space Enter", "events": s.events])
        }
        do {
            let s = Session(); s.type("su3cl3")
            _ = s.composer.handle(KeyStroke(.down)); _ = s.composer.handle(KeyStroke(.down))
            let before = s.composer.snapshot, readings = s.composer.engine.state.readings, generation = s.composer.generation
            let candidates = before.candidates.map { "\($0.id):\($0.text):\($0.reading)" }
            let applied = [s.sync(plain: false, incoming: s.b), s.sync(plain: false, incoming: nil)]
            let after = s.composer.snapshot
            record("same mode different and nil sender preserve open phrase candidates", [
                "neitherCallbackAppliesEffects": applied.allSatisfy { !$0 } && s.events.isEmpty && s.current === s.a,
                "phraseAndReadingsPreserved": s.composer.hasComposition && after.text == before.text && s.composer.engine.state.readings == readings,
                "candidatesHighlightAndCursorPreserved": !candidates.isEmpty && after.candidates.map { "\($0.id):\($0.text):\($0.reading)" } == candidates && after.selectedCandidate == before.selectedCandidate && after.cursorUTF16 == before.cursorUTF16,
                "generationPreserved": s.composer.generation == generation
            ], ["text": after.text, "candidateCount": after.candidates.count, "events": s.events])
        }
        do {
            let s = Session(); s.type("u3ru/")
            let applied = s.sync(plain: true, incoming: s.b)
            record("combined mode and client change commits exactly once", [
                "transitionApplied": applied,
                "onlyOldClientReceivedPhraseOnce": s.a.received == ["已經"] && s.b.received.isEmpty,
                "orderedEffects": s.events == ["commit:A", "output:A:已經", "assign:B", "mode:true", "override:B"],
                "newModeAndClientInstalled": s.current === s.b && s.composer.plainMode
            ], ["events": s.events])
        }
        do {
            let s = Session(), generation = s.composer.generation
            let applied = (0..<3).map { _ in s.sync(plain: false, incoming: s.a) }
            record("duplicate synchronization with no composition is empty no-op", [
                "duplicatesAreNoOps": applied.allSatisfy { !$0 },
                "noCommitOrKeyboardOverride": s.events.isEmpty,
                "noStateChange": s.composer.generation == generation && !s.composer.hasComposition && s.current === s.a && !s.composer.plainMode
            ], ["events": s.events])
        }
        let passed = results.filter { $0["passed"] as? Bool == true }.count
        let report: [String: Any] = ["phase": "app-mode-transition-headless-validation", "systemIntegrationVerified": false, "usesProductionTransitionHelper": true, "usesRealComposer": true, "IMKServerInstantiated": false, "keyboardEventsPosted": false, "passed": passed, "failed": results.count - passed, "results": results]
        let destination = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "input-mode-transition-validation.json"
        try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]).write(to: URL(fileURLWithPath: destination))
        if passed != results.count { exit(1) }
    }
}
