import AppKit
import EggIMECore

/// These panels display input state without taking the insertion point from the host app.
final class NonActivatingIMEPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isFloatingPanel = true
        becomesKeyOnlyIfNeeded = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        level = .popUpMenu
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        animationBehavior = .none
    }
}

enum IMEPanelGeometry {
    static func screen(for anchor: NSRect) -> NSScreen? {
        let center = NSPoint(x: anchor.midX, y: anchor.midY)
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(center) }) { return screen }
        return NSScreen.screens.max(by: {
            intersectionArea($0.frame, anchor) < intersectionArea($1.frame, anchor)
        }) ?? NSScreen.main
    }

    private static func intersectionArea(_ a: NSRect, _ b: NSRect) -> CGFloat {
        let intersection = a.intersection(b)
        return intersection.isNull ? 0 : intersection.width * intersection.height
    }

    static func frame(size: NSSize, anchor: NSRect, screen: NSScreen) -> NSRect {
        let visible = screen.visibleFrame.insetBy(dx: 8, dy: 8)
        let width = min(size.width, visible.width)
        let height = min(size.height, visible.height)
        let x = max(visible.minX, min(anchor.minX, visible.maxX - width))
        let below = anchor.minY - height - 5
        let proposedY = below >= visible.minY ? below : anchor.maxY + 5
        let y = max(visible.minY, min(proposedY, visible.maxY - height))
        return NSRect(x: x, y: y, width: width, height: height).integral
    }

    static func backdrop() -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .popover
        view.blendingMode = .withinWindow
        view.state = .active
        view.wantsLayer = true
        view.layer?.cornerRadius = 10
        view.layer?.masksToBounds = true
        view.layer?.borderWidth = 0.5
        view.layer?.borderColor = NSColor.separatorColor.cgColor
        return view
    }
}

private final class FlippedCandidateView: NSView {
    override var isFlipped: Bool { true }
}

private final class CandidateChoiceButton: NSButton {
    var candidateText = ""
    var detail = ""
    var keyLabel = ""
    var candidateFont = NSFont.systemFont(ofSize: 18)
    var isCurrentCandidate = false

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { false }
    override var needsPanelToBecomeKey: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        let selected = isCurrentCandidate || isHighlighted
        if selected {
            NSColor.selectedContentBackgroundColor.setFill()
            NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 5, yRadius: 5).fill()
        }
        let primary: NSColor = selected ? .alternateSelectedControlTextColor : .labelColor
        let secondary: NSColor = selected ? .alternateSelectedControlTextColor : .secondaryLabelColor
        let keyWidth: CGFloat = 22
        let keyStyle = NSMutableParagraphStyle()
        keyStyle.alignment = .center
        let lineStyle = NSMutableParagraphStyle()
        lineStyle.lineBreakMode = .byTruncatingTail
        let mainY = detail.isEmpty ? (bounds.height - candidateFont.ascender + candidateFont.descender) / 2 : 7
        (keyLabel as NSString).draw(in: NSRect(x: 5, y: mainY + 3, width: keyWidth, height: 22), withAttributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium),
            .foregroundColor: secondary,
            .paragraphStyle: keyStyle,
        ])
        (candidateText as NSString).draw(in: NSRect(x: keyWidth + 10, y: mainY, width: bounds.width - keyWidth - 18, height: candidateFont.pointSize + 7), withAttributes: [
            .font: candidateFont,
            .foregroundColor: primary,
            .paragraphStyle: lineStyle,
        ])
        if !detail.isEmpty {
            (detail as NSString).draw(in: NSRect(x: keyWidth + 10, y: candidateFont.pointSize + 10, width: bounds.width - keyWidth - 18, height: 17), withAttributes: [
                .font: NSFont.systemFont(ofSize: 11),
                .foregroundColor: secondary,
                .paragraphStyle: lineStyle,
            ])
        }
    }
}

final class CandidatePanelController: NSObject {
    var onSelect: ((Int) -> Void)?
    private let panel = NonActivatingIMEPanel()

