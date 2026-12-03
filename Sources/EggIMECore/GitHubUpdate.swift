import Foundation

public struct GitHubRelease: Decodable {
    public struct Asset: Decodable {
        public let name: String
        public let browser_download_url: URL
        public let digest: String?
        public let size: Int64
    }
    public let tag_name: String
    public let draft: Bool
    public let prerelease: Bool
    public let assets: [Asset]

    public var version: String { String(tag_name.dropFirst()).components(separatedBy: "-build.")[0] }
    public var build: String? { tag_name.components(separatedBy: "-build.").dropFirst().first }
    public func isNewer(version current: String, build currentBuild: String) -> Bool {
        let order = version.compare(current, options: .numeric)
        return order == .orderedDescending || (order == .orderedSame && build.map { $0.compare(currentBuild, options: .numeric) == .orderedDescending } == true)
    }
    public func verifiedAsset() throws -> Asset {
        guard !draft, !prerelease,
              tag_name.range(of: #"^v[0-9]+\.[0-9]+\.[0-9]+(-build\.[0-9]+)?$"#, options: .regularExpression) != nil else { throw UpdateError.invalidRelease }
        let name = "EggIME-\(String(tag_name.dropFirst()))-macOS-arm64.zip"
        let matches = assets.filter { $0.name == name }
        guard matches.count == 1, let asset = matches.first,
              asset.size > 0, asset.size <= 2_000_000_000,
              asset.browser_download_url.scheme == "https",
              asset.browser_download_url.host == "github.com",
              asset.browser_download_url.user == nil, asset.browser_download_url.port == nil,
              asset.browser_download_url.query == nil, asset.browser_download_url.fragment == nil,
              asset.browser_download_url.path == "/J030104/EggIME/releases/download/\(tag_name)/\(name)",
              let digest = asset.digest,
              digest.range(of: #"^sha256:[a-f0-9]{64}$"#, options: .regularExpression) != nil else { throw UpdateError.invalidAsset }
        return asset
    }
}

public enum UpdateError: LocalizedError {
    case invalidRelease, invalidAsset, download, checksum, package
    public var errorDescription: String? {
        switch self {
        case .invalidRelease: return "GitHub 未提供有效的正式版本。"
        case .invalidAsset: return "找不到具備 SHA-256 校驗碼的官方 Apple silicon 安裝包。"
        case .download: return "GitHub 下載失敗，請檢查網路或稍後再試。"
        case .checksum: return "安裝包校驗失敗，未進行安裝。"
        case .package: return "安裝包內容或簽章不正確，未進行安裝。"
        }
    }
}
