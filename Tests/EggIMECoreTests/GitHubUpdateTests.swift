import Foundation
import Testing
@testable import EggIMECore

struct GitHubUpdateTests {
    func release(tag: String = "v1.2.0", url: String? = nil, digest: String? = nil, prerelease: Bool = false) throws -> GitHubRelease {
        let name = "EggIME-\(tag.dropFirst())-macOS-arm64.zip"
        let data = try JSONSerialization.data(withJSONObject: ["tag_name":tag,"draft":false,"prerelease":prerelease,"assets":[["name":name,"size":123,"browser_download_url":url ?? "https://github.com/J030104/EggIME/releases/download/\(tag)/\(name)","digest":digest ?? "sha256:" + String(repeating:"a",count:64)]]])
        return try JSONDecoder().decode(GitHubRelease.self, from:data)
    }
    @Test func numericVersionsAndMaintenanceBuilds() throws {
        #expect(try release(tag:"v1.10.0").isNewer(version:"1.9.0",build:"1"))
        #expect(try !release().isNewer(version:"1.2.0",build:"1"))
        #expect(try !release().isNewer(version:"1.3.0",build:"1"))
        #expect(try release(tag:"v1.2.0-build.2026120302").isNewer(version:"1.2.0",build:"2026120301"))
        #expect(try !release(tag:"v1.2.0-build.2026120301").isNewer(version:"1.2.0",build:"2026120302"))
    }
    @Test func rejectsUntrustedAssets() throws {
        #expect(throws: UpdateError.self) { try release(url:"https://example.com/installer.zip").verifiedAsset() }
        #expect(throws: UpdateError.self) { try release(digest:"sha256:123").verifiedAsset() }
        #expect(throws: UpdateError.self) { try release(prerelease:true).verifiedAsset() }
        #expect(throws: UpdateError.self) { try release(tag:"v1.2.0-beta").verifiedAsset() }
        #expect(try release().verifiedAsset().size == 123)
    }
}
