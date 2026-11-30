import AppKit
import EggIMECore

@MainActor
final class HeDemoWindowController: NSWindowController {
    private weak var editor: HeDemoTextView?
    static func checkEditor(composer: IMEComposer) -> [String: Bool] {
        let editor = HeDemoTextView(composer: composer)
        let storage = editor.textStorage != nil
        let container = editor.textContainer != nil
        let manager = editor.layoutManager != nil
        editor.insertText("probe", replacementRange: NSRange(location: 0, length: 0))
        return ["textStorage": storage, "textContainer": container, "layoutManager": manager,
                "insertionPreserved": editor.string == "probe"]
    }
    init() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 480), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.title = "蛋注音獨立試打"
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 560, height: 350)
        super.init(window: window)
        guard let content = window.contentView else { return }
        let note = NSTextField(wrappingLabelWithString: "在這裡試打注音與英文，按 Tab 接受建議。兩項自動空格預設關閉。\n這是獨立試打視窗；系統輸入法仍需在安裝後切換驗證。")
        note.font = .systemFont(ofSize: 12)
        note.textColor = .secondaryLabelColor
        note.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(note)
        let scroll = NSScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .bezelBorder
        let editor = HeDemoTextView()
        self.editor = editor
        editor.font = .systemFont(ofSize: 22)
        editor.textContainerInset = NSSize(width: 18, height: 18)
        editor.isVerticallyResizable = true
        editor.isHorizontallyResizable = false
        editor.autoresizingMask = [.width]
        editor.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        editor.textContainer?.widthTracksTextView = true
        scroll.documentView = editor
        content.addSubview(scroll)
        NSLayoutConstraint.activate([
            note.topAnchor.constraint(equalTo: content.topAnchor, constant: 18), note.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20), note.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            scroll.topAnchor.constraint(equalTo: note.bottomAnchor, constant: 14), scroll.leadingAnchor.constraint(equalTo: note.leadingAnchor), scroll.trailingAnchor.constraint(equalTo: note.trailingAnchor), scroll.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -18),
        ])
        window.initialFirstResponder = editor
        window.center()
    }
    required init?(coder: NSCoder) { fatalError("Use init()") }
    func show() {
        showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        window?.contentView?.layoutSubtreeIfNeeded()
        window?.makeFirstResponder(editor)
    }
}

@MainActor
private final class HeDemoTextView: NSTextView {
    private let composer: IMEComposer
    private let backingTextStorage: NSTextStorage
    private let candidatesPanel = CandidatePanelController()
    private let previewPanel = CompositionPanelController()
    private let lockPanel = HeUnlockPanelController()
    private var rerankWork: DispatchWorkItem?
    private var inserting = false

