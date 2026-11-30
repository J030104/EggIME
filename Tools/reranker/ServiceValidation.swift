import Foundation

@main
struct ServiceValidation {
    @MainActor
    static func main() async throws {
        let resources = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let output = URL(fileURLWithPath: CommandLine.arguments[2])
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("EggIME-Service-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("AI"), withDestinationURL: resources)
        defer { try? FileManager.default.removeItem(at: root) }
        let service = RerankService(resourceDirectory: root)
        let started = Date()
        service.prepare()
        let preparationReturn = Date().timeIntervalSince(started)
        let deadline = Date().addingTimeInterval(60)
        while !service.isAvailable && Date() < deadline {
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        guard service.isAvailable else {
            throw NSError(domain: "EggIMEAIValidation", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: service.statusDescription])
        }
        let values: [Double]? = await withCheckedContinuation { continuation in
            service.score(candidates: ["今天心情很好", "今天新情很好"], context: "", generation: 1) {
                continuation.resume(returning: $0)
            }
        }
        let canceled: [Double]? = await withCheckedContinuation { continuation in
            service.score(candidates: ["鑰匙在桌上", "鑰匙再桌上"], context: "", generation: 2) {
                continuation.resume(returning: $0)
            }
            service.cancel()
        }
        let refused: [Double]? = await withCheckedContinuation { continuation in
            service.score(candidates: [String(repeating: "甲", count: 256)],
                          context: String(repeating: "乙", count: 512), generation: 3) {
                continuation.resume(returning: $0)
            }
        }
        let cooledDown = !service.isAvailable
        service.stop()
        let valid = values?.count == 2 && values![0] > values![1]
        let result: [String: Any] = [
            "all_passed": valid && canceled == nil && refused == nil && cooledDown && !service.isAvailable,
            "prepare_return_seconds": preparationReturn,
            "real_model_scores": values ?? [],
            "cancel_discards_pending_result": canceled == nil,
            "server_limit_enters_fallback_and_cooldown": refused == nil && cooledDown,
            "stopped": !service.isAvailable
        ]
        let data = try JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys])
        try data.write(to: output)
        print(String(decoding: data, as: UTF8.self))
        guard result["all_passed"] as? Bool == true else {
            throw NSError(domain: "EggIMEAIValidation", code: 2)
        }
    }
}
