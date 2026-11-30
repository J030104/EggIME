import Foundation
@testable import EggIMECore

/// Corrects only homophones through the same public Composer operations as a
/// user moving the caret and opening the candidate list. Never deletes, retypes,
/// restores engine readings, changes dictionaries, or injects the target output.
/// The optional log records the exact navigation and candidate selections.
@discardableResult
func selectExpectedTextWithoutRetyping(
    composer: IMEComposer,
    expected: String,
    record: ((String) -> Void)? = nil
) -> Bool {
    let target = Array(expected)
    let initial = Array(composer.snapshot.text)
    guard initial.count == target.count else {
        record?("fail: composed length differs from target")
        return false
    }
    // Raw key leakage is a routing failure, not something candidate selection
    // can repair. Reject it without clearing or altering the pending raw text.
    for (actual, wanted) in zip(initial, target) where actual != wanted {
        let phonetic = actual.unicodeScalars.contains { (0x3105...0x312F).contains($0.value) }
        if !wanted.isASCII && (actual.isASCII || phonetic) {
            record?("fail: raw ASCII/phonetic residue at a Chinese target position")
            return false
        }
    }
    // Correction may leave the caret in the middle of an otherwise correct
    // phrase. Restore the normal append position through public navigation,
    // without clearing raw text or silently crossing an unreachable segment.
    func restoreContinuationPosition() -> Bool {
        let end = expected.utf16.count
        let limit = max(32, end * 2 + 8)
        for _ in 0..<limit {
            guard composer.snapshot.text == expected else {
                record?("fail: continuation navigation changed composition")
                return false
            }
            let from = composer.snapshot.cursorUTF16
            if from == end { return true }
            guard from >= 0 && from < end else {
                record?("fail: continuation cursor is outside composition")
                return false
            }
            _ = composer.handle(KeyStroke(.end))
            let afterEnd = composer.snapshot.cursorUTF16
            record?("end: \(from) -> \(afterEnd)")
            guard composer.snapshot.text == expected, afterEnd >= from, afterEnd <= end else {
                record?("fail: End did not preserve composition and forward position")
                return false
            }
            if afterEnd == end { return true }
            _ = composer.handle(KeyStroke(.right))
            let afterRight = composer.snapshot.cursorUTF16
            record?("right: \(afterEnd) -> \(afterRight)")
            guard composer.snapshot.text == expected, afterRight > afterEnd, afterRight <= end else {
                record?("fail: caret cannot reach continuation end through ordinary navigation")
                return false
            }
        }
        record?("fail: continuation navigation limit")
        return false
    }
    var seen = Set<String>()
    let selectionLimit = max(1, target.count * 3)
    for _ in 0..<selectionLimit {
        let before = composer.snapshot.text
        if before == expected { return restoreContinuationPosition() }
        guard seen.insert(before).inserted else {
            record?("fail: candidate correction cycle")
            return false
        }
        let current = Array(before)
        guard current.count == target.count,
              let mismatch = current.indices.first(where: { current[$0] != target[$0] }),
              !target[mismatch].isASCII else {
            record?("fail: non-homophone mismatch")
            return false
        }
        let targetCursor = String(target.prefix(mismatch)).utf16.count
        let navigationLimit = max(32, expected.utf16.count * 2 + 8)
        var steps = 0
        while composer.snapshot.cursorUTF16 != targetCursor && steps < navigationLimit {
            let from = composer.snapshot.cursorUTF16
            let moveLeft = from > targetCursor
            _ = composer.handle(KeyStroke(moveLeft ? .left : .right))
            let to = composer.snapshot.cursorUTF16
            record?("\(moveLeft ? "left" : "right"): \(from) -> \(to)")
            steps += 1
            guard to != from else {
                // In particular, a raw English tail must not be erased just to
                // make an earlier Chinese segment reachable by the harness.
                record?("fail: caret cannot reach Chinese target through ordinary arrows")
                return false
            }
        }
        guard composer.snapshot.cursorUTF16 == targetCursor else {
            record?("fail: caret navigation limit")
            return false
        }
        _ = composer.handle(KeyStroke(.down))
        let choices = composer.snapshot.candidates
        let wanted = String(target[mismatch])
        record?("down: cursor=\(targetCursor), candidates=\(choices.count), target=\(wanted)")
        guard let choice = choices.first(where: { $0.text == wanted }) else {
            // Escape only an actual open list: with no candidates, Escape could
            // clear composition, which is expressly forbidden by this helper.
            if !choices.isEmpty { _ = composer.handle(KeyStroke(.escape)) }
            record?("fail: target is unavailable in candidate list")
            return false
        }
        composer.chooseCandidate(id: choice.id)
        record?("chooseCandidate: id=\(choice.id), text=\(choice.text), reading=\(choice.reading), cursor=\(targetCursor)")
        guard composer.snapshot.text != before else {
            record?("fail: candidate selection did not change composition")
            return false
        }
    }
    let success = composer.snapshot.text == expected
    if !success { record?("fail: candidate selection limit") }
    return success && restoreContinuationPosition()
}
