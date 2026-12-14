import Foundation

/// The repo is private. Let gh use its own login and follow the asset redirect
/// without ever passing a token, a signed URL, or process output to the UI.
enum UpdateClient {
    private static func githubCLI() throws -> String {
        for path in ["/opt/homebrew/bin/gh", "/usr/local/bin/gh"] {
            if FileManager.default.isExecutableFile(atPath: path) { return path }
        }
        throw UpdateIssue.noCLI
    }

    static func check(currentVersion: String) async throws -> UpdateRelease? {
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: temp) }
        let response = temp.appendingPathComponent("latest.json")
        try await run(githubCLI(), ["release", "view", "--repo", UpdateRelease.repository,
            "--json", "tagName,body,assets,isDraft,isPrerelease"], in: temp, output: response)
        return try UpdateRelease.latest(from: Data(contentsOf: response), currentVersion: currentVersion)
    }

    static func prepare(_ release: UpdateRelease, installed: URL, version: String, build: String) async throws -> StagedUpdate {
        let cli = try githubCLI()
        let stage = try StagedUpdate(installed: installed, version: version, build: build)
        do {
            try await run(cli, ["release", "download", release.tag, "--repo", UpdateRelease.repository,
                "--pattern", release.archive, "--pattern", release.archive + ".sig",
                "--dir", stage.folder.path], in: stage.folder, timeout: 180)
            try Task.checkCancellation()
            let zip = stage.folder.appendingPathComponent(release.archive)
            let sig = zip.appendingPathExtension("sig")
            guard try zip.resourceValues(forKeys: [.fileSizeKey]).fileSize == Int(release.size),
                  try sig.resourceValues(forKeys: [.fileSizeKey]).fileSize == 64 else { throw UpdateIssue.verification }
            try release.verify(Data(contentsOf: zip), signature: Data(contentsOf: sig))
            try await run("/usr/bin/ditto", ["-x", "-k", zip.path, stage.folder.path],
                          in: stage.folder, failure: .invalidApp)
            try stage.validate(release)
            try await run("/usr/bin/codesign", ["--verify", "--strict", "--deep", stage.candidate.path],
                          in: stage.folder, failure: .invalidApp)
            return stage
        } catch {
            stage.discard()
            throw error
        }
    }

    /// Run outside the main actor. File output avoids pipe backpressure on
    /// long changelogs. No background timer runs between user-initiated checks.
    static func run(_ path: String, _ arguments: [String], in folder: URL, output: URL? = nil,
                    timeout: Int = 30, failure: UpdateIssue = .fetch) async throws {
        try Task.checkCancellation()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.currentDirectoryURL = folder
        var env = ProcessInfo.processInfo.environment
        env["GH_HOST"] = "github.com"
        env["GH_PROMPT_DISABLED"] = "1"
        env["GH_NO_UPDATE_NOTIFIER"] = "1"
        process.environment = env
        process.standardInput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        var handle: FileHandle?
        if let output {
            try Data().write(to: output, options: .withoutOverwriting)
            handle = try FileHandle(forWritingTo: output)
        }
        defer { try? handle?.close() }
        process.standardOutput = handle ?? FileHandle.nullDevice
        do { try process.run() } catch { throw failure }
        let deadline = ContinuousClock.now.advanced(by: .seconds(timeout))
        do {
            while process.isRunning {
                guard ContinuousClock.now < deadline else { throw UpdateIssue.timeout }
                try await Task.sleep(for: .milliseconds(150))
            }
            try Task.checkCancellation()
        } catch {
            if process.isRunning { process.terminate() }
            throw error
        }
        guard process.terminationStatus == 0 else { throw failure }
    }
}
