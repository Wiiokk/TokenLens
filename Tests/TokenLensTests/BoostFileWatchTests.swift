import Foundation
import Testing
@testable import TokenLens

struct BoostFileWatchTests {
    private final class Batches: @unchecked Sendable {
        private let lock = NSLock()
        private var records: [[String]] = []
        func receive(_ paths: [String]) { lock.withLock { records.append(paths) } }
        var values: [[String]] { lock.withLock { records } }
    }

    private func waitUntil(_ ready: () -> Bool) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(4))
        while !ready() {
            try #require(ContinuousClock.now < deadline)
            try await Task.sleep(for: .milliseconds(15))
        }
    }

    @Test func receivesBatchedWritesBeforeCloseAndReleasesPendingDelivery() async throws {
        let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".jsonl")
        try Data().write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let writer = try FileHandle(forWritingTo: file)
        defer { try? writer.close() }
        let batches = Batches()
        var watch: BoostFileWatch? = BoostFileWatch { batches.receive($0) }
        let released = { [weak watch] in watch == nil }
        watch?.track([file.path, file.path])
        for _ in 0..<12 { try writer.write(contentsOf: Data("{}\n".utf8)) }
        try await waitUntil { !batches.values.isEmpty }
        #expect(batches.values == [[file.path]])
        try writer.write(contentsOf: Data("{}\n".utf8))
        try await Task.sleep(for: .milliseconds(40))
        watch = nil
        try await waitUntil(released)
        try writer.write(contentsOf: Data("{}\n".utf8))
        try await Task.sleep(for: .milliseconds(250))
        #expect(batches.values == [[file.path]])
    }

    @Test func limitsRecentFilesAndReattachesAfterAtomicReplacement() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appending(path: UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let paths = (0..<7).map { root.appending(path: "\($0).jsonl") }
        for url in paths { try Data().write(to: url) }
        let invalid = root.appending(path: "directory.jsonl")
        try fm.createDirectory(at: invalid, withIntermediateDirectories: false)
        let batches = Batches()
        let watch = BoostFileWatch { batches.receive($0) }
        defer { withExtendedLifetime(watch) {} }
        watch.track([invalid.path] + paths.map(\.path))
        try await Task.sleep(for: .milliseconds(100))
        #expect(batches.values.isEmpty)
        try Data("active".utf8).write(to: paths[5])
        try Data("outside".utf8).write(to: paths[6])
        try await waitUntil { !batches.values.isEmpty }
        #expect(batches.values == [[paths[5].path]])
        watch.track([paths[6].path])
        try await Task.sleep(for: .milliseconds(100))
        for i in [4, 5, 6] { try Data("update".utf8).write(to: paths[i]) }
        try await waitUntil { batches.values.count >= 2 }
        #expect(Set(batches.values[1]) == [paths[5].path, paths[6].path])
        try Data("replaced".utf8).write(to: paths[5], options: .atomic)
        try await waitUntil { batches.values.count >= 3 }
        let writer = try FileHandle(forWritingTo: paths[5])
        defer { try? writer.close() }
        try writer.seekToEnd()
        try writer.write(contentsOf: Data("more".utf8))
        try await waitUntil { batches.values.count >= 4 }
        #expect(batches.values.last == [paths[5].path])
    }
}
