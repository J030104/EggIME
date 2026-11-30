import AppKit
import EggIMECore
import UniformTypeIdentifiers
import ObjectiveC

private final class PreferenceNotificationFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    func mark() { lock.lock(); value = true; lock.unlock() }
    var fired: Bool { lock.lock(); defer { lock.unlock() }; return value }
}

private final class PreferenceAction: NSObject {
    let handler: (Any?) -> Void
    init(_ handler: @escaping (Any?) -> Void) { self.handler = handler }
    @objc func invoke(_ sender: Any?) { handler(sender) }
}

private final class PreferencesDocumentView: NSView {
    override var isFlipped: Bool { true }
}

final class PreferencesWindowController: NSWindowController, NSTextFieldDelegate {
    static func checkActions(store: SettingsStore) -> [String: Bool] {
        let controller = PreferencesWindowController(store: store)
        defer { controller.close() }
        func allButtons(in view: NSView) -> [NSButton] {
            (view as? NSButton).map { [$0] } ?? [] + view.subviews.flatMap { allButtons(in: $0) }
        }
        guard let content = controller.window?.contentView,
              let button = allButtons(in: content).first(where: { $0.title == "自動在中英文與數字之間加空格" }),
              let target = button.target as? NSObject, let action = button.action,
              let method = class_getInstanceMethod(type(of: target), action) else {
            return ["controlFound": false]
        }
        var encoding = [CChar](repeating: 0, count: 32)
        method_getArgumentType(method, 2, &encoding, encoding.count)
        let acceptsSenderObject = method_getNumberOfArguments(method) == 3 && String(cString: encoding) == "@"
        let notification = PreferenceNotificationFlag()
        let observer = NotificationCenter.default.addObserver(forName: .eggIMESettingsChanged, object: store, queue: nil) { _ in notification.mark() }
        defer { NotificationCenter.default.removeObserver(observer) }
        if acceptsSenderObject { button.performClick(nil) }
        let tabs = content.subviews.compactMap { $0 as? NSTabView }.first
        tabs?.selectTabViewItem(withIdentifier: "advanced")
        let scriptButton = allButtons(in: content).first { $0.title == "改用簡體中文" }
        let traditionalByDefault = scriptButton?.state == .off && !store.value.simplifiedOutput
        scriptButton?.performClick(nil)
        return ["controlFound": true, "acceptsSenderObject": acceptsSenderObject,
                "valueUpdated": store.value.autoSpaceBetweenChineseAndEnglish, "observerNotified": notification.fired,
                "traditionalByDefault": traditionalByDefault, "simplifiedSelectable": store.value.simplifiedOutput]
    }
    var onOpenVocabulary: (() -> Void)? { didSet { vocabularyButton?.isEnabled = onOpenVocabulary != nil } }
    var onOpenSnippets: (() -> Void)? { didSet { snippetsButton?.isEnabled = onOpenSnippets != nil } }

    private let store: SettingsStore
    private var actions: [PreferenceAction] = []
    private var refreshers: [() -> Void] = []
    private var settingsObserver: NSObjectProtocol?
    private var keyField: NSTextField?
    private var vocabularyButton: NSButton?
    private var snippetsButton: NSButton?
    private var floatingApps: FloatingAppListView?
    private let saveStatus = NSTextField(labelWithString: "")