    func show(items: [CandidateItem], selected: Int, anchor: NSRect, expanded: Bool, horizontal: Bool, selectionKeys: String, fontSize: CGFloat) {
        guard !items.isEmpty, let screen = IMEPanelGeometry.screen(for: anchor) else { hide(); return }
        let keys = Array(selectionKeys.isEmpty ? "123456789" : selectionKeys)
        let keyCount = max(1, keys.count)
        let bands = expanded ? min(6, max(3, SettingsStore.shared.value.expandedColumns)) : 1
        let capacity = keyCount * bands
        let selection = min(max(0, selected), items.count - 1)
        let page = selection / capacity
        let start = page * capacity
        let pageItems = Array(items[start..<min(items.count, start + capacity)])
        let localSelection = selection - start
        let columnCount = horizontal ? min(keyCount, pageItems.count) : min(bands, (pageItems.count + keyCount - 1) / keyCount)
        let rowCount = horizontal ? (pageItems.count + keyCount - 1) / keyCount : min(keyCount, pageItems.count)
        let font = NSFont.systemFont(ofSize: min(42, max(16, fontSize)))
        let hasDetails = pageItems.contains { !$0.annotation.isEmpty }
        let rowHeight = ceil(font.pointSize + (hasDetails ? 26 : 8))
        let gap: CGFloat = 1
        let padding: CGFloat = 4
        let maximumWidth = max(160, screen.visibleFrame.width - 24)
        let naturalWidth = pageItems.map { item -> CGFloat in
            let titleWidth = (item.text as NSString).size(withAttributes: [.font: font]).width
            let detail = item.annotation
            let detailWidth = (detail as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 11)]).width
            return max(titleWidth, detailWidth) + 48
        }.max() ?? 100
        let cellWidth = min(max(90, naturalWidth), max(52, (maximumWidth - padding * 2 - CGFloat(columnCount - 1) * gap) / CGFloat(columnCount)))
        let contentWidth = cellWidth * CGFloat(columnCount) + CGFloat(columnCount - 1) * gap
        let contentHeight = rowHeight * CGFloat(rowCount) + CGFloat(rowCount - 1) * gap
        let footerHeight: CGFloat = 20
        let maximumHeight = max(80, screen.visibleFrame.height - 24)
        let height = min(contentHeight + padding * 2 + footerHeight, maximumHeight)
        let width = contentWidth + padding * 2

        let backdrop = IMEPanelGeometry.backdrop()
        let scroll = NSScrollView(frame: NSRect(x: padding, y: footerHeight + padding, width: contentWidth, height: height - footerHeight - padding * 2))
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.hasVerticalScroller = contentHeight > scroll.frame.height
        scroll.autohidesScrollers = true
        scroll.hasHorizontalScroller = false
        let document = FlippedCandidateView(frame: NSRect(x: 0, y: 0, width: contentWidth, height: contentHeight))
        var selectedFrame = NSRect.zero
        for (localIndex, item) in pageItems.enumerated() {
            let column = horizontal ? localIndex % keyCount : localIndex / keyCount
            let row = horizontal ? localIndex / keyCount : localIndex % keyCount
            let button = CandidateChoiceButton(frame: NSRect(x: CGFloat(column) * (cellWidth + gap), y: CGFloat(row) * (rowHeight + gap), width: cellWidth, height: rowHeight))
            button.title = item.text
            button.candidateText = item.text
            button.detail = item.annotation
            button.candidateFont = font
            button.isCurrentCandidate = localIndex == localSelection
            let focusedBand = localSelection / keyCount
            if !expanded || (horizontal ? row : column) == focusedBand {
                button.keyLabel = String(keys[localIndex % keyCount])
            }
            button.isBordered = false
            button.focusRingType = .none
            button.setButtonType(.momentaryChange)
            button.tag = item.id
            button.target = self
            button.action = #selector(selectCandidate(_:))
            button.toolTip = [item.text, item.reading, item.annotation].filter { !$0.isEmpty }.joined(separator: "\n")
            button.setAccessibilityLabel([item.text, item.reading, item.annotation].filter { !$0.isEmpty }.joined(separator: "，"))
            document.addSubview(button)
            if button.isCurrentCandidate { selectedFrame = button.frame }
        }
        scroll.documentView = document
        backdrop.addSubview(scroll)
        let footer = NSTextField(labelWithString: "\(page + 1) / \((items.count + capacity - 1) / capacity)")
        footer.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        footer.textColor = .secondaryLabelColor
        footer.alignment = .right
        footer.frame = NSRect(x: max(padding, width - 100), y: 7, width: min(90, width - padding * 2), height: 15)
        backdrop.addSubview(footer)
        if width >= 185 {
            let hint = NSTextField(labelWithString: expanded ? "⇥ 收合" : "⇥ 展開")
            hint.font = .systemFont(ofSize: 10)
            hint.textColor = .tertiaryLabelColor
            hint.frame = NSRect(x: padding + 4, y: 7, width: 75, height: 15)
            backdrop.addSubview(hint)
        }
        panel.contentView = backdrop
        panel.setFrame(IMEPanelGeometry.frame(size: NSSize(width: width, height: height), anchor: anchor, screen: screen), display: true)
        document.scrollToVisible(selectedFrame)
        panel.orderFrontRegardless()
    }

    @objc private func selectCandidate(_ sender: NSButton) { onSelect?(sender.tag) }
    func hide() { panel.orderOut(nil) }
}
