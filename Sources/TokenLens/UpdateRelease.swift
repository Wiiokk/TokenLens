import CryptoKit
import Foundation

enum UpdateIssue: Error {
    case metadata, package, fetch, timeout, verification, invalidApp, location, swap, restart, recovery

    var message: String {
        switch self {
        case .metadata: tr("无法识别版本信息，请到 GitHub 查看正式版本。")
        case .package: tr("此发行版缺少完整的 Apple 芯片安装包、校验值或签名。请稍后重试。")
        case .fetch: tr("无法从 GitHub 获取更新。请检查网络或稍后重试。")
        case .timeout: tr("连接超时，请检查网络后重试。")
        case .verification: tr("安装包的大小、校验值或发行签名不匹配，已停止更新。")
        case .invalidApp: tr("新版应用的标识、签名、系统要求或版本不符合预期，已停止更新。")
        case .location: tr("请从可写的「应用程序」目录运行 Token Lens，并确认磁盘空间充足。")
        case .swap: tr("未能替换应用，请检查文件权限后重试。")
        case .restart: tr("新版未能正常启动，已恢复原版本。")
        case .recovery: tr("自动恢复失败。原版本已保留，请从发行页下载并重新安装。")
        }
    }
}

struct UpdateRelease: Sendable {
    static let repository = "Wiiokk/TokenLens"
    static let latestURL = URL(string: "https://api.github.com/repos/\(repository)/releases/latest")!
    static let releasesURL = URL(string: "https://github.com/\(repository)/releases")!
    static let signingKey = "hWQ4ZpehvBe9VyV7wMm16QsPbaeOUw1yqxqGzOablDc="
    let version: String
    let notes: String
    let size: Int64
    let digest: String
    var tag: String { "v" + version }
    var archive: String { "Token-Lens-\(tag)-macOS-arm64.zip" }
    var downloadURL: URL {
        Self.releasesURL.appendingPathComponent("download").appendingPathComponent(tag).appendingPathComponent(archive)
    }
    var url: URL { Self.releasesURL.appendingPathComponent("tag").appendingPathComponent(tag) }

    private struct Response: Decodable {
        struct Asset: Decodable {
            let name: String
            let size: Int64
            let digest: String?
        }
        enum CodingKeys: String, CodingKey {
            case tagName = "tag_name", isDraft = "draft", isPrerelease = "prerelease", body, assets
        }
        let tagName: String
        let isDraft: Bool
        let isPrerelease: Bool
        let body: String?
        let assets: [Asset]
    }

    // Keep the supported tag grammar strict. No remote URL, path component
    // or wildcard is passed through to the downloader.
    static func numbers(_ version: String) throws -> [Int] {
        let parts = version.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3 else { throw UpdateIssue.metadata }
        return try parts.map {
            guard let value = Int($0), value >= 0, String(value) == $0 else { throw UpdateIssue.metadata }
            return value
        }
    }

    static func latest(from data: Data, currentVersion: String) throws -> UpdateRelease? {
        guard let info = try? JSONDecoder().decode(Response.self, from: data) else { throw UpdateIssue.metadata }
        guard !info.isDraft, !info.isPrerelease else { return nil }
        guard info.tagName.hasPrefix("v") else { throw UpdateIssue.metadata }
        let version = String(info.tagName.dropFirst())
        guard try numbers(currentVersion).lexicographicallyPrecedes(numbers(version)) else { return nil }
        let name = "Token-Lens-\(info.tagName)-macOS-arm64.zip"
        let archives = info.assets.filter { $0.name == name }
        let signatures = info.assets.filter { $0.name == name + ".sig" }
        guard archives.count == 1, let archive = archives.first, (1...134_217_728).contains(archive.size),
              signatures.count == 1, signatures.first?.size == 64,
              let digest = archive.digest, digest.hasPrefix("sha256:"), digest.utf8.count == 71,
              digest.utf8.dropFirst(7).allSatisfy({ (48...57).contains($0) || (97...102).contains($0) })
        else { throw UpdateIssue.package }
        return Self(version: version, notes: String((info.body ?? "").prefix(4096)),
                    size: archive.size, digest: String(digest.dropFirst(7)))
    }

    /// The release API's digest protects against an incomplete download.
    /// The independent pinned Ed25519 key authenticates the archive before extraction.
    func verify(_ data: Data, signature: Data, publicKey: String = signingKey) throws {
        guard data.count == size, signature.count == 64,
              SHA256.hash(data: data).map({ String(format: "%02x", $0) }).joined() == digest,
              let raw = Data(base64Encoded: publicKey),
              let key = try? Curve25519.Signing.PublicKey(rawRepresentation: raw),
              key.isValidSignature(signature, for: data) else { throw UpdateIssue.verification }
    }
}
