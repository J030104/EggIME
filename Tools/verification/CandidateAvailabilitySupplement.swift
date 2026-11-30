import Foundation
import EggIMECore

/// Supplemental ordinary candidate-choice checks only. The unassisted baseline
/// and its exact-output failures are never replaced or rescored by this run.
@main
struct CandidateAvailabilitySupplement {
    typealias Session = GeneralizationHeldoutValidation.Session

    static func chooseWinter(in session: Session) -> [String: Any] {
        let before = session.state()
        session.action("down")
        let afterDown = session.state()
        let candidates = session.composer.snapshot.candidates
        let choice = candidates.first { $0.text == "秋冬" } ?? candidates.first { $0.text == "冬" }
        if let choice {
            // Public normal candidate API; the chosen ID must exist in the live
            // list. No target text, reading restoration or dictionary is injected.
            session.composer.chooseCandidate(id: choice.id)
            var step = session.state()
            step["step"] = "chooseCandidate"
            step["candidateID"] = choice.id
            step["candidateText"] = choice.text
            step["candidateReading"] = choice.reading
            session.trace.append(step)
        }
        return [
            "beforeDown": before, "afterDown": afterDown,
            "candidateCount": candidates.count,
            "availableCandidates": candidates.map { ["id": $0.id, "text": $0.text, "reading": $0.reading] },
            "targetAvailable": choice != nil,
            "chosenCandidate": choice.map { ["id": $0.id, "text": $0.text, "reading": $0.reading] as [String: Any] } as Any? ?? NSNull(),
            "afterChoice": session.state(),
        ]
    }

    static func finish(
        id: String, parent: String, session: Session, selection: [String: Any],
        expected: String, insertedBeforePunctuation: Bool
    ) -> [String: Any] {
        let backspaces = session.trace.filter { $0["step"] as? String == "backspace" }.count
        let deletes = session.trace.filter { $0["step"] as? String == "deleteForward" }.count
        let checks = ["candidateAvailable": selection["targetAvailable"] as? Bool == true,
                      "finalExact": session.output == expected,
                      "compositionCleared": !session.composer.hasComposition,
                      "zeroBackspaces": backspaces == 0, "zeroDeletes": deletes == 0]
        return session.result(checks: checks, extra: [
            "id": id, "parentFixture": parent, "expectedOutput": expected,
            "selection": selection, "backspaceCount": backspaces, "deleteCount": deletes,
            "retypeCount": 0, "ordinarySelectionCount": selection["targetAvailable"] as? Bool == true ? 1 : 0,
            "selectionInsertedBeforePunctuation": insertedBeforePunctuation,
            "originalUnassistedFailureUnchanged": true,
        ])
    }

    static func main() throws {
        guard CommandLine.arguments.count == 3 else { fatalError("Usage: supplement report.json manifest.json") }
        GeneralizationHeldoutValidation.settings.llmRerankerEnabled = false
        GeneralizationHeldoutValidation.settings.englishUsageMemoryEnabled = false
        GeneralizationHeldoutValidation.settings.chineseSelectionMemoryEnabled = false
        GeneralizationHeldoutValidation.settings.sentenceMemoryEnabled = false
        GeneralizationHeldoutValidation.settings.autoSpaceBetweenChineseAndEnglish = false
        GeneralizationHeldoutValidation.settings.spaceAfterEnglishCompletion = false
        let started = Date()
        var results: [[String: Any]] = []
        for completion in ["enter", "commitForHost"] {
            let session = Session()
            session.type("fu. 2j/")
            let selection = chooseWinter(in: session)
            session.action(completion)
            results.append(finish(id: "G21-\(completion)-candidate-supplement", parent: "G21",
                                  session: session, selection: selection, expected: "秋冬",
                                  insertedBeforePunctuation: false))
        }
        let mixed = Session(overrides: ["englishOnly": true])
        mixed.type("qvu4"); mixed.action("enter")
        mixed.composer.settings.englishOnly = false
        mixed.type("fu. 2j/")
        let mixedSelection = chooseWinter(in: mixed)
        mixed.type("!"); mixed.action("enter")
        results.append(finish(id: "G22-candidate-before-punctuation-supplement", parent: "G22",
                              session: mixed, selection: mixedSelection, expected: "qvu4秋冬！",
                              insertedBeforePunctuation: true))
        let passed = results.filter { $0["passed"] as? Bool == true }.count
        let manifest = try JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[2])))
        let report: [String: Any] = [
            "phase": "ordinary-candidate-availability-supplement", "recordedUTC": ISO8601DateFormatter().string(from: Date()),
            "fixtureCount": results.count, "passed": passed, "failed": results.count - passed,
            "results": results, "durationSeconds": Date().timeIntervalSince(started),
            "unassistedBaselineRescored": false, "originalBaselinePrimaryResult": "21/24; unchanged",
            "backspaces": 0, "deletes": 0, "retyping": 0, "lexiconModified": false,
            "AIEnabled": false, "personalLearningEnabled": false,
            "GUIOpened": false, "eventsPosted": 0, "systemIntegrationVerified": false,
            "scope": "Core public Down + live candidate lookup + chooseCandidate + completion, on frozen 351 snapshot only.",
            "sourceManifest": manifest,
        ]
        let data = try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
        try data.write(to: URL(fileURLWithPath: CommandLine.arguments[1]), options: .atomic)
        for row in results { print("\(row["id"]!): \(row["passed"] as? Bool == true ? "PASS" : "FAIL") -> \(row["output"]!)") }
        print("SUPPLEMENT \(passed)/\(results.count); original unassisted 21/24 unchanged.")
        if passed != results.count { exit(1) }
    }
}
