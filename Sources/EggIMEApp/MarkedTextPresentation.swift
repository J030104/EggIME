import AppKit

/// Presentation only: the emphasized composed character is a position cue,
/// not a claim about the span of a candidate's eventual replacement.
struct MarkedTextPresentation {
    let attributedText: NSAttributedString
    /// A zero-length selection relative to attributedText, never the document.
    let selection: NSRange
    let activeRange: NSRange?

    static func make(
        text: String,
        cursorUTF16: Int,
        normalAttributes: [NSAttributedString.Key: Any],
        activeAttributes: [NSAttributedString.Key: Any]
    ) -> MarkedTextPresentation {
        let string = text as NSString
        let length = string.length
        let boundedCursor = min(max(0, cursorUTF16), length)
        let activeRange = length == 0 ? nil : string.rangeOfComposedCharacterSequence(
            at: boundedCursor == length ? length - 1 : boundedCursor
        )
        // Valid boundaries are preserved. An invalid offset inside a surrogate
        // pair/combining cluster snaps to its beginning, rather than splitting it.
        let selectionLocation = boundedCursor == length ? length : activeRange?.location ?? 0

        var normal = normalAttributes
        normal[.underlineStyle] = NSUnderlineStyle.single.rawValue
        if normal[.markedClauseSegment] == nil { normal[.markedClauseSegment] = 0 }
        let marked = NSMutableAttributedString(string: text, attributes: normal)
        if let activeRange {
            var active = activeAttributes
            active[.underlineStyle] = NSUnderlineStyle.thick.rawValue
            if active[.markedClauseSegment] == nil { active[.markedClauseSegment] = 1 }
            marked.addAttributes(active, range: activeRange)
        }
        return MarkedTextPresentation(
            attributedText: NSAttributedString(attributedString: marked),
            selection: NSRange(location: selectionLocation, length: 0),
            activeRange: activeRange
        )
    }
}
