import Foundation
import Darwin

/// Owns a local, authenticated likelihood helper. Model preparation never waits for inference.
@MainActor
public final class RerankService {
    public private(set) var isAvailable = false
    public private(set) var statusDescription = "本機 AI 尚未準備"

    private let resourceDirectory: URL
    private let session: URLSession
    private var child: Process?
    private var launchID: UUID?
    private var stdoutPipe: Pipe?
    private var stderrPipe: Pipe?
    private var outputBuffer = Data()
    private var token = ""
    private var port: Int?
    private var requested = false
    private var launchAttempts = 0
    private var startupDeadline: DispatchWorkItem?
    private var recoveryWork: DispatchWorkItem?
    private var cooldownUntil = Date.distantPast
    private var currentGeneration = 0
    private var task: URLSessionDataTask?
    private var pending: (id: UUID, completion: ([Double]?) -> Void)?

    public init(resourceDirectory: URL) {
        self.resourceDirectory = resourceDirectory
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 1.5
        configuration.timeoutIntervalForResource = 1.5
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.urlCache = nil
        self.session = URLSession(configuration: configuration)
    }

    public func prepare() {
        if !requested { launchAttempts = 0 }
        requested = true
        guard child == nil, launchAttempts < 2 else { return }
        launch()
    }

    public func score(
        candidates: [String], context: String, generation: Int,
        completion: @escaping ([Double]?) -> Void
    ) {
        cancelPending()
        currentGeneration = generation
        guard isAvailable, cooldownUntil <= Date(), child?.isRunning == true,
              let port, !candidates.isEmpty, candidates.count <= 64,
              context.count <= 512,
              candidates.allSatisfy({ !$0.isEmpty && $0.count <= 256 })
        else {
            if requested && child == nil { prepare() }
            completion(nil)
            return
        }
        let payload: [String: Any] = ["sentences": candidates, "context": context]
        guard let data = try? JSONSerialization.data(withJSONObject: payload), data.count <= 131_072,
              let url = URL(string: "http://127.0.0.1:\(port)/score")
        else { completion(nil); return }
        let requestID = UUID()
        pending = (requestID, completion)
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 1.5)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.httpBody = data
        task = session.dataTask(with: request) { [weak self] data, response, error in
            Task { @MainActor [weak self] in
                guard let self, self.pending?.id == requestID else { return }
                guard self.currentGeneration == generation else {
                    self.finish(nil)
                    return
                }
                guard error == nil, (response as? HTTPURLResponse)?.statusCode == 200,
                      let data, data.count <= 65_536,
                      let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let numbers = object["scores"] as? [NSNumber],
                      numbers.count == candidates.count
                else {
                    self.enterCooldown()
                    self.finish(nil)
                    return
                }
                let values = numbers.map(\.doubleValue)
                guard values.allSatisfy(\.isFinite) else {
                    self.enterCooldown()
                    self.finish(nil)
                    return
                }
                self.finish(values)
            }
        }
        task?.resume()
    }

    public func cancel() {
        currentGeneration &+= 1
        cancelPending()
    }

    public func stop() {
        requested = false
        recoveryWork?.cancel()
        recoveryWork = nil
        startupDeadline?.cancel()
        startupDeadline = nil
        cancel()
        isAvailable = false
        statusDescription = "本機 AI 已停止"
        detachChild()
    }

    private func launch() {
        guard launchAttempts < 2 else { return }
        guard #available(macOS 26, *) else {
            isAvailable = false
            statusDescription = "本機 AI 需要 macOS 26，使用一般選字"
            return
        }
        let ai = resourceDirectory.appendingPathComponent("AI", isDirectory: true)
        let python = ai.appendingPathComponent("Python/bin/python3")
        let script = ai.appendingPathComponent("reranker.py")
        let model = ai.appendingPathComponent("model", isDirectory: true)
        guard FileManager.default.isExecutableFile(atPath: python.path),
              FileManager.default.fileExists(atPath: script.path),
              FileManager.default.fileExists(atPath: model.appendingPathComponent("model.safetensors").path)
        else {
            isAvailable = false
            statusDescription = "尚未安裝本機 AI 資源，使用一般選字"
            return
        }
        launchAttempts += 1
        let id = UUID()
        launchID = id
        port = nil
        isAvailable = false
        outputBuffer.removeAll(keepingCapacity: true)
        token = (0..<32).map { _ in String(format: "%02x", UInt8.random(in: .min ... .max)) }.joined()
        statusDescription = "本機 AI 準備中，輸入可照常使用"

        let process = Process()
        process.executableURL = python
        process.arguments = [
            "-I", "-B", script.path, "--model", model.path, "--port", "0",
            "--watch-parent", "--parent-pid", String(ProcessInfo.processInfo.processIdentifier)
        ]
        var environment = ProcessInfo.processInfo.environment
        for name in ["PYTHONPATH", "PYTHONHOME", "PYTHONSTARTUP", "PYTHONINSPECT"] {
            environment.removeValue(forKey: name)
        }
        environment["EGGIME_RERANK_TOKEN"] = token
        environment["HF_HUB_OFFLINE"] = "1"
        environment["TRANSFORMERS_OFFLINE"] = "1"
        environment["HF_HUB_DISABLE_IMPLICIT_TOKEN"] = "1"
        environment["PYTHONNOUSERSITE"] = "1"
        environment["PYTHONDONTWRITEBYTECODE"] = "1"
        process.environment = environment
        process.currentDirectoryURL = ai
        process.standardInput = FileHandle.nullDevice
        let output = Pipe()
        let errors = Pipe()
        stdoutPipe = output
        stderrPipe = errors
        process.standardOutput = output
        process.standardError = errors
        output.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty else { return }
            Task { @MainActor [weak self] in self?.receive(data, launchID: id) }
        }
        // Drain diagnostics without storing input text, secrets or unbounded output.
        errors.fileHandleForReading.readabilityHandler = { handle in _ = handle.availableData }
        process.terminationHandler = { [weak self] _ in
            Task { @MainActor [weak self] in self?.terminated(launchID: id) }
        }
        child = process
        do {
            try process.run()
        } catch {
            detachChild()
            statusDescription = "本機 AI 無法啟動，使用一般選字"
            return
        }
        let deadline = DispatchWorkItem { [weak self] in
            guard let self, self.launchID == id, !self.isAvailable else { return }
            self.statusDescription = "本機 AI 準備逾時，使用一般選字"
            self.child?.terminate()
        }
        startupDeadline = deadline
        DispatchQueue.main.asyncAfter(deadline: .now() + 120, execute: deadline)
    }

    private func receive(_ data: Data, launchID id: UUID) {
        guard launchID == id else { return }
        outputBuffer.append(data)
        guard outputBuffer.count <= 8_192 else {
            child?.terminate()
            return
        }
        while let end = outputBuffer.firstIndex(of: 10) {
            let line = outputBuffer[..<end]
            outputBuffer.removeSubrange(...end)
            guard let object = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any],
                  object["event"] as? String == "ready", object["protocol"] as? Int == 1,
                  let value = object["port"] as? Int, (1...65_535).contains(value)
            else { continue }
            port = value
            isAvailable = true
            cooldownUntil = .distantPast
            startupDeadline?.cancel()
            startupDeadline = nil
            statusDescription = "本機 AI 已就緒"
        }
    }

    private func enterCooldown() {
        cooldownUntil = Date().addingTimeInterval(30)
        isAvailable = false
        statusDescription = "本機 AI 暫停重試，使用一般選字"
        recoveryWork?.cancel()
        let id = launchID
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.requested, self.launchID == id,
                  self.child?.isRunning == true, self.port != nil else { return }
            self.isAvailable = true
            self.statusDescription = "本機 AI 已就緒"
        }
        recoveryWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 30, execute: work)
    }

    private func terminated(launchID id: UUID) {
        guard launchID == id else { return }
        startupDeadline?.cancel()
        startupDeadline = nil
        cancelPending()
        isAvailable = false
        statusDescription = "本機 AI 已退出，使用一般選字"
        detachChild()
        guard requested, launchAttempts < 2 else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.requested, self.child == nil else { return }
            self.launch()
        }
        recoveryWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 2, execute: work)
    }

    private func finish(_ values: [Double]?) {
        let callback = pending?.completion
        pending = nil
        task = nil
        callback?(values)
    }

    private func cancelPending() {
        task?.cancel()
        task = nil
        let callback = pending?.completion
        pending = nil
        callback?(nil)
    }

    private func detachChild() {
        launchID = nil
        port = nil
        stdoutPipe?.fileHandleForReading.readabilityHandler = nil
        stderrPipe?.fileHandleForReading.readabilityHandler = nil
        stdoutPipe = nil
        stderrPipe = nil
        let previous = child
        child = nil
        if let previous, previous.isRunning {
            previous.terminate()
            DispatchQueue.global().asyncAfter(deadline: .now() + 2) {
                if previous.isRunning { Darwin.kill(previous.processIdentifier, SIGKILL) }
            }
        }
    }

    deinit {
        task?.cancel()
        startupDeadline?.cancel()
        recoveryWork?.cancel()
        child?.terminate()
        session.invalidateAndCancel()
    }
}
