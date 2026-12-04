import AppKit
import Carbon
import InputMethodKit
import EggIMECore

enum HeKeyEventAdapter {
    static func stroke(from event: NSEvent, settings: IMESettings) -> KeyStroke? {
        let flags = event.modifierFlags
        let action: KeyAction
        switch event.keyCode {
        case 36, 76: action = .enter
        case 48: action = .tab
        case 51: action = .backspace
        case 117: action = .deleteForward
        case 53: action = .escape
        case 123: action = .left
        case 124: action = .right
        case 125: action = .down
        case 126: action = .up
        case 115: action = .home
        case 119: action = .end
        case 116: action = .pageUp
        case 121: action = .pageDown
        default:
            var text = event.characters ?? ""
            let unmodified = event.charactersIgnoringModifiers ?? text
            if flags.contains(.control), !flags.contains(.command) { text = unmodified }
            if flags.contains(.option), settings.optionLiteralOutput,
               unmodified.count == 1, unmodified.allSatisfy({ $0.isASCII && !$0.isLetter }) {
                text = unmodified
            }
            guard !text.isEmpty else { return nil }
            action = .text(text)
        }
        return KeyStroke(action, keyCode: event.keyCode, shift: flags.contains(.shift), control: flags.contains(.control), option: flags.contains(.option), command: flags.contains(.command), capsLock: flags.contains(.capsLock), isRepeat: event.isARepeat, timestamp: event.timestamp)
    }
}

enum HeHostTextContext {
    static let insertionRange = NSRange(location: NSNotFound, length: NSNotFound)

    static func valid(_ range: NSRange) -> Bool {
        range.location != NSNotFound && range.length != NSNotFound && range.location >= 0 && range.length >= 0 && range.location <= Int.max - range.length
    }

    /// NSRange is UTF-16; ask for a bounded range and respect the actual returned range.
    static func beforeInsertion(in client: any IMKTextInput) -> String {
        let marked = client.markedRange()
        let selected = client.selectedRange()
        let boundary: Int
        if valid(marked), marked.length > 0 {
            if valid(selected), !(marked.location <= selected.location && NSMaxRange(selected) <= NSMaxRange(marked)) { return "" }
            boundary = marked.location
        } else {
            guard valid(selected) else { return "" }
            boundary = selected.location
        }
        guard boundary > 0 else { return "" }
        let count = min(1024, boundary)
        let requested = NSRange(location: boundary - count, length: count)
        var actual = NSRange(location: NSNotFound, length: 0)
        if let text = client.string(from: requested, actualRange: &actual) {
            let ns = text as NSString
            if !valid(actual), ns.length == requested.length { actual = requested }
            if valid(actual), actual.location <= boundary, NSMaxRange(actual) >= boundary, boundary - actual.location <= ns.length {
                var end = min(ns.length, boundary - actual.location)
                if end > 0, end < ns.length,
                   (0xD800...0xDBFF).contains(ns.character(at: end - 1)),
                   (0xDC00...0xDFFF).contains(ns.character(at: end)) { end -= 1 }
                return String(ns.substring(to: end).suffix(512))
            }
        }
        // Some hosts only implement this older accessor. Reject ambiguous expanded ranges.
        if let text = client.attributedSubstring(from: requested), text.length == requested.length {
            return String(text.string.suffix(512))
        }
        return ""
    }

    static func anchor(in client: any IMKTextInput, cursorUTF16: Int) -> NSRect {
        for index in [max(0, cursorUTF16), max(0, cursorUTF16 - 1), 0] {
            var frame = NSRect.zero
            _ = client.attributes(forCharacterIndex: index, lineHeightRectangle: &frame)
            if frame.origin.x.isFinite, frame.origin.y.isFinite, frame.width.isFinite, frame.height.isFinite,
               (abs(frame.width) > 0 || abs(frame.height) > 0) {
                return frame.standardized
            }
        }
        let mouse = NSEvent.mouseLocation
        return NSRect(x: mouse.x, y: mouse.y, width: 1, height: 18)
    }
}

