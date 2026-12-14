import Foundation
import Testing
@testable import TokenLens

struct ProjectStoryTests {
    private let fm = FileManager.default
    private func temporaryFolder() throws -> URL {
        let path = fm.temporaryDirectory.appendingPathComponent("tl-project-tests-" + UUID().uuidString)
        try fm.createDirectory(at: path, withIntermediateDirectories: true)
        return path
    }
    private func git(_ cwd: URL, _ args: [String], time: String = "2025-03-01T12:00:00Z") throws {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        task.arguments = ["-C", cwd.path, "-c", "user.name=Test", "-c", "user.email=test@example.invalid",
                          "-c", "commit.gpgSign=false", "-c", "tag.gpgSign=false"] + args
        var env = ProcessInfo.processInfo.environment
        env["GIT_AUTHOR_DATE"] = time
        env["GIT_COMMITTER_DATE"] = time
        task.environment = env
        task.standardError = FileHandle.nullDevice
        task.standardOutput = FileHandle.nullDevice
        try task.run()
        task.waitUntilExit()
        try #require(task.terminationStatus == 0)
    }
    @Test func worktreeSubdirectoryAndTagsUseCommonGitIdentity() throws {
        let temp = try temporaryFolder(); defer { try? fm.removeItem(at: temp) }
        let repo = temp.appendingPathComponent("main"), wt = temp.appendingPathComponent("feature")
        try fm.createDirectory(at: repo, withIntermediateDirectories: true)
        try git(repo, ["init", "-q"])
        try git(repo, ["commit", "--allow-empty", "-m", "Synthetic"])
        try git(repo, ["tag", "v1.0.0"])
        try git(repo, ["tag", "-a", "v1.0.1", "-m", "Synthetic"], time: "2025-03-04T12:00:00Z")
        try git(repo, ["tag", "work-in-progress"])
        try git(repo, ["worktree", "add", "--detach", wt.path])
        let sub = wt.appendingPathComponent("src")
        try fm.createDirectory(at: sub, withIntermediateDirectories: true)
        let project = ProjectCatalog.resolve(directory: repo.path, fallback: "main")
        #expect(ProjectCatalog.resolve(directory: sub.path, fallback: "src").id == project.id)
        let tags = ProjectTags.load(for: project).sorted { $0.date < $1.date }
        #expect(tags.map(\.title) == ["v1.0.0", "v1.0.1"])
        #expect(tags.map(\.origin) == [.commit, .tag])
        #expect(tags.last!.date.timeIntervalSince(tags.first!.date) == 3 * 86_400)
    }
    @Test func missingDirectoriesStayDistinctAndMergedEventsRegroupAfterUndo() throws {
        let temp = try temporaryFolder(); defer { try? fm.removeItem(at: temp) }
        let u = UsageTests()
        var a = u.event(), b = u.event()
        a.project = "web"; b.project = "web"
        a.projectDirectory = temp.appendingPathComponent("a/web").path
        b.projectDirectory = temp.appendingPathComponent("b/web").path
        var events = [a, b]
        var catalog = ProjectCatalog.identify(&events)
        var journal = ProjectJournal()
        catalog.apply(journal, to: &events)
        let before = events.map(\.project)
        #expect(Set(before).count == 2)
        let refs = catalog.groups
        journal.merge(refs[0], into: refs[1])
        journal.merge(refs[1], into: refs[0])
        #expect(journal.merges.count == 1)
        catalog.apply(journal, to: &events)
        #expect(Set(events.map(\.project)).count == 1)
        journal.milestones.append(.init(id: "m", projectID: refs[0].id, date: .now, title: "合成测试", origin: .manual))
        let suite = "ProjectStoryTests." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        journal.save(to: defaults)
        #expect(ProjectJournal(defaults: defaults).root(journal.milestones[0].projectID) == refs[1].id)
        journal.merges = []
        catalog.apply(journal, to: &events)
        #expect(events.map(\.project) == before)
    }
    @Test func starWeightsAndSharedDatesUseDistinctLocalDaysAndExactRange() throws {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(secondsFromGMT: 8 * 3600)!
        let day = cal.startOfDay(for: Date(timeIntervalSince1970: 1_744_990_000))
        let next = cal.date(byAdding: .day, value: 1, to: day)!
        let end = cal.date(byAdding: .day, value: 2, to: day)!
        func event(_ label: String, _ date: Date, _ vendor: Vendor = .openai) -> UsageEvent {
            var e = UsageTests().event(vendor: vendor, at: date, input: 80, output: 20, cacheRead: 0)
            e.project = label
            return e
        }
        var events = [event("A",day), event("A",day.addingTimeInterval(5)), event("A",next),
                      event("B",day), event("B",next,.anthropic), event("B",end)]
        var catalog = ProjectCatalog.identify(&events)
        catalog.apply(.init(), to: &events)
        let facts = ProjectDays.build(events: events, catalog: catalog, interval: .init(start: day, end: end), vendor: .openai, calendar: cal)
        let range = DateInterval(start: day, end: end)
        let project = try #require(catalog.group(named: "A"))
        let subset = ProjectDays.build(sortedEvents: events.sorted { $0.date < $1.date }, catalog: catalog,
                                       interval: range, vendor: .openai, projectID: project.id, calendar: cal)
        #expect(Array(subset.rows.keys) == [project.id])
        #expect(subset.rows[project.id]?[day]?.tokens == facts.rows[project.id]?[day]?.tokens)
        #expect(subset.rows[project.id]?[next]?.sessions == facts.rows[project.id]?[next]?.sessions)
        let month = MonthlyAtlas(facts)
        let stars = month.stars(through: next)
        let a = try #require(stars.first(where: { $0.name == "A" })), b = try #require(stars.first(where: { $0.name == "B" }))
        #expect(a.tokens == 300 && b.tokens == 100)
        #expect(AtlasLink.between(a,b)?.days == [day])
        #expect(month.stars(through: day).first?.tokens == 200)
        #expect(month.stars(through: day.addingTimeInterval(-1)).isEmpty)
        #expect(month.stars(through: next.addingTimeInterval(12)).map(\.tokens) == month.full.map(\.tokens))
    }
}
