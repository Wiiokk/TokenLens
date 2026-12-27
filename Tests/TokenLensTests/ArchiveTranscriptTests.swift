import Foundation
import Testing
@testable import TokenLens

struct ArchiveTranscriptTests {
    private let date = Date(timeIntervalSince1970: 1_800_000_000)

    private func message(_ role: ArchiveMessage.Role, _ text: String) -> ArchiveMessage {
        ArchiveMessage(role: role, text: text, date: date, sourceID: nil)
    }

    private func transcript(_ messages: [ArchiveMessage]) throws -> ArchiveTranscript {
        let entry = ArchiveEntry(id: "fixture", client: .codex, project: "Archive tests", date: date, count: messages.count)
        return try ArchiveTranscript(entry: entry, messages: messages)
    }

    @Test func searchJumpsAcrossBatchesWithoutOpeningOtherToolOutput() throws {
        var messages = Array(repeating: message(.assistant, "regular"), count: 302)
        messages[12] = message(.tool, "first result")
        messages[215] = message(.tool, String(repeating: "汉字👩🏽‍💻", count: 2400) + " private result")
        messages[217] = message(.tool, String(repeating: "hidden", count: 3000))
        let archive = try transcript(messages)
        var window = ArchiveTranscript.Window()
        let hits = try archive.matchingParts("RESULT")
        #expect(hits.count == 2)
        #expect(window.range(in: archive) == 0..<100)
        #expect(!window.visibleParts(in: archive).contains(hits[1]))
        window.reveal(hits[1], in: archive)
        #expect(window.range(in: archive) == 200..<300)
        #expect(window.expandedTools == [215])
        let shown = window.visibleParts(in: archive)
        #expect(shown.contains(hits[1]))
        #expect(shown.filter { archive.parts[$0].message == 217 }.count == 1)
        window.toggleTool(215)
        #expect(!window.visibleParts(in: archive).contains(hits[1]))
        window.loadEarlier()
        #expect(window.range(in: archive) == 100..<300)
        window.loadMore()
        #expect(window.range(in: archive) == 100..<302)
        window.reveal(hits[0], in: archive)
        #expect(window.range(in: archive) == 0..<100)
        #expect(window.expandedTools == [12])
    }

    @Test func messageBoundariesPreserveUnicodeAndEmbeddedLineBreaks() throws {
        let long = String(repeating: "👩🏽‍💻\r\n多行测试\n", count: 1800) + "Café"
        let archive = try transcript([message(.user, long), message(.assistant, ""), message(.tool, "CAFE")])
        let hits = try archive.matchingParts("cafe")
        #expect(hits.map { archive.parts[$0].message } == [0, 2])
        #expect(archive.parts[hits[0]].text.hasSuffix("Café"))
        let rebuilt = archive.parts.filter { $0.message == 0 }.map { String($0.text) }.joined()
        #expect(rebuilt.utf8.elementsEqual(long.utf8))
        #expect(try archive.matchingParts("").isEmpty)
        #expect(try archive.matchingParts("missing").isEmpty)
    }

    @Test func searchSpanningAChunkBoundaryFindsOriginalMessage() throws {
        let archive = try transcript([message(.assistant, String(repeating: "a", count: 1198) + "beginend")])
        #expect(archive.parts.count == 2)
        #expect(try archive.matchingParts("beginend") == [0])
    }

    @Test func safeWhenSelectionOrWindowNoLongerExists() throws {
        let full = try transcript(Array(repeating: message(.user, "a"), count: 218))
        let empty = try transcript([])
        var window = ArchiveTranscript.Window()
        window.reveal(217, in: full)
        #expect(window.range(in: full) == 200..<218)
        window.reveal(-1, in: empty)
        #expect(window.visibleParts(in: empty).isEmpty)
        let small = try transcript([message(.user, "b")])
        #expect(window.range(in: small) == 0..<1)
    }

    @Test func exportIsCompleteLiteralPrivateAndCanBeReplaced() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("chat.md")
        let unsafe = "```shell\n![](https://example.invalid/image.png)\n```\n<div>hello</div>"
        let messages = Array(repeating: message(.assistant, "chat"), count: 102) + [message(.tool, unsafe)]
        let archive = try transcript(messages)
        try archive.save(to: file)
        let output = try String(contentsOf: file, encoding: .utf8)
        #expect(output.contains("````\n" + unsafe + "\n````"))
        #expect(output.contains(date.ISO8601Format()))
        #expect(output.components(separatedBy: "\n## ").count == messages.count + 1)
        try transcript([message(.user, "replacement")]).save(to: file)
        let saved = try String(contentsOf: file, encoding: .utf8)
        #expect(saved.contains("replacement"))
        #expect(!saved.contains(unsafe))
        let attributes = try FileManager.default.attributesOfItem(atPath: file.path)
        #expect((attributes[.posixPermissions] as? NSNumber)?.intValue == 0o600)
    }
}
