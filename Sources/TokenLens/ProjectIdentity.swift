import Foundation

struct LocalProject: Identifiable, Codable, Hashable, Sendable {
    let id: String
    let name: String
    var directory: String?
    var gitDirectory: String?
}

struct ProjectMerge: Identifiable, Codable, Hashable, Sendable {
    let source: LocalProject
    let target: LocalProject
    var id: String { source.id }
}

struct ProjectMilestone: Identifiable, Codable, Hashable, Sendable {
    enum Origin: String, Codable, Sendable {
        case manual = "手动标记", tag = "标签时间", commit = "标签指向的提交时间"
    }
    let id: String
    let projectID: String
    let date: Date
    let title: String
    let origin: Origin
}

struct ProjectJournal: Codable, Sendable {
    var merges: [ProjectMerge] = []
    var milestones: [ProjectMilestone] = []

    private static let key = "projectJournal.v1"
    init() {}
    init(defaults: UserDefaults) {
        self = defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(Self.self, from: $0) } ?? Self()
    }
    func save(to defaults: UserDefaults) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.key) }
    }

    func root(_ id: String) -> String {
        var current = id
        var visited = Set<String>()
        while visited.insert(current).inserted, let link = merges.first(where: { $0.source.id == current }) {
            current = link.target.id
        }
        return current
    }

    mutating func merge(_ source: LocalProject, into target: LocalProject) {
        guard root(source.id) == source.id, root(target.id) == target.id, source.id != target.id else { return }
        merges.append(ProjectMerge(source: source, target: target))
    }
}

struct ProjectCatalog: Sendable {
    var projects: [String: LocalProject] = [:]
    private var names: [String: String] = [:]
    private var roots: [String: String] = [:]

    init() {}

    /// Resolve each distinct working directory once per changed ledger, not once per request.
    static func identify(_ events: inout [UsageEvent]) -> Self {
        var catalog = Self()
        var seen: [String: LocalProject] = [:]
        for index in events.indices {
            let path = events[index].projectDirectory
            let key = path.map { "dir:" + $0 } ?? "label:" + events[index].project
            let ref: LocalProject
            if let existing = seen[key] { ref = existing }
            else {
                ref = resolve(directory: path, fallback: events[index].project)
                seen[key] = ref
                catalog.projects[ref.id] = ref
            }
            events[index].sourceProjectID = ref.id
        }
        return catalog
    }

    mutating func apply(_ journal: ProjectJournal, to events: inout [UsageEvent]) {
        for link in journal.merges {
            if projects[link.target.id] == nil { projects[link.target.id] = link.target }
            if projects[link.source.id] == nil { projects[link.source.id] = link.source }
        }
        roots = projects.keys.reduce(into: [:]) { $0[$1] = journal.root($1) }
        let active = Set(roots.values)
        let byName = Dictionary(grouping: active.compactMap { projects[$0] }, by: \.name)
        names = [:]
        var used = Set<String>()
        // Reserve ordinary project names before generating disambiguated labels.
        for (name, group) in byName where group.count == 1 { names[group[0].id] = name; used.insert(name) }
        for name in byName.keys.sorted() where byName[name]!.count > 1 {
            for ref in byName[name]!.sorted(by: { $0.id < $1.id }) {
                let parent = ref.directory.map { URL(fileURLWithPath: $0).deletingLastPathComponent().lastPathComponent } ?? ""
                let base = parent.isEmpty ? name : name + " · " + parent
                var label = base, ordinal = 1
                while used.contains(label) { ordinal += 1; label = base + " · " + String(ordinal) }
                names[ref.id] = label
                used.insert(label)
            }
        }
        for i in events.indices {
            if let source = events[i].sourceProjectID, let label = names[roots[source] ?? source] {
                events[i].project = label
            }
        }
    }

