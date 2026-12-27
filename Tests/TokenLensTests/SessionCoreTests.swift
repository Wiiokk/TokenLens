import Foundation
import Testing
@testable import TokenLens

struct SessionCoreTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["LENS_TEST_CORE"] != nil))
    func inProcessSessionIndex() async throws {
        let binary = try #require(ProcessInfo.processInfo.environment["LENS_TEST_CORE"])
        let home = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: home) }
        try SessionCore.makeSample(at: home)
        let core = SessionCore(path: URL(fileURLWithPath: binary), home: home, base: home.appending(path: "db"))
        let sources = try await core.sources()
        #expect(sources.count >= 30)
        #expect(sources.contains { $0.id == "codex" && $0.found > 0 })
        let list = Data(#"{"method":"sessions","params":{"offset":0,"scope":"all","limit":100,"rootsOnly":false}}"#.utf8)
        await #expect(throws: HUDLink.Failure.self) { try await core.query(list) }
        for _ in 0..<2 {
            for _ in 0..<5 {
                if try await core.scan(["codex"]).complete { break }
            }
            let data = try await core.query(list)
            let page = try HUDLink.list(data, offset: 0)
            #expect(page.rows.count == 1)
            let row = try #require(page.rows.first)
            #expect(row.tokens == 1084)
            let args: [String: Any] = ["id": row.id, "messageCursor": 0, "messageLimit": 100, "callLimit": 1]
            let detail = try JSONSerialization.data(withJSONObject: ["method":"session_detail", "params":args])
            let payload = try await core.query(detail)
            let conversation = try HUDLink.detail(payload, cursor: 0)
            #expect(conversation.rows.map(\.text) == ["Review the release notes", "All three entries match the changes."])
            await core.close()
            await #expect(throws: HUDLink.Failure.self) { try await core.query(list) }
        }
        try await core.clearIndexes()
        #expect(try FileManager.default.contentsOfDirectory(atPath: home.appending(path: "db").path).isEmpty)
        #expect(FileManager.default.fileExists(atPath: home.appending(path: ".codex/sessions").path))
    }
}
