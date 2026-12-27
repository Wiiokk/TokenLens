import AppKit
import Foundation
import Testing
@testable import TokenLens

struct HUDPanelDataTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private func event(_ id: String, seconds: TimeInterval, count: Int, client: Client = .codex,
                       kind: EventKind = .request) -> UsageEvent {
        UsageEvent(recordID: id, date: now.addingTimeInterval(seconds), sessionId: "session", project: "Space",
                   model: "demo", vendor: .openai, client: client, input: count, output: 0,
                   write5m: 0, write1h: 0, cacheRead: 0, fast: false, kind: kind)
    }

    @Test func lastMinuteRollsEverySecondWithNoGhostOrDuplicateRequests() throws {
        var tape = HUDMinute()
        for row in [event("expired", seconds: -59.01, count: 800),
                    event("a", seconds: -59, count: 90), event("a", seconds: -59, count: 90),
                    event("a", seconds: -50, count: 14), event("b", seconds: -1.2, count: 5),
                    event("c", seconds: -1.1, count: 7),
                    event("d", seconds: -1, count: 300, kind: .compaction),
                    event("e", seconds: 0, count: 20), event("f", seconds: 1, count: 19)] {
            tape.include(row)
        }
        let sample = tape.frame(at: now)
        #expect(sample.samples.count == 60)
        #expect(sample.tokens == 122 && sample.requests == 4)
        #expect(sample.peak == 90 && sample.samples[57] == .init(tokens: 12, requests: 2))
        #expect(sample.samples.last?.tokens == 20)
        let next = tape.frame(at: now.addingTimeInterval(1))
        #expect(next.tokens == 51 && next.requests == 4)
        #expect(next.samples[56] == sample.samples[57])
        #expect(tape.frame(at: now.addingTimeInterval(61)).requests == 0)
    }

    @Test func boostedReceiptsOnlySupplementTheSameSourceAndNeverCountTwice() throws {
        var tape = HUDMinute()
        tape.include(event("a", seconds: -38, count: 30))
        tape.include(event("b", seconds: -10, count: 100))
        let pending = [event("a", seconds: -30, count: 64), event("b", seconds: -10, count: 70),
                       event("c", seconds: 0, count: 19), event("d", seconds: -2, count: 500, client: .antigravity),
                       event("e", seconds: 2, count: 801)].compactMap {
            BoostReading($0, scope: .all, since: .distantPast)
        }
        let owned = Dictionary(uniqueKeysWithValues: pending.map { ($0.id, $0) })
        tape.merge(owned, for: .chatgpt, at: now)
        tape.merge(owned, for: .chatgpt, at: now)
        let sample = tape.frame(at: now)
        #expect(sample.tokens == 183 && sample.requests == 3)
        #expect(sample.samples[21].requests == 0 && sample.samples[29].tokens == 64)
        #expect(tape.frame(at: now.addingTimeInterval(1)).tokens == sample.tokens)
    }

    @Test func sevenCalendarDaysRespectScopePrivacyAndLocalMidnight() throws {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = try #require(TimeZone(identifier: "Asia/Shanghai"))
        let day = cal.startOfDay(for: now)
        let edge = day.timeIntervalSince(now) - 6 * 86400
        let events = [event("a", seconds: edge - 1, count: 5000), event("b", seconds: edge, count: 4),
                      event("c", seconds: edge + 5, count: 9000, client: .antigravity),
                      event("d", seconds: 0, count: 15), event("e", seconds: 1, count: 2000)]
        let week = try #require(HUDActivityWeek.build(events, provider: .chatgpt, hideNames: false, now: now, calendar: cal))
        #expect(week.days.count == 7 && week.days[0].slots[0] == 4 && week.days[6].requests == 1)
        #expect(week.total == 19 && week.peak == 15)
        #expect(week.projects.first?.id == "Space" && week.models.first?.tokens == 19)
        let hidden = try #require(HUDActivityWeek.build(events, provider: .antigravity, hideNames: true, now: now, calendar: cal))
        #expect(hidden.total == 9000 && hidden.projects.isEmpty)
    }

    @MainActor @Test func primaryTabsHaveWorkingIconsAndHonorVisibilitySettings() {
        var options = HUDOptions()
        #expect(HUDSection.sections(options: options) == HUDSection.allCases)
        for section in HUDSection.allCases {
            #expect(!section.title.isEmpty && NSImage(systemSymbolName: section.symbol, accessibilityDescription: nil) != nil)
        }
        options.chrome.showSessions = false
        #expect(HUDSection.sections(options: options) == [.glance, .quota, .burn, .pace, .tokens, .cost, .activity])
        options.chrome.showUsage = false
        #expect(HUDSection.sections(options: options) == [.glance, .quota, .burn])
    }
}

