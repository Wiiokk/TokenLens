import CryptoKit
import Foundation
import Testing
@testable import TokenLens

struct ArchiveVaultTests {
    /// Each test owns its synthetic transcripts, encrypted directory and key.
    /// Supplying a key on every open also exercises relaunches without Keychain.
    private struct Fixture {
        let root: URL
        let key = SymmetricKey(size: .bits256)
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        var base: URL { root.appendingPathComponent("vault", isDirectory: true) }
        var catalog: URL { base.appendingPathComponent("catalog.sealed") }

        init() throws {
            root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
                .appendingPathComponent(UUID().uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        }

        func open() -> ArchiveVault { ArchiveVault(base: base, testingKey: key) }
        func clean() { try? FileManager.default.removeItem(at: root) }
        func sealed(_ id: String) -> URL { base.appendingPathComponent(id + ".sealed") }

        /// Append physical bytes. In particular, a test may stop inside a UTF-8
        /// sequence or write a complete JSON object without its trailing newline.
        func append(_ bytes: Data, client: Client = .codex, session: String = "session") throws -> [String: FileParse] {
            let url = root.appendingPathComponent(client.rawValue + ".jsonl")
            if !FileManager.default.fileExists(atPath: url.path) { try Data().write(to: url) }
            let handle = try FileHandle(forWritingTo: url)
            let offset = try handle.seekToEnd()
            try handle.write(contentsOf: bytes)
            try handle.close()
            let length = Int(offset) + bytes.count
            var file = FileParse(modified: date.addingTimeInterval(Double(length)), size: length)
            switch client {
            case .codex: file.codex = CodexState(sessionId: session, cwd: root.path)
            case .claudeCode:
                file.claude = ClaudeState()
                file.titles[session] = "fixture"
            case .antigravity: file.antigravitySession = session
            case .harness: file.harness = HarnessState(sessionId: session, cwd: root.path)
            case .chat: preconditionFailure("Chat imports use the append API")
            }
            return [url.path: file]
        }

        func onlyEntry(in vault: ArchiveVault) async throws -> ArchiveEntry {
            let entries = try await vault.list()
            try #require(entries.count == 1)
            return try #require(entries.first)
        }
    }

    private let first = #"{"type":"response_item","payload":{"type":"message","role":"user","content":"hello from fixture"}}"# + "\n"
    private let second = #"{"type":"response_item","payload":{"type":"message","role":"assistant","content":"第二条回复"}}"# + "\n"

    @Test func sealedCatalogAndMessageFilesContainNoPlaintextAndSurviveRestart() async throws {
        let fixture = try Fixture()
        defer { fixture.clean() }
        let vault = fixture.open()
        let session = "fixture-session-private-357", project = "fixture-project-private-562"
        let messages = [
            ArchiveMessage(role: .user, text: "fictional user marker 463", date: fixture.date, sourceID: "private-origin-362"),
            ArchiveMessage(role: .assistant, text: "fictional response marker 925", date: fixture.date.addingTimeInterval(2))
        ]
        try await vault.append(messages, client: .codex, session: session, project: project, date: fixture.date)
        let entry = try await fixture.onlyEntry(in: vault)
        #expect(entry.project == project && entry.count == 2 && entry.date == messages[1].date)
        let fm = FileManager.default
        let directory = try fm.attributesOfItem(atPath: fixture.base.path)
        #expect((directory[.posixPermissions] as? NSNumber)?.intValue == 0o700)
        let files = try fm.contentsOfDirectory(at: fixture.base, includingPropertiesForKeys: nil)
        #expect(Set(files.map(\.lastPathComponent)) == ["catalog.sealed", entry.id + ".sealed"])
        for file in files {
            let attributes = try fm.attributesOfItem(atPath: file.path)
            #expect((attributes[.posixPermissions] as? NSNumber)?.intValue == 0o600)
            let data = try Data(contentsOf: file)
            #expect(!data.isEmpty)
            for marker in [session, project, "private-origin-362"] + messages.map(\.text) {
                #expect(data.range(of: Data(marker.utf8)) == nil)
                #expect(!file.lastPathComponent.contains(marker))
            }
        }
        await vault.lock()
        await #expect(throws: ArchiveVault.Failure.self) { _ = try await vault.read(entry.id) }
        let reopened = fixture.open()
        let restored = try await fixture.onlyEntry(in: reopened)
        let body = try await reopened.read(restored.id)
        #expect(restored == entry && body == messages)
        let matches = try await reopened.search("RESPONSE MARKER")
        #expect(matches == [entry.id: 1])
    }