@MainActor
@objc(HeInputController)
final class HeInputController: IMKInputController {
    private let composer = IMEComposer(settings: SettingsStore.shared.value)
    private let candidatesPanel = CandidatePanelController()
    private let compositionPanel = CompositionPanelController()
    private let lockPanel = HeUnlockPanelController()
    private lazy var inputMenu = HeInputMenuController(controller: self)
    private var currentClient: (any IMKTextInput)?
    private var rerankWork: DispatchWorkItem?
    private var modeHintWork: DispatchWorkItem?
    private var markedByUs = false
    private var inserting = false
    private var active = false
    private struct ShiftPress { var began: TimeInterval; var interrupted: Bool }
    private var shiftPresses: [UInt16: ShiftPress] = [:]
    private var lastShiftTap: (code: UInt16, time: TimeInterval)?

    var hostIdentifier: String { currentClient?.bundleIdentifier() ?? "" }
    var hostName: String {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: hostIdentifier) else { return "目前應用程式" }
        return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
    }
    var isLocked: Bool { composer.snapshot.isLocked }
    var isPlainMode:Bool {composer.plainMode}

    override init!(server: IMKServer!, delegate: Any!, client inputClient: Any!) {
        super.init(server: server, delegate: delegate, client: inputClient)
        currentClient = inputClient as? any IMKTextInput
        composer.onCommit = { [weak self] text in self?.insertCommittedText(text) }
        composer.onChange = { [weak self] snapshot in self?.present(snapshot) }
        composer.onRerankRequest = { [weak self] candidates, context, generation in
            self?.scheduleRerank(candidates: candidates, context: context, generation: generation)
        }
        candidatesPanel.onSelect = { [weak self] id in self?.composer.chooseCandidate(id: id) }
        lockPanel.onUnlock = { [weak self] in self?.composer.unlock() }
        NotificationCenter.default.addObserver(self, selector: #selector(settingsDidChange(_:)), name: .eggIMESettingsChanged, object: SettingsStore.shared)
        NotificationCenter.default.addObserver(self, selector: #selector(vocabularyDidChange(_:)), name: .eggIMEVocabularyChanged, object: nil)
    }

    override func activateServer(_ sender: Any!) {
        if composer.hasComposition { composer.commitForHost() }
        currentClient = sender as? any IMKTextInput
        currentClient?.overrideKeyboard(withKeyboardNamed: "com.apple.keylayout.US")
        active = true
        HeApplicationController.shared.activeInputController = self
        synchronizeSettings()
        if composer.settings.llmRerankerEnabled { HeApplicationController.shared.reranker.prepare() }
    }

    override func deactivateServer(_ sender: Any!) {
        guard !inserting else { return }
        if let client = sender as? any IMKTextInput { currentClient = client }
        flushForUserInterface()
        active = false
        shiftPresses.removeAll()
        lastShiftTap = nil
        if HeApplicationController.shared.activeInputController === self {
            HeApplicationController.shared.activeInputController = nil
            HeApplicationController.shared.reranker.cancel()
        }
        currentClient = nil
    }

    override func setValue(_ value: Any!, forTag tag: Int, client sender: Any!) {
        guard let mode = value as? String, mode.hasPrefix("local.eggime.inputmethod.EggIME.") else { return }
        let incomingClient = sender as? any IMKTextInput
        let nextPlainMode = mode.hasSuffix(".PlainBopomofo")
        let transition = InputModeTransition(
            currentPlainMode: composer.plainMode, requestedPlainMode: nextPlainMode,
            currentClient: currentClient.map { $0 as AnyObject },
            incomingClient: incomingClient.map { $0 as AnyObject }
        )
        transition.apply(
            commitOldClient: { composer.commitForHost() },
            assignIncomingClient: { currentClient = incomingClient },
            assignMode: { composer.plainMode = nextPlainMode },
            overrideKeyboard: { currentClient?.overrideKeyboard(withKeyboardNamed: "com.apple.keylayout.US") }
        )
    }

    override func recognizedEvents(_ sender: Any!) -> Int {
        return Int(NSEvent.EventTypeMask([.keyDown, .flagsChanged]).rawValue)
    }
    override func menu() -> NSMenu! { inputMenu.makeMenu() }
    override func showPreferences(_ sender: Any?) { flushForUserInterface(); HeApplicationController.shared.showPreferences(sender) }
    // InputMethodKit delivers system input-source menu selectors to this
    // controller, regardless of NSMenuItem.target in the returned NSMenu.
    @objc private func toggleMixed(_ sender: Any?) { inputMenu.toggleMixed(sender) }
    @objc private func toggleEnglish(_ sender: Any?) { inputMenu.toggleEnglish(sender) }
    @objc private func toggleHalfWidth(_ sender: Any?) { inputMenu.toggleHalfWidth(sender) }
    @objc private func toggleBopomofo(_ sender: Any?) { inputMenu.toggleBopomofo(sender) }
    @objc private func toggleBoundarySpace(_ sender: Any?) { inputMenu.toggleBoundarySpace(sender) }
    @objc private func toggleCompletionSpace(_ sender: Any?) { inputMenu.toggleCompletionSpace(sender) }
    @objc private func toggleBouncer(_ sender: Any?) { inputMenu.toggleBouncer(sender) }
    @objc private func toggleFloating(_ sender: Any?) { inputMenu.toggleFloating(sender) }
    @objc private func unlock(_ sender: Any?) { inputMenu.unlock(sender) }
    @objc private func showVocabulary(_ sender: Any?) { flushForUserInterface(); inputMenu.showVocabulary(sender) }
    @objc private func showSnippets(_ sender: Any?) { flushForUserInterface(); inputMenu.showSnippets(sender) }
    @objc private func showAbout(_ sender: Any?) { flushForUserInterface(); inputMenu.showAbout(sender) }
    @objc private func checkForUpdates(_ sender: Any?) { flushForUserInterface(); inputMenu.checkForUpdates(sender) }


    override func commitComposition(_ sender: Any!) {
        guard !inserting else { return }
        if let client = sender as? any IMKTextInput { currentClient = client }
        flushForUserInterface()
    }

    override func inputControllerWillClose() {
        flushForUserInterface()
        NotificationCenter.default.removeObserver(self)
        active = false
        currentClient = nil
    }

    override func handle(_ event: NSEvent!, client sender: Any!) -> Bool {
        guard !inserting else { return false }
        if let client = sender as? any IMKTextInput { currentClient = client }
        guard let event else { flushForUserInterface(); return false }
        if event.type == .flagsChanged { return handleShift(event) }
        guard event.type == .keyDown, let client = currentClient else { return false }
        for code in shiftPresses.keys { shiftPresses[code]?.interrupted = true }
        lastShiftTap = nil
        modeHintWork?.cancel()
        composer.contextBeforeCursor = HeHostTextContext.beforeInsertion(in: client)
        if event.modifierFlags.contains([.command, .control]) {
            switch event.charactersIgnoringModifiers?.lowercased() {
            case "h": toggleMode(\.halfWidthPunctuation); return true
            case "b": toggleMode(\.bopomofoOutput); return true
            default: break
            }
        }
        guard let stroke = HeKeyEventAdapter.stroke(from: event, settings: composer.settings) else {
            if composer.hasComposition { composer.commitForHost() }
            return false
        }
        let handled=composer.handle(stroke)
        return handled
    }

    func flushForUserInterface() {
        rerankWork?.cancel()
        modeHintWork?.cancel()
        if HeApplicationController.shared.activeInputController === self { HeApplicationController.shared.reranker.cancel() }
        if composer.hasComposition { composer.commitForHost() }
        candidatesPanel.hide()
        compositionPanel.hide()
        lockPanel.hide()
    }

    func unlock() { composer.unlock() }
    func reloadVocabulary() { composer.reloadVocabulary() }
    @objc private func settingsDidChange(_ notification: Notification) { synchronizeSettings() }
    @objc private func vocabularyDidChange(_ notification: Notification) { composer.reloadVocabulary() }

    private func toggleMode(_ key: WritableKeyPath<IMESettings, Bool>) {
        if composer.hasComposition { composer.commitForHost() }
        SettingsStore.shared.update { $0[keyPath: key].toggle() }
    }

    private func synchronizeSettings() {
        let next = SettingsStore.shared.value
        let old = composer.settings
        if old.englishOnly != next.englishOnly || old.bopomofoOutput != next.bopomofoOutput || old.smartModeEnabled != next.smartModeEnabled || old.floatingHosts != next.floatingHosts {
            if composer.hasComposition { composer.commitForHost() }
        }
        composer.settings = next
        if active {
            if next.llmRerankerEnabled { HeApplicationController.shared.reranker.prepare() }
            else { rerankWork?.cancel(); HeApplicationController.shared.reranker.stop() }
        }
    }

    private func insertCommittedText(_ text: String) {
        guard let client = currentClient, !inserting else { return }
        let before = HeHostTextContext.beforeInsertion(in: client)
        let policy = SpacingPolicy(betweenChineseAndEnglish: composer.settings.autoSpaceBetweenChineseAndEnglish, afterEnglishCompletion: composer.settings.spaceAfterEnglishCompletion)
        let output = policy.prefixForInsertion(text: text, hostBefore: before)
        let range = client.markedRange()
        inserting = true
        defer { inserting = false }
        let replacement = !floatingActive && HeHostTextContext.valid(range) && range.length > 0 ? range : HeHostTextContext.insertionRange
        if floatingActive, markedByUs { clearMarkedText(in: client) }
        if !output.isEmpty { client.insertText(output, replacementRange: replacement) }
        else if markedByUs { clearMarkedText(in: client) }
        markedByUs = false
    }

    private var floatingActive: Bool { composer.settings.floatingHosts.contains(hostIdentifier) }

    private func clearMarkedText(in client: any IMKTextInput) {
        let range = client.markedRange()
        let replacement = HeHostTextContext.valid(range) && range.length > 0 ? range : HeHostTextContext.insertionRange
        client.setMarkedText("", selectionRange: NSRange(location: 0, length: 0), replacementRange: replacement)
        markedByUs = false
    }

    private func present(_ snapshot: CompositionSnapshot) {
        guard active, let client = currentClient, !inserting else { return }
        if snapshot.isLocked {
            candidatesPanel.hide()
            compositionPanel.hide()
            lockPanel.show()
            return
        }
        lockPanel.hide()
        if floatingActive {
            if markedByUs { clearMarkedText(in: client) }
        } else if !snapshot.text.isEmpty {
            let presentation = MarkedTextPresentation.make(text: snapshot.text, cursorUTF16: snapshot.cursorUTF16, normalAttributes: [:], activeAttributes: [:])
            client.setMarkedText(presentation.attributedText, selectionRange: presentation.selection, replacementRange: HeHostTextContext.insertionRange)
            markedByUs = true
        } else if markedByUs { clearMarkedText(in: client) }
        let anchor = HeHostTextContext.anchor(in: client, cursorUTF16: floatingActive ? 0 : snapshot.cursorUTF16)
        if !snapshot.candidates.isEmpty {
            candidatesPanel.show(items: snapshot.candidates, selected: snapshot.selectedCandidate, anchor: anchor, expanded: snapshot.expanded, horizontal: composer.settings.horizontalCandidates, selectionKeys: composer.settings.candidateKeys, fontSize: composer.settings.candidateFontSize)
        } else { candidatesPanel.hide() }
        let previewText = floatingActive ? snapshot.text : snapshot.bopomofo
        if !previewText.isEmpty || !snapshot.prediction.isEmpty {
            let previewAnchor = snapshot.candidates.isEmpty ? anchor : anchor.offsetBy(dx: 0, dy: 55 + anchor.height)
            compositionPanel.show(text: previewText, prediction: snapshot.prediction, anchor: previewAnchor)
        } else { compositionPanel.hide() }
    }

    private func scheduleRerank(candidates: [String], context: String, generation: Int) {
        rerankWork?.cancel()
        guard active, composer.settings.llmRerankerEnabled else { return }
        HeApplicationController.shared.reranker.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.active, self.composer.generation == generation,
                  HeApplicationController.shared.activeInputController === self,
                  self.composer.settings.llmRerankerEnabled else { return }
            HeApplicationController.shared.reranker.score(candidates: candidates, context: context, generation: generation) { [weak self] scores in
                guard let self, self.active, self.composer.generation == generation, let scores,
                      HeApplicationController.shared.activeInputController === self else { return }
                self.composer.applyRerank(scores: scores, generation: generation)
            }
        }
        rerankWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(100), execute: work)
    }

    private func handleShift(_ event: NSEvent) -> Bool {
        let code = event.keyCode
        guard code == 56 || code == 60 else {
            for key in shiftPresses.keys { shiftPresses[key]?.interrupted = true }
            lastShiftTap = nil
            return false
        }
        let setting = composer.settings.shiftShortcut
        guard setting < 6 else { shiftPresses.removeAll(); lastShiftTap = nil; return false }
        if let press = shiftPresses.removeValue(forKey: code) {
            let allowed = setting >= 4 || (setting <= 1 ? code == 60 : code == 56)
            guard allowed, !press.interrupted, event.timestamp - press.began <= 0.45,
                  !event.modifierFlags.contains(.command), !event.modifierFlags.contains(.control), !event.modifierFlags.contains(.option) else { lastShiftTap = nil; return false }
            let single = setting == 1 || setting == 3 || setting == 5
            if single || (lastShiftTap.map { event.timestamp - $0.time <= 0.35 && (setting >= 4 || $0.code == code) } ?? false) {
                lastShiftTap = nil
                toggleMode(\.englishOnly)
                if let client = currentClient {
                    compositionPanel.show(text: composer.settings.englishOnly ? "英文模式" : "中文與英文混打", prediction: "", anchor: HeHostTextContext.anchor(in: client, cursorUTF16: 0))
                    let work = DispatchWorkItem { [weak self] in
                        guard let self else { return }
                        self.present(self.composer.snapshot)
                    }
                    modeHintWork = work
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.1, execute: work)
                }
                return true
            }
            lastShiftTap = (code, event.timestamp)
        } else if event.modifierFlags.contains(.shift) {
            let simultaneous = !shiftPresses.isEmpty
            for key in shiftPresses.keys { shiftPresses[key]?.interrupted = true }
            shiftPresses[code] = ShiftPress(began: event.timestamp, interrupted: simultaneous)
        }
        return false
    }
}

