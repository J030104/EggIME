import AppKit
import Foundation
import EggIMECore

/// Runs only the predeclared generalization plan. Expected output/readings are
/// loaded unchanged from that plan; no candidate or target text is injected.
@main
struct GeneralizationHeldoutValidation {
    static var settings = IMESettings()

    final class Session {
        let composer: IMEComposer
        let directory: URL
        var output = ""
        var commits: [String] = []
        var trace: [[String: Any]] = []

        init(overrides: [String: Any] = [:]) {
            var initial = GeneralizationHeldoutValidation.settings
            if let value = overrides["englishOnly"] as? Bool { initial.englishOnly = value }
            if let value = overrides["englishPassThrough"] as? Bool { initial.englishPassThrough = value }
            if let value = overrides["digitRowAlwaysBopomofo"] as? Bool { initial.digitRowAlwaysBopomofo = value }
            directory = FileManager.default.temporaryDirectory.appendingPathComponent("EggIME-generalization-\(UUID())")
            composer = IMEComposer(settings: initial, userDirectory: directory)
            composer.onCommit = { [weak self] value in
                self?.output += value
                self?.commits.append(value)
            }
        }
        deinit { try? FileManager.default.removeItem(at: directory) }

        func state() -> [String: Any] {
            let snapshot = composer.snapshot
            return ["text": snapshot.text, "bopomofo": snapshot.bopomofo,
                    "cursorUTF16": snapshot.cursorUTF16,
                    "readings": composer.engine.state.readings,
                    "readingCursor": composer.engine.state.cursor,
                    "hasComposition": composer.hasComposition,
                    "candidateCount": snapshot.candidates.count,
                    "output": output]
        }
        func key(_ stroke: KeyStroke, label: String) {
            let handled = composer.handle(stroke)
            var row = state()
            row["step"] = label; row["handled"] = handled
            trace.append(row)
        }
        func type(_ keys: String) {
            for key in keys { self.key(KeyStroke(.text(String(key))), label: String(key)) }
        }
        func action(_ action: String) {
            switch action {
            case "enter": key(KeyStroke(.enter), label: action)
            case "down": key(KeyStroke(.down), label: action)
            case "left": key(KeyStroke(.left), label: action)
            case "right": key(KeyStroke(.right), label: action)
            case "backspace": key(KeyStroke(.backspace), label: action)
            case "commitForHost":
                composer.commitForHost()
                var row = state(); row["step"] = action; trace.append(row)
            default: fatalError("Unrecognized predetermined action: \(action)")
            }
        }
        func result(checks: [String: Bool], extra: [String: Any] = [:]) -> [String: Any] {
            var result = state()
            result["checks"] = checks
            result["passed"] = checks.values.allSatisfy { $0 }
            result["trace"] = trace
            result["commits"] = commits
            result["candidates"] = composer.snapshot.candidates.map { ["text": $0.text, "reading": $0.reading, "id": $0.id] }
            result.merge(extra) { _, newer in newer }
            return result
        }
    }

    static func applySettings(_ values: [String: Any], to session: Session) {
        if let value = values["englishOnly"] as? Bool { session.composer.settings.englishOnly = value }
        if let value = values["englishPassThrough"] as? Bool { session.composer.settings.englishPassThrough = value }
        if let value = values["digitRowAlwaysBopomofo"] as? Bool { session.composer.settings.digitRowAlwaysBopomofo = value }
    }

    static func literal(_ text: String, overrides: [String: Any] = [:]) -> [String: Any] {
        let session = Session(overrides: overrides)
        session.type(text); session.action("enter")
        return session.result(checks: ["literalUnchanged": session.output == text,
                                      "compositionCleared": !session.composer.hasComposition],
                              extra: ["input": text, "expectedOutput": text, "settingsOverrides": overrides])
    }

    static func readings(_ keys: String, expected: [String], overrides: [String: Any] = [:]) -> [String: Any] {
        let session = Session(overrides: overrides)
        session.type(keys); session.action("down")
        let snapshot = session.composer.snapshot
        return session.result(checks: [
            "manualReadingOracle": session.composer.engine.state.readings == expected,
            "ChineseCandidatesPresent": !snapshot.candidates.isEmpty && snapshot.candidates.allSatisfy { !$0.reading.isEmpty },
            "noUnresolvedRawTail": snapshot.bopomofo.isEmpty && snapshot.text == session.composer.engine.state.text,
        ], extra: ["input": keys, "expectedReadings": expected, "settingsOverrides": overrides])
    }