    func rootID(_ id: String) -> String { roots[id] ?? id }
    func label(_ id: String) -> String { names[rootID(id)] ?? projects[id]?.name ?? id }
    var groups: [LocalProject] { names.keys.compactMap { projects[$0] }.sorted { label($0.id) < label($1.id) } }
    func group(named name: String) -> LocalProject? { names.first { $0.value == name }.flatMap { projects[$0.key] } }

    static func resolve(directory: String?, fallback: String) -> LocalProject {
        guard let directory, directory.hasPrefix("/") else {
            return LocalProject(id: "label:" + fallback, name: fallback.isEmpty ? "未知项目" : fallback)
        }
        let folder = URL(fileURLWithPath: directory).standardizedFileURL.resolvingSymlinksInPath()
        let fm = FileManager.default
        var exists: ObjCBool = false
        if fm.fileExists(atPath: folder.path, isDirectory: &exists), exists.boolValue {
            var cursor = folder
            while cursor.path != "/" {
                let entry = cursor.appendingPathComponent(".git")
                var isDirectory: ObjCBool = false
                if fm.fileExists(atPath: entry.path, isDirectory: &isDirectory) {
                    var git: URL?
                    if isDirectory.boolValue { git = entry }
                    else if let marker = try? String(contentsOf: entry, encoding: .utf8),
                            marker.hasPrefix("gitdir:") {
                        git = URL(fileURLWithPath: String(marker.dropFirst(7)).trimmingCharacters(in: .whitespacesAndNewlines),
                                  relativeTo: cursor.appendingPathComponent("", isDirectory: true))
                    }
                    if let git {
                        let actual = git.standardizedFileURL.resolvingSymlinksInPath()
                        let commonFile = actual.appendingPathComponent("commondir")
                        let common: URL
                        if let relative = try? String(contentsOf: commonFile, encoding: .utf8) {
                            common = URL(fileURLWithPath: relative.trimmingCharacters(in: .whitespacesAndNewlines),
                                         relativeTo: actual.appendingPathComponent("", isDirectory: true)).standardizedFileURL.resolvingSymlinksInPath()
                        } else { common = actual }
                        if fm.fileExists(atPath: common.appendingPathComponent("HEAD").path) {
                            let root = common.lastPathComponent == ".git" ? common.deletingLastPathComponent() : common
                            return LocalProject(id: "git:" + common.path, name: root.lastPathComponent,
                                                directory: root.path, gitDirectory: common.path)
                        }
                    }
                    break
                }
                cursor.deleteLastPathComponent()
            }
        }
        return LocalProject(id: "dir:" + folder.path, name: fallback.isEmpty ? folder.lastPathComponent : fallback, directory: folder.path)
    }
}

enum ProjectTags {
    static func load(for project: LocalProject) -> [ProjectMilestone] {
        guard let dir = project.gitDirectory else { return [] }
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        // Git quotes neither hex IDs nor NUL separators; tag names cannot contain control characters.
        task.arguments = ["--no-pager", "--git-dir", dir, "for-each-ref",
                          "--format=%(refname:strip=2)%00%(objecttype)%00%(creatordate:unix)", "refs/tags"]
        let out = Pipe()
        task.standardOutput = out
        task.standardError = FileHandle.nullDevice
        do { try task.run() } catch { return [] }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        guard task.terminationStatus == 0 else { return [] }
        return String(decoding: data, as: UTF8.self).split(separator: "\n").compactMap { line in
            let fields = line.split(separator: "\0", omittingEmptySubsequences: false)
            guard fields.count == 3, fields[1] == "tag" || fields[1] == "commit",
                  let timestamp = Double(fields[2]) else { return nil }
            let tag = String(fields[0])
            guard tag.range(of: #"(^|[/@-])[vV]?[0-9]+(\.[0-9]+)+([-.+][A-Za-z0-9.-]+)?$"#, options: .regularExpression) != nil
            else { return nil }
            return ProjectMilestone(id: project.id + "|tag|" + tag, projectID: project.id,
                                    date: Date(timeIntervalSince1970: timestamp), title: tag,
                                    origin: fields[1] == "tag" ? .tag : .commit)
        }
    }
}
