import AppKit
import EggIMECore

@MainActor
final class VocabularyWindowController: NSWindowController, NSTextViewDelegate, NSTableViewDataSource, NSTableViewDelegate, NSTextFieldDelegate, NSWindowDelegate {
    enum Section: Int, CaseIterable { case chinese, english, excluded, snippets }
    var onSaved: (() -> Void)?
    private let store: VocabularyStore
    private let tabs = NSTabView()
    private var editors: [Section: NSTextView] = [:]
    private let snippetsTable = NSTableView()
    private var snippets: [SnippetEntry] = []
    private let status = NSTextField(labelWithString: "")
    private var dirty = Set<Section>()
    private var loading = false

    init(store: VocabularyStore = VocabularyStore()) {
        self.store = store
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 740, height: 540), styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
        window.title = "蛋注音詞彙與快捷文字"
        window.minSize = NSSize(width: 620, height: 410)
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.delegate = self
        build(in: window)
        reload()
        window.center()
    }
    required init?(coder: NSCoder) { fatalError("Use init(store:)") }

    func show(section: Section = .chinese) {
        if window?.isVisible != true, dirty.isEmpty { reload() }
        tabs.selectTabViewItem(at: section.rawValue)
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private var selectedSection: Section { Section(rawValue: tabs.indexOfTabViewItem(tabs.selectedTabViewItem!)) ?? .chinese }

    private func build(in window: NSWindow) {
        guard let content = window.contentView else { return }
        tabs.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(tabs)
        for (section, title, instruction) in [
            (Section.chinese, "中文詞彙", "每行一個詞。未指定讀音時，會依詞庫推算；多音字可在詞後填讀音。\n例如：測試貓 ㄘㄜˋ-ㄕˋ-ㄇㄠ"),
            (.english, "英文詞彙", "每行一個英文單字，保留你希望使用的大小寫。\n例如：OpenAI、EggIME，請各放一行。"),
            (.excluded, "排除詞彙", "每行一個不想再出現的中文詞。儲存後會從候選字中排除。"),
        ] {
            let item = NSTabViewItem(identifier: section.rawValue)
            item.label = title
            let container = NSView()
            let help = NSTextField(wrappingLabelWithString: instruction)
            help.textColor = .secondaryLabelColor
            help.font = .systemFont(ofSize: 12)
            help.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(help)
            let scroll = NSScrollView()
            scroll.translatesAutoresizingMaskIntoConstraints = false
            scroll.hasVerticalScroller = true
            scroll.autohidesScrollers = true
            scroll.borderType = .bezelBorder
            let editor = NSTextView()
            editor.isRichText = false
            editor.isAutomaticQuoteSubstitutionEnabled = false
            editor.isAutomaticDashSubstitutionEnabled = false
            editor.isAutomaticTextReplacementEnabled = false
            editor.isAutomaticSpellingCorrectionEnabled = false
            editor.isContinuousSpellCheckingEnabled = false
            editor.font = .systemFont(ofSize: 15)
            editor.textContainerInset = NSSize(width: 10, height: 10)
            editor.autoresizingMask = [.width]
            editor.minSize = NSSize(width: 0, height: 0)
            editor.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
            editor.isVerticallyResizable = true
            editor.isHorizontallyResizable = false
            editor.textContainer?.widthTracksTextView = true
            editor.delegate = self
            editor.setAccessibilityLabel(title)
            scroll.documentView = editor
            editors[section] = editor
            container.addSubview(scroll)
            NSLayoutConstraint.activate([
                help.topAnchor.constraint(equalTo: container.topAnchor, constant: 18), help.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 18), help.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -18),
                scroll.topAnchor.constraint(equalTo: help.bottomAnchor, constant: 12), scroll.leadingAnchor.constraint(equalTo: help.leadingAnchor), scroll.trailingAnchor.constraint(equalTo: help.trailingAnchor), scroll.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -16),
            ])
            item.view = container
            tabs.addTabViewItem(item)
        }
        let snippetItem = NSTabViewItem(identifier: Section.snippets.rawValue)
        snippetItem.label = "快捷文字"
        let snippetsView = NSView()
        let help = NSTextField(wrappingLabelWithString: "雙擊欄位即可編輯。捷徑限 1～16 個英文字母或數字；內容最多 500 字，換行會轉成空格。\n輸入時可用數字 1 左邊的鍵叫出快捷文字。")
        help.font = .systemFont(ofSize: 12)
        help.textColor = .secondaryLabelColor
        help.translatesAutoresizingMaskIntoConstraints = false
        snippetsView.addSubview(help)
        let scroll = NSScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .bezelBorder
        snippetsTable.rowHeight = 30
        snippetsTable.usesAlternatingRowBackgroundColors = true
        snippetsTable.allowsMultipleSelection = true
        snippetsTable.dataSource = self
        snippetsTable.delegate = self
        let shortcut = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("shortcut"))
        shortcut.title = "捷徑"
        shortcut.width = 130
        shortcut.minWidth = 90
        let text = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("text"))
        text.title = "完整內容"
        text.width = 475
        snippetsTable.addTableColumn(shortcut)
        snippetsTable.addTableColumn(text)
        scroll.documentView = snippetsTable
        snippetsView.addSubview(scroll)
        let add = NSButton(title: "新增", target: self, action: #selector(addSnippet))
        let remove = NSButton(title: "移除所選", target: self, action: #selector(removeSnippet))
        for button in [add, remove] { button.bezelStyle = .rounded; button.translatesAutoresizingMaskIntoConstraints = false; snippetsView.addSubview(button) }
        NSLayoutConstraint.activate([
            help.topAnchor.constraint(equalTo: snippetsView.topAnchor, constant: 18), help.leadingAnchor.constraint(equalTo: snippetsView.leadingAnchor, constant: 18), help.trailingAnchor.constraint(equalTo: snippetsView.trailingAnchor, constant: -18),
            scroll.topAnchor.constraint(equalTo: help.bottomAnchor, constant: 12), scroll.leadingAnchor.constraint(equalTo: help.leadingAnchor), scroll.trailingAnchor.constraint(equalTo: help.trailingAnchor), scroll.bottomAnchor.constraint(equalTo: add.topAnchor, constant: -10),
            add.leadingAnchor.constraint(equalTo: help.leadingAnchor), add.bottomAnchor.constraint(equalTo: snippetsView.bottomAnchor, constant: -14), remove.leadingAnchor.constraint(equalTo: add.trailingAnchor, constant: 10), remove.centerYAnchor.constraint(equalTo: add.centerYAnchor),
        ])
        snippetItem.view = snippetsView
        tabs.addTabViewItem(snippetItem)
        status.translatesAutoresizingMaskIntoConstraints = false
        status.font = .systemFont(ofSize: 12)
        status.lineBreakMode = .byTruncatingTail
        content.addSubview(status)
        let save = NSButton(title: "儲存", target: self, action: #selector(saveCurrent))
        save.bezelStyle = .rounded
        save.keyEquivalent = "s"
        save.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(save)
        NSLayoutConstraint.activate([
            tabs.topAnchor.constraint(equalTo: content.topAnchor, constant: 14), tabs.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 14), tabs.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -14), tabs.bottomAnchor.constraint(equalTo: save.topAnchor, constant: -10),
            save.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -18), save.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -14),
            status.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 22), status.trailingAnchor.constraint(lessThanOrEqualTo: save.leadingAnchor, constant: -12), status.centerYAnchor.constraint(equalTo: save.centerYAnchor),
        ])
    }

    private func reload() {
        loading = true
        editors[.chinese]?.string = store.userPhrases.joined(separator: "\n")
        editors[.english]?.string = store.userWords.joined(separator: "\n")
        editors[.excluded]?.string = store.excludedPhrases.joined(separator: "\n")
        snippets = store.snippets
        snippetsTable.reloadData()
        dirty.removeAll()
        status.stringValue = ""
        loading = false
    }

    func textDidChange(_ notification: Notification) {
        guard !loading, let editor = notification.object as? NSTextView, let section = editors.first(where: { $0.value === editor })?.key else { return }
        dirty.insert(section)
        status.textColor = .secondaryLabelColor
        status.stringValue = "尚未儲存"
    }

    @objc private func saveCurrent() {
        window?.makeFirstResponder(nil)
        do { try save(selectedSection); status.textColor = .secondaryLabelColor; status.stringValue = "已儲存。" }
        catch { status.textColor = .systemRed; status.stringValue = error.localizedDescription }
    }

    private func save(_ section: Section) throws {
        switch section {
        case .chinese: try store.saveUserPhrases((editors[section]?.string ?? "").components(separatedBy: .newlines))
        case .english: try store.saveUserWords((editors[section]?.string ?? "").components(separatedBy: .newlines))
        case .excluded: try store.saveExcludedPhrases((editors[section]?.string ?? "").components(separatedBy: .newlines))
        case .snippets:
            var seen = Set<String>()
            for index in snippets.indices {
                let key = snippets[index].shortcut.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                guard seen.insert(key).inserted else { throw NSError(domain: "EggIME", code: 1, userInfo: [NSLocalizedDescriptionKey: "捷徑「\(key)」重複了，請使用不同的捷徑。"]) }
                let normalized = snippets[index].text.components(separatedBy: .newlines).joined(separator: " ")
                guard normalized.count <= 500 else { throw NSError(domain: "EggIME", code: 2, userInfo: [NSLocalizedDescriptionKey: "第 \(index + 1) 條快捷文字超過 500 字。"] ) }
                snippets[index].text = normalized
            }
            try store.saveSnippets(snippets)
            snippets = store.snippets
            snippetsTable.reloadData()
        }
        dirty.remove(section)
        onSaved?()
    }

    func numberOfRows(in tableView: NSTableView) -> Int { snippets.count }
    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard snippets.indices.contains(row), let column = tableColumn?.identifier else { return nil }
        let field = NSTextField(string: column.rawValue == "shortcut" ? snippets[row].shortcut : snippets[row].text)
        field.identifier = column
        field.tag = row
        field.isBordered = false
        field.drawsBackground = false
        field.isEditable = true
        field.isSelectable = true
        field.delegate = self
        field.font = .systemFont(ofSize: 13)
        return field
    }
    func controlTextDidEndEditing(_ notification: Notification) {
        guard let field = notification.object as? NSTextField, snippets.indices.contains(field.tag) else { return }
        if field.identifier?.rawValue == "shortcut" { snippets[field.tag].shortcut = field.stringValue }
        else { snippets[field.tag].text = field.stringValue }
        dirty.insert(.snippets)
        status.stringValue = "尚未儲存"
    }
    @objc private func addSnippet() {
        window?.makeFirstResponder(nil)
        snippets.append(SnippetEntry(shortcut: "", text: ""))
        dirty.insert(.snippets)
        snippetsTable.reloadData()
        snippetsTable.selectRowIndexes(IndexSet(integer: snippets.count - 1), byExtendingSelection: false)
        snippetsTable.scrollRowToVisible(snippets.count - 1)
        status.stringValue = "填好捷徑與完整內容後，按「儲存」。"
    }
    @objc private func removeSnippet() {
        window?.makeFirstResponder(nil)
        let selected = snippetsTable.selectedRowIndexes
        guard !selected.isEmpty else { return }
        snippets = snippets.enumerated().filter { !selected.contains($0.offset) }.map(\.element)
        dirty.insert(.snippets)
        snippetsTable.reloadData()
        status.stringValue = "尚未儲存"
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        sender.makeFirstResponder(nil)
        guard !dirty.isEmpty else { return true }
        let alert = NSAlert()
        alert.messageText = "儲存詞彙的變更？"
        alert.informativeText = "尚未儲存的變更只保留在這個視窗。"
        alert.addButton(withTitle: "儲存並關閉")
        alert.addButton(withTitle: "放棄變更")
        alert.addButton(withTitle: "取消")
        alert.beginSheetModal(for: sender) { [weak self] response in
            guard let self else { return }
            if response == .alertFirstButtonReturn {
                do { for section in Array(self.dirty) { try self.save(section) }; sender.orderOut(nil) }
                catch { self.status.textColor = .systemRed; self.status.stringValue = error.localizedDescription }
            } else if response == .alertSecondButtonReturn { self.reload(); sender.orderOut(nil) }
        }
        return false
    }
}