extension HUDPanelDataTests {
    @Test func movingClockDoesNotRescanHistory() throws {
        let stress = ProcessInfo.processInfo.environment["LENS_HUD_LARGE_LEDGER"] == "1"
        let size = stress ? 100_000 : 2_000
        let events = (0..<size).map { i in
            event("tx\(i)", seconds: -Double(size - 1 - i) * 0.25, count: 300)
        }
        let clock = ContinuousClock()
        let begin = clock.now
        let summary = HUDRecentSession.build(events, now: now)
        let calculated = clock.now
        let stats = try #require(summary.stats[.chatgpt])
        #expect(stats.periods[.day]?.total.total == 300 * size)
        let window = stats.minute.frame(at: now)
        #expect(window.samples.count == 60 && window.requests == 237)
        #expect(window.tokens == window.requests * 300)
        var checksum = 0
        let rounds = stress ? 10_000 : 64
        for i in 0..<rounds {
            checksum += stats.minute.frame(at: now.addingTimeInterval(Double(i % 60))).requests
        }
        let finished = clock.now
        #expect(checksum > 0 && stats.minute.frame(at: now.addingTimeInterval(60)).requests == 0)
        if stress {
            print("HUD: \(size) receipts \(begin.duration(to: calculated)), \(rounds) frames \(calculated.duration(to: finished))")
        }
    }
}

extension HUDPanelDataTests {
    @Test func minuteTraceStartsAtZeroKeepsSilenceAndReachesActualTotal() {
        var tape = HUDMinute()
        for row in [event("a", seconds: -59, count: 7), event("b", seconds: -20, count: 91_000),
                    event("c", seconds: -20, count: 5), event("d", seconds: 0, count: 9)] {
            tape.include(row)
        }
        let frame = tape.frame(at: now)
        #expect(frame.cumulative.count == 61 && frame.cumulative[0] == 0)
        #expect(frame.cumulative[1...39].allSatisfy { $0 == 7 })
        #expect(frame.cumulative[40...59].allSatisfy { $0 == 91_012 })
        #expect(frame.cumulative[60] == frame.tokens && frame.tokens == 91_021)
        let next = tape.frame(at: now.addingTimeInterval(1))
        #expect(next.cumulative[0] == 0 && next.cumulative[1] == 0 && next.cumulative.last == 91_014)
        #expect(tape.frame(at: now.addingTimeInterval(60)).cumulative.allSatisfy { $0 == 0 })
    }

    @Test func dailyCounterAggregatesNewIDsAndSkipsReplaysCorrectionsAndSwitches() throws {
        var pickup = HUDTokenPickup()
        let midnight = now.addingTimeInterval(-3200)
        let second = Int(now.timeIntervalSince1970)
        var tape = HUDMinute()
        tape.include(event("a", seconds: -9, count: 8))
        func sample(_ value: Int, _ tick: Int = 0, provider: HomeProvider = .chatgpt,
                    day: Date? = nil, boost: Bool = false) -> HUDTokenPickup.Sample {
            .init(provider: provider, day: day ?? midnight, second: second + tick, confirmed: value,
                  pending: 0, tape: tape, boosting: boost)
        }
        pickup.update(sample(508), animated: true)
        #expect(pickup.sequence == 0)
        tape.include(event("b", seconds: 0, count: 4))
        tape.include(event("c", seconds: 0, count: 16))
        pickup.update(sample(528), animated: true)
        #expect(pickup.sequence == 1 && pickup.gain == 20)
        pickup.update(sample(528, 1), animated: true)
        #expect(pickup.sequence == 1 && pickup.gain == 20)
        tape.include(event("b", seconds: 0, count: 17))
        pickup.update(sample(541, 2), animated: true)
        #expect(pickup.gain == 0)
        tape.include(event("late", seconds: -30, count: 1_000))
        pickup.update(sample(1_541, 3), animated: true)
        tape.include(event("d", seconds: 2, count: 90))
        pickup.update(sample(1_631, 4), animated: false)
        tape.include(event("e", seconds: 4, count: 90))
        pickup.update(sample(1_721, 5, provider: .claude), animated: true)
        pickup.update(sample(4_000, 6, day: now), animated: true)
        pickup.update(sample(4_025, 7, day: now, boost: true), animated: true)
        #expect(pickup.sequence == 1 && pickup.gain == 0)
        #expect(pickup.current?.total == 4_025)
        pickup.update(nil, animated: true)
        #expect(pickup.current == nil)
    }

