import AppKit
import EggIMECore

@MainActor
final class HeApplicationController: NSObject {
    static let shared = HeApplicationController()
    weak var activeInputController: HeInputController?
    let reranker = RerankService(resourceDirectory: AppPaths.resources)
    private lazy var preferences: PreferencesWindowController = {
        let controller = PreferencesWindowController()
        controller.onOpenVocabulary = { [weak self] in self?.showVocabulary(nil) }
        controller.onOpenSnippets = { [weak self] in self?.showSnippets(nil) }
        return controller
    }()
    private lazy var vocabulary = VocabularyWindowController()
    private lazy var about = AboutWindowController()
    private var demo: HeDemoWindowController?

    @objc func showPreferences(_ sender: Any?) { activeInputController?.flushForUserInterface(); preferences.show() }
    @objc func showVocabulary(_ sender: Any?) { activeInputController?.flushForUserInterface(); vocabulary.show(section: .chinese) }
    @objc func showSnippets(_ sender: Any?) { activeInputController?.flushForUserInterface(); vocabulary.show(section: .snippets) }
    @objc func showAbout(_ sender: Any?) { activeInputController?.flushForUserInterface(); about.show() }
    @objc func showDemo(_ sender: Any?) {
        activeInputController?.flushForUserInterface()
        if demo == nil { demo = HeDemoWindowController() }
        demo?.show()
    }
    @objc func checkForUpdates(_ sender: Any?) { activeInputController?.flushForUserInterface(); GitHubUpdater.shared.check() }
    func stop() { activeInputController?.flushForUserInterface(); reranker.stop() }

