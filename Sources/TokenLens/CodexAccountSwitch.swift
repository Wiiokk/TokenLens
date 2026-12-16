import Darwin
import Foundation

/// Scoped to one Codex root. Only a successful account RPC can select an account.
/// File metadata and attributed activity are hints to request that RPC.
struct CodexAccountSwitch {
    private enum AuthStamp: Equatable {
        case absent
        case file(device: Int32, inode: UInt64, modified: Date)

        static func read(root: String) -> Self? {
            var info = stat()
            let path = URL(fileURLWithPath: root).appending(path: "auth.json").path
            // No file handle or credentials. EACCES and transient I/O errors are not logouts.
            guard stat(path, &info) == 0 else { return errno == ENOENT ? .absent : nil }
            let time = info.st_mtimespec
            let modified = Date(timeIntervalSince1970: Double(time.tv_sec) + Double(time.tv_nsec) / 1e9)
            return .file(device: info.st_dev, inode: info.st_ino, modified: modified)
        }
    }

    private var stamp: AuthStamp?
    private var lastCheck: Date?
    private var checkedJournal = false
    private(set) var authRevision = 0
    private var pendingAuth = false
    private var retryQueued = false
    private var retrying = false
    private(set) var reading = false
    private var beganForSwitch = false
    private var pendingOwner: String?
    private var lastProbe: (owner: String, time: Date)?
    private var earlyActivity: (key: String, time: Date)?

    var hasPendingSwitch: Bool { pendingAuth || pendingOwner != nil }
    var canRetryAuthImmediately: Bool { reading && pendingAuth && !retrying }

    mutating func observeAuth(root: String, current: CodexAccountLimits?, at now: Date, force: Bool) -> Bool {
        let previous = authRevision
        let recentlyChecked = lastCheck.map { (0..<1).contains(now.timeIntervalSince($0)) } ?? false
        if force || !recentlyChecked {
            lastCheck = now
            if let next = AuthStamp.read(root: root) {
                if let stamp, stamp != next { authChanged() }
                stamp = next
            }
        }
        // The live tail and persisted journal are restored in either order. Reconcile
        // their first observations even if the metadata check above was coalesced.
        if let current {
            // A manual read may already have confirmed the change while the
            // tail was catching up. Never queue a second probe for the old owner.
            if pendingOwner != current.accountKey { pendingOwner = nil }
            if !checkedJournal, let stamp {
                checkedJournal = true
                if case let .file(_, _, modified) = stamp, modified > current.observedAt, authRevision == 0 {
                    authChanged()
                }
            }
            if let signal = earlyActivity {
                earlyActivity = nil
                note(signal.key, time: signal.time, current: current, at: now)
            }
        }
        return authRevision != previous
    }

    private mutating func authChanged() {
        authRevision &+= 1
        // A client can rotate credentials during every RPC. Discard one raced
        // result and accept the second, without an unbounded self-triggered loop.
        if !retrying { pendingAuth = true }
    }

    mutating func noteActivity(_ update: CodexQuotaTail.Update, current: CodexAccountLimits?, at now: Date) {
        guard update.recentActivity else { return }
        // An explicit quota owner beats the original thread creator on resumed threads.
        if let sample = update.samples.last(where: {
            $0.accountKey != nil && $0.observedAt > (current?.observedAt ?? .distantPast)
                && (0...120).contains(now.timeIntervalSince($0.observedAt))
        }), let account = sample.accountKey {
            note(account, time: sample.observedAt, current: current, at: now)
        } else if let account = update.account, let usage = update.usage {
            note(account, time: usage, current: current, at: now)
        }
    }

    private mutating func note(_ account: String, time: Date, current: CodexAccountLimits?, at now: Date) {
        guard (0...120).contains(now.timeIntervalSince(time)) else { return }
        guard let current else {
            if time > (earlyActivity?.time ?? .distantPast) { earlyActivity = (account, time) }
            return
        }
        guard let owner = current.accountKey, owner != account, time > current.observedAt else { return }
        // Throttle by the *confirmed* owner, not the candidate. Concurrent B/C
        // writers while signed in as A share a budget. Once B is verified, a
        // genuine switch back to A can be checked immediately.
        if let lastProbe, lastProbe.owner == owner, now.timeIntervalSince(lastProbe.time) < 120 { return }
        pendingOwner = owner
    }

    mutating func started(at now: Date) {
        reading = true
        beganForSwitch = hasPendingSwitch
        retrying = retryQueued
        retryQueued = false
        pendingAuth = false
        earlyActivity = nil
        if let pendingOwner { lastProbe = (pendingOwner, now) }
        pendingOwner = nil
    }

    mutating func finished(success: Bool) {
        retryQueued = success && canRetryAuthImmediately
        if !success && beganForSwitch { pendingAuth = true }
        reading = false
        retrying = false
        beganForSwitch = false
    }
}
