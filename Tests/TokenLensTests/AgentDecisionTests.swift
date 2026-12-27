import Foundation
import Testing
@testable import TokenLens

struct AgentDecisionTests {
    let sample = #"{"hook_event_name":"PermissionRequest","session_id":"00000000-0000-4000-8000-000000000001","cwd":"/tmp/Test","tool_name":"Bash","tool_input":{"command":"swift test","description":"Run"}} "#

    @Test func unknownOrStaleEventsNeverApprove() throws {
        for (key, value) in [("PermissionRequest", "Stop"), ("PermissionRequest", "PreToolUse"),
                             ("Bash", "AskUserQuestion"), ("Bash", "ExitPlanMode"), ("swift", "\u{202e}swift"),
                             ("000000000001", "bad"), ("/tmp/Test", "unknown")] {
            #expect(AgentDecision(Data(sample.replacingOccurrences(of: key, with: value).utf8)) == nil)
        }
        let form = try #require(AgentDecision(Data(sample.utf8)))
        #expect(form.detail.contains("swift test") && form.detail.contains("/tmp/Test"))
        #expect(AgentDecision.response(nil) == nil)
    }

    @Test func decisionsAreOneShotAndCarryNoToolInput() throws {
        for choice: AgentDecision.Choice in [.allow, .deny] {
            let data = try #require(AgentDecision.response(choice))
            let value = try JSONSerialization.jsonObject(with: data) as? NSDictionary
            let expected: NSDictionary = ["hookSpecificOutput":["hookEventName":"PermissionRequest","decision":["behavior":choice.rawValue]] as [String:Any]]
            #expect(value == expected)
        }
    }
}