    @Test func oneBoostFlightAcrossProjectionAndLedgerHandoff() throws {
        var pickup = HUDTokenPickup()
        let day = now.addingTimeInterval(-15)
        var confirmed = HUDMinute()
        confirmed.include(event("known", seconds: -9, count: 10))
        let second = Int(now.timeIntervalSince1970)
        func sample(_ tape: HUDMinute, _ amount: Int, _ pending: Int, _ tick: Int) -> HUDTokenPickup.Sample {
            .init(provider: .chatgpt, day: day, second: second + tick, confirmed: amount, pending: pending,
                  tape: tape, boosting: true)
        }
        pickup.update(sample(confirmed, 110, 0, 0), animated: true)
        let fresh = event("fresh", seconds: 0, count: 65)
        let rows = [fresh, event("known", seconds: -9, count: 10),
                    event("yesterday", seconds: -16, count: 2_000)].compactMap {
            BoostReading($0, scope: .all, since: .distantPast)
        }
        var tape = confirmed
        let additional = tape.merge(Dictionary(uniqueKeysWithValues: rows.map { ($0.id, $0) }),
                                    for: .chatgpt, at: now, since: day)
        #expect(additional == 65)
        #expect(tape.frame(at: now).tokens == 2_075)
        pickup.update(sample(tape, 110, additional, 1), animated: true)
        #expect(pickup.sequence == 1 && pickup.gain == 65)
        pickup.update(sample(confirmed, 110, 0, 2), animated: true)
        #expect(pickup.current?.total == 175)
        confirmed.include(fresh)
        pickup.update(sample(confirmed, 175, 0, 3), animated: true)
        #expect(pickup.sequence == 1 && pickup.current?.total == 175)
        let fallback = sample(confirmed, 175, 23, 4)
        pickup.update(fallback, animated: true)
        pickup.update(sample(confirmed, 175, 0, 8), animated: true)
        #expect(pickup.current?.total == 175 && pickup.sequence == 1)
    }

    @Test func ledgerSortingPreservesEqualKeysAndTheirFullPayload() {
        for count in [0, 1, 255, 256, 1021] {
            var rows: [UsageEvent] = []
            for i in 0..<count {
                rows.append(event("r\(i % 15)", seconds: Double(i * 17 % 53), count: 1 + i))
            }
            let expected = rows.sorted { a, b in
                a.date == b.date ? a.recordID < b.recordID : a.date < b.date
            }.map(\.total)
            UsageLoader.orderEvents(&rows)
            #expect(rows.map(\.total) == expected)
            UsageLoader.orderEvents(&rows)
            #expect(rows.map(\.total) == expected)
        }
    }

    @Test func bulkCompactionOwnersResolveOnceAcrossFilesInBothDirections() {
        let cases = (0..<8).map { i in
            var file = ExecutionLedger()
            file.turns["t\(i)"] = ExecutionTurnRecord(id: "t\(i)", threadID: "thread-\(i)",
                                                       ownerIsExplicit: true, observedAt: now)
            file.compactions["c\(i)"] = ExecutionCompaction(id: "c\(i)", threadID: "stale",
                                                           turnID: "t\(7-i)", date: now)
            return file
        }
        for input in [cases, Array(cases.reversed())] {
            var pairwise = ExecutionLedger()
            var bulk = ExecutionLedger()
            for page in input {
                pairwise.merge(page)
                bulk.merge(page, resolveOwners: false)
            }
            bulk.resolveCompactionOwners()
            #expect(bulk.compactions.mapValues(\.threadID) == pairwise.compactions.mapValues(\.threadID))
            for i in cases.indices { #expect(bulk.compactions["c\(i)"]?.threadID == "thread-\(7-i)") }
        }
    }
}
