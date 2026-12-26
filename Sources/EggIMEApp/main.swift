import AppKit
import Carbon
import InputMethodKit
import EggIMECore
import ObjectiveC
import Darwin

enum HeInputSourceRegistration {
    static let bundleIdentifier = "local.eggime.inputmethod.EggIME"
    static let connectionName = "EggIME_1_Connection"
    private static func sources() -> [TISInputSource] {
        let filter = [kTISPropertyBundleID as String: bundleIdentifier] as CFDictionary
        return TISCreateInputSourceList(filter, true)?.takeRetainedValue() as? [TISInputSource] ?? []
    }
    private static func property(_ source: TISInputSource, _ key: CFString) -> AnyObject? {
        guard let pointer = TISGetInputSourceProperty(source, key) else { return nil }
        return Unmanaged<AnyObject>.fromOpaque(pointer).takeUnretainedValue()
    }
    static func status() -> [String: Any] {
        let values: [[String: Any]] = sources().map { source in
            ["id": property(source, kTISPropertyInputSourceID) as? String ?? "",
             "name": property(source, kTISPropertyLocalizedName) as? String ?? "",
             "isMode": property(source, kTISPropertyInputModeID) != nil,
             "selectCapable": property(source, kTISPropertyInputSourceIsSelectCapable) as? Bool ?? false,
             "enabled": property(source, kTISPropertyInputSourceIsEnabled) as? Bool ?? false,
             "selected": property(source, kTISPropertyInputSourceIsSelected) as? Bool ?? false]
        }
        return ["bundleIdentifier": bundleIdentifier, "registered": !values.isEmpty, "sources": values]
    }
    static func register() -> Int32 {
        let bundle = Bundle.main.bundleURL
        guard bundle.pathExtension == "app", Bundle.main.bundleIdentifier == bundleIdentifier else {
            emit(["registered": false, "message": "請使用打包完成的 EggIME.app 執行註冊。"])
            return 2
        }
        let registration = TISRegisterInputSource(bundle as CFURL)
        var result = status()
        result["registrationStatus"] = Int(registration)
        guard registration == noErr else { result["message"] = "系統未完成輸入法註冊。"; emit(result); return 1 }
        var enableResults: [[String: Any]] = []
        // Parent activation is required before its modes can become selectable.
        let orderedSources = sources().sorted {
            (property($0, kTISPropertyInputModeID) == nil ? 0 : 1) < (property($1, kTISPropertyInputModeID) == nil ? 0 : 1)
        }
        for previous in orderedSources {
            let id = property(previous, kTISPropertyInputSourceID) as? String ?? ""
            guard let source = sources().first(where: { property($0, kTISPropertyInputSourceID) as? String == id }) else { continue }
            if let capable = property(source, kTISPropertyInputSourceIsEnableCapable) as? Bool, !capable { continue }
            if property(source,kTISPropertyInputSourceIsEnabled) as? Bool == true {continue}
            if let mode=property(source,kTISPropertyInputModeID) as? String {
                let dictionary=Bundle.main.object(forInfoDictionaryKey:"ComponentInputModeDict") as? [String:Any]
                let modes=dictionary?["tsInputModeListKey"] as? [String:[String:Any]]
                // Offer optional modes in the system picker without enabling a
                // per-character mode during a normal whole-phrase installation.
                if modes?[mode]?["tsInputModeDefaultStateKey"] as? Bool != true {continue}
            }
            enableResults.append(["id": id, "status": Int(TISEnableInputSource(source))])
        }
        result = status()
        result["registrationStatus"] = Int(registration)
        result["enableResults"] = enableResults
        result["selectedByInstaller"] = false
        let currentSources = sources()
        let parentEnabled = currentSources.contains { property($0, kTISPropertyInputModeID) == nil && property($0, kTISPropertyInputSourceIsEnabled) as? Bool == true }
        let modeEnabled = currentSources.contains { property($0, kTISPropertyInputModeID) != nil && property($0, kTISPropertyInputSourceIsEnabled) as? Bool == true }
        let enabled = parentEnabled && modeEnabled
        result["parentEnabled"] = parentEnabled
        result["modeEnabled"] = modeEnabled
        result["activationRequired"] = !enabled
        result["message"] = enabled ? "已註冊並啟用蛋注音；目前的輸入來源沒有變更。" : "檔案已安裝並註冊；請在「系統設定 → 鍵盤 → 輸入方式 → 編輯 → ＋」加入 EggIME，完成 macOS 啟用。"
        emit(result)
        return enabled ? 0 : 2
    }
    static func emit(_ object: [String: Any]) {
        if let data = try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys]), let text = String(data: data, encoding: .utf8) { print(text) }
    }
}

