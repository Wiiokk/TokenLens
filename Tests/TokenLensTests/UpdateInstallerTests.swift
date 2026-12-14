import Foundation
import Testing
@testable import TokenLens

struct UpdateInstallerTests {
    private let fm = FileManager.default
    private let release = UpdateRelease(version: "0.23.0", notes: "", size: 1, digest: "")

    private func app(at folder: URL, build: Int, id: String = "local.tokenlens.app",
                     minimum: String = "26.0") throws {
        let contents = folder.appendingPathComponent("Contents")
        let bin = contents.appendingPathComponent("MacOS/TokenLens")
        try fm.createDirectory(at: bin.deletingLastPathComponent(), withIntermediateDirectories: true)
        let plist = ["CFBundleExecutable": "TokenLens", "CFBundleIdentifier": id, "CFBundlePackageType": "APPL",
                     "LSMinimumSystemVersion": minimum, "CFBundleVersion": String(build),
                     "CFBundleShortVersionString": build == 59 ? "0.22.1" : "0.23.0"]
        try PropertyListEncoder().encode(plist).write(to: contents.appendingPathComponent("Info.plist"))
        try Data(String(build).utf8).write(to: bin)
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: bin.path)
    }

    private func fixture(in parent: URL) throws -> StagedUpdate {
        let url = parent.appendingPathComponent("Token Lens.app")
        try app(at: url, build: 59)
        return try StagedUpdate(installed: url, version: "0.22.1", build: "59")
    }

    private var scratch: URL {
        fm.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
    }

    @Test func rejectsWrongBundleOlderBuildOrUnsupportedSystem() throws {
        for (build, id, minimum) in [(60, "local.tokenlens.preview", "26.0"), (58, "local.tokenlens.app", "26.0"),
                                     (60, "local.tokenlens.app", "99.1.2")] {
            let dir = scratch
            defer { try? fm.removeItem(at: dir) }
            let stage = try fixture(in: dir)
            try app(at: stage.candidate, build: build, id: id, minimum: minimum)
            #expect(throws: UpdateIssue.invalidApp) { try stage.validate(release) }
        }
    }

    @MainActor @Test func swapsAndRollsBackOnlyOnLaunchFailure() async throws {
        for failed in [false, true] {
            let dir = scratch
            defer { try? fm.removeItem(at: dir) }
            let stage = try fixture(in: dir)
            try app(at: stage.candidate, build: 60)
            func executable(_ app: URL) throws -> Data { try Data(contentsOf: app.appendingPathComponent("Contents/MacOS/TokenLens")) }
            do {
                try await stage.commit(release: release) { url in
                    #expect(try executable(url) == Data("60".utf8))
                    #expect(try executable(stage.candidate) == Data("59".utf8))
                    if failed { throw UpdateIssue.restart }
                }
                #expect(!failed)
            } catch UpdateIssue.restart { #expect(failed) }
            #expect(try executable(stage.installed) == Data((failed ? "59" : "60").utf8))
            #expect(!fm.fileExists(atPath: stage.folder.path))
        }
    }

    @MainActor @Test func concurrentReplacementPreventsInstall() async throws {
        let dir = scratch
        defer { try? fm.removeItem(at: dir) }
        let stage = try fixture(in: dir)
        try app(at: stage.candidate, build: 60)
        try app(at: stage.installed, build: 61)
        do {
            try await stage.commit(release: release) { _ in Issue.record("Unexpected launch") }
            Issue.record("Unexpected replacement")
        } catch UpdateIssue.swap {}
        #expect(!fm.fileExists(atPath: stage.folder.path))
        let bin = stage.installed.appendingPathComponent("Contents/MacOS/TokenLens")
        #expect(try Data(contentsOf: bin) == Data("61".utf8))
    }

    @Test func cancellationAndTimeoutStopTheChild() async throws {
        let dir = scratch
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }
        let task = Task { try await UpdateClient.run("/bin/sleep", ["10"], in: dir) }
        try await Task.sleep(for: .milliseconds(180))
        task.cancel()
        do {
            try await task.value
            Issue.record("Cancelled download completed")
        } catch is CancellationError {}
        do {
            try await UpdateClient.run("/bin/sleep", ["10"], in: dir, timeout: 0)
            Issue.record("Timed-out download completed")
        } catch UpdateIssue.timeout {}
    }
}
