import AppKit

final class CompositionPanelController {
    private let panel = NonActivatingIMEPanel()

    func show(text: String, prediction: String, anchor: NSRect) {
        guard !text.isEmpty || !prediction.isEmpty, let screen = IMEPanelGeometry.screen(for: anchor) else { hide(); return }
        let backdrop = IMEPanelGeometry.backdrop()
        let titleFont = NSFont.systemFont(ofSize: 17)
        let secondaryFont = NSFont.systemFont(ofSize: 13)
        let inlinePrediction = !prediction.isEmpty && (text.isEmpty || prediction.hasPrefix(text))
        let mainText = inlinePrediction ? prediction : text
        let main = NSTextField(labelWithString: mainText)
        main.font = titleFont
        main.lineBreakMode = .byTruncatingHead
        main.toolTip = mainText
        if inlinePrediction, !text.isEmpty {
            let attributed = NSMutableAttributedString(string: prediction, attributes: [.font: titleFont, .foregroundColor: NSColor.secondaryLabelColor])
            let typedLength = (String(prediction.prefix(text.count)) as NSString).length
            attributed.addAttribute(.foregroundColor, value: NSColor.labelColor, range: NSRange(location: 0, length: min(typedLength, attributed.length)))
            main.attributedStringValue = attributed
        }
        let secondLine = !prediction.isEmpty && !inlinePrediction
        let maximumWidth = min(620, max(140, screen.visibleFrame.width - 24))
        let mainWidth = (mainText as NSString).size(withAttributes: [.font: titleFont]).width
        let predictionWidth = (prediction as NSString).size(withAttributes: [.font: secondaryFont]).width
        let width = min(maximumWidth, max(105, max(mainWidth, secondLine ? predictionWidth : 0) + (prediction.isEmpty ? 24 : 60)))
        let height: CGFloat = secondLine ? 65 : 42
        main.frame = NSRect(x: 12, y: secondLine ? 34 : 11, width: width - (prediction.isEmpty ? 24 : 57), height: 23)
        backdrop.addSubview(main)
        if secondLine {
            let suggestion = NSTextField(labelWithString: prediction)
            suggestion.font = secondaryFont
            suggestion.textColor = .secondaryLabelColor
            suggestion.lineBreakMode = .byTruncatingTail
            suggestion.frame = NSRect(x: 12, y: 12, width: width - 57, height: 18)
            suggestion.toolTip = prediction
            backdrop.addSubview(suggestion)
        }
        if !prediction.isEmpty {
            let tab = NSTextField(labelWithString: "⇥")
            tab.font = .systemFont(ofSize: 14, weight: .medium)
            tab.textColor = .secondaryLabelColor
            tab.alignment = .center
            tab.wantsLayer = true
            tab.layer?.cornerRadius = 4
            tab.layer?.backgroundColor = NSColor.quaternaryLabelColor.withAlphaComponent(0.5).cgColor
            tab.frame = NSRect(x: width - 37, y: secondLine ? 10 : 10, width: 25, height: 23)
            tab.toolTip = "按 Tab 接受建議"
            backdrop.addSubview(tab)
        }
        panel.contentView = backdrop
        panel.setFrame(IMEPanelGeometry.frame(size: NSSize(width: width, height: height), anchor: anchor, screen: screen), display: true)
        panel.orderFrontRegardless()
    }

    func hide() { panel.orderOut(nil) }
}
