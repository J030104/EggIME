import Foundation

enum ChineseOutput {
    private static let transform = StringTransform("Traditional-Simplified")
    private static let traditionalSupplement: [Unicode.Scalar: Unicode.Scalar] = {
        let url = AppPaths.resources.appendingPathComponent("Data/SupplementalTraditional.tsv")
        guard let data = try? String(contentsOf: url, encoding: .utf8) else { return [:] }
        var mapping: [Unicode.Scalar: Unicode.Scalar] = [:]
        for line in data.split(whereSeparator: \.isNewline) where !line.hasPrefix("#") {
            let fields = line.split(separator: "\t")
            guard fields.count == 2, let source = fields[0].unicodeScalars.first,
                  let replacement = fields[1].unicodeScalars.first else { continue }
            mapping[source] = replacement
        }
        return mapping
    }()

    static func convert(_ text: String, simplified: Bool) -> String {
        guard text.unicodeScalars.contains(where: SpacingPolicy.isCJK) else { return text }
        let converted = text.applyingTransform(transform, reverse: !simplified) ?? text
        if simplified { return converted }
        // Let the system resolve phrases before mapping otherwise unsupported characters.
        return String(String.UnicodeScalarView(converted.unicodeScalars.map {
            traditionalSupplement[$0] ?? $0
        }))
    }
}