    init(store: SettingsStore = .shared) {
        self.store = store
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 720, height: 655), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.title = "蛋注音偏好設定"
        window.minSize = NSSize(width: 620, height: 490)
        window.isReleasedWhenClosed = false
        super.init(window: window)
        buildInterface(in: window)
        window.center()
        settingsObserver = NotificationCenter.default.addObserver(forName: .eggIMESettingsChanged, object: store, queue: .main) { [weak self] _ in
            self?.refreshControls()
        }
        refreshControls()
    }

    required init?(coder: NSCoder) { fatalError("Use init(store:)") }

    deinit {
        if let settingsObserver { NotificationCenter.default.removeObserver(settingsObserver) }
    }

    func show() {
        refreshControls()
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func buildInterface(in window: NSWindow) {
        guard let content = window.contentView else { return }
        let tabs = NSTabView()
        tabs.translatesAutoresizingMaskIntoConstraints = false
        tabs.tabViewType = .topTabsBezelBorder
        content.addSubview(tabs)
        tabs.addTabViewItem(tab("general", "基本設定") { stack in
            self.section("輸入方式", in: stack)
            self.toggle("中英混打", key: \.smartModeEnabled, in: stack, help: "按注音與聲調輸入中文，按 Tab 接受英文建議。")
            self.toggle("優先保留注音，協助修正按鍵順序", key: \.bopomofoPriority, in: stack)
            self.toggle("數字列一律當作注音", key: \.digitRowAlwaysBopomofo, in: stack, help: "關閉時會辨識日期與數字序列，但 283 仍能組成「打」。開啟後不猜數字；Option＋數字或數字鍵盤仍輸出數字。")
            self.toggle("純英文模式", key: \.englishOnly, in: stack)
            self.toggle("純英文模式直接交給應用程式，不顯示預測", key: \.englishPassThrough, in: stack, help: "適合終端機與程式編輯器；Tab 交由目前的應用程式處理。")

            self.section("空格", in: stack)
            self.toggle("自動在中英文與數字之間加空格", key: \.autoSpaceBetweenChineseAndEnglish, in: stack, help: "預設關閉。例如「我用Mac」保持原樣；開啟後會變成「我用 Mac」。")
            self.toggle("接受英文建議後自動加空格", key: \.spaceAfterEnglishCompletion, in: stack, help: "預設關閉。你仍可隨時按空白鍵輸入自己需要的空格。")

            self.section("整句輸入", in: stack)
            self.toggle("整句打完再送出", key: \.deferredSentenceCommit, in: stack, help: "中英文切換時先保留整句，方便退格及重新選字。")
            self.toggle("句尾標點後繼續保留組字，按 Enter 才送出", key: \.holdFinishedSentences, in: stack, enabledWhen: { $0.deferredSentenceCommit })

            self.section("選字與建議", in: stack)
            self.toggle("本機 AI 同音字修正", key: \.llmRerankerEnabled, in: stack, help: "根據句子調整同音字，不會將輸入內容傳到雲端。")
            self.toggle("顯示中文接續字建議", key: \.chinesePredictionEnabled, in: stack)
            self.toggle("記住中文選字習慣", key: \.chineseSelectionMemoryEnabled, in: stack)
            self.toggle("記住英文用字習慣", key: \.englishUsageMemoryEnabled, in: stack)
            self.toggle("記住常用句", key: \.sentenceMemoryEnabled, in: stack, help: "常用句只保存在這台 Mac。")
            self.toggle("加入工程與程式用語", key: \.engineeringWords, in: stack)
            self.toggle("單獨的 i 加空白時當作英文", key: \.loneIIsEnglish, in: stack, help: "關閉時，i 仍可作為注音 ㄛ 使用。")
            self.addVocabularyButtons(to: stack)
        })
        tabs.addTabViewItem(tab("candidates", "候選字") { stack in
            self.section("候選視窗", in: stack)
            self.toggle("水平排列候選字", key: \.horizontalCandidates, in: stack)
            self.slider("候選字大小", key: \.candidateFontSize, minimum: 16, maximum: 42, in: stack)
            self.popup("展開後欄／列數", key: \.expandedColumns, choices: (3...6).map { ("\($0)", $0) }, in: stack)
            self.popup("額外英文建議", key: \.englishPredictionCount, choices: [("不顯示", 0)] + (1...9).map { ("\($0) 個", $0) }, in: stack)
            self.section("選字按鍵", in: stack)
            let row = self.row(in: stack)
            let label = self.label("選字鍵")
            label.widthAnchor.constraint(equalToConstant: 140).isActive = true
            row.addArrangedSubview(label)
            let field = NSTextField(string: self.store.value.candidateKeys)
            field.font = .monospacedSystemFont(ofSize: 14, weight: .regular)
            field.placeholderString = "123456789"
            field.delegate = self
            field.setAccessibilityLabel("候選字選字鍵")
            row.addArrangedSubview(field)
            field.widthAnchor.constraint(greaterThanOrEqualToConstant: 200).isActive = true
            self.keyField = field
            self.note("使用 4～15 個不重複的半形字元；按 Enter 或離開欄位後儲存。", in: stack)
            self.toggle("組字完成後，用空白鍵開啟候選字", key: \.spaceOpensCandidates, in: stack)
            self.toggle("用 ↑ 就地切換同音候選字", key: \.upArrowCyclesCandidates, in: stack)
        })
        tabs.addTabViewItem(tab("shortcuts", "快捷鍵") { stack in
            self.section("切換純英文模式", in: stack)
            self.popup("Shift 切換方式", key: \.shiftShortcut, choices: [
                ("按兩下右 Shift", 0), ("按一下右 Shift", 1),
                ("按兩下左 Shift", 2), ("按一下左 Shift", 3),
                ("按兩下任一側 Shift", 4), ("按一下任一側 Shift", 5),
                ("只用輸入法選單", 6),
            ], in: stack)
            self.note("按住 Shift 輸入大寫字母時，不應切換模式。", in: stack)
            self.section("接受與取消", in: stack)
            self.toggle("用 → 接受英文建議", key: \.rightArrowAcceptsPrediction, in: stack, help: "只在目前輸入內容的尾端接受建議；句子中間仍用來移動游標。")
            self.toggle("Esc 清空整段組字", key: \.escClearsComposition, in: stack, help: "關閉時，Esc 先收起候選視窗。")
            self.section("符號與快捷文字", in: stack)
            self.popup("數字 1 左邊的鍵", key: \.backtickBehavior, choices: [("先開符號清單", 0), ("先開快捷文字", 1), ("直接輸出反引號 `", 2)], in: stack)
            self.toggle("用 Option 輸入鍵面上的數字與符號", key: \.optionLiteralOutput, in: stack, help: "例如 Option＋2 輸入 2；Option＋字母仍保留系統的重音輸入。")
            self.note("輸入法功能選單：Control＋\\。", in: stack)
        })
        tabs.addTabViewItem(tab("advanced", "進階") { stack in
            self.section("文字輸出", in: stack)
            self.toggle("一律使用半形標點", key: \.halfWidthPunctuation, in: stack)
            self.toggle("改用簡體中文", key: \.simplifiedOutput, in: stack, help: "預設為繁體中文。此設定同步套用到候選字、組字預覽和送出的文字。")
            self.toggle("直接輸出注音符號", key: \.bopomofoOutput, in: stack, help: "例如 s、u、3 直接輸出「ㄋㄧˇ」，不組成中文字。")
            self.section("防止寵物誤觸", in: stack)
            self.toggle("開啟鍵盤守門員", key: \.meowBouncerEnabled, in: stack, help: "偵測異常快速輸入或持續重複的按鍵，顯示解鎖提示。")
            self.popup("敏感度", key: \.meowSensitivity, choices: [("敏感", 0), ("平衡", 1), ("寬鬆", 2)], in: stack, enabledWhen: { $0.meowBouncerEnabled })
            self.section("浮動組字視窗", in: stack)
            self.note("在容易漏字或重複補字的應用程式，改於游標旁顯示組字；定稿後才送入應用程式。", in: stack)
            let appList = FloatingAppListView(store: self.store)
            appList.translatesAutoresizingMaskIntoConstraints = false
            stack.addArrangedSubview(appList)
            appList.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
            appList.heightAnchor.constraint(equalToConstant: 177).isActive = true
            self.floatingApps = appList
            self.section("本機資料", in: stack)
            let folderButton = self.button("開啟蛋注音資料夾") { [weak self] _ in self?.openDataFolder() }
            stack.addArrangedSubview(folderButton)
            self.note("設定、使用者詞彙與快捷文字使用蛋注音自己的資料夾。", in: stack)
        })

        saveStatus.translatesAutoresizingMaskIntoConstraints = false
        saveStatus.font = .systemFont(ofSize: 11)
        saveStatus.textColor = .systemRed
        saveStatus.lineBreakMode = .byTruncatingTail
        content.addSubview(saveStatus)
        let reset = button("還原偏好設定…") { [weak self] _ in self?.confirmReset() }
        reset.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(reset)
        NSLayoutConstraint.activate([
            tabs.topAnchor.constraint(equalTo: content.topAnchor, constant: 16),
            tabs.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
            tabs.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -16),
            tabs.bottomAnchor.constraint(equalTo: reset.topAnchor, constant: -12),
            reset.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            reset.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -14),
            saveStatus.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 22),
            saveStatus.trailingAnchor.constraint(lessThanOrEqualTo: reset.leadingAnchor, constant: -12),
            saveStatus.centerYAnchor.constraint(equalTo: reset.centerYAnchor),
        ])
    }

    private func tab(_ identifier: String, _ title: String, build: (NSStackView) -> Void) -> NSTabViewItem {
        let item = NSTabViewItem(identifier: identifier)
        item.label = title
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        let document = PreferencesDocumentView()
        document.translatesAutoresizingMaskIntoConstraints = false
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 11
        stack.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(stack)
        scroll.documentView = document
        NSLayoutConstraint.activate([
            document.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
            stack.leadingAnchor.constraint(equalTo: document.leadingAnchor, constant: 22),
            stack.trailingAnchor.constraint(equalTo: document.trailingAnchor, constant: -22),
            stack.topAnchor.constraint(equalTo: document.topAnchor, constant: 18),
            stack.bottomAnchor.constraint(equalTo: document.bottomAnchor, constant: -22),
        ])
        build(stack)
        item.view = scroll
        return item
    }

    private func section(_ text: String, in stack: NSStackView) {
        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: 12, weight: .semibold)
        label.textColor = .secondaryLabelColor
        stack.addArrangedSubview(label)
        stack.setCustomSpacing(8, after: label)
    }

    private func label(_ text: String) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: 13)
        return label
    }

    private func note(_ text: String, in stack: NSStackView) {
        let label = NSTextField(wrappingLabelWithString: text)
        label.font = .systemFont(ofSize: 11)
        label.textColor = .secondaryLabelColor
        label.translatesAutoresizingMaskIntoConstraints = false
        stack.addArrangedSubview(label)
        label.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    }

    private func row(in stack: NSStackView) -> NSStackView {
        let row = NSStackView()
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 10
        row.translatesAutoresizingMaskIntoConstraints = false
        stack.addArrangedSubview(row)
        row.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        return row
    }

    private func bind(_ control: NSControl, action: @escaping (Any?) -> Void) {
        let target = PreferenceAction(action)
        actions.append(target)
        control.target = target
        control.action = #selector(PreferenceAction.invoke(_:))
    }

    private func toggle(_ title: String, key: WritableKeyPath<IMESettings, Bool>, in stack: NSStackView, help: String? = nil, enabledWhen: ((IMESettings) -> Bool)? = nil) {
        let control = NSButton(checkboxWithTitle: title, target: nil, action: nil)
        control.font = .systemFont(ofSize: 13)
        control.translatesAutoresizingMaskIntoConstraints = false
        stack.addArrangedSubview(control)
        control.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        bind(control) { [weak self, weak control] _ in
            guard let self, let control else { return }
            self.store.update { $0[keyPath: key] = control.state == .on }
        }
        refreshers.append { [weak self, weak control] in
            guard let self, let control else { return }
            control.state = self.store.value[keyPath: key] ? .on : .off
            control.isEnabled = enabledWhen?(self.store.value) ?? true
        }
        if let help { note(help, in: stack) }
    }

    private func popup(_ title: String, key: WritableKeyPath<IMESettings, Int>, choices: [(String, Int)], in stack: NSStackView, enabledWhen: ((IMESettings) -> Bool)? = nil) {
        let line = row(in: stack)
        let titleField = label(title)
        titleField.widthAnchor.constraint(equalToConstant: 140).isActive = true
        line.addArrangedSubview(titleField)
        let popup = NSPopUpButton(frame: .zero, pullsDown: false)
        for (title, value) in choices { popup.addItem(withTitle: title); popup.lastItem?.tag = value }
        line.addArrangedSubview(popup)
        popup.widthAnchor.constraint(greaterThanOrEqualToConstant: 210).isActive = true
        bind(popup) { [weak self, weak popup] _ in
            guard let self, let value = popup?.selectedItem?.tag else { return }
            self.store.update { $0[keyPath: key] = value }
        }
        refreshers.append { [weak self, weak popup] in
            guard let self, let popup else { return }
            popup.selectItem(withTag: self.store.value[keyPath: key])
            popup.isEnabled = enabledWhen?(self.store.value) ?? true
        }
    }

    private func slider(_ title: String, key: WritableKeyPath<IMESettings, Double>, minimum: Double, maximum: Double, in stack: NSStackView) {
        let line = row(in: stack)
        let titleField = label(title)
        titleField.widthAnchor.constraint(equalToConstant: 140).isActive = true
        line.addArrangedSubview(titleField)
        let slider = NSSlider(value: store.value[keyPath: key], minValue: minimum, maxValue: maximum, target: nil, action: nil)
        slider.isContinuous = false
        slider.setAccessibilityLabel(title)
        line.addArrangedSubview(slider)
        slider.widthAnchor.constraint(greaterThanOrEqualToConstant: 180).isActive = true
        let valueLabel = label("")
        valueLabel.alignment = .right
        valueLabel.widthAnchor.constraint(equalToConstant: 42).isActive = true
        line.addArrangedSubview(valueLabel)
        bind(slider) { [weak self, weak slider] _ in
            guard let self, let slider else { return }
            self.store.update { $0[keyPath: key] = slider.doubleValue.rounded() }
        }
        refreshers.append { [weak self, weak slider, weak valueLabel] in
            guard let self else { return }
            slider?.doubleValue = self.store.value[keyPath: key]
            valueLabel?.stringValue = "\(Int(self.store.value[keyPath: key]))"
        }
    }

    private func button(_ title: String, action: @escaping (Any?) -> Void) -> NSButton {
        let button = NSButton(title: title, target: nil, action: nil)
        button.bezelStyle = .rounded
        bind(button, action: action)
        return button
    }

    private func addVocabularyButtons(to stack: NSStackView) {
        let line = row(in: stack)
        let vocabulary = button("管理詞彙…") { [weak self] _ in self?.onOpenVocabulary?() }
        let snippets = button("快捷文字…") { [weak self] _ in self?.onOpenSnippets?() }
        vocabulary.isEnabled = onOpenVocabulary != nil
        snippets.isEnabled = onOpenSnippets != nil
        vocabularyButton = vocabulary
        snippetsButton = snippets
        line.addArrangedSubview(vocabulary)
        line.addArrangedSubview(snippets)
    }

    private func refreshControls() {
        refreshers.forEach { $0() }
        if keyField?.currentEditor() == nil { keyField?.stringValue = store.value.candidateKeys }
        floatingApps?.reload()
        saveStatus.stringValue = store.lastSaveError.map { "設定暫時無法儲存：\($0)" } ?? ""
    }

    func controlTextDidEndEditing(_ notification: Notification) {
        guard let field = notification.object as? NSTextField, field === keyField else { return }
        let keys = Array(field.stringValue)
        let printableASCII = field.stringValue.unicodeScalars.allSatisfy { (33...126).contains($0.value) }
        guard (4...15).contains(keys.count), Set(keys).count == keys.count, printableASCII else {
            field.stringValue = store.value.candidateKeys
            saveStatus.stringValue = "請使用 4～15 個不重複的半形字元。"
            NSSound.beep()
            return
        }
        store.update { $0.candidateKeys = field.stringValue }
        field.stringValue = store.value.candidateKeys
    }

    private func openDataFolder() {
        do {
            try FileManager.default.createDirectory(at: AppPaths.userDirectory, withIntermediateDirectories: true)
            NSWorkspace.shared.open(AppPaths.userDirectory)
        } catch {
            saveStatus.stringValue = "資料夾暫時無法開啟：\(error.localizedDescription)"
        }
    }

    private func confirmReset() {
        guard let window else { return }
        let alert = NSAlert()
        alert.messageText = "還原蛋注音的偏好設定？"
        alert.informativeText = "自訂詞彙、快捷文字與記憶資料會保留。兩項自動空格會回到關閉。"
        alert.addButton(withTitle: "還原設定")
        alert.addButton(withTitle: "取消")
        alert.beginSheetModal(for: window) { [weak self] response in
            if response == .alertFirstButtonReturn { self?.store.reset() }
        }
    }
}

