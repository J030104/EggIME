import Foundation
import Testing
@testable import EggIMECore

@Suite("Local AI process lifecycle")
@MainActor
struct RerankServiceTests {
    @Test func missingAssetsLeaveBaselineAvailable() {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let service = RerankService(resourceDirectory: directory)
        service.prepare()
        #expect(!service.isAvailable)
        var called = false
        service.score(candidates: ["你好"], context: "", generation: 1) { values in
            called = true
            #expect(values == nil)
        }
        #expect(called)
        service.stop()
    }

    @Test func unexpectedExitHasOnlyOneRestart() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("EggIME-AI-\(UUID())")
        let ai = root.appendingPathComponent("AI")
        let bin = ai.appendingPathComponent("Python/bin")
        let model = ai.appendingPathComponent("model")
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: model, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try Data().write(to: ai.appendingPathComponent("reranker.py"))
        try Data().write(to: model.appendingPathComponent("model.safetensors"))
        let executable = bin.appendingPathComponent("python3")
        let script = """
        #!/bin/sh
        ai_root="$(cd "$(dirname "$0")/../.." && pwd)"
        echo started >> "$ai_root/launches.txt"
        echo '{"event":"ready","protocol":1,"port":9}'
        sleep 0.1
        exit 7
        """
        try script.write(to: executable, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)
        let service = RerankService(resourceDirectory: root)
        service.prepare()
        let countFile = ai.appendingPathComponent("launches.txt")
        func launchCount() -> Int {
            (try? String(contentsOf: countFile, encoding: .utf8).split(separator: "\n").count) ?? 0
        }
        let deadline = Date().addingTimeInterval(10)
        while launchCount() < 2 && Date() < deadline {
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        #expect(launchCount() == 2)
        try await Task.sleep(nanoseconds: 3_000_000_000)
        #expect(launchCount() == 2)
        #expect(!service.isAvailable)
        // More input and repeated preparation must not bypass the restart bound.
        for generation in 1...5 {
            service.prepare()
            service.score(candidates: ["你好"], context: "", generation: generation) { values in
                #expect(values == nil)
            }
        }
        try await Task.sleep(nanoseconds: 1_000_000_000)
        #expect(launchCount() == 2)
        service.stop()
    }
}
