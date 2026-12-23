import AppKit

// Only the main app has animation, preferences and task logic. This observer sleeps between app launches.
let bundle = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath().deletingLastPathComponent()
    .deletingLastPathComponent().deletingLastPathComponent()
let targets: Set<String> = ["com.openai.codex", "com.openai.chat"]
let w = NSWorkspace.shared
func wake() {
    guard FileManager.default.fileExists(atPath: bundle.appendingPathComponent("Contents/MacOS/TokenLens").path)
    else { return }
    guard NSRunningApplication.runningApplications(withBundleIdentifier: "local.tokenlens.app").isEmpty
    else { return }
    let cfg = NSWorkspace.OpenConfiguration()
    cfg.activates = false
    cfg.arguments = ["--pet-follow"]
    w.openApplication(at: bundle, configuration: cfg) { _, _ in }
}
let obs = w.notificationCenter.addObserver(
    forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main
) { n in
    if let a = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
        targets.contains(a.bundleIdentifier ?? "")
    {
        wake()
    }
}
// Let LaunchServices finish removing the one-shot installer before checking for a live instance.
DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
    if w.runningApplications.contains(where: { !$0.isTerminated && targets.contains($0.bundleIdentifier ?? "") }) {
        wake()
    }
}
RunLoop.main.run()
