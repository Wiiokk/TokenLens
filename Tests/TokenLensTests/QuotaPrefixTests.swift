import Foundation
import Testing
@testable import TokenLens

struct QuotaPrefixTests {
    @Test func onlyAnIdenticalCompletePrefixSurvivesConcurrentGrowth() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.resolvingSymlinksInPath().appending(path: UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let sessions = root.appending(path: "sessions")
        try fm.createDirectory(at: sessions, withIntermediateDirectories: true)
        let url = sessions.appending(path: "transcript.jsonl")
        let line = Data(("{\"type\":\"fixture\",\"padding\":\"" + String(repeating: "x", count: 480) + "\"}\n").utf8)
        var prefix = Data()
        for _ in 0..<150 { prefix.append(line) }
        var contents = prefix
        contents.append(Data("{\"type\":".utf8))
        try contents.write(to: url)
        let config = LoadConfig(claudeEnabled: false, claudePath: "", codexEnabled: true, codexPath: root.path,
                                codexArchived: false, harnessEnabled: false, harnessPath: "", chatEnabled: false)
        let index = LedgerIndex(directory: root.appending(path: "index"))
        let result = UsageLoader.load(config: config, cache: [:], codexRoots: [root.path], index: index)
        let path = try #require(result.cache.keys.first)
        let parsed = try #require(result.cache[path])
        let identity = try #require(parsed.indexIdentity)
        #expect(parsed.offset == prefix.count)
        let writer = try FileHandle(forWritingTo: url)
        defer { try? writer.close() }
        try writer.seekToEnd()
        try writer.write(contentsOf: Data("\"next\"}\n".utf8))
        #expect(parsed.verifiedQuotaPrefix(at: url, identity: identity) != nil)

        // An interior byte outside the short append witness must still invalidate a hot scan.
        try writer.seek(toOffset: 13_301)
        try writer.write(contentsOf: Data("y".utf8))
        #expect(parsed.appendWitness == UsageLoader.appendWitness(url: url, through: parsed.offset))
        #expect(parsed.verifiedQuotaPrefix(at: url, identity: identity) == nil)
        var previous = parsed
        previous.indexIdentity = nil
        previous.quotaPrefixIdentity = identity
        let recovered = UsageLoader.load(config: config, cache: [path: previous], codexRoots: [root.path], index: index)
        let rebuilt = try #require(recovered.cache[path])
        let current = try #require(rebuilt.indexIdentity)
        #expect(rebuilt.revision > previous.revision)
        #expect(rebuilt.verifiedQuotaPrefix(at: url, identity: current) != nil)
        try writer.truncate(atOffset: 127)
        #expect(parsed.verifiedQuotaPrefix(at: url, identity: identity) == nil)

        try contents.write(to: url, options: .atomic)
        #expect(parsed.verifiedQuotaPrefix(at: url, identity: identity) == nil)
    }
}
