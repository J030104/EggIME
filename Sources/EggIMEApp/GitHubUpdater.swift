import AppKit
import Carbon
import EggIMECore

@MainActor
final class GitHubUpdater {
    static let shared = GitHubUpdater()
    private var helper: Process?

    private static func process(checkOnly: Bool) -> Process {
        let process = Process()
        process.executableURL = Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/EggIMEUpdater")
        process.arguments = [Bundle.main.bundlePath, AppPaths.resources.path, checkOnly ? "check" : "interactive"]
        return process
    }

    static func checkInterface() -> Int32 {
        let process = process(checkOnly: true)
        do { try process.run(); process.waitUntilExit(); return process.terminationStatus }
        catch { print(error); return 1 }
    }

    func check() {
        if let helper, helper.isRunning {
            NSRunningApplication(processIdentifier: helper.processIdentifier)?.activate(options: [])
            return
        }
        // Only this private pipe can ask the input method to exit. The helper
        // remains in charge of the same window while the app is replaced.
        let process = Self.process(checkOnly: false)
        let request = Pipe(), response = Pipe()
        process.standardOutput = request
        process.standardInput = response
        do { try process.run() }
        catch {
            let alert = NSAlert(error: error)
            alert.messageText = "無法開啟更新視窗，尚未變更輸入法"
            alert.runModal()
            return
        }
        helper = process
        DispatchQueue.global().async {
            let signal = request.fileHandleForReading.readData(ofLength: 1)
            guard signal == Data([1]) else { return }
            Task { @MainActor in
                guard process.isRunning else { return }
                defer { try? response.fileHandleForWriting.close() }
                HeApplicationController.shared.activeInputController?.flushForUserInterface()
                let current = TISCopyCurrentKeyboardInputSource().takeRetainedValue()
                let id = TISGetInputSourceProperty(current, kTISPropertyInputSourceID).map {
                    Unmanaged<CFString>.fromOpaque($0).takeUnretainedValue() as String
                } ?? ""
                let restore = id.hasPrefix(HeInputSourceRegistration.bundleIdentifier + ".") ? id : "-"
                if restore != "-" {
                    guard let ascii = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
                          TISSelectInputSource(ascii) == noErr else { return }
                }
                do { try response.fileHandleForWriting.write(contentsOf: Data((restore + "\n").utf8)) }
                catch { if restore != "-" { TISSelectInputSource(current) }; return }
                HeApplicationController.shared.stop()
                // Terminate only this confirmed session, outside the IMK menu callback.
                exit(0)
            }
        }
    }
}
