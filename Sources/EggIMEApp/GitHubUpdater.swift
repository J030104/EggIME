import AppKit
import Carbon
import CryptoKit
import EggIMECore

@MainActor
final class GitHubUpdater {
    static let shared = GitHubUpdater()
    private var busy = false
    private var progress: NSAlert?

    func check() {
        guard !busy else { return }
        busy = true
        showProgress("正在檢查 GitHub 更新…")
        Task {
            defer { busy = false; progress?.window.close(); progress = nil }
            do {
                var request = URLRequest(url: URL(string: "https://api.github.com/repos/J030104/EggIME/releases/latest")!)
                request.timeoutInterval = 30
                request.cachePolicy = .reloadIgnoringLocalCacheData
                request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
                request.setValue("EggIME-Updater", forHTTPHeaderField: "User-Agent")
                let (data, response) = try await URLSession.shared.data(for: request)
                guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw UpdateError.download }
                let release = try JSONDecoder().decode(GitHubRelease.self, from: data)
                let asset = try release.verifiedAsset()
                let current = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
                let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"
                progress?.window.close()
                guard release.isNewer(version: current, build: build) else {
                    alert("已是最新版本", "目前版本 \(current)；GitHub 正式版本 \(release.tag_name)。").runModal()
                    return
                }
                let prompt = alert("發現更新 \(release.tag_name)", "目前版本 \(current)。下載大小約 \(asset.size / 1_000_000) MB。下載並驗證後，可安裝更新；原有設定與詞彙會保留。")
                prompt.addButton(withTitle: "下載更新")
                prompt.addButton(withTitle: "取消")
                guard prompt.runModal() == .alertFirstButtonReturn else { return }
                showProgress("正在下載並驗證更新，請稍候…")
                let folder = try await Task.detached { try await Self.prepare(release, asset: asset) }.value
                progress?.window.close()
                let install = alert("更新已準備完成", "安裝時將切換至系統英文輸入來源並結束蛋注音。安裝程式會備份舊版；完成後請從輸入來源選單選取蛋注音。")
                install.addButton(withTitle: "安裝並結束蛋注音")
                install.addButton(withTitle: "稍後")
                if install.runModal() == .alertFirstButtonReturn {
                    HeApplicationController.shared.activeInputController?.flushForUserInterface()
                    guard let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(), TISSelectInputSource(source) == noErr else { throw UpdateError.package }
                    guard NSWorkspace.shared.open(folder.appendingPathComponent("install.command")) else { throw UpdateError.package }
                    NSApp.terminate(nil)
                } else { NSWorkspace.shared.activateFileViewerSelecting([folder]) }
            } catch {
                progress?.window.close()
                alert("無法完成更新", error.localizedDescription).runModal()
            }
        }
    }
    private func alert(_ title: String, _ message: String) -> NSAlert {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert(); alert.messageText = title; alert.informativeText = message
        return alert
    }
    private func showProgress(_ title: String) {
        progress?.window.close()
        let panel = alert(title, "更新來源：github.com/J030104/EggIME")
        panel.window.makeKeyAndOrderFront(nil)
        progress = panel
    }
    /// Runs only in a separate verification process. It observes and dismisses
    /// this process's own update dialogs without accessibility automation,
    /// downloading an update, or changing the installed input method.
    static func checkInterface() -> Int32 {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        let updater = GitHubUpdater()
        var checks = ["firstProgressVisible": false, "secondProgressVisible": false,
                      "firstResultVisible": false, "secondResultVisible": false,
                      "cancelledBothResults": false, "busyCleared": false, "noWindowsLeft": false]
        var attempts = 0
        var dismissed = 0
        var timedOut = false
        let deadline = Date().addingTimeInterval(45)
        func views(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(views) }
        func start() {
            updater.check()
            attempts += 1
            checks[attempts == 1 ? "firstProgressVisible" : "secondProgressVisible"] = updater.progress?.window.isVisible == true
        }
        func stop() {
            NSApp.stop(nil)
            if let event = NSEvent.otherEvent(with: .applicationDefined, location: .zero, modifierFlags: [],
                timestamp: 0, windowNumber: 0, context: nil, subtype: 0, data1: 0, data2: 0) {
                NSApp.postEvent(event, atStart: true)
            }
        }
        let timer = Timer(timeInterval: 0.05, repeats: true) { _ in
            MainActor.assumeIsolated {
                if Date() > deadline {
                    timedOut = true
                    if NSApp.modalWindow != nil { NSApp.abortModal() }
                    updater.progress?.window.close()
                    stop()
                    return
                }
                if let window = NSApp.modalWindow, let content = window.contentView {
                    let controls = views(content)
                    let labels = controls.compactMap { ($0 as? NSTextField)?.stringValue }
                    let validResult = labels.contains { $0.hasPrefix("發現更新 ") || $0 == "已是最新版本" }
                    checks[dismissed == 0 ? "firstResultVisible" : "secondResultVisible"] = validResult && window.isVisible
                    let buttons = controls.compactMap { $0 as? NSButton }
                    // Never press the download/install action during this check.
                    if let cancel = buttons.first(where: { $0.title == "取消" }) ?? buttons.first(where: { ["好", "OK"].contains($0.title) }) {
                        dismissed += 1
                        cancel.performClick(nil)
                    }
                    return
                }
                if dismissed == 1 && !updater.busy && attempts == 1 { start() }
                if dismissed == 2 && !updater.busy {
                    checks["cancelledBothResults"] = true
                    checks["busyCleared"] = true
                    checks["noWindowsLeft"] = !NSApp.windows.contains { $0.isVisible }
                    stop()
                }
            }
        }
        RunLoop.main.add(timer, forMode: .default)
        RunLoop.main.add(timer, forMode: .modalPanel)
        start()
        NSApp.run()
        timer.invalidate()
        let passed = !timedOut && checks.values.allSatisfy { $0 }
        HeInputSourceRegistration.emit(["passed": passed, "checks": checks, "timedOut": timedOut,
            "attempts": attempts, "dismissed": dismissed, "installed": false,
            "physicalSystemMenuClicked": false, "personalSettingsLoaded": false])
        return passed ? 0 : 1
    }
    nonisolated static func run(_ executable: String, _ arguments: [String]) throws {
        let process = Process(); process.executableURL = URL(fileURLWithPath: executable); process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice; process.standardError = FileHandle.standardError
        try process.run(); process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw NSError(domain: "EggIMEUpdater", code: Int(process.terminationStatus), userInfo: [NSLocalizedDescriptionKey: "安裝包驗證失敗（\(URL(fileURLWithPath: executable).lastPathComponent)，代碼 \(process.terminationStatus)）。"]) }
    }
    nonisolated static func prepare(_ release: GitHubRelease, asset: GitHubRelease.Asset) async throws -> URL {
        let manager = FileManager.default
        let root = manager.urls(for: .downloadsDirectory, in: .userDomainMask)[0].appendingPathComponent("EggIME-update-\(UUID().uuidString)")
        try manager.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        var ready = false
        defer { if !ready { try? manager.removeItem(at: root) } }
        var request = URLRequest(url: asset.browser_download_url); request.timeoutInterval = 600
        let (temporary, response) = try await URLSession.shared.download(for: request)
        defer { try? manager.removeItem(at: temporary) }
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw UpdateError.download }
        let file = try FileHandle(forReadingFrom: temporary); defer { try? file.close() }
        var hash = SHA256(); var count: Int64 = 0
        while let data = try file.read(upToCount: 1_048_576), !data.isEmpty { hash.update(data: data); count += Int64(data.count) }
        let digest = "sha256:" + hash.finalize().map { String(format: "%02x", $0) }.joined()
        guard digest == asset.digest, count == asset.size else { throw UpdateError.checksum }
        // Check paths and symlink targets before ditto writes anything.
        let archive = root.appendingPathComponent("update.zip"); try manager.moveItem(at: temporary, to: archive)
        guard let validator = Bundle.main.url(forResource: "validate-update", withExtension: "py"),
              let installer = Bundle.main.url(forResource: "update-install", withExtension: "sh") else { throw NSError(domain: "EggIMEUpdater", code: 2, userInfo: [NSLocalizedDescriptionKey: "本機更新驗證工具未完整打包。"]) }
        try run(AppPaths.resources.appendingPathComponent("AI/Python/bin/python3").path, ["-I", "-S", validator.path, archive.path])
        try run("/usr/bin/ditto", ["-x", "-k", archive.path, root.path])
        let app = root.appendingPathComponent("EggIME.app")
        let infoData = try Data(contentsOf: app.appendingPathComponent("Contents/Info.plist"))
        guard let info = try PropertyListSerialization.propertyList(from: infoData, format: nil) as? [String: Any],
              info["CFBundleIdentifier"] as? String == "local.eggime.inputmethod.EggIME",
              info["CFBundleShortVersionString"] as? String == release.version,
              release.build == nil || info["CFBundleVersion"] as? String == release.build else {
            throw NSError(domain: "EggIMEUpdater", code: 1, userInfo: [NSLocalizedDescriptionKey: "下載的 App 識別或版本不符合 GitHub 發布資料。"])
        }
        if let minimum = info["LSMinimumSystemVersion"] as? String {
            let parts = minimum.split(separator: ".").compactMap { Int($0) }
            guard !parts.isEmpty, ProcessInfo.processInfo.isOperatingSystemAtLeast(OperatingSystemVersion(majorVersion: parts[0], minorVersion: parts.count > 1 ? parts[1] : 0, patchVersion: parts.count > 2 ? parts[2] : 0)) else { throw NSError(domain: "EggIMEUpdater", code: 3, userInfo: [NSLocalizedDescriptionKey: "此更新需要 macOS \(minimum) 或更新版本。"]) }
        }
        try run("/usr/bin/lipo", [app.appendingPathComponent("Contents/MacOS/EggIME").path, "-verify_arch", "arm64"])
        try run("/usr/bin/codesign", ["--verify", "--deep", "--strict", app.path])
        // Always run our bundled installer, never a script from the downloaded ZIP.
        let command = root.appendingPathComponent("install.command")
        if manager.fileExists(atPath: command.path) { try manager.removeItem(at: command) }
        try manager.copyItem(at: installer, to: command)
        try manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: command.path)
        try manager.removeItem(at: archive)
        ready = true
        return root
    }
}