    static func marked(_ fixture: [String: Any]) -> [String: Any] {
        let text = fixture["text"] as! String
        let boundaries = fixture["expectedUTF16Boundaries"] as! [Int]
        let ranges = fixture["expectedActiveRangesAtBoundaries"] as! [[Int]]
        let length = (text as NSString).length
        var cases: [[String: Any]] = []
        // Oracles use the independently specified boundary table, not NSString's
        // composed-range implementation used by the production helper.
        for requested in [-1] + Array(0...length) + [Int.max] {
            let bounded = min(max(0, requested), length)
            let index = boundaries.lastIndex(where: { $0 <= bounded })!
            let expected = ranges[index]
            let expectedRange = NSRange(location: expected[0], length: expected[1])
            let expectedSelection = bounded == length ? length : boundaries[index]
            let actual = MarkedTextPresentation.make(text: text, cursorUTF16: requested, normalAttributes: [:], activeAttributes: [:])
            var attributesCorrect = true
            for offset in 0..<length {
                let expectedStyle = NSLocationInRange(offset, expectedRange) ? NSUnderlineStyle.thick.rawValue : NSUnderlineStyle.single.rawValue
                attributesCorrect = attributesCorrect && actual.attributedText.attribute(.underlineStyle, at: offset, effectiveRange: nil) as? Int == expectedStyle
            }
            let checks = ["textUnchanged": actual.attributedText.string == text,
                          "correctActiveGrapheme": actual.activeRange == expectedRange,
                          "zeroLengthRelativeSelection": actual.selection == NSRange(location: expectedSelection, length: 0),
                          "activeAttributesOnlyAtTarget": attributesCorrect]
            cases.append(["requestedCursorUTF16": requested,
                          "actualSelection": [actual.selection.location, actual.selection.length],
                          "actualActiveRange": actual.activeRange.map { [$0.location, $0.length] } as Any? ?? NSNull(),
                          "expectedSelection": [expectedSelection, 0], "expectedActiveRange": expected,
                          "checks": checks, "passed": checks.values.allSatisfy { $0 }])
        }
        return ["passed": cases.allSatisfy { $0["passed"] as? Bool == true }, "text": text,
                "caseCount": cases.count, "cases": cases, "expectedUTF16Boundaries": boundaries]
    }

    static func primary(_ fixture: [String: Any]) -> [String: Any] {
        let kind = fixture["kind"] as! String
        switch kind {
        case "phonetic-order-metamorphic":
            let variants = fixture["inputVariants"] as! [String]
            let expected = fixture["expectedReadings"] as! [String]
            let results = variants.map { readings($0, expected: expected) }
            return ["passed": results.allSatisfy { $0["passed"] as? Bool == true }, "scenarios": results]
        case "numeric-grammar-heldout", "explicit-English-identifier-roundtrip":
            let session = Session(overrides: fixture["settings"] as? [String: Any] ?? [:])
            session.type(fixture["keys"] as! String); session.action(fixture["finalAction"] as! String)
            let expected = fixture["expectedOutput"] as! String
            return session.result(checks: ["predeclaredOutput": session.output == expected,
                                           "compositionCleared": !session.composer.hasComposition], extra: ["expectedOutput": expected])
        case "numeric-to-Chinese-boundary":
            let session = Session()
            session.type(fixture["keys"] as! String); session.action(fixture["finalAction"] as! String)
            let expected = fixture["expectedActiveReadings"] as! [String]
            let prefix = fixture["expectedLiteralPrefix"] as! String
            let wanted = fixture["expectedCandidateContains"] as! String
            return session.result(checks: ["literalPrefixPreserved": session.composer.snapshot.text.hasPrefix(prefix),
                "manualReadingOracle": session.composer.engine.state.readings == expected,
                "expectedCandidateAvailable": session.composer.snapshot.candidates.contains { $0.text == wanted },
                "noUnresolvedPhonetics": session.composer.snapshot.bopomofo.isEmpty],
                extra: ["expectedReadings": expected, "expectedLiteralPrefix": prefix, "expectedCandidateContains": wanted])
        case "host-commit-metamorphic":
            let expected = fixture["expectedOutput"] as! String
            let results = (fixture["completionVariants"] as! [String]).map { completion -> [String: Any] in
                let session = Session()
                session.type(fixture["keys"] as! String); session.action(completion)
                return session.result(checks: ["manualOutputOracle": session.output == expected,
                    "compositionCleared": !session.composer.hasComposition], extra: ["completion": completion, "expectedOutput": expected])
            }
            return ["passed": results.allSatisfy { $0["passed"] as? Bool == true }, "scenarios": results]
        case "intent-lifecycle-reset", "English-latch-edit-reset":
            let session = Session(overrides: fixture["settings"] as? [String: Any] ?? [:])
            for operation in fixture["operations"] as! [[String: Any]] {
                if let values = operation["settings"] as? [String: Any] { applySettings(values, to: session) }
                if let keys = operation["keys"] as? String { session.type(keys) }
                if let action = operation["action"] as? String {
                    for _ in 0..<(operation["repeat"] as? Int ?? 1) { session.action(action) }
                }
            }
            var checks: [String: Bool] = [:]
            if let expected = fixture["expectedOutput"] as? String { checks["manualOutputOracle"] = session.output == expected }
            if let cleared = fixture["expectedCompositionCleared"] as? Bool { checks["compositionCleared"] = !session.composer.hasComposition == cleared }
            if let expected = fixture["expectedActiveReadings"] as? [String] { checks["manualReadingOracle"] = session.composer.engine.state.readings == expected }
            if fixture["expectedRawTextEmpty"] as? Bool == true {
                checks["noVisibleRawTail"] = session.composer.snapshot.bopomofo.isEmpty && session.composer.snapshot.text == session.composer.engine.state.text
                checks["ChineseCandidatesPresent"] = !session.composer.snapshot.candidates.isEmpty && session.composer.snapshot.candidates.allSatisfy { !$0.reading.isEmpty }
            }
            return session.result(checks: checks)
        case "marked-grapheme-generalization": return marked(fixture)
        default: fatalError("Unrecognized predetermined fixture: \(kind)")
        }
    }

