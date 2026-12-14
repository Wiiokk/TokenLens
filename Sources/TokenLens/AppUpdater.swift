import AppKit
import Observation

@MainActor @Observable
final class AppUpdater {
    enum Phase {
        case idle, checking, current, available(UpdateRelease)
        case downloading(UpdateRelease), installing, failed(String)
    }

    static let shared = AppUpdater()
    let currentVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "开发版"
    let currentBuild = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "—"
    let releasesURL = UpdateRelease.releasesURL
    private(set) var phase: Phase = .idle
    @ObservationIgnored private var download: Task<Void, Never>?

    func check() {
        switch phase {
        case .checking, .downloading, .installing: return
        default: break
        }
        phase = .checking
        Task {
            do {
                if let release = try await UpdateClient.check(currentVersion: currentVersion) {
                    phase = .available(release)
                } else {
                    phase = .current
                }
            } catch { failed(error) }
        }
    }

    func install() {
        guard case .available(let release) = phase else { return }
        guard !AppPreferences.isDemo, Bundle.main.bundleIdentifier == "local.tokenlens.app" else {
            phase = .failed(UpdateIssue.location.message)
            return
        }
        phase = .downloading(release)
        download = Task {
            do {
                let stage = try await UpdateClient.prepare(release, installed: Bundle.main.bundleURL,
                                                           version: currentVersion, build: currentBuild)
                // Closing the panel during the last verification must still
                // cancel the operation, including when a retry is in flight.
                guard !Task.isCancelled else { stage.discard(); return }
                download = nil
                phase = .installing
                try await stage.commit(release: release, launch: StagedUpdate.relaunch)
                NSApp.terminate(nil)
            } catch {
                guard !Task.isCancelled else { return }
                download = nil
                failed(error)
            }
        }
    }

    func cancelDownload() {
        guard case .downloading(let release) = phase else { return }
        download?.cancel()
        download = nil
        phase = .available(release)
    }

    private func failed(_ error: Error) {
        let reason = error as? UpdateIssue ?? .package
        phase = .failed(reason.message)
    }
}
