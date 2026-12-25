import Foundation
import CryptoKit

// The session serializes delegate callbacks. Move the temporary file before
// didFinishDownloadingTo returns and finish the continuation exactly once.
private final class DownloadProgress: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    let report: @Sendable (Int64) -> Void
    let destination: URL
    let continuation: CheckedContinuation<Void,Error>
    private var moveError: Error?
    private var lastPercent: Int64 = -1
    private let size: Int64
    init(_ report: @escaping @Sendable (Int64) -> Void, destination: URL, size: Int64,
         continuation: CheckedContinuation<Void,Error>) {
        self.report = report
        self.destination = destination
        self.size = size
        self.continuation = continuation
    }
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didWriteData bytesWritten: Int64, totalBytesWritten: Int64,
                    totalBytesExpectedToWrite: Int64) {
        guard totalBytesWritten <= size else { downloadTask.cancel(); return }
        let percent = totalBytesWritten * 100 / size
        if percent > lastPercent {
            lastPercent = percent
            report(totalBytesWritten)
        }
    }
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didFinishDownloadingTo location: URL) {
        do { try FileManager.default.moveItem(at:location,to:destination) }
        catch { moveError = error }
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        defer { session.finishTasksAndInvalidate() }
        if let error = error ?? moveError { continuation.resume(throwing:error); return }
        guard (task.response as? HTTPURLResponse)?.statusCode == 200 else {
            continuation.resume(throwing:UpdateError.download); return
        }
        continuation.resume()
    }
}

public enum UpdatePackage {
    public static func run(_ executable: String, _ arguments: [String]) throws {
        let process = Process(); process.executableURL = URL(fileURLWithPath: executable); process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice; process.standardError = FileHandle.standardError
        try process.run(); process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw NSError(domain: "EggIMEUpdater", code: Int(process.terminationStatus), userInfo: [NSLocalizedDescriptionKey: "安裝包驗證失敗（\(URL(fileURLWithPath: executable).lastPathComponent)，代碼 \(process.terminationStatus)）。"]) }
    }
    public static func prepare(_ release: GitHubRelease, asset: GitHubRelease.Asset, bundle: Bundle, resources: URL, progress: @escaping @Sendable (Int64) -> Void = { _ in }) async throws -> URL {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appendingPathComponent("EggIME-update-\(UUID().uuidString)")
        try manager.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        var ready = false
        defer { if !ready { try? manager.removeItem(at: root) } }
        var request = URLRequest(url: asset.browser_download_url); request.timeoutInterval = 600
        let temporary = root.appendingPathComponent("update.zip")
        try await withCheckedThrowingContinuation { continuation in
            let delegate = DownloadProgress(progress,destination:temporary,size:asset.size,continuation:continuation)
            let session = URLSession(configuration:.ephemeral,delegate:delegate,delegateQueue:nil)
            session.downloadTask(with:request).resume()
        }
        progress(asset.size)
        let file = try FileHandle(forReadingFrom: temporary); defer { try? file.close() }
        var hash = SHA256(); var count: Int64 = 0
        while let data = try file.read(upToCount: 1_048_576), !data.isEmpty { hash.update(data: data); count += Int64(data.count) }
        let digest = "sha256:" + hash.finalize().map { String(format: "%02x", $0) }.joined()
        guard digest == asset.digest, count == asset.size else { throw UpdateError.checksum }
        // Check paths and symlink targets before ditto writes anything.
        let archive = temporary
        guard let validator = bundle.url(forResource: "validate-update", withExtension: "py"),
              let installer = bundle.url(forResource: "update-install", withExtension: "sh") else { throw NSError(domain: "EggIMEUpdater", code: 2, userInfo: [NSLocalizedDescriptionKey: "本機更新驗證工具未完整打包。"]) }
        try run(resources.appendingPathComponent("AI/Python/bin/python3").path, ["-I", "-S", validator.path, archive.path])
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
