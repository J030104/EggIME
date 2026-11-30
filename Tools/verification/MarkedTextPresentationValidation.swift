import AppKit
import Foundation

private struct BoundaryCase {
    let name: String
    let text: String
    let cursor: Int
    let selection: Int
    let active: NSRange?
}

@main
struct MarkedTextPresentationValidation {
    static func main() throws {
        guard CommandLine.arguments.count == 2 else {
            throw NSError(domain: "MarkedTextPresentationValidation", code: 64,
                          userInfo: [NSLocalizedDescriptionKey: "Pass the JSON report path."])
        }
        // Explicit, independently specified UTF-16 ranges. A woman-technologist
        // ZWJ emoji is five UTF-16 units; e + combining acute is two.
        let cases: [BoundaryCase] = [
            .init(name: "empty", text: "", cursor: 0, selection: 0, active: nil),
            .init(name: "empty-overflow", text: "", cursor: Int.max, selection: 0, active: nil),
            .init(name: "Chinese-start", text: "已經", cursor: 0, selection: 0, active: NSRange(location: 0, length: 1)),
            .init(name: "Chinese-middle", text: "已經", cursor: 1, selection: 1, active: NSRange(location: 1, length: 1)),
            .init(name: "Chinese-end", text: "已經", cursor: 2, selection: 2, active: NSRange(location: 1, length: 1)),
            .init(name: "negative-clamp", text: "已經", cursor: Int.min, selection: 0, active: NSRange(location: 0, length: 1)),
            .init(name: "overflow-clamp", text: "已經", cursor: Int.max, selection: 2, active: NSRange(location: 1, length: 1)),
            .init(name: "supplementary-Han-start", text: "你𠀀好", cursor: 1, selection: 1, active: NSRange(location: 1, length: 2)),
            .init(name: "supplementary-Han-interior", text: "你𠀀好", cursor: 2, selection: 1, active: NSRange(location: 1, length: 2)),
            .init(name: "supplementary-Han-after", text: "你𠀀好", cursor: 3, selection: 3, active: NSRange(location: 3, length: 1)),
            .init(name: "supplementary-Han-end", text: "你𠀀好", cursor: 4, selection: 4, active: NSRange(location: 3, length: 1)),
            .init(name: "combining-start", text: "e\u{301}好", cursor: 0, selection: 0, active: NSRange(location: 0, length: 2)),
            .init(name: "combining-interior", text: "e\u{301}好", cursor: 1, selection: 0, active: NSRange(location: 0, length: 2)),
            .init(name: "combining-after", text: "e\u{301}好", cursor: 2, selection: 2, active: NSRange(location: 2, length: 1)),
            .init(name: "emoji-ZWJ-start", text: "你👩‍💻好", cursor: 1, selection: 1, active: NSRange(location: 1, length: 5)),
            .init(name: "emoji-ZWJ-interior", text: "你👩‍💻好", cursor: 4, selection: 1, active: NSRange(location: 1, length: 5)),
            .init(name: "emoji-ZWJ-after", text: "你👩‍💻好", cursor: 6, selection: 6, active: NSRange(location: 6, length: 1)),
            .init(name: "emoji-ZWJ-end", text: "你👩‍💻好", cursor: 7, selection: 7, active: NSRange(location: 6, length: 1)),
            .init(name: "Latin-middle", text: "EggIME", cursor: 3, selection: 3, active: NSRange(location: 3, length: 1)),
        ]
        let marker = NSAttributedString.Key("EggIMEPresentationValidationMarker")
        var rows: [[String: Any]] = []
        for sample in cases {
            let presentation = MarkedTextPresentation.make(
                text: sample.text, cursorUTF16: sample.cursor,
                normalAttributes: [marker: "normal", .markedClauseSegment: 4],
                activeAttributes: [marker: "active", .markedClauseSegment: 5,
                                   .underlineStyle: NSUnderlineStyle.single.rawValue]
            )
            var checks: [String: Bool] = [
                "textUnchanged": presentation.attributedText.string == sample.text,
                "UTF16LengthUnchanged": presentation.attributedText.length == (sample.text as NSString).length,
                "zeroLengthRelativeSelection": presentation.selection == NSRange(location: sample.selection, length: 0),
                "expectedActiveComposedCharacter": presentation.activeRange == sample.active,
                "activeAttributesOnlyInsideExpectedRange": true,
                "normalAttributesOutsideExpectedRange": true,
                "noForegroundColorAssumed": true,
            ]
            for offset in 0..<presentation.attributedText.length {
                let attributes = presentation.attributedText.attributes(at: offset, effectiveRange: nil)
                let inside = sample.active.map { NSLocationInRange(offset, $0) } ?? false
                let expectedUnderline = inside ? NSUnderlineStyle.thick.rawValue : NSUnderlineStyle.single.rawValue
                let rangeChecks = attributes[.underlineStyle] as? Int == expectedUnderline
                    && attributes[.markedClauseSegment] as? Int == (inside ? 5 : 4)
                    && attributes[marker] as? String == (inside ? "active" : "normal")
                let key = inside ? "activeAttributesOnlyInsideExpectedRange" : "normalAttributesOutsideExpectedRange"
                checks[key] = checks[key]! && rangeChecks
                checks["noForegroundColorAssumed"] = checks["noForegroundColorAssumed"]! && attributes[.foregroundColor] == nil
            }
            rows.append([
                "name": sample.name, "text": sample.text, "requestedCursorUTF16": sample.cursor,
                "selection": ["location": presentation.selection.location, "length": presentation.selection.length],
                "activeRange": presentation.activeRange.map { ["location": $0.location, "length": $0.length] } as Any? ?? NSNull(),
                "checks": checks, "passed": checks.values.allSatisfy { $0 },
            ])
        }
        let defaults = MarkedTextPresentation.make(text: "你好", cursorUTF16: 1, normalAttributes: [:], activeAttributes: [:])
        let defaultChecks = [
            "normalClauseDefault": defaults.attributedText.attribute(.markedClauseSegment, at: 0, effectiveRange: nil) as? Int == 0,
            "activeClauseDefault": defaults.attributedText.attribute(.markedClauseSegment, at: 1, effectiveRange: nil) as? Int == 1,
            "normalUnderlineDefault": defaults.attributedText.attribute(.underlineStyle, at: 0, effectiveRange: nil) as? Int == NSUnderlineStyle.single.rawValue,
            "activeUnderlineDefault": defaults.attributedText.attribute(.underlineStyle, at: 1, effectiveRange: nil) as? Int == NSUnderlineStyle.thick.rawValue,
        ]
        let callerColors = MarkedTextPresentation.make(
            text: "你好", cursorUTF16: 1,
            normalAttributes: [.foregroundColor: NSColor.magenta],
            activeAttributes: [.foregroundColor: NSColor.cyan]
        )
        let callerColorsPreserved = (callerColors.attributedText.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor)?.isEqual(NSColor.magenta) == true
            && (callerColors.attributedText.attribute(.foregroundColor, at: 1, effectiveRange: nil) as? NSColor)?.isEqual(NSColor.cyan) == true
        let passed = rows.allSatisfy { $0["passed"] as? Bool == true }
            && defaultChecks.values.allSatisfy { $0 } && callerColorsPreserved
        let result: [String: Any] = [
            "allPassed": passed, "boundaryCaseCount": rows.count,
            "cases": rows, "defaultAttributeChecks": defaultChecks,
            "callerColorsPreserved": callerColorsPreserved,
            "GUIOpened": false, "eventsPosted": 0, "nativeHostVisibilityVerified": false,
            "scope": "Pure production presentation helper; no InputController integration or native host test.",
        ]
        let data = try JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys])
        try data.write(to: URL(fileURLWithPath: CommandLine.arguments[1]), options: .atomic)
        print("Marked text presentation: \(passed ? "PASS" : "FAIL"), \(rows.count) boundary cases; native host visibility unverified.")
        if !passed { throw NSError(domain: "MarkedTextPresentationValidation", code: 1) }
    }
}
