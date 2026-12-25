import AppKit
import EggIMECore

@MainActor
final class UpdateWindow: NSObject, NSWindowDelegate, NSApplicationDelegate {
    let window = NSWindow(contentRect:NSRect(x:0,y:0,width:514,height:324),
                          styleMask:[.titled,.closable],backing:.buffered,defer:false)
    let tabs = NSSegmentedControl(labels:["軟體更新","版本管理","安裝紀錄"],trackingMode:.selectOne,target:nil,action:nil)
    let title = NSTextField(labelWithString:"")
    let detail = NSTextField(wrappingLabelWithString:"")
    let bar = NSProgressIndicator()
    let status = NSTextField(labelWithString:"")
    let primary = NSButton(title:"完成",target:nil,action:nil)
    let secondary = NSButton(title:"",target:nil,action:nil)
    let picker = NSPopUpButton()
    let keep = NSPopUpButton()
    let hint = NSTextField(labelWithString:"手動保留的版本不會自動移除。")
    let label = NSTextField(labelWithString:"自動保留")
    let scroll = NSScrollView()
    let text = NSTextView()
    let store = SavedVersions()
    let history = InstallHistory()
    let defaults = UserDefaults(suiteName:"local.eggime.updates")!
    var releases: [GitHubRelease] = []
    var saved: [SavedVersions.Entry] = []
    var problem = ""
    var busy = false
    var lastPercent = -1
    var old = ""
    var build = ""
    var bundle: Bundle!
    var resources: URL!
    var checkOnly = false
    var latest: GitHubRelease?
    func place(_ view:NSView,_ x:CGFloat,_ y:CGFloat,_ w:CGFloat,_ h:CGFloat) {
        view.frame = NSRect(x:x,y:y,width:w,height:h)
        window.contentView!.addSubview(view)
    }
    func open() {
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.title = "蛋注音  ·  v" + old
        window.center()
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        tabs.target = self; tabs.action = #selector(page); tabs.selectedSegment = 0
        tabs.segmentDistribution = .fillEqually
        place(tabs,77,270,360,30)
        title.font = .systemFont(ofSize:21,weight:.semibold)
        place(title,30,213,454,34)
        detail.font = .systemFont(ofSize:14)
        detail.textColor = .secondaryLabelColor
        place(detail,30,142,454,66)
        bar.style = .bar; bar.maxValue = 100
        place(bar,30,119,454,16)
        status.font = .monospacedDigitSystemFont(ofSize:12,weight:.regular)
        status.textColor = .secondaryLabelColor
        place(status,30,88,454,24)
        for button in [primary,secondary] { button.bezelStyle = .rounded; button.target = self }
        primary.action = #selector(proceed); secondary.action = #selector(other)
        place(primary,349,22,141,36); place(secondary,210,22,135,36)
        picker.target = self; picker.action = #selector(choice)
        place(picker,27,165,460,32)
        place(hint,30,78,455,22); hint.textColor = .secondaryLabelColor
        place(label,30,113,70,22); place(keep,100,110,142,30)
        keep.addItems(withTitles:["不保留","最近 1 版","最近 2 版","最近 3 版","最近 4 版","最近 5 版"])
        keep.selectItem(at:min(5,max(0,defaults.integer(forKey:"keep"))))
        keep.target = self; keep.action = #selector(retention)
        scroll.hasVerticalScroller = true
        text.isEditable = false; text.font = .systemFont(ofSize:13)
        text.isVerticallyResizable = true; text.autoresizingMask = [.width]
        text.textContainer?.widthTracksTextView = true
        text.textContainerInset = NSSize(width:6,height:8)
        scroll.documentView = text
        place(scroll,28,68,458,176)
        text.frame = scroll.contentView.bounds
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps:true)
        load()
    }
    func windowWillClose(_ notification:Notification) { NSApp.terminate(nil) }
    func applicationShouldTerminate(_ sender:NSApplication) -> NSApplication.TerminateReply { busy ? .terminateCancel : .terminateNow }
    func layout(_ working:Bool = false) {
        busy = working
        tabs.isEnabled = !working
        window.standardWindowButton(.closeButton)?.isEnabled = !working
        let historyPage = !working && tabs.selectedSegment == 2
        let versions = !working && tabs.selectedSegment == 1
        scroll.isHidden = !historyPage
        for view in [picker,keep,label,hint] { view.isHidden = !versions }
        for view in [bar,detail,status] { view.isHidden = versions || historyPage }
        title.isHidden = historyPage
        bar.isHidden = !working
        bar.stopAnimation(nil); bar.isIndeterminate = false
        primary.isHidden = working; secondary.isHidden = true
        primary.isEnabled = true
        primary.title = "完成"
        status.stringValue = ""
        if !working { bar.doubleValue = 0 }
    }
    func load() {
        layout(true); title.stringValue = "正在檢查更新"
        detail.stringValue = "正在核對 GitHub 的正式版本。"
        bar.isIndeterminate = true; bar.startAnimation(nil)
        Task {
            do {
                async let all = Self.fetch("releases?per_page=100", [GitHubRelease].self)
                let release = try await Self.fetch("releases/latest", GitHubRelease.self)
                _ = try release.verifiedAsset()
                latest = release
                releases = ((try? await all) ?? [release]).filter { (try? $0.verifiedAsset()) != nil }
                problem = ""
            } catch { problem = error.localizedDescription }
            page()
            if checkOnly {
                let ok = window.isVisible && !busy && latest != nil && title.stringValue != ""
                tabs.selectedSegment = 1; page()
                let versionsOK = !picker.isHidden && picker.numberOfItems > 0
                tabs.selectedSegment = 2; page()
                print("{\"passed\":\(ok && versionsOK && !scroll.isHidden),\"installed\":false}")
                exit(ok && versionsOK && !scroll.isHidden ? 0 : 1)
            }
        }
    }
    static func fetch<T:Decodable>(_ path:String,_ type:T.Type) async throws -> T {
        var request = URLRequest(url: URL(string:"https://api.github.com/repos/J030104/EggIME/" + path)!)
        request.timeoutInterval = 20
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("EggIME-Updater",forHTTPHeaderField:"User-Agent")
        let (data,response) = try await URLSession.shared.data(for:request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw UpdateError.download }
        return try JSONDecoder().decode(type,from:data)
    }
    @objc func page() {
        layout()
        switch tabs.selectedSegment {
        case 1:
            saved = store.list()
            picker.removeAllItems()
            for item in saved { picker.addItem(withTitle:"本機  ·  v\(item.version)  (\(item.build))  ·  " + (item.pinned ? "手動保留" : "自動保留")) }
            for release in releases {
                if let asset = try? release.verifiedAsset() {
                    picker.addItem(withTitle:"GitHub  ·  \(release.tag_name)  ·  \(asset.size / 1_000_000) MB")
                }
            }
            choice()
        case 2:
            text.string = history.lines().joined(separator:"\n\n")
            text.scrollToBeginningOfDocument(nil)
        default:
            if let latest, let asset = try? latest.verifiedAsset() {
                let update = latest.isNewer(version:old,build:build)
                title.stringValue = update ? "可更新至 \(latest.tag_name)" : "已是最新版本"
                detail.stringValue = update ? "安裝時會短暫切到英文，完成後自動切回。設定和詞彙會保留。此版本未經 Apple 公證，macOS 可能要求你確認。" : "目前使用 v\(old)。你可以在「版本管理」下載其他版本或切換至已保留的版本。"
                status.stringValue = update ? "GitHub  ·  \(asset.size / 1_000_000) MB  ·  \(keep.titleOfSelectedItem ?? "")" : "GitHub  ·  \(latest.tag_name)"
                if update { primary.title = "下載並安裝" }
            } else {
                title.stringValue = "暫時無法檢查更新"
                detail.stringValue = problem + " 仍可從版本管理選擇本機版本。"
                primary.title = "重試"
            }
        }
    }
    @objc func choice() {
        let i = picker.indexOfSelectedItem
        guard i >= 0 else { title.stringValue = "暫無可用版本"; secondary.isHidden = true; return }
        let local = i < saved.count
        let version = local ? saved[i].version : releases[i-saved.count].version
        let same = local ? (version == old && saved[i].build == build) : (version == old && (releases[i-saved.count].build ?? build) == build)
        title.stringValue = same ? "目前使用 v\(old)" : "從 v\(old) 切換至 v\(version)"
        hint.stringValue = version.compare(old,options:.numeric) == .orderedAscending
            ? "切換後沿用舊版的功能與更新流程。手動保留的副本不會自動移除。"
            : "下次切換成功後套用保留數量。手動保留的副本不會自動移除。"
        hint.font = .systemFont(ofSize:12)
        primary.title = same ? "完成" : (local ? "切換版本" : "下載並安裝")
        secondary.isHidden = false
        secondary.title = local ? "移除副本" : "只下載保留"
        secondary.isEnabled = local || !saved.contains(where: { $0.version == version && $0.pinned && $0.build == (releases[i-saved.count].build ?? $0.build) })
        picker.toolTip = "切換後使用該版本的功能與更新流程。手動保留的版本不會自動移除。"
    }
    @objc func retention() {
        defaults.set(keep.indexOfSelectedItem,forKey:"keep")
        label.toolTip = "下次更新成功時套用，不影響手動保留的版本。"
    }
    @objc func other() {
        let i = picker.indexOfSelectedItem
        guard i >= 0 else { return }
        if i < saved.count {
            let alert = NSAlert()
            alert.messageText = "移除 v\(saved[i].version) 的本機副本？"
            alert.informativeText = "不影響目前安裝的版本與個人詞彙。"
            alert.addButton(withTitle:"取消"); alert.addButton(withTitle:"移除")
            alert.beginSheetModal(for:window) { [self] result in
                guard result == .alertSecondButtonReturn else { return }
                do { try store.remove(saved[i]); page() } catch { title.stringValue = "無法移除副本" }
            }
        } else { begin(saveOnly:true) }
    }
    @objc func proceed() {
        if primary.title == "重試" { load(); return }
        if primary.title == "完成" { window.close(); return }
        begin(saveOnly:false)
    }
    func updateBar(_ value:Double,_ message:String) {
        bar.isIndeterminate = false
        bar.doubleValue = value
        status.stringValue = message
    }
    func begin(saveOnly:Bool) {
        let i = picker.indexOfSelectedItem
        let local = tabs.selectedSegment == 1 && saved.indices.contains(i) ? saved[i] : nil
        let release = tabs.selectedSegment == 0 ? latest : (local == nil ? releases[i-saved.count] : nil)
        guard let version = local?.version ?? release?.version else { return }
        let count = keep.indexOfSelectedItem
        layout(true)
        lastPercent = -1
        title.stringValue = local == nil ? "正在下載 v\(version)" : "正在準備 v\(version)"
        detail.stringValue = "現在可以繼續打字。完成驗證前不會改動已安裝的版本。"
        updateBar(0,"準備中…")
        let bundle = self.bundle!, resources = self.resources!
        Task {
            var restoreID: String?
            do {
                let root: URL
                if let release {
                    let asset = try release.verifiedAsset()
                    root = try await UpdatePackage.prepare(release,asset:asset,bundle:bundle,resources:resources) { [weak self] n in
                        Task { @MainActor in
                            guard let self, self.lastPercent < 100, self.busy else { return }
                            let percent = Int(100 * n / asset.size)
                            guard percent > self.lastPercent else { return }
                            self.lastPercent = percent
                            self.updateBar(Double(percent),"\(n/1_000_000) / \(asset.size/1_000_000) MB  ·  \(percent)%")
                            if percent == 100 {
                                self.title.stringValue = "正在驗證 v\(version)"
                                self.detail.stringValue = "核對 SHA-256、解壓縮並檢查版本與程式簽章。"
                            }
                        }
                    }
                } else if let local {
                    root = try await Task.detached {
                        try Install.stage(local,bundle:bundle)
                    }.value
                } else { throw UpdateError.package }
                defer { try? FileManager.default.removeItem(at:root) }
                lastPercent = 100
                let app = root.appendingPathComponent("EggIME.app")
                if saveOnly {
                    title.stringValue = "正在保留 v\(version)"
                    try await Task.detached { try SavedVersions().save(app,pinned:true) }.value
                    finish("已保留 v\(version)","目前仍使用 v\(old)。需要時可在「版本管理」選取本機副本，按「切換版本」。",closeOnly:false)
                    return
                }
                title.stringValue = "正在安裝 v\(version)"
                detail.stringValue = "將暫時切換輸入來源。請保持登入，完成後會自動恢復。"
                updateBar(0,"準備切換版本")
                if count > 0 {
                    try await Task.detached { try SavedVersions().save(Install.target,pinned:false) }.value
                }
                let monitor = Task {
                    while !Task.isCancelled {
                        if let (n,message) = Install.steps[Install.step(root)] {
                            updateBar(n * 100 / 8,"\(Int(n)) / 8  ·  " + message)
                        }
                        try? await Task.sleep(nanoseconds:120_000_000)
                    }
                }
                defer { monitor.cancel() }
                let installer = try Install.start(root)
                while installer.isRunning && Install.step(root) != "ready" {
                    try await Task.sleep(nanoseconds:100_000_000)
                }
                if installer.isRunning {
                    let handoff = Date()
                    do {
                        restoreID = try await Task.detached { try Install.requestExit() }.value
                        try Data().write(to:root.appendingPathComponent("continue"))
                    } catch {
                        try? Data().write(to:root.appendingPathComponent("cancel"))
                        await Task.detached { installer.waitUntilExit() }.value
                        throw error
                    }
                    for _ in 0..<8 {
                        try await Task.sleep(nanoseconds:400_000_000)
                        guard installer.isRunning, Install.step(root) == "waiting" else { break }
                        Install.handleRelaunch(since:handoff)
                    }
                }
                try await Task.detached { try Install.check(installer,root:root) }.value
                monitor.cancel()
                updateBar(87.5,"7 / 8  ·  正在確認已安裝版本及輸入來源")
                guard let id = restoreID else { throw UpdateError.package }
                var active = Install.restore(id)
                if id != "-" {
                    for _ in 0..<30 {
                        if Install.matchesRunning(app) { break }
                        try await Task.sleep(nanoseconds:200_000_000)
                    }
                    active = Install.current() == id && Install.matchesRunning(app)
                }
                let installed = FileManager.default.contentsEqual(atPath:Install.target.appendingPathComponent(Install.executable).path,andPath:app.appendingPathComponent(Install.executable).path)
                guard installed else { throw Install.error("安裝後版本核對失敗。請先檢查輸入來源。") }
                history.record(from:old,to:version,result:active ? "安裝完成" : "已安裝，待啟用")
                var note = active ? (id == "-" ? "已保留先前的輸入來源。" : "已切回蛋注音，可以繼續打字。") : "請從輸入來源選擇蛋注音。若 macOS 阻擋啟動，請檢查「系統設定 → 隱私權與安全性」。"
                do { try store.trim(keeping:count) } catch { note += " 部分舊版副本未清理。" }
                window.title = "蛋注音  ·  v" + version
                finish(active ? "已切換至 v\(version)" : "v\(version) 已安裝，待啟用",note,closeOnly:true)
                bar.isHidden = false; updateBar(100,"8 / 8  ·  v\(old) → v\(version)")
            } catch {
                if let id = restoreID { _ = Install.restore(id) }
                if !saveOnly { history.record(from:old,to:version,result:"未完成") }
                finish(saveOnly ? "未能保留版本" : "未完成安裝",error.localizedDescription,closeOnly:restoreID != nil)
            }
        }
    }
    func finish(_ heading:String,_ reason:String,closeOnly:Bool) {
        tabs.selectedSegment = 0; layout()
        if closeOnly { tabs.isEnabled = false }
        title.stringValue = heading; detail.stringValue = reason
    }
}

let args = CommandLine.arguments
guard args.count == 4, let parent = Bundle(path:args[1]),
      parent.bundleIdentifier == "local.eggime.inputmethod.EggIME",
      let version = parent.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String,
      let build = parent.object(forInfoDictionaryKey:"CFBundleVersion") as? String else { exit(64) }
MainActor.assumeIsolated {
    let application = NSApplication.shared
    application.setActivationPolicy(.accessory)
    let controller = UpdateWindow()
    controller.bundle = parent; controller.resources = URL(fileURLWithPath:args[2])
    controller.old = version; controller.build = build
    controller.checkOnly = args[3] == "check"
    if !controller.checkOnly { controller.history.seed(current:controller.old) }
    application.delegate = controller
    controller.open()
    application.run()
}
