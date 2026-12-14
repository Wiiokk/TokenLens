import Darwin
import Foundation

/// Serialize Token Lens integrations editing the same Claude settings file. Each
/// operation starts from the latest contents, preserves unrelated settings and
/// atomically publishes only a changed, supported configuration.
enum ClaudeUserSettings {
    static var url: URL {
        let root = ProcessInfo.processInfo.environment["CLAUDE_CONFIG_DIR"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.homeDirectoryForCurrentUser.appending(path: ".claude")
        return root.appending(path: "settings.json")
    }

    static func read(_ url: URL) throws -> [String: Any] {
        guard FileManager.default.fileExists(atPath: url.path) else { return [:] }
        guard let object = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any]
        else { throw SetupError.unreadable }
        return object
    }

    static func update(_ url: URL, _ edit: (inout [String: Any]) throws -> Void) throws {
        guard !AppPreferences.isDemo else { throw SetupError.demo }
        let fm = FileManager.default
        let url = url.resolvingSymlinksInPath()
        let directory = url.deletingLastPathComponent()
        try fm.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let lock = Darwin.open(directory.appending(path: ".tokenlens-settings.lock").path,
                               O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard lock >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        defer { Darwin.close(lock) }
        while flock(lock, LOCK_EX) != 0 {
            if errno != EINTR { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        }
        let original = try read(url)
        var result = original
        try edit(&result)
        guard !NSDictionary(dictionary: original).isEqual(to: result) else { return }
        var data = try JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        data.append(10)
        // Set the permissions before renaming; a new settings file is user-only.
        let permissions = (try? fm.attributesOfItem(atPath: url.path)[.posixPermissions]) as? NSNumber ?? 0o600
        let temporary = directory.appending(path: ".tokenlens-settings-" + UUID().uuidString)
        defer { try? fm.removeItem(at: temporary) }
        guard fm.createFile(atPath: temporary.path, contents: data, attributes: [.posixPermissions: permissions])
        else { throw CocoaError(.fileWriteUnknown) }
        guard Darwin.rename(temporary.path, url.path) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
    }

    enum SetupError: LocalizedError {
        case unreadable, demo
        var errorDescription: String? {
            switch self {
            case .unreadable: tr("无法读取 Claude 的设置文件")
            case .demo: tr("演示模式使用合成数据")
            }
        }
    }
}
