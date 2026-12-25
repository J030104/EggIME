import AppKit
import Carbon
import EggIMECore

enum Install {
    static let target = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Input Methods/EggIME.app")
    static let executable = "Contents/MacOS/EggIME"
    static let steps: [String:(Double,String)] = [
        "ready": (4,"正在切換輸入來源"),
        "waiting": (4, "正在等待舊版退出"),
        "verify": (1, "正在確認應用程式簽章"),
        "copying": (2, "正在複製新版和詞庫"),
        "staging": (3, "正在核對安裝檔案"),
        "replacing": (5, "正在切換版本"),
        "registering": (6, "正在向 macOS 註冊輸入法"),
        "installed": (7, "正在恢復輸入來源"),
        "reverted": (6, "已還原原版本")
    ]
    static func error(_ message: String) -> NSError {
        NSError(domain: "EggIME.Install", code: 1, userInfo: [NSLocalizedDescriptionKey:message])
    }
    static func step(_ root: URL) -> String {
        (try? String(contentsOf: root.appendingPathComponent("install-step"), encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }
    static func requestExit() throws -> String {
        try FileHandle.standardOutput.write(contentsOf: Data([1]))
        guard let id = readLine(), id == "-" || id.hasPrefix("local.eggime.inputmethod.EggIME.") else {
            throw error("無法暫時切換輸入來源。請切到 ABC 後重試。")
        }
        return id
    }
    // Only ask an IMK instance relaunched during this handoff to quit.
    // Never terminate an unrelated process by name or force-quit an app.
    @MainActor static func handleRelaunch(since: Date) {
        for app in NSRunningApplication.runningApplications(withBundleIdentifier:"local.eggime.inputmethod.EggIME") {
            guard let launched = app.launchDate, launched >= since,
                  app.executableURL?.standardizedFileURL == target.appendingPathComponent(executable).standardizedFileURL,
                  !app.isTerminated else { continue }
            if current().hasPrefix("local.eggime.inputmethod.EggIME.") {
                guard let ascii = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
                      TISSelectInputSource(ascii) == noErr else { return }
            }
            app.terminate()
        }
    }
    static func start(_ root: URL) throws -> Process {
        let process = Process()
        process.executableURL = URL(fileURLWithPath:"/bin/bash")
        process.arguments = [root.appendingPathComponent("install.command").path]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.standardError
        try process.run()
        return process
    }
    static func check(_ process:Process, root:URL) throws {
        process.waitUntilExit()
        switch process.terminationStatus {
        case 0: return
        case 2: throw error("舊版仍在執行。請先切到 ABC，結束其他 EggIME 程序後再試。")
        case 3: throw error(step(root) == "reverted" ? "macOS 未完成註冊，已還原原版本。請檢查「系統設定 → 隱私權與安全性」。" : "macOS 未完成註冊。請檢查「隱私權與安全性」及輸入來源。")
        default:
            let stage = steps[step(root)]?.1 ?? "準備安裝"
            throw error("更新中斷（\(stage)）。請確認可用空間及安裝權限，再重新檢查更新。")
        }
    }
    static func restore(_ id: String) -> Bool {
        if id == "-" { return true }
        let filter = [kTISPropertyInputSourceID as String: id] as CFDictionary
        guard let source = (TISCreateInputSourceList(filter,true)?.takeRetainedValue() as? [TISInputSource])?.first,
              TISSelectInputSource(source) == noErr else { return false }
        return current() == id
    }
    static func current() -> String {
        let source = TISCopyCurrentKeyboardInputSource().takeRetainedValue()
        guard let value = TISGetInputSourceProperty(source,kTISPropertyInputSourceID) else { return "" }
        return Unmanaged<CFString>.fromOpaque(value).takeUnretainedValue() as String
    }
    static func matchesRunning(_ app: URL) -> Bool {
        NSRunningApplication.runningApplications(withBundleIdentifier:"local.eggime.inputmethod.EggIME").contains {
            guard let url = $0.executableURL, url.lastPathComponent == "EggIME", !$0.isTerminated else { return false }
            return FileManager.default.contentsEqual(atPath:url.path, andPath:app.appendingPathComponent(executable).path)
        }
    }
}

extension Install {
    static func stage(_ item: SavedVersions.Entry, bundle: Bundle) throws -> URL {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("EggIME-update-" + UUID().uuidString)
        try fm.createDirectory(at:root,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
        do {
            let app = root.appendingPathComponent("EggIME.app")
            try fm.copyItem(at:item.app,to:app)
            guard let script = bundle.url(forResource:"update-install",withExtension:"sh"),
                  let info = Bundle(url:app), info.bundleIdentifier == "local.eggime.inputmethod.EggIME",
                  info.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String == item.version,
                  info.object(forInfoDictionaryKey:"CFBundleVersion") as? String == item.build else { throw UpdateError.package }
            try UpdatePackage.run("/usr/bin/codesign",["--verify","--deep","--strict",app.path])
            try fm.copyItem(at:script,to:root.appendingPathComponent("install.command"))
            return root
        } catch { try? fm.removeItem(at:root); throw error }
    }
}
