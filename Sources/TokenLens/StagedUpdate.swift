import AppKit
import Darwin

/// A private sibling directory keeps the archive and app on the same volume.
/// The live bundle is never edited in place. The old executable stays available
/// until Launch Services has accepted the new app.
struct StagedUpdate: Sendable {
    let installed: URL
    let folder: URL
    let version: String
    let build: String
    var candidate: URL { folder.appendingPathComponent("Token Lens.app") }

    init(installed: URL, version: String, build: String) throws {
        self.installed = installed
        self.version = version
        self.build = build
        let parent = installed.deletingLastPathComponent()
        self.folder = parent.appendingPathComponent(".tokenlens-update-" + UUID().uuidString)
        guard installed.pathExtension == "app", installed.resolvingSymlinksInPath().path == installed.path,
              Self.identity(installed) == [version, build] else { throw UpdateIssue.location }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false,
                                                     attributes: [.posixPermissions: 0o700])
        } catch { throw UpdateIssue.location }
    }

    // Bundle(url:) caches previously loaded Info dictionaries by path.
    // Read from disk to detect a concurrent replacement before swapping.
    private static func identity(_ url: URL) -> [String]? {
        let executable = url.appendingPathComponent("Contents/MacOS/TokenLens")
        guard executable.resolvingSymlinksInPath().path == executable.path,
              FileManager.default.isExecutableFile(atPath: executable.path),
              let data = try? Data(contentsOf: url.appendingPathComponent("Contents/Info.plist")),
              let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              info["CFBundleIdentifier"] as? String == "local.tokenlens.app",
              info["CFBundleExecutable"] as? String == "TokenLens",
              info["CFBundlePackageType"] as? String == "APPL",
              let version = info["CFBundleShortVersionString"] as? String,
              let build = info["CFBundleVersion"] as? String else { return nil }
        return [version, build]
    }

    func validate(_ release: UpdateRelease) throws {
        guard let info = Self.identity(candidate), info[0] == release.version,
              let next = Int(info[1]), let current = Int(build), next > current,
              try UpdateRelease.numbers(version).lexicographicallyPrecedes(UpdateRelease.numbers(release.version)),
              let minimum = Bundle(url: candidate)?.object(forInfoDictionaryKey: "LSMinimumSystemVersion") as? String,
              let required = try? UpdateRelease.numbers(minimum.split(separator: ".").count == 2 ? minimum + ".0" : minimum),
              ProcessInfo.processInfo.isOperatingSystemAtLeast(.init(majorVersion: required[0],
                  minorVersion: required[1], patchVersion: required[2])) else { throw UpdateIssue.invalidApp }
    }

    func discard() { try? FileManager.default.removeItem(at: folder) }

    @MainActor
    func commit(release: UpdateRelease, launch: (URL) async throws -> Void) async throws {
        var preserveForRecovery = false
        defer { if !preserveForRecovery { discard() } }
        try Task.checkCancellation()
        try validate(release)
        guard Self.identity(installed) == [version, build],
              renamex_np(installed.path, candidate.path, UInt32(RENAME_SWAP)) == 0 else { throw UpdateIssue.swap }
        do {
            try await launch(installed)
        } catch {
            guard renamex_np(installed.path, candidate.path, UInt32(RENAME_SWAP)) == 0 else {
                preserveForRecovery = true
                throw UpdateIssue.recovery
            }
            throw UpdateIssue.restart
        }
    }

    @MainActor
    static func relaunch(_ url: URL) async throws {
        let config = NSWorkspace.OpenConfiguration()
        config.createsNewApplicationInstance = true
        config.activates = true
        let next = try await NSWorkspace.shared.openApplication(at: url, configuration: config)
        guard next.processIdentifier != getpid(), !next.isTerminated else { throw UpdateIssue.restart }
    }
}
