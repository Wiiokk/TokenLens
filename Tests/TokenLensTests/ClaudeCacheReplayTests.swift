import Charts
import Foundation
import SwiftUI
import Testing
@testable import TokenLens

struct ClaudeCacheReplayTests {
    private func temporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func observation(_ session: String, _ requests: Int, _ misses: Int, _ expected: Int,
                             _ tokens: Int, _ last: Int) throws -> Data {
        try JSONSerialization.data(withJSONObject: [
            "session_id": session, "cwd": "/private/secretproject", "prompt_id": "private-id",
            "prompt_cache": ["requests": requests, "misses": misses, "expected_rebuilds": expected,
                             "miss_recache_tokens": tokens, "last_miss_at": last,
                             "last_miss_cause": ["causes": ["tools_changed", "secret-custom-text"]]]
        ])
    }

    @Test func cumulativeSnapshotsAreIsolatedRedactedAndNeverInventHistory() throws {
        let folder = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let instant: (Int) -> Date = { Date(timeIntervalSince1970: Double($0)) }
        let base = try observation("one", 10, 2, 1, 2000, 100)
        let fresh = try observation("one", 20, 4, 2, 5000, 190)
        #expect(try ClaudeCacheReplay.record(base, at: instant(120), directory: folder) == "one")
        #expect(ClaudeCacheReplay.marks(for: "one", in: folder).isEmpty)
        #expect(try ClaudeCacheReplay.record(fresh, at: instant(200), directory: folder) == "one")
        #expect(try ClaudeCacheReplay.record(fresh, at: instant(202), directory: folder) == nil)
        #expect(try ClaudeCacheReplay.record(base, at: instant(203), directory: folder) == nil)
        let olderCLI = Data(#"{"session_id":"one","version":"2.1.150"}"#.utf8)
        #expect(try ClaudeCacheReplay.record(olderCLI, at: instant(210), directory: folder) == nil)
        let marks = ClaudeCacheReplay.marks(for: "one", in: folder)
        #expect(marks.map(\.date) == [instant(190), instant(200)])
        #expect(marks.map(\.count) == [2, 1])
        #expect(marks.map(\.tokens) == [3000, nil])
        #expect(marks[0].causes == ["tools_changed"])
        #expect(marks[1].approximateTime)
        let interval = DateInterval(start: instant(190), end: instant(200))
        #expect(ClaudeCacheReplay.marks(for: "one", in: folder, interval: interval) == [marks[0]])
        #expect(ClaudeCacheReplay.marks(for: "other", in: folder).isEmpty)
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        let text = try String(contentsOf: #require(files.first), encoding: .utf8)
        #expect(!text.contains("private") && !text.contains("secret") && !text.contains("prompt_id"))
    }

    @Test func newerProviderMissCanRebaseAResumedSession() throws {
        let folder = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let original = try observation("resumed", 10, 3, 2, 9000, 60)
        let restarted = try observation("resumed", 2, 1, 0, 1000, 130)
        let following = try observation("resumed", 3, 2, 0, 5000, 160)
        try ClaudeCacheReplay.record(original, at: Date(timeIntervalSince1970: 90), directory: folder)
        try ClaudeCacheReplay.record(restarted, at: Date(timeIntervalSince1970: 135), directory: folder)
        try ClaudeCacheReplay.record(original, at: Date(timeIntervalSince1970: 151), directory: folder)
        try ClaudeCacheReplay.record(following, at: Date(timeIntervalSince1970: 165), directory: folder)
        let marks = ClaudeCacheReplay.marks(for: "resumed", in: folder)
        #expect(marks.map(\.tokens) == [4000])
    }

    @Test func parallelCallbacksDoNotMultiplyMisses() throws {
        let folder = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let zero = try observation("same", 1, 0, 0, 0, 0)
        let one = try observation("same", 2, 1, 0, 9999, 100)
        try ClaudeCacheReplay.record(zero, at: .init(timeIntervalSince1970: 50), directory: folder)
        DispatchQueue.concurrentPerform(iterations: 20) { _ in
            _ = try? ClaudeCacheReplay.record(one, at: .init(timeIntervalSince1970: 120), directory: folder)
        }
        #expect(ClaudeCacheReplay.marks(for: "same", in: folder).map(\.tokens) == [9999])
    }

    @Test func wrapperPreservesOriginalCommandsAndUnrelatedSettings() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appending(path: "settings.json")
        let fake = directory.appending(path: "missing binary with '")
        let config = ClaudeCacheSetup(url: url, binary: fake.path)
        let command = "/bin/cat\nprintf 'done'"
        try ClaudeUserSettings.update(url) { $0["statusLine"] = ["type": "command", "command": command, "padding": 2] }
        try FileManager.default.setAttributes([.posixPermissions: 0o640], ofItemAtPath: url.path)
        try config.setEnabled(true)
        try config.setEnabled(true)
        #expect(try config.installed())
        let wrapped = try #require((ClaudeUserSettings.read(url)["statusLine"] as? [String: Any])?["command"] as? String)
        let script = Process()
        script.executableURL = URL(fileURLWithPath: "/bin/sh"); script.arguments = ["-c", wrapped]
        let input = Pipe(), output = Pipe()
        script.standardInput = input; script.standardOutput = output
        try script.run()
        let payload = "hello\n\n"
        input.fileHandleForWriting.write(Data(payload.utf8)); try input.fileHandleForWriting.close()
        script.waitUntilExit()
        #expect(script.terminationStatus == 0)
        #expect(String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self) == payload + "done")
        try ClaudeUserSettings.update(url) { $0["hooks"] = ["Stop": []] }
        try config.setEnabled(false)
        let restored = try ClaudeUserSettings.read(url)
        #expect(restored["hooks"] != nil)
        #expect((restored["statusLine"] as? [String: Any])?["command"] as? String == command)
        #expect((restored["statusLine"] as? [String: Any])?["padding"] as? Int == 2)
        #expect((try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? NSNumber)?.intValue == 0o640)
        try ClaudeUserSettings.update(url) { $0.removeValue(forKey: "statusLine") }
        try config.setEnabled(true); try config.setEnabled(false)
        #expect(try ClaudeUserSettings.read(url)["statusLine"] == nil)
        try Data("{malformed".utf8).write(to: url)
        #expect(throws: (any Error).self) { try config.setEnabled(true) }
        #expect(try String(contentsOf: url, encoding: .utf8) == "{malformed")
    }

    @Test @MainActor func cacheTicksAndDiagnosticReadoutRenderAtCompactWidth() throws {
        let start = Date(timeIntervalSince1970: 1_700_000_000), end = start.addingTimeInterval(3600)
        let marks = ClaudeCacheReplay.demoMarks(from: start, to: end)
        for light in [true, false] {
            let view = VStack(alignment: .leading, spacing: 8) {
                Text("请求上下文").font(.mono(11, weight: .semibold))
                Chart {
                    LineMark(x: .value("时间", start), y: .value("上下文", 3000))
                    LineMark(x: .value("时间", end), y: .value("上下文", 12000))
                    CacheReplayTicks(marks: marks, selectedID: marks.last?.id)
                }.chartXScale(domain: start...end).frame(height: 100)
                CacheReplayReadout(mark: marks.last, isEmpty: false)
            }.padding(12).frame(width: 520).background(light ? Color.white : Color.black)
                .environment(\.colorScheme, light ? .light : .dark)
            let png = try view.renderedPNG(opaque: true)
            #expect(png.count > 1000)
            if let directory = ProcessInfo.processInfo.environment["TOKENLENS_CACHE_FIXTURES"] {
                try png.write(to: URL(fileURLWithPath: directory).appending(path: light ? "cache-light.png" : "cache-dark.png"))
            }
        }
    }
}