enum HeSelfCheck {
    @MainActor
    static func inputMenuActions() -> Int32 {
        // IMK dispatches input-source menu selectors to HeInputController,
        // not to NSMenuItem.target. Inspect the actual compiled action methods.
        var count: UInt32 = 0
        guard let methods = class_copyMethodList(HeInputMenuController.self, &count) else { return 2 }
        defer { free(methods) }
        var checks: [String: Bool] = [:]
        for index in 0..<Int(count) {
            let method = methods[index]
            let selector = method_getName(method)
            let name = NSStringFromSelector(selector)
            guard name.hasSuffix(":"), method_getNumberOfArguments(method) == 3 else { continue }
            checks[name] = class_getInstanceMethod(HeInputController.self, selector) != nil
        }
        let passed = checks["checkForUpdates:"] == true && checks["showPreferences:"] == true && checks.values.allSatisfy { $0 }
        HeInputSourceRegistration.emit(["passed": passed, "checks": checks,
            "personalSettingsLoaded": false, "visibleWindowsOpened": false,
            "dispatchContract": "IMKInputController.doCommandBySelector:commandDictionary:"])
        return passed ? 0 : 1
    }
    @MainActor
    static func preferences() -> Int32 {
        _ = NSApplication.shared
        let manager = FileManager.default
        let directory = manager.temporaryDirectory.appendingPathComponent("EggIME-preferences-check-\(UUID())", isDirectory: true)
        defer { try? manager.removeItem(at: directory) }
        let url = directory.appendingPathComponent("settings.json")
        let store = SettingsStore(url: url)
        var checks = PreferencesWindowController.checkActions(store: store)
        let saved = SettingsStore(url: url).value
        checks["persisted"] = saved.autoSpaceBetweenChineseAndEnglish && saved.simplifiedOutput
        let visible = NSApp.windows.contains { $0.isVisible }
        let passed = checks.values.allSatisfy { $0 } && !visible
        HeInputSourceRegistration.emit(["passed": passed, "checks": checks, "personalSettingsLoaded": false, "visibleWindowsOpened": visible])
        return passed ? 0 : 1
    }
    @MainActor
    static func editor() -> Int32 {
        _ = NSApplication.shared
        let manager = FileManager.default
        let directory = manager.temporaryDirectory.appendingPathComponent("EggIME-editor-check-\(UUID())", isDirectory: true)
        defer { try? manager.removeItem(at: directory) }
        var settings = IMESettings()
        settings.llmRerankerEnabled = false
        settings.englishUsageMemoryEnabled = false
        settings.chineseSelectionMemoryEnabled = false
        settings.sentenceMemoryEnabled = false
        let checks = HeDemoWindowController.checkEditor(composer: IMEComposer(settings: settings, userDirectory: directory))
        let passed = checks.values.allSatisfy { $0 }
        HeInputSourceRegistration.emit(["passed": passed, "checks": checks, "personalSettingsLoaded": false,
                                        "visibleWindowsOpened": NSApp.windows.contains { $0.isVisible }, "systemIntegrationVerified": false])
        return passed ? 0 : 1
    }
    /// Exercises the packaged engine without opening windows or loading personal settings.
    static func run() -> Int32 {
        let manager = FileManager.default
        let temporary = manager.temporaryDirectory.appendingPathComponent("EggIME-self-check-\(UUID().uuidString)", isDirectory: true)
        do { try manager.createDirectory(at: temporary, withIntermediateDirectories: true) }
        catch {
            HeInputSourceRegistration.emit(["passed": false, "exitCode": 2, "message": "無法建立獨立測試資料夾。", "systemIntegrationVerified": false])
            return 2
        }
        defer { try? manager.removeItem(at: temporary) }

        let resources = AppPaths.resources
        let assets: [String: Bool] = [
            "chineseDictionary": manager.fileExists(atPath: resources.appendingPathComponent("Data/data.txt").path),
            "traditionalSupplement": manager.fileExists(atPath: resources.appendingPathComponent("Data/SupplementalTraditional.tsv").path),
            "englishDictionary": manager.fileExists(atPath: resources.appendingPathComponent("English/words.tsv").path),
            "aiPythonExecutable": manager.isExecutableFile(atPath: resources.appendingPathComponent("AI/Python/bin/python3").path),
            "aiScorer": manager.fileExists(atPath: resources.appendingPathComponent("AI/reranker.py").path),
            "aiModel": manager.fileExists(atPath: resources.appendingPathComponent("AI/model/model.safetensors").path),
            "aiTokenizer": manager.fileExists(atPath: resources.appendingPathComponent("AI/model/tokenizer.json").path),
        ]
        var settings = IMESettings()
        let defaultSpacesOff = !settings.autoSpaceBetweenChineseAndEnglish && !settings.spaceAfterEnglishCompletion
        settings.llmRerankerEnabled = false
        settings.englishUsageMemoryEnabled = false
        settings.chineseSelectionMemoryEnabled = false
        settings.sentenceMemoryEnabled = false
        let composer = IMEComposer(settings: settings, userDirectory: temporary)
        var output = ""
        composer.onCommit = { output += $0 }
        func typeSample() {
            for key in "su3cl3Hello" { _ = composer.handle(KeyStroke(.text(String(key)))) }
            _ = composer.handle(KeyStroke(.enter))
        }
        typeSample()
        let defaultResult = output
        output = ""
        composer.settings.autoSpaceBetweenChineseAndEnglish = true
        typeSample()
        let enabledResult = output
        composer.settings.autoSpaceBetweenChineseAndEnglish = false
        var phraseChecks:[String:Bool]=[:]
        for (keys,expected) in [("u3ru/ ","已經"),("ru xm4","機率"),("283","打"),("u3s ","你"),("284e94","大概"),("56e03","質感"),("204e03rm,6","但感覺")] {
            composer.cancel();output=""
            for key in keys {_=composer.handle(KeyStroke(.text(String(key))))}
            _=composer.handle(KeyStroke(.enter))
            phraseChecks[expected]=output == expected
        }
        for (keys, expected) in [("on ", "on "), ("on the table", "on the table"), ("turn on ", "turn on "), ("it's", "it's"), ("a ", "a "), ("in a something", "in a something"), ("hello.", "hello."), ("hi,", "hi,"), (", next", ", next"), ("hi, next", "hi, next"), ("it's?", "it's?"), ("su3cl3!", "你好！")] {
            composer.cancel()
            output = ""
            for key in keys { _ = composer.handle(KeyStroke(.text(String(key)))) }
            let markedOrCommitted = output + composer.snapshot.text
            _ = composer.handle(KeyStroke(.enter))
            phraseChecks[keys] = markedOrCommitted == expected && output == expected
        }
        composer.cancel()
        output = ""
        _ = composer.handle(KeyStroke(.text("?"), keyCode: 44, shift: true))
        let questionChoices = composer.snapshot.candidates.map(\.text)
        _ = composer.handle(KeyStroke(.text("2")))
        _ = composer.handle(KeyStroke(.enter))
        phraseChecks["questionWidthMenu"] = questionChoices == ["?", "？"] && output == "？"
        composer.cancel()
        output = ""
        for key in "suc3l3su3cl3" { _ = composer.handle(KeyStroke(.text(String(key)))) }
        phraseChecks["resumeChineseBeforeEnter"] = output.isEmpty && composer.snapshot.text.hasSuffix("你好")
        for (key, code, expected) in [("<", UInt16(43), "、"), (">", UInt16(47), "⋯⋯")] {
            composer.cancel()
            output = ""
            _ = composer.handle(KeyStroke(.text(key), keyCode: code, shift: true))
            _ = composer.handle(KeyStroke(.down))
            _ = composer.handle(KeyStroke(.text("2")))
            _ = composer.handle(KeyStroke(.enter))
            phraseChecks["punctuation-" + expected] = output == expected
        }
        let editingKeys:[(UInt16,NSEvent.ModifierFlags,String,KeyAction)] = [
            (51, [], "\u{7f}", .backspace), (51, .function, "\u{7f}", .deleteForward),
            (117, .function, "\u{f728}", .deleteForward), (117, [], "\u{f728}", .deleteForward),
            (50, [], "`", .text("`")), (50, .shift, "~", .text("~")),
            (36, .shift, "\r", .enter), (76, .shift, "\u{3}", .enter)
        ]
        for (code, flags, text, expected) in editingKeys {
            let event=NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:flags,timestamp:0,
                windowNumber:0,context:nil,characters:text,charactersIgnoringModifiers:text,isARepeat:false,keyCode:code)
            let stroke=event.flatMap {HeKeyEventAdapter.stroke(from:$0,settings:settings)}
            phraseChecks["editing-\(code)-\(flags.rawValue)"] = stroke?.action == expected && stroke?.shift == flags.contains(.shift)
        }
        // Drive actual NSEvent translation for the reported Shift keys.
        for (key, code, initial, replacement) in [
            ("{", UInt16(33), "『", "「"), ("}", 30, "』", "」"),
            ("|", 42, "｜", "＼"), (":", 41, "：", "；"), ("\"", 39, "“", "”"),
            ("!", 18, "！", "１"), ("@", 19, "＠", "２"), ("#", 20, "＃", "３"),
            ("$", 21, "＄", "４"), ("%", 23, "％", "５"), ("^", 22, "＾", "６"),
            ("&", 26, "＆", "７"), ("*", 28, "＊", "８"), ("(", 25, "（", "９"),
            (")", 29, "）", "０"), ("_", 27, "＿", "——"), ("=", 24, "＝", "＋"), ("+", 24, "＋", "＝")
        ] {
            composer.cancel(); output = ""
            for key in "su3cl3" { _ = composer.handle(KeyStroke(.text(String(key)))) }
            let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: key == "=" ? [] : .shift,
                timestamp: 0, windowNumber: 0, context: nil, characters: key,
                charactersIgnoringModifiers: key, isARepeat: false, keyCode: code)
            if let event, let stroke = HeKeyEventAdapter.stroke(from: event, settings: settings) {
                _ = composer.handle(stroke)
                let marked = composer.snapshot.text
                _ = composer.handle(KeyStroke(.down))
                let choices = composer.snapshot.candidates.map(\.text)
                _ = composer.handle(KeyStroke(.text("2")))
                _ = composer.handle(KeyStroke(.enter))
                phraseChecks["macShiftSymbol-" + String(code) + "-" + key] = marked == "你好" + initial
                    && choices.first == initial && choices.dropFirst().first == replacement
                    && output == "你好" + replacement
            } else { phraseChecks["macShiftSymbol-" + String(code) + "-" + key] = false }
        }
        // Width replacement uses actual AppKit key translation, including
        // English and Chinese prefixes and both punctuation preferences.
        for (key, code, half, full) in [(":", UInt16(41), ":", "："), ("(", 25, "(", "（"), (")", 29, ")", "）")] {
            for prefix in ["", "hello", "su3cl3"] {
                for halfWidth in [false, true] {
                    composer.cancel(); output = ""
                    composer.settings.halfWidthPunctuation = halfWidth
                    for key in prefix { _ = composer.handle(KeyStroke(.text(String(key)))) }
                    let before = composer.snapshot.text
                    let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .shift,
                        timestamp: 0, windowNumber: 0, context: nil, characters: key,
                        charactersIgnoringModifiers: key, isARepeat: false, keyCode: code)
                    let check = "symbolWidth-\(key)-\(prefix)-\(halfWidth)"
                    guard let event, let stroke = HeKeyEventAdapter.stroke(from: event, settings: composer.settings) else {
                        phraseChecks[check] = false; continue
                    }
                    _ = composer.handle(stroke)
                    let current = String(composer.snapshot.text.dropFirst(before.count))
                    _ = composer.handle(KeyStroke(.down))
                    let currentFirst = composer.snapshot.candidates.first?.text == current
                    let other = current == half ? full : half
                    guard let candidate = composer.snapshot.candidates.first(where: { $0.text == other }) else {
                        phraseChecks[check] = false; continue
                    }
                    composer.chooseCandidate(id: candidate.id)
                    _ = composer.handle(KeyStroke(.down))
                    let reopened = composer.snapshot.candidates.first?.text == other
                        && composer.snapshot.candidates.contains { $0.text == current }
                    _ = composer.handle(KeyStroke(.escape))
                    _ = composer.handle(KeyStroke(.enter))
                    phraseChecks[check] = currentFirst && reopened && output == before + other
                }
            }
        }
        composer.settings.halfWidthPunctuation = false
        composer.cancel()
        for key in "u3ru/" {_=composer.handle(KeyStroke(.text(String(key))))}
        _=composer.handle(KeyStroke(.down))
        phraseChecks["pendingFirstToneWholePhraseCandidate"] = composer.snapshot.candidates.contains {$0.text == "已經"}
        composer.cancel()
        for (simplified, expected) in [(false, "國"), (true, "国")] {
            composer.settings.simplifiedOutput = simplified
            output = ""
            for key in "eji6" { _ = composer.handle(KeyStroke(.text(String(key)))) }
            _ = composer.handle(KeyStroke(.down))
            let source = composer.engine.candidates().first { $0.text == (simplified ? "國" : "国") }
            let candidate = source.flatMap { raw in composer.snapshot.candidates.first { $0.id == raw.index } }
            if let candidate { composer.chooseCandidate(id: candidate.id) }
            let composition = composer.snapshot.text
            composer.commitForHost()
            phraseChecks[simplified ? "simplifiedOutput" : "traditionalOutput"] =
                candidate?.text == expected && composition == expected && output == expected
        }
        let corePassed = composer.engine.isReady && defaultSpacesOff && defaultResult == "你好Hello" && enabledResult == "你好 Hello" && phraseChecks.values.allSatisfy {$0}
        let appResources = Bundle.main.resourceURL?.standardizedFileURL.path
        let resolved = resources.standardizedFileURL.path
        let resourcesInsideApp = appResources.map { resolved == $0 || resolved.hasPrefix($0 + "/") } ?? false
        let passed = corePassed && resourcesInsideApp && assets.values.allSatisfy { $0 }
        let status: Int32 = passed ? 0 : 1
        HeInputSourceRegistration.emit([
            "passed": passed, "exitCode": Int(status), "corePassed": corePassed,
            "engineReady": composer.engine.isReady, "defaultSpacesOff": defaultSpacesOff,
            "defaultMixedOutput": defaultResult, "enabledSpacingOutput": enabledResult,
            "phraseChecks":phraseChecks,
            "assets": assets, "resourcesInsideApp": resourcesInsideApp,
            "resourceLocation": resourcesInsideApp ? String(resolved.dropFirst((appResources?.count ?? 0) + 1)) : "outside-app",
            "personalSettingsLoaded": false, "modelInferenceVerified": false, "systemIntegrationVerified": false,
        ])
        return status
    }
}

