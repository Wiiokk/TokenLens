import CryptoKit
import Foundation
import Testing
@testable import TokenLens

struct UpdateReleaseTests {
    private let name = "Token-Lens-v0.23.0-macOS-arm64.zip"
    private let digest = "sha256:" + String(repeating: "ab", count: 32)
    private var archive: [String: Any] { ["name": name, "size": 5_000_000, "digest": digest] }
    private var signature: [String: Any] { ["name": name + ".sig", "size": 64] }

    private func fixture(tag: String = "v0.23.0", draft: Bool = false, prerelease: Bool = false,
                         assets: [[String: Any]]? = nil) throws -> Data {
        try JSONSerialization.data(withJSONObject: [
            "tag_name": tag, "draft": draft, "prerelease": prerelease,
            "body": "支持应用内更新", "url": "https://example.invalid/untrusted",
            "assets": assets ?? [archive, signature]
        ])
    }

    @Test func comparesComponentsNumericallyAndBuildsTheCanonicalReleaseLink() throws {
        let checksum: [String: Any] = ["name": name + ".sha256", "size": 101]
        let data = try fixture(assets: [checksum, signature, archive])
        let result = try UpdateRelease.latest(from: data, currentVersion: "0.9.99")
        let update = try #require(result)
        #expect(update.version == "0.23.0")
        #expect(update.downloadURL.absoluteString == "https://github.com/Wiiokk/TokenLens/releases/download/v0.23.0/" + name)
        #expect(update.notes == "支持应用内更新")
        #expect(update.size == 5_000_000)
        #expect(update.url.absoluteString == "https://github.com/Wiiokk/TokenLens/releases/tag/v0.23.0")
    }

    @Test func ignoresOlderUnsignedReleasesAndNonFinalBuilds() throws {
        // The last release before in-app updates shipped without a signature.
        for data in try [fixture(tag: "v0.22.1", assets: []), fixture(assets: [])] {
            let update = try UpdateRelease.latest(from: data, currentVersion: "0.23.0")
            #expect(update == nil)
        }
        for data in try [fixture(draft: true), fixture(prerelease: true)] {
            let update = try UpdateRelease.latest(from: data, currentVersion: "0.22.1")
            #expect(update == nil)
        }
    }

    @Test func rejectsMalformedMetadataAndNonVersionTags() throws {
        for tag in ["0.23.0", "v0.23", "v0.23.0.1", "v0.23.x", "v0.23.0/other", "v0.23.0-rc.1", "v0.023.0"] {
            let data = try fixture(tag: tag)
            #expect(throws: UpdateIssue.metadata) { _ = try UpdateRelease.latest(from: data, currentVersion: "0.22.1") }
        }
        #expect(throws: UpdateIssue.metadata) { _ = try UpdateRelease.latest(from: Data(), currentVersion: "0.22.1") }
    }

    @Test func requiresOneMatchingArchiveAndDetachedSignature() throws {
        var unsafe = archive
        unsafe["name"] = "../" + name
        let shortSignature: [String: Any] = ["name": name + ".sig", "size": 63]
        for assets in [[signature], [archive], [unsafe, signature], [archive, shortSignature],
                       [archive, archive, signature], [archive, signature, signature]] {
            let data = try fixture(assets: assets)
            #expect(throws: UpdateIssue.package) { _ = try UpdateRelease.latest(from: data, currentVersion: "0.22.1") }
        }
    }

    @Test func requiresACompleteSHA256DigestForTheArchive() throws {
        for value: String? in [nil, "", String(digest.dropLast()), digest + "1", "sha256:" + String(repeating: "g", count: 64)] {
            var modified = archive
            modified["digest"] = value
            let data = try fixture(assets: [modified, signature])
            #expect(throws: UpdateIssue.package) { _ = try UpdateRelease.latest(from: data, currentVersion: "0.22.1") }
        }
    }

    @Test func rejectsEmptyAndOversizedDownloads() throws {
        for size in [0, 134_217_729] {
            var modified = archive
            modified["size"] = size
            let data = try fixture(assets: [modified, signature])
            #expect(throws: UpdateIssue.package) { _ = try UpdateRelease.latest(from: data, currentVersion: "0.22.1") }
        }
    }

    @Test func requiresBothTheExpectedDigestAndTheTrustedSignature() throws {
        let key = Curve25519.Signing.PrivateKey()
        let publicKey = key.publicKey.rawRepresentation.base64EncodedString()
        let original = Data([0, 1, 2, 3])
        let changed = Data([0, 1, 2, 4])
        let signed = try key.signature(for: original)
        let signedChange = try key.signature(for: changed)
        func release(for bytes: Data) -> UpdateRelease {
            let hash = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
            return UpdateRelease(version: "0.23.0", notes: "", size: Int64(bytes.count), digest: hash)
        }

        let expected = release(for: original)
        try expected.verify(original, signature: signed, publicKey: publicKey)
        #expect(throws: UpdateIssue.verification) { try expected.verify(original, signature: signed) }
        #expect(throws: UpdateIssue.verification) { try expected.verify(changed, signature: signedChange, publicKey: publicKey) }
        // Replacing both the archive and its API digest still requires the signing key.
        let replaced = release(for: changed)
        #expect(throws: UpdateIssue.verification) { try replaced.verify(changed, signature: signed, publicKey: publicKey) }
    }
}