    @Test func wrongKeyAndAlteredCatalogFailWithoutReplacingExistingData() async throws {
        let fixture = try Fixture()
        defer { fixture.clean() }
        let vault = fixture.open()
        try await vault.append([.init(role: .user, text: "fixture")], client: .chat, session: "a", project: "p", date: fixture.date)
        let original = try Data(contentsOf: fixture.catalog)
        let wrong = ArchiveVault(base: fixture.base, testingKey: SymmetricKey(size: .bits256))
        await #expect(throws: CryptoKitError.self) { _ = try await wrong.list() }
        #expect(try Data(contentsOf: fixture.catalog) == original)
        var damaged = original
        damaged[damaged.count - 1] ^= 1
        try damaged.write(to: fixture.catalog)
        let reopened = fixture.open()
        await #expect(throws: CryptoKitError.self) { _ = try await reopened.list() }
        #expect(try Data(contentsOf: fixture.catalog) == damaged)
        try original.write(to: fixture.catalog)
        let recovered = try await fixture.onlyEntry(in: reopened)
        #expect(recovered.count == 1)
    }

    @Test func messageFileCannotBeSubstitutedOrModifiedAndThenSilentlyOverwritten() async throws {
        let fixture = try Fixture()
        defer { fixture.clean() }
        let vault = fixture.open()
        for name in ["one", "two"] {
            try await vault.append([.init(role: .user, text: name)], client: .chat, session: name, project: name, date: fixture.date)
        }
        let entries = try await vault.list()
        let first = try #require(entries.first { $0.project == "one" })
        let second = try #require(entries.first { $0.project == "two" })
        let file = fixture.sealed(first.id)
        var damaged = try Data(contentsOf: file)
        try Data(contentsOf: fixture.sealed(second.id)).write(to: file)
        await #expect(throws: CryptoKitError.self) { _ = try await vault.read(first.id) }
        damaged[damaged.count - 1] ^= 1
        try damaged.write(to: file)
        await #expect(throws: CryptoKitError.self) {
            try await vault.append([.init(role: .assistant, text: "new")], client: .chat,
                                   session: "one", project: "one", date: fixture.date)
        }
        #expect(try Data(contentsOf: file) == damaged)
        let intact = try await vault.read(second.id)
        #expect(intact.map(\.text) == ["two"])
    }

    @Test func incrementalCursorKeepsIncompleteUTF8UntilNewlineEvenAcrossRelaunches() async throws {
        let fixture = try Fixture()
        defer { fixture.clean() }
        let tail = Data(second.utf8)
        let start = try #require(tail.range(of: Data("第".utf8))).lowerBound + 1
        let partial = try fixture.append(Data(first.utf8) + tail.prefix(start))
        let initial = fixture.open()
        let skipped = try await initial.scan(partial, tools: false)
        let entry = try await fixture.onlyEntry(in: initial)
        #expect(skipped == 0 && entry.count == 1)
        let completeJSON = try fixture.append(Data(tail.dropFirst(start).dropLast()))
        let pending = fixture.open()
        _ = try await pending.scan(completeJSON, tools: false)
        let beforeNewline = try await pending.read(entry.id)
        #expect(beforeNewline.map(\.text) == ["hello from fixture"])
        let finished = try fixture.append(Data([10]))
        let final = fixture.open()
        _ = try await final.scan(finished, tools: false)
        _ = try await final.scan(finished, tools: false)
        let restored = fixture.open()
        let current = try await fixture.onlyEntry(in: restored)
        let messages = try await restored.read(current.id)
        #expect(current.id == entry.id && current.count == 2)
        #expect(messages.map(\.text) == ["hello from fixture", "第二条回复"])
        #expect(messages.map(\.role) == [.user, .assistant])
    }

