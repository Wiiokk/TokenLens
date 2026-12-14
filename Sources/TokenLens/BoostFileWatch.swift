import Darwin
import Foundation

/// A writer can keep a transcript open for a whole turn. Vnode notifications arrive on
/// each write, even when the enclosing directory's FSEvents stream only sees the close.
final class BoostFileWatch: @unchecked Sendable {
    private struct Watch {
        let path: String
        let device: dev_t
        let inode: ino_t
        let source: DispatchSourceFileSystemObject
    }

    // Only this serial queue touches the watch list and pending batch. Sources and
    // scheduled deliveries hold no reference that can prolong the Boost session.
    private let queue = DispatchQueue(label: "local.tokenlens.boost.vnodes", qos: .utility)
    private let onChange: @Sendable ([String]) -> Void
    private let limit = 6
    private var watches: [Watch] = []
    private var pending: [String] = []

    init(onChange: @escaping @Sendable ([String]) -> Void) {
        self.onChange = onChange
    }

    deinit {
        for watch in watches { watch.source.cancel() }
    }

    /// Paths are newest first. Keep previously active files in any remaining slots.
    func track(_ paths: [String]) {
        guard !paths.isEmpty else { return }
        let requested = Date()
        queue.async { [weak self] in self?.update(paths, requested: requested) }
    }

    private func update(_ paths: [String], requested: Date) {
        var priority: [(path: String, previous: Watch?)] = []
        for path in paths where path.hasSuffix(".jsonl") && !priority.contains(where: { $0.path == path }) {
            guard priority.count < limit else { break }
            var info = stat()
            let regular = lstat(path, &info) == 0 && (info.st_mode & S_IFMT) == S_IFREG
            if let index = watches.firstIndex(where: { $0.path == path }) {
                let previous = watches.remove(at: index)
                if regular && previous.device == info.st_dev && previous.inode == info.st_ino {
                    priority.append((path, previous))
                    continue
                }
                previous.source.cancel()
            }
            if regular { priority.append((path, nil)) }
        }
        // Decide who stays before opening files: a newly active path may be followed
        // by an existing watch at the bottom of the previous list.
        while priority.count + watches.count > limit { watches.removeLast().source.cancel() }
        for item in priority.reversed() {
            if let watch = item.previous ?? attach(item.path, requested: requested) {
                watches.insert(watch, at: 0)
            }
        }
    }

    private func attach(_ path: String, requested: Date) -> Watch? {
        let fd = Darwin.open(path, O_EVTONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else { return nil }
        var info = stat()
        guard fstat(fd, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG else {
            Darwin.close(fd)
            return nil
        }
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd, eventMask: [.write, .extend, .rename, .delete, .revoke], queue: queue)
        source.setCancelHandler { Darwin.close(fd) }
        source.setEventHandler { [weak self] in self?.changed(path, fd: fd) }
        // Cover a write racing initial registration without emitting a synthetic event
        // for every new subscription (which would cycle when more than six files change).
        source.setRegistrationHandler { [weak self] in
            var current = stat()
            guard fstat(fd, &current) == 0 else { return }
            let stamp = current.st_mtimespec
            if Double(stamp.tv_sec) + Double(stamp.tv_nsec) / 1e9 > requested.timeIntervalSince1970 {
                self?.changed(path, fd: fd, registering: true)
            }
        }
        source.activate()
        return Watch(path: path, device: info.st_dev, inode: info.st_ino, source: source)
    }

    private func changed(_ path: String, fd: Int32, registering: Bool = false) {
        guard let index = watches.firstIndex(where: { $0.source.handle == UInt(fd) }) else { return }
        let current = watches.remove(at: index)
        if registering || current.source.data.isDisjoint(with: [.rename, .delete, .revoke]) {
            watches.insert(current, at: 0)
        } else {
            current.source.cancel()
            update([path], requested: Date())
        }

        let schedule = pending.isEmpty
        pending.removeAll { $0 == path }
        pending.insert(path, at: 0)
        guard schedule else { return }
        // Throttle from the first write so a continuous writer cannot starve delivery.
        queue.asyncAfter(deadline: .now() + .milliseconds(160)) { [weak self] in
            guard let self else { return }
            let paths = pending
            pending.removeAll(keepingCapacity: true)
            onChange(paths)
        }
    }
}