    static func observe(_ text: String, overrides: [String: Any] = [:]) -> [String: Any] {
        let session = Session(overrides: overrides)
        session.type(text); session.action("enter")
        var result = session.result(checks: [:], extra: ["input": text, "settingsOverrides": overrides,
                                                        "scored": false, "status": "policy-observation-only"])
        result.removeValue(forKey: "passed")
        return result
    }

    static func shiftedCode(englishOnly: Bool, option: Bool) -> [String: Any] {
        let session = Session(overrides: ["englishOnly": englishOnly])
        session.type("vector")
        session.key(KeyStroke(.text("<"), keyCode: 43, shift: true, option: option), label: option ? "Option+Shift+," : "Shift+,")
        session.type("T")
        session.key(KeyStroke(.text(">"), keyCode: 47, shift: true, option: option), label: option ? "Option+Shift+." : "Shift+.")
        session.action("enter")
        let checks = option ? ["explicitOptionLiteralCode": session.output == "vector<T>",
                               "compositionCleared": !session.composer.hasComposition] : [:]
        var result = session.result(checks: checks, extra: ["englishOnly": englishOnly, "option": option,
            "scored": option, "expectedOutput": option ? "vector<T>" : "policy-unresolved"])
        if !option { result.removeValue(forKey: "passed") }
        return result
    }

    static func discovery(_ group: [String: Any]) -> [String: Any] {
        let id = group["id"] as! String
        switch id {
        case "D01", "D02":
            let results = (group["inputs"] as! [String]).map { literal($0) }
            return ["id": id, "kind": group["kind"]!, "category": "desired-coverage-not-current-support-claim",
                    "scoredCount": results.count, "passed": results.filter { $0["passed"] as? Bool == true }.count,
                    "results": results]
        case "D03":
            var observations = ["hi ", "ur ", "ru "].map { observe($0) }
            observations = observations.map { row in var r = row; r["scored"] = false; return r }
            var controls = ["hi ", "ur ", "ru "].map { literal($0, overrides: ["englishOnly": true]) }
            controls.append(readings("sm3", expected: ["ㄋㄩˇ"]))
            controls.append(literal("3ms"))
            controls.append(readings("3ms", expected: ["ㄋㄩˇ"], overrides: ["digitRowAlwaysBopomofo": true]))
            return ["id": id, "kind": group["kind"]!, "category": "explicit-policy-controls-with-unscored-ambiguity-observations",
                    "scoredCount": controls.count, "passed": controls.filter { $0["passed"] as? Bool == true }.count,
                    "results": controls, "observations": observations,
                    "policy": "default 3ms is numeric; forced digit-row-always-Bopomofo must permit the unordered ㄋㄩˇ reading"]
        case "D04":
            let observations = [false, true].map { shiftedCode(englishOnly: $0, option: false) }
            let controls = [false, true].map { shiftedCode(englishOnly: $0, option: true) }
            return ["id": id, "kind": group["kind"]!, "category": "unresolved-shortcut-policy-and-explicit-Option-controls",
                    "scoredCount": controls.count, "passed": controls.filter { $0["passed"] as? Bool == true }.count,
                    "results": controls, "observations": observations]
        default: fatalError("Unrecognized discovery group: \(id)")
        }
    }