private final class FloatingAppListView: NSView, NSTableViewDataSource, NSTableViewDelegate {
    private let store: SettingsStore
    private let table = NSTableView()
    private let removeButton = NSButton(title: "移除", target: nil, action: nil)

    init(store: SettingsStore) {
        self.store = store
        super.init(frame: .zero)
        let scroll = NSScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .bezelBorder
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("application"))
        column.title = "應用程式"
        table.addTableColumn(column)
        table.headerView = nil
        table.rowHeight = 28
        table.allowsMultipleSelection = true
        table.dataSource = self
        table.delegate = self
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        scroll.documentView = table
        addSubview(scroll)
        let add = NSButton(title: "加入應用程式…", target: self, action: #selector(addApplications))
        add.bezelStyle = .rounded
        add.translatesAutoresizingMaskIntoConstraints = false
        addSubview(add)
        removeButton.target = self
        removeButton.action = #selector(removeApplications)
        removeButton.bezelStyle = .rounded
        removeButton.translatesAutoresizingMaskIntoConstraints = false
        addSubview(removeButton)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: topAnchor), scroll.leadingAnchor.constraint(equalTo: leadingAnchor), scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: add.topAnchor, constant: -8),
            add.leadingAnchor.constraint(equalTo: leadingAnchor), add.bottomAnchor.constraint(equalTo: bottomAnchor),
            removeButton.leadingAnchor.constraint(equalTo: add.trailingAnchor, constant: 8), removeButton.centerYAnchor.constraint(equalTo: add.centerYAnchor),
        ])
        reload()
    }

    required init?(coder: NSCoder) { fatalError("Use init(store:)") }
    func numberOfRows(in tableView: NSTableView) -> Int { store.value.floatingHosts.count }
    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard store.value.floatingHosts.indices.contains(row) else { return nil }
        let identifier = store.value.floatingHosts[row]
        let name: String
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: identifier) {
            name = FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
        } else { name = identifier }
        let label = NSTextField(labelWithString: name)
        label.lineBreakMode = .byTruncatingTail
        label.toolTip = identifier
        label.font = .systemFont(ofSize: 13)
        return label
    }
    func tableViewSelectionDidChange(_ notification: Notification) { removeButton.isEnabled = table.selectedRow >= 0 }
    func reload() { table.reloadData(); removeButton.isEnabled = table.selectedRow >= 0 }

    @objc private func addApplications() {
        guard let window else { return }
        let chooser = NSOpenPanel()
        chooser.title = "選擇使用浮動組字的應用程式"
        chooser.prompt = "加入"
        chooser.allowedContentTypes = [.applicationBundle]
        chooser.canChooseFiles = true
        chooser.canChooseDirectories = false
        chooser.treatsFilePackagesAsDirectories = false
        chooser.allowsMultipleSelection = true
        chooser.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        chooser.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let self else { return }
            let identifiers = chooser.urls.compactMap { Bundle(url: $0)?.bundleIdentifier }
            guard !identifiers.isEmpty else { return }
            self.store.update { settings in
                for identifier in identifiers where !settings.floatingHosts.contains(identifier) { settings.floatingHosts.append(identifier) }
            }
            self.reload()
        }
    }

    @objc private func removeApplications() {
        let selected = Set(table.selectedRowIndexes.compactMap { store.value.floatingHosts.indices.contains($0) ? store.value.floatingHosts[$0] : nil })
        guard !selected.isEmpty else { return }
        store.update { $0.floatingHosts.removeAll { selected.contains($0) } }
        table.deselectAll(nil)
        reload()
    }
}