@MainActor
final class HeAppDelegate: NSObject, NSApplicationDelegate {
    private let arguments: [String]
    private var inputServer: IMKServer?
    init(arguments: [String]) { self.arguments = arguments }
    func applicationDidFinishLaunching(_ notification: Notification) {
        let controller = HeApplicationController.shared
        controller.installMainMenu()
        inputServer = IMKServer(name: HeInputSourceRegistration.connectionName, bundleIdentifier: HeInputSourceRegistration.bundleIdentifier)
        let center = DistributedNotificationCenter.default()
        center.addObserver(self, selector: #selector(openPreferences), name: .init("local.eggime.showPreferences"), object: HeInputSourceRegistration.bundleIdentifier, suspensionBehavior: .deliverImmediately)
        center.addObserver(self, selector: #selector(openDemo), name: .init("local.eggime.showDemo"), object: HeInputSourceRegistration.bundleIdentifier, suspensionBehavior: .deliverImmediately)
        if arguments.contains("--preferences") { controller.showPreferences(nil) }
        if arguments.contains("--demo") { controller.showDemo(nil) }
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { HeApplicationController.shared.showPreferences(nil) }
        return true
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    func applicationWillTerminate(_ notification: Notification) {
        HeApplicationController.shared.stop(); DistributedNotificationCenter.default().removeObserver(self)
    }
    @objc private func openPreferences(_ notification: Notification) { HeApplicationController.shared.showPreferences(nil) }
    @objc private func openDemo(_ notification: Notification) { HeApplicationController.shared.showDemo(nil) }
}

let arguments = CommandLine.arguments
if arguments.contains("--help") {
    print("蛋注音 EggIME\n  --preferences  開啟偏好設定\n  --demo         開啟獨立試打視窗\n  --status       查看蛋注音的系統輸入來源狀態\n  --register     註冊並啟用本 .app，不切換目前輸入來源\n  --self-check   不開視窗，檢查詞庫、模型檔與混合輸入（0 通過／1 未通過／2 無法測試）\n  --version      顯示版本")
    exit(0)
}
if arguments.contains("--update-source-check") || arguments.contains("--update-download-check") {
    Task {
        do {
            var request = URLRequest(url: URL(string: "https://api.github.com/repos/J030104/EggIME/releases/latest")!)
            request.timeoutInterval = 30; request.cachePolicy = .reloadIgnoringLocalCacheData
            request.setValue("EggIME-Updater", forHTTPHeaderField: "User-Agent")
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw UpdateError.download }
            let release = try JSONDecoder().decode(GitHubRelease.self, from: data)
            let asset = try release.verifiedAsset()
            var result: [String: Any] = ["passed": true, "tag": release.tag_name, "asset": asset.name, "installed": false]
            if arguments.contains("--update-download-check") {
                let folder = try await UpdatePackage.prepare(release, asset: asset, bundle: .main, resources: AppPaths.resources)
                result["preparedPackage"] = folder.path
            }
            HeInputSourceRegistration.emit(result); exit(0)
        } catch { HeInputSourceRegistration.emit(["passed": false, "error": error.localizedDescription]); exit(1) }
    }
    dispatchMain()
}
if arguments.contains("--version") { print(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.2.0"); exit(0) }
if arguments.contains("--input-menu-check") { exit(MainActor.assumeIsolated { HeSelfCheck.inputMenuActions() }) }
if arguments.contains("--updater-ui-check") { exit(MainActor.assumeIsolated { GitHubUpdater.checkInterface() }) }
if arguments.contains("--self-check") { exit(HeSelfCheck.run()) }
if arguments.contains("--editor-check") { exit(MainActor.assumeIsolated { HeSelfCheck.editor() }) }
if arguments.contains("--preferences-check") { exit(MainActor.assumeIsolated { HeSelfCheck.preferences() }) }
if arguments.contains("--status") { HeInputSourceRegistration.emit(HeInputSourceRegistration.status()); exit(0) }
if arguments.contains("--register") {
    let result = HeInputSourceRegistration.register()
    if result == 0, !arguments.contains("--managed-update"),
       let current = Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String {
        let history = InstallHistory()
        if let index = arguments.firstIndex(of:"--previous-version"), index + 1 < arguments.count {
            let previous = arguments[index + 1]
            if previous == "none" { history.seed(current:current, installed:true) }
            else if previous.range(of:#"^[0-9]+(\.[0-9]+)+$"#, options:.regularExpression) != nil {
                history.record(from:previous,to:current,result:"手動安裝完成")
            }
        } else { history.seed(current:current) }
    }
    exit(result)
}
if arguments.contains("--preferences") || arguments.contains("--demo") {
    let running = NSRunningApplication.runningApplications(withBundleIdentifier: HeInputSourceRegistration.bundleIdentifier).contains { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }
    if running {
        let name = arguments.contains("--demo") ? "local.eggime.showDemo" : "local.eggime.showPreferences"
        DistributedNotificationCenter.default().postNotificationName(.init(name), object: HeInputSourceRegistration.bundleIdentifier, userInfo: nil, deliverImmediately: true)
        exit(0)
    }
}
MainActor.assumeIsolated {
    let application = NSApplication.shared
    application.setActivationPolicy(.accessory)
    let appDelegate = HeAppDelegate(arguments: arguments)
    application.delegate = appDelegate
    withExtendedLifetime(appDelegate) { application.run() }
}
