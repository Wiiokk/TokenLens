import SwiftUI
import QuartzCore
import Testing
@testable import TokenLens

@MainActor
struct ResidentPageMotionTests {
    @Test func lateNativeEventsNeverWaitForASecondCoalescingInterval() throws {
        let suite = "local.tokenlens.tests.delayed-input." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let navigation = PageNavigation(defaults: defaults)
        navigation.select(.requests, at: 1)
        navigation.select(.trends, at: 1.05, deliveryLag: 0.18)
        #expect(navigation.selected == .trends && navigation.displayed == .trends)
        #expect(!navigation.visit.animated)
    }

    @Test func presentationIsInterruptibleAndAlwaysLeavesTheModelAtRest() throws {
        _ = NSApplication.shared
        let host = FrequentPageHost<Color>.Viewport(frame: CGRect(x: 0, y: 0, width: 700, height: 480))
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host
        defer { window.contentView = nil }
        host.show(.overview, root: AnyView(Color.red))
        let layer = try #require(host.subviews.first?.layer)
        let key = "TokenLens.documentEntrance"
        host.present(1)
        let animation = try #require(layer.animation(forKey: key) as? CABasicAnimation)
        #expect(animation.keyPath == "transform.translation.x")
        #expect(animation.duration == MotionVisit.pageEntranceDuration)
        #expect(CATransform3DIsIdentity(layer.transform))
        layer.removeAnimation(forKey: key)
        host.present(1)
        #expect(layer.animation(forKey: key) == nil)
        host.show(.sessions, root: AnyView(Color.blue))
        host.present(2)
        #expect(layer.animation(forKey: key) != nil)
        host.present(nil)
        #expect(layer.animation(forKey: key) == nil)
        #expect(CATransform3DIsIdentity(layer.transform))
    }
}