    @Test func identicalSessionIDsStaySeparateAcrossClientsAndReplayIsIdempotent() async throws {
        let fixture = try Fixture()
        defer { fixture.clean() }
        let samples: [(Client, String)] = [
            (.codex, first),
            (.claudeCode, #"{"type":"user","uuid":"id","message":{"role":"user","content":"claude sample"}}"# + "\n"),
            (.antigravity, #"{"type":"USER_INPUT","step_index":0,"content":"antigravity sample"}"# + "\n"),
            (.harness, #"{"type":"user/message","data":{"content":"harness sample"}}"# + "\n")
        ]
        var files: [String: FileParse] = [:]
        for (client, source) in samples {
            files.merge(try fixture.append(Data(source.utf8), client: client)) { old, _ in old }
        }
        let vault = fixture.open()
        let missed = try await vault.scan(files, tools: false)
        #expect(missed == 0)
        let chat = ArchiveMessage(role: .user, text: "chat sample", date: fixture.date, sourceID: "message-1")
        for _ in 0..<2 {
            try await vault.append([chat], client: .chat, session: "session", project: "p", date: fixture.date)
        }
        _ = try await vault.scan(files, tools: true)
        let entries = try await vault.list()
        #expect(Set(entries.map(\.client)) == Set(Client.allCases))
        #expect(entries.count == 5 && Set(entries.map(\.id)).count == 5)
        for entry in entries {
            let messages = try await vault.read(entry.id)
            #expect(messages.count == 1 && messages.first?.role == .user)
        }
        let matches = try await vault.search("SAMPLE")
        #expect(matches.count == 4 && matches.values.allSatisfy { $0 == 0 })
    }

    @Test func fallbackWithoutAnIDRetainsDifferentMessagesButReconcilesMirrors() async throws {
        let fixture = try Fixture()
        defer { fixture.clean() }
        let early = ArchiveMessage(role: .assistant, text: "one", date: fixture.date, sourceID: "fallback:")
        let later = ArchiveMessage(role: .assistant, text: "two", date: fixture.date.addingTimeInterval(1), sourceID: "fallback:")
        let authoritative = ArchiveMessage(role: .assistant, text: "one", date: fixture.date.addingTimeInterval(1), sourceID: "message:m1")
        let repeated = ArchiveMessage(role: .assistant, text: "one", date: fixture.date.addingTimeInterval(12), sourceID: "message:m2")
        let vault = fixture.open()
        try await vault.append([early, later, early], client: .codex, session: "s", project: "p", date: fixture.date)
        try await vault.append([authoritative, authoritative, repeated], client: .codex, session: "s", project: "p", date: fixture.date)
        let entry = try await fixture.onlyEntry(in: vault)
        let messages = try await vault.read(entry.id)
        #expect(messages == [authoritative, later, repeated])
    }

    @Test func undatedEventsAreDistinctByLineAndStableAfterReplay() async throws {
        let fixture = try Fixture()
        defer { fixture.clean() }
        let row = #"{"type":"event_msg","payload":{"type":"user_message","message":"again"}}"# + "\n"
        let firstFiles = try fixture.append(Data(row.utf8))
        let initial = fixture.open()
        _ = try await initial.scan(firstFiles, tools: false)
        let entry = try await fixture.onlyEntry(in: initial)
        let files = try fixture.append(Data(row.utf8))
        let reopened = fixture.open()
        _ = try await reopened.scan(files, tools: false)
        let messages = try await reopened.read(entry.id)
        #expect(messages.map(\.text) == ["again", "again"])
        // Changing tool inclusion forces a complete reread of the same bytes.
        _ = try await reopened.scan(files, tools: true)
        let replayed = try await reopened.read(entry.id)
        #expect(replayed == messages)
    }

    @Test func toolsAreOptInAndTogglingThemCannotReviveADeletedConversation() async throws {
        let fixture = try Fixture()
        defer { fixture.clean() }
        let tool = #"{"type":"response_item","payload":{"type":"function_call_output","call_id":"t1","output":"tool sample"}}"# + "\n"
        let files = try fixture.append(Data((first + tool).utf8))
        let vault = fixture.open()
        _ = try await vault.scan(files, tools: false)
        let entry = try await fixture.onlyEntry(in: vault)
        #expect(entry.count == 1)
        _ = try await vault.scan(files, tools: true)
        let messages = try await vault.read(entry.id)
        #expect(messages.map(\.role) == [.user, .tool])
        try await vault.remove(entry.id)
        #expect(!FileManager.default.fileExists(atPath: fixture.sealed(entry.id).path))
        let again = fixture.open()
        _ = try await again.scan(try fixture.append(Data(second.utf8)), tools: false)
        try await again.append(messages, client: .codex, session: "session", project: "p", date: fixture.date)
        let empty = try await again.list()
        #expect(empty.isEmpty)
        await #expect(throws: ArchiveVault.Failure.self) { _ = try await again.read(entry.id) }
        try await again.append(messages, client: .chat, session: "session", project: "p", date: fixture.date)
        let other = try await fixture.onlyEntry(in: again)
        #expect(other.client == .chat)
    }

    @Test func eraseRemovesSealedFilesButLeavesSourceAndUnrelatedFilesAlone() async throws {
        let fixture = try Fixture()
        defer { fixture.clean() }
        let files = try fixture.append(Data(first.utf8))
        let vault = fixture.open()
        _ = try await vault.scan(files, tools: false)
        let entry = try await fixture.onlyEntry(in: vault)
        let other = fixture.base.appendingPathComponent("unrelated.txt")
        try Data("keep".utf8).write(to: other)
        try await vault.erase()
        #expect(!FileManager.default.fileExists(atPath: fixture.catalog.path))
        #expect(!FileManager.default.fileExists(atPath: fixture.sealed(entry.id).path))
        #expect(try Data(contentsOf: other) == Data("keep".utf8))
        let path = try #require(files.keys.first)
        #expect(try Data(contentsOf: URL(fileURLWithPath: path)) == Data(first.utf8))
        let entries = try await fixture.open().list()
        #expect(entries.isEmpty)
    }
}