@MainActor
private final class HeUnlockSlider: NSSlider {
    override var acceptsFirstResponder: Bool { false }
    override var needsPanelToBecomeKey: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

@MainActor
final class HeUnlockPanelController: NSObject {
    var onUnlock: (() -> Void)?
    private let panel = NonActivatingIMEPanel()
    private let slider = HeUnlockSlider(value: 0, minValue: 0, maxValue: 1, target: nil, action: nil)

    override init() {
        super.init()
        let content = IMEPanelGeometry.backdrop()
        let title = NSTextField(labelWithString: "鍵盤守門員已鎖定文字輸入")
        title.font = .systemFont(ofSize: 16, weight: .semibold)
        title.frame = NSRect(x: 22, y: 100, width: 320, height: 24)
        content.addSubview(title)
        let note = NSTextField(wrappingLabelWithString: "偵測到異常連續按鍵。\n將滑桿拖到最右側，恢復文字輸入。")
        note.font = .systemFont(ofSize: 13)
        note.textColor = .secondaryLabelColor
        note.frame = NSRect(x: 22, y: 53, width: 320, height: 42)
        content.addSubview(note)
        slider.frame = NSRect(x: 22, y: 19, width: 320, height: 26)
        slider.target = self
        slider.action = #selector(slideToUnlock)
        slider.isContinuous = true
        slider.setAccessibilityLabel("滑動以解鎖文字輸入")
        content.addSubview(slider)
        panel.contentView = content
        panel.setContentSize(NSSize(width: 364, height: 145))
    }
    func show() { if !panel.isVisible { slider.doubleValue = 0; panel.center(); panel.orderFrontRegardless() } }
    func hide() { panel.orderOut(nil) }
    @objc private func slideToUnlock() { if slider.doubleValue >= 0.98 { hide(); onUnlock?() } }
}