    func installMainMenu() {
        let main = NSMenu()
        let appItem = NSMenuItem()
        main.addItem(appItem)
        let app = NSMenu(title: "蛋注音")
        appItem.submenu = app
        add("關於蛋注音", #selector(showAbout(_:)), to: app)
        add("檢查更新…", #selector(checkForUpdates(_:)), to: app)
        app.addItem(.separator())
        add("偏好設定…", #selector(showPreferences(_:)), key: ",", to: app)
        add("管理詞彙…", #selector(showVocabulary(_:)), to: app)
        add("快捷文字…", #selector(showSnippets(_:)), to: app)
        add("開啟獨立試打視窗…", #selector(showDemo(_:)), to: app)
        app.addItem(.separator())
        let quit = NSMenuItem(title: "結束蛋注音", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        quit.target = NSApp
        app.addItem(quit)
        let editItem = NSMenuItem()
        main.addItem(editItem)
        let edit = NSMenu(title: "編輯")
        editItem.submenu = edit
        for (title, action, key) in [("復原", Selector(("undo:")), "z"), ("重做", Selector(("redo:")), "Z"), ("剪下", #selector(NSText.cut(_:)), "x"), ("拷貝", #selector(NSText.copy(_:)), "c"), ("貼上", #selector(NSText.paste(_:)), "v"), ("全選", #selector(NSText.selectAll(_:)), "a")] {
            edit.addItem(withTitle: title, action: action, keyEquivalent: key)
        }
        NSApp.mainMenu = main
    }
    private func add(_ title: String, _ action: Selector, key: String = "", to menu: NSMenu) {
        let item = menu.addItem(withTitle: title, action: action, keyEquivalent: key)
        item.target = self
    }
}

@MainActor
final class HeInputMenuController: NSObject {
    private weak var controller: HeInputController?
    init(controller: HeInputController) { self.controller = controller }

    func makeMenu() -> NSMenu {
        let settings = SettingsStore.shared.value
        let menu = NSMenu(title: "蛋注音")
        let mode=NSMenuItem(title:controller?.isPlainMode == true ? "逐字選字模式" : "整句選詞模式",action:nil,keyEquivalent:"")
        mode.isEnabled=false
        menu.addItem(mode)
        menu.addItem(.separator())
        add("中英混打", #selector(toggleMixed(_:)), checked: settings.smartModeEnabled, to: menu)
        add("純英文模式", #selector(toggleEnglish(_:)), checked: settings.englishOnly, to: menu)
        menu.addItem(.separator())
        add("使用半形標點", #selector(toggleHalfWidth(_:)), checked: settings.halfWidthPunctuation, key: "h", to: menu)
        add("注音符號輸出", #selector(toggleBopomofo(_:)), checked: settings.bopomofoOutput, key: "b", to: menu)
        menu.addItem(.separator())
        add("中英文之間自動加空格", #selector(toggleBoundarySpace(_:)), checked: settings.autoSpaceBetweenChineseAndEnglish, to: menu)
        add("英文補全後自動加空格", #selector(toggleCompletionSpace(_:)), checked: settings.spaceAfterEnglishCompletion, to: menu)
        add("鍵盤守門員", #selector(toggleBouncer(_:)), checked: settings.meowBouncerEnabled, to: menu)
        if let controller, !controller.hostIdentifier.isEmpty {
            add("對\(controller.hostName)使用浮動組字窗", #selector(toggleFloating(_:)), checked: settings.floatingHosts.contains(controller.hostIdentifier), to: menu)
            if controller.isLocked { add("解鎖文字輸入", #selector(unlock(_:)), to: menu) }
        }
        menu.addItem(.separator())
        add("管理詞彙…", #selector(showVocabulary(_:)), to: menu)
        add("快捷文字…", #selector(showSnippets(_:)), to: menu)
        add("蛋注音偏好設定…", #selector(showPreferences(_:)), to: menu)
        add("關於蛋注音", #selector(showAbout(_:)), to: menu)
        add("檢查更新…", #selector(checkForUpdates(_:)), to: menu)
        let status = NSMenuItem(title: HeApplicationController.shared.reranker.statusDescription, action: nil, keyEquivalent: "")
        status.isEnabled = false
        menu.addItem(.separator())
        menu.addItem(status)
        return menu
    }

    private func add(_ title: String, _ action: Selector, checked: Bool = false, key: String = "", to menu: NSMenu) {
        let item = menu.addItem(withTitle: title, action: action, keyEquivalent: key)
        item.target = self
        item.state = checked ? .on : .off
        if !key.isEmpty { item.keyEquivalentModifierMask = [.command, .control] }
    }
    private func toggle(_ key: WritableKeyPath<IMESettings, Bool>, commit: Bool = false) {
        if commit { controller?.flushForUserInterface() }
        SettingsStore.shared.update { $0[keyPath: key].toggle() }
    }
    @objc private func toggleMixed(_ sender: Any?) { toggle(\.smartModeEnabled, commit: true) }
    @objc private func toggleEnglish(_ sender: Any?) { toggle(\.englishOnly, commit: true) }
    @objc private func toggleHalfWidth(_ sender: Any?) { toggle(\.halfWidthPunctuation) }
    @objc private func toggleBopomofo(_ sender: Any?) { toggle(\.bopomofoOutput, commit: true) }
    @objc private func toggleBoundarySpace(_ sender: Any?) { toggle(\.autoSpaceBetweenChineseAndEnglish) }
    @objc private func toggleCompletionSpace(_ sender: Any?) { toggle(\.spaceAfterEnglishCompletion) }
    @objc private func toggleBouncer(_ sender: Any?) { toggle(\.meowBouncerEnabled) }
    @objc private func toggleFloating(_ sender: Any?) {
        guard let controller, !controller.hostIdentifier.isEmpty else { return }
        controller.flushForUserInterface()
        let identifier = controller.hostIdentifier
        SettingsStore.shared.update {
            if $0.floatingHosts.contains(identifier) { $0.floatingHosts.removeAll { $0 == identifier } }
            else { $0.floatingHosts.append(identifier) }
        }
    }
    @objc private func unlock(_ sender: Any?) { controller?.unlock() }
    @objc private func showPreferences(_ sender: Any?) { HeApplicationController.shared.showPreferences(sender) }
    @objc private func showVocabulary(_ sender: Any?) { HeApplicationController.shared.showVocabulary(sender) }
    @objc private func showSnippets(_ sender: Any?) { HeApplicationController.shared.showSnippets(sender) }
    @objc private func checkForUpdates(_ sender: Any?) { HeApplicationController.shared.checkForUpdates(sender) }
    @objc private func showAbout(_ sender: Any?) { HeApplicationController.shared.showAbout(sender) }
}
