import Darwin
import Foundation

/// A launch agent belongs to the installed copy that created it. A second
/// build must not replace that copy's helper or unload an unrelated service.
struct PetLogin {
    static let name = "local.tokenlens.pet.wake"
    private static let domain = "gui/" + String(getuid())
    private static let installed = PetLogin(
        path: FileManager.default.homeDirectoryForCurrentUser
            .appending(path: "Library/LaunchAgents").appending(path: name + ".plist"),
        program: Bundle.main.bundleURL.appending(path: "Contents/Helpers/PetWake").path)
    private static let queue = DispatchQueue(label: "local.tokenlens.pet.login", qos: .utility)

    let path: URL
    let program: String
    static var enabled: Bool { (try? installed.configuration()) != nil }

    private static func change(_ on: Bool) -> Bool {
        guard !on || FileManager.default.isExecutableFile(atPath: installed.program) else { return false }
        return installed.apply(on, run: run)
    }

    static func changeFromUI(_ on: Bool) async -> (success: Bool, enabled: Bool) {
        await withCheckedContinuation { continuation in
            queue.async {
                let success = change(on)
                continuation.resume(returning: (success, success ? on : enabled))
            }
        }
    }

    enum Response { case success, missing, failed }

    private static func run(_ params: [String]) -> Response {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        p.arguments = params
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        let finished = DispatchSemaphore(value: 0)
        p.terminationHandler = { _ in finished.signal() }
        do { try p.run() } catch { return .failed }
        guard finished.wait(timeout: .now() + 5) == .success else {
            if p.isRunning { p.terminate() }
            return .failed
        }
        guard p.terminationReason == .exit else { return .failed }
        switch p.terminationStatus {
        case 0: return .success
        case ESRCH, 113: return .missing  // Service not found by launchctl print.
        default: return .failed
        }
    }

    private var plist: [String: Any] {
        [
            "Label": Self.name, "ProgramArguments": [program], "RunAtLoad": true,
            "ProcessType": "Background", "LimitLoadToSessionType": "Aqua",
        ]
    }

    private func configuration() throws -> Data? {
        let attributes: [FileAttributeKey: Any]
        do { attributes = try FileManager.default.attributesOfItem(atPath: path.path) }
        catch let error as CocoaError where error.code == .fileNoSuchFile || error.code == .fileReadNoSuchFile {
            return nil
        }
        guard attributes[.type] as? FileAttributeType == .typeRegular else { throw CocoaError(.fileReadUnknown) }
        let data = try Data(contentsOf: path)
        guard let saved = try PropertyListSerialization.propertyList(from: data, format: nil) as? NSDictionary,
              saved.isEqual(to: plist) else { throw CocoaError(.fileReadCorruptFile) }
        return data
    }

    /// Tests supply temporary files and a simulated launchctl. Never remove a
    /// configuration written by another process while a command was running.
    func apply(_ on: Bool, run: ([String]) -> Response) -> Bool {
        let service = Self.domain + "/" + Self.name
        let probe = ["print", service]
        let start = ["bootstrap", Self.domain, path.path]
        let stop = ["bootout", service]
        let fm = FileManager.default
        do {
            let original = try configuration()
            let status = run(probe)
            guard status != .failed, status != .success || original != nil else { return false }
            if on {
                if status == .success { return true }
                let data: Data
                if let original {
                    data = original
                } else {
                    data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
                    try fm.createDirectory(at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try data.write(to: path, options: .withoutOverwriting)
                }
                let started = run(start) == .success
                if started && run(probe) == .success { return true }
                if started { _ = run(stop) }
                if original == nil, try configuration() == data { try fm.removeItem(at: path) }
                return false
            }

            guard let original else { return true }
            if status == .success {
                guard run(stop) == .success else { return false }
                let stopped = run(probe)
                guard stopped == .missing else {
                    if stopped == .failed, try configuration() == original { _ = run(start) }
                    return false
                }
            }
            guard try configuration() == original else { return false }
            do { try fm.removeItem(at: path) }
            catch {
                if status == .success, try configuration() == original { _ = run(start) }
                return false
            }
            return true
        } catch { return false }
    }
}