    init(composer suppliedComposer: IMEComposer? = nil) {
        composer = suppliedComposer ?? IMEComposer(settings: SettingsStore.shared.value)
        let storage = NSTextStorage()
        let layout = NSLayoutManager()
        let container = NSTextContainer(size: NSSize(width: 720, height: CGFloat.greatestFiniteMagnitude))
        storage.addLayoutManager(layout)
        layout.addTextContainer(container)
        backingTextStorage = storage
        super.init(frame: NSRect(x: 0, y: 0, width: 720, height: 320), textContainer: container)
        minSize = NSSize(width: 0, height: 300)
        textContainer?.containerSize = NSSize(width: 720, height: CGFloat.greatestFiniteMagnitude)
        isRichText = false
        isAutomaticQuoteSubstitutionEnabled = false
        isAutomaticDashSubstitutionEnabled = false
        isAutomaticSpellingCorrectionEnabled = false
        composer.onCommit = { [weak self] text in self?.commitText(text) }
        composer.onChange = { [weak self] snapshot in self?.present(snapshot) }
        composer.onRerankRequest = { [weak self] candidates, context, generation in self?.scheduleRerank(candidates, context: context, generation: generation) }
        candidatesPanel.onSelect = { [weak self] id in self?.composer.chooseCandidate(id: id) }
        lockPanel.onUnlock = { [weak self] in self?.composer.unlock() }
        if suppliedComposer == nil {
            NotificationCenter.default.addObserver(self, selector: #selector(settingsDidChange(_:)), name: .eggIMESettingsChanged, object: SettingsStore.shared)
        }
        NotificationCenter.default.addObserver(self, selector: #selector(vocabularyDidChange(_:)), name: .eggIMEVocabularyChanged, object: nil)
        if composer.settings.llmRerankerEnabled { HeApplicationController.shared.reranker.prepare() }
    }
    required init?(coder: NSCoder) { fatalError("Use init()") }
    @objc private func settingsDidChange(_ notification: Notification) {
        let next = SettingsStore.shared.value
        if composer.settings.englishOnly != next.englishOnly || composer.settings.bopomofoOutput != next.bopomofoOutput || composer.settings.smartModeEnabled != next.smartModeEnabled { composer.commitForHost() }
        composer.settings = next
        if next.llmRerankerEnabled { HeApplicationController.shared.reranker.prepare() }
        else { rerankWork?.cancel(); HeApplicationController.shared.reranker.stop() }
    }
    @objc private func vocabularyDidChange(_ notification: Notification) { composer.reloadVocabulary() }
    override func keyDown(with event: NSEvent) {
        guard !inserting else { super.keyDown(with: event); return }
        let range = hasMarkedText() ? markedRange() : selectedRange()
        let boundary = min(max(0, range.location == NSNotFound ? 0 : range.location), (string as NSString).length)
        composer.contextBeforeCursor = String((string as NSString).substring(to: boundary).suffix(512))
        if let stroke = HeKeyEventAdapter.stroke(from: event, settings: composer.settings), composer.handle(stroke) { return }
        super.keyDown(with: event)
    }
    private func commitText(_ text: String) {
        let range = hasMarkedText() ? markedRange() : selectedRange()
        let boundary = min(max(0, range.location == NSNotFound ? 0 : range.location), (string as NSString).length)
        let before = (string as NSString).substring(to: boundary)
        let policy = SpacingPolicy(betweenChineseAndEnglish: composer.settings.autoSpaceBetweenChineseAndEnglish, afterEnglishCompletion: composer.settings.spaceAfterEnglishCompletion)
        inserting = true
        insertText(policy.prefixForInsertion(text: text, hostBefore: before), replacementRange: range)
        inserting = false
    }
    private func present(_ snapshot: CompositionSnapshot) {
        guard !inserting else { return }
        if snapshot.isLocked { candidatesPanel.hide(); previewPanel.hide(); lockPanel.show(); return }
        lockPanel.hide()
        if snapshot.text.isEmpty {
            if hasMarkedText() { setMarkedText("", selectedRange: NSRange(location: 0, length: 0), replacementRange: markedRange()); unmarkText() }
        } else { setMarkedText(snapshot.text, selectedRange: NSRange(location: min(snapshot.cursorUTF16, (snapshot.text as NSString).length), length: 0), replacementRange: HeHostTextContext.insertionRange) }
        let anchor = firstRect(forCharacterRange: selectedRange(), actualRange: nil)
        if snapshot.candidates.isEmpty { candidatesPanel.hide() }
        else { candidatesPanel.show(items: snapshot.candidates, selected: snapshot.selectedCandidate, anchor: anchor, expanded: snapshot.expanded, horizontal: composer.settings.horizontalCandidates, selectionKeys: composer.settings.candidateKeys, fontSize: composer.settings.candidateFontSize) }
        if snapshot.prediction.isEmpty && snapshot.bopomofo.isEmpty { previewPanel.hide() }
        else { previewPanel.show(text: snapshot.bopomofo, prediction: snapshot.prediction, anchor: snapshot.candidates.isEmpty ? anchor : anchor.offsetBy(dx: 0, dy: 65)) }
    }
    private func scheduleRerank(_ candidates: [String], context: String, generation: Int) {
        rerankWork?.cancel()
        guard composer.settings.llmRerankerEnabled else { return }
        let service = HeApplicationController.shared.reranker
        service.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.window?.isKeyWindow == true, self.composer.generation == generation else { return }
            service.score(candidates: candidates, context: context, generation: generation) { [weak self] scores in
                guard let self, let scores, self.window?.isKeyWindow == true, self.composer.generation == generation else { return }
                self.composer.applyRerank(scores: scores, generation: generation)
            }
        }
        rerankWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(100), execute: work)
    }
    override func resignFirstResponder() -> Bool { composer.commitForHost(); candidatesPanel.hide(); previewPanel.hide(); lockPanel.hide(); rerankWork?.cancel(); return super.resignFirstResponder() }
    deinit { NotificationCenter.default.removeObserver(self); rerankWork?.cancel() }
}
