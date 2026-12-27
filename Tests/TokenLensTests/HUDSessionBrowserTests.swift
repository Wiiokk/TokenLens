import Foundation
import Testing
@testable import TokenLens

struct HUDSessionBrowserTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private var calendar: Calendar {
        var value = Calendar(identifier: .gregorian)
        value.timeZone = TimeZone(secondsFromGMT: 0)!
        return value
    }

    private func request(_ id: String, age: Double = 0, client: Client = .codex, input: Int = 10) -> UsageEvent {
        UsageEvent(turnID: "t", contextWindow: 128_000, date: now.addingTimeInterval(-age), sessionId: id,
                   project: "Repo", projectDirectory: "/example/workspaces/repo", model: "model", vendor: .openai,
                   client: client, input: input, output: 5, write5m: 2, write1h: 0, cacheRead: 23, fast: false, thinking: 3)
    }

    private func collect(_ events: [UsageEvent]) -> [HUDSession] {
        HUDSessionIndex.collect(events: events, costs: events.map { _ in .complete(1) }, ledger: ExecutionLedger(),
                                signals: [], archives: [], metadata: ["same": .init(title: "Private", file: "/tmp/a")],
                                now: now, calendar: calendar)
    }

    @Test func dailySummaryExcludesEarlierDaysButKeepsWholeSession() throws {
        let rows = collect([request("old", age: 86_401), request("new", age: 86_400), request("new"),
                            request("big", input: 90)])
        let view = HUDSessionBrowser.build(rows, filter: .init(scope: .active), now: now, calendar: calendar)
        #expect(view.count == 2)
        #expect(view.today.total == 160)
        #expect(view.today.cost == 2)
        #expect(view.leaders.map(\.id.session) == ["big", "new"])
        let row = try #require(rows.first { $0.id.session == "new" })
        #expect(row.turnCount == 1)
        #expect(row.totals.total == 80)
        #expect(row.trailing.first?.total == 34)
        #expect(row.trailing.first?.thinking == 6)
        #expect(row.trailing.first?.output == 4)
        #expect(HUDSessionBrowser.build(rows, filter: .init(), now: now, calendar: calendar).groups.count == 2)
    }

    @Test func localArchiveFollowsVaultIdentityAndSeparatesClients() throws {
        let rows = collect([request("same"), request("same", client: .claudeCode)])
        #expect(rows.allSatisfy { $0.title.isEmpty && $0.log == nil })
        let key = HUDSessionKey(client: .codex, session: "same")
        var filter = HUDSessionFilter()
        filter.archived = filter.toggling(key)
        #expect(!String(decoding: filter.archived, as: UTF8.self).contains("same"))
        #expect(HUDSessionBrowser.build(rows, filter: filter).groups.first?.sessions.first?.id.client == .claudeCode)
        filter.scope = .archived
        #expect(HUDSessionBrowser.build(rows, filter: filter).groups.first?.sessions.first?.id == key)
        let vault = HUDSessionKey(client: .codex, session: key.shelfID, archiveOnly: true)
        filter.archived = filter.toggling(vault)
        #expect(filter.markers.isEmpty)
        #expect(HUDSessionBrowser.build(rows, filter: filter).groups.isEmpty)
    }

    @Test func pathProjectAndProviderFiltersComposeWithoutOpeningChat() {
        let rows = collect([request("same"), request("other", client: .claudeCode)])
        var filter = HUDSessionFilter(query: " WORKSPACES ", client: .codex, project: "Repo")
        #expect(HUDSessionBrowser.build(rows, filter: filter).count == 1)
        filter.query = "/tmp/a"
        #expect(HUDSessionBrowser.build(rows, filter: filter).count == 1)
        filter.query = "private"
        filter.project = "Other"
        #expect(HUDSessionBrowser.build(rows, filter: filter).count == 0)
    }

    @Test func resumeRouteOnlyAcceptsCanonicalClaudeSessionIDs() {
        let uuid = "00000000-0000-4000-8000-000000000001"
        let target = HUDSessionKey(client: .claudeCode, session: uuid)
        #expect(target.claudeURL?.absoluteString == "claude://resume?session=" + uuid)
        #expect(HUDSessionKey(client: .claudeCode, session: uuid + "&x=1").claudeURL == nil)
        #expect(HUDSessionKey(client: .codex, session: uuid).claudeURL == nil)
        #expect(HUDSessionKey(client: .claudeCode, session: uuid, archiveOnly: true).claudeURL == nil)
    }

    @Test func largeLedgerKeepsMiniaturesBounded() throws {
        var item = request("many")
        item.turnID = nil
        let rows = collect(Array(repeating: item, count: 100_000))
        let row = try #require(rows.first)
        #expect(row.trailing.count == 30)
        #expect(row.turnCount == 0)
        #expect(row.today?.total == 4_000_000)
        #expect(row.totals.requests == 100_000)
    }
}
