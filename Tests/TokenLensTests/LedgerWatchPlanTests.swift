import Testing
@testable import TokenLens

struct LedgerWatchPlanTests {
    private let example = LedgerWatchPlan(directories: [
        "/client/sessions", "/client/archived_sessions", "/client/vendor/brain", "/external/transcripts"
    ]) { path in
        switch path {
        case "/client/archived_sessions", "/client/vendor/brain": "/client"
        default: path
        }
    }

    @Test func parentWatchIgnoresUnrelatedSiblingWrites() {
        #expect(example.paths == ["/client/sessions", "/client", "/external/transcripts"])
        #expect(!example.needsScan(["/client/cache/db-wal", "/client/vendor/logs/network.log"]))
        #expect(!example.needsScan(["/client/sessions-backup/other.jsonl"]))
        #expect(example.needsScan(["/client/cache/db-wal", "/client/sessions/day/new.jsonl"]))
        #expect(example.needsScan(["/client/session_index.jsonl"]))
        #expect(example.needsScan(["/client/auth.json"]))
        #expect(example.needsScan(["/external/transcripts/old.jsonl.zst"]))
    }

    @Test func neverMissDiscoveryOrDroppedEventRecovery() {
        #expect(example.needsScan(["/client"]))
        #expect(example.needsScan(["/client/vendor"]))
        #expect(example.needsScan(["/client/ARCHIVED_SESSIONS"]))
        #expect(example.needsScan(["/client/vendor/brain/logs/file"]))
        #expect(example.needsScan([]))
        #expect(example.needsScan(["/client/cache"], mustRescan: true))
        #expect(example.needsScan(["/other"]))
    }
}