    static func main() throws {
        guard CommandLine.arguments.count == 4 else { fatalError("Usage: harness plan.json report.json source-manifest.json") }
        settings.llmRerankerEnabled = false
        settings.englishUsageMemoryEnabled = false
        settings.chineseSelectionMemoryEnabled = false
        settings.sentenceMemoryEnabled = false
        settings.autoSpaceBetweenChineseAndEnglish = false
        settings.spaceAfterEnglishCompletion = false
        let plan = try JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1]))) as! [String: Any]
        let fixtures = plan["fixtures"] as! [[String: Any]]
        precondition(fixtures.count == 24)
        let started = Date()
        var primaryResults: [[String: Any]] = []
        for fixture in fixtures {
            var result = primary(fixture)
            result["id"] = fixture["id"]; result["kind"] = fixture["kind"]
            primaryResults.append(result)
            print("\(fixture["id"]!) \(result["passed"] as? Bool == true ? "PASS" : "FAIL")")
            fflush(stdout)
        }
        var discoveryResults: [[String: Any]] = []
        for group in plan["discoveryGroups"] as! [[String: Any]] {
            let result = discovery(group)
            discoveryResults.append(result)
            print("\(group["id"]!) scored controls \(result["passed"]!)/\(result["scoredCount"]!)")
            fflush(stdout)
        }
        let primaryPassed = primaryResults.filter { $0["passed"] as? Bool == true }.count
        let primaryScenarios = primaryResults.flatMap { $0["scenarios"] as? [[String: Any]] ?? [$0] }
        let discoveryPassed = discoveryResults.reduce(0) { $0 + ($1["passed"] as! Int) }
        let discoveryCount = discoveryResults.reduce(0) { $0 + ($1["scoredCount"] as! Int) }
        // The original G04 remains unchanged above. Manual preflight caught its
        // erroneous fourth tone; these third-tone controls are additional and
        // must never replace its red result or alter the original denominator.
        let correctedOracleControls = ["dj03", "30jd"].map { readings($0, expected: ["ㄎㄨㄢˇ"]) }
        let sourceManifest = try JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[3])))
        let report: [String: Any] = [
            "phase": "frozen-core-generalization-heldout", "recordedUTC": ISO8601DateFormatter().string(from: Date()),
            "durationSeconds": Date().timeIntervalSince(started),
            "primaryFixtureCount": fixtures.count, "primaryPassed": primaryPassed, "primaryFailed": fixtures.count - primaryPassed,
            "primaryScenarioCount": primaryScenarios.count,
            "primaryScenariosPassed": primaryScenarios.filter { $0["passed"] as? Bool == true }.count,
            "primaryResults": primaryResults, "discoveryScoredCount": discoveryCount,
            "discoveryPassed": discoveryPassed, "discoveryFailed": discoveryCount - discoveryPassed,
            "discoveryResults": discoveryResults,
            "oracleReview": ["G04": "Original fourth-tone ㄎㄨㄢˋ oracle was incorrect for 款; public dictionary has ㄎㄨㄢˇ. Original fixture and failures retained unchanged."],
            "additionalCorrectedOracleControls": correctedOracleControls,
            "oraclePolicy": "Predeclared 24 fixtures unchanged; Mandarin readings manually specified; all reds retained; discovery observations not counted as passing tests.",
            "sourceManifest": sourceManifest, "AIEnabled": false, "personalLearningEnabled": false,
            "isolatedUserDirectories": true, "GUIOpened": false, "eventsPosted": 0, "systemIntegrationVerified": false,
        ]
        let data = try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
        try data.write(to: URL(fileURLWithPath: CommandLine.arguments[2]), options: .atomic)
        print("PRIMARY \(primaryPassed)/\(fixtures.count); DISCOVERY DESIRED/CONTROL \(discoveryPassed)/\(discoveryCount); all failures preserved.")
        if primaryPassed != fixtures.count || discoveryPassed != discoveryCount { exit(1) }
    }
}
