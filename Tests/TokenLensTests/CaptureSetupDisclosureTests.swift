import SwiftUI
import Testing
@testable import TokenLens

struct CaptureSetupDisclosureTests {
    @Test @MainActor func clippedRevealKeepsLineBreaksAndMovesNextRowWithTheCard() throws {
        func height(_ fraction: CGFloat, width: CGFloat) throws -> CGFloat {
            let renderer = ImageRenderer(content: VStack(spacing: 0) {
                Color.red.frame(height: 12)
                CaptureSetupReveal(fraction: fraction) {
                    Text(String(repeating: "记录 Antigravity CLI 用量并查看本机记录。", count: 4))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }.clipped()
                Color.blue.frame(height: 8)
            }.frame(width: width))
            return CGFloat(try #require(renderer.cgImage).height)
        }
        for width: CGFloat in [170, 300] {
            let empty = try height(0, width: width), full = try height(1, width: width)
            #expect(empty == 20 && full > empty + 30)
            for step: CGFloat in [0.75, 0.25, 0.5, 1, 0] {
                #expect(abs(try height(step, width: width) - (empty + (full - empty) * step)) <= 1.1)
            }
        }
    }
}
