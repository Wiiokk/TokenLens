import Foundation
import Testing
@testable import TokenLens

struct HUDLinkTests {
    @Test func originalSessionListKeepsMissingCountsUnknown() throws {
        let data = Data(#"{"id":1,"result":{"items":[{"id":"a","source":"codex","title":"Agent","folder":"/a/Trial","model":"raw","modelName":"Model","tokens":300},{"id":"b","source":"other"},{"title":"missing id"}],"nextOffset":2}}"#.utf8)
        let page = try HUDLink.list(data, offset: 0)
        #expect(page.rows.map(\.id) == ["a","b"])
        #expect(page.rows[0].model == "Model")
        #expect(page.rows[0].project == "Trial")
        #expect(page.rows[0].tokens == 300 && page.rows[1].tokens == nil)
        #expect(page.next == 2)
        #expect(try HUDLink.list(data, offset: 2).next == nil)
    }

    @Test func readsOnlyConversationTextWithForwardCursor() throws {
        let data = Data(#"{"id":1,"result":{"messages":[{"role":"system","text":"x"},{"role":"user","text":"q","isPrompt":true},{"role":"assistant","text":"x","isThinking":true},{"role":"assistant","text":"response"},{"role":"assistant","text":"x","toolCall":{"name":"x"}},{"role":"user","text":"hidden","isPrompt":false}],"nextMessageCursor":6,"messagesComplete":false}}"#.utf8)
        let page = try HUDLink.detail(data, cursor: 0)
        #expect(page.rows.map(\.text) == ["q","response"])
        #expect(page.next == 6)
        #expect(try HUDLink.detail(data, cursor: 6).next == nil)
    }

    @Test func disabledOrPendingIsNotAnEmptyLibrary() {
        for sample in [#"{"id":1,"error":{"message":"Local tools are disabled"}}"#,
                       #"{"id":1,"result":{"messages":[],"messagesPending":true}}"#,
                       #"{"id":2,"result":{"messages":[],"items":[]}}"#] {
            #expect(throws: (any Error).self) { try HUDLink.detail(Data(sample.utf8), cursor: 0) }
            #expect(throws: (any Error).self) { try HUDLink.list(Data(sample.utf8), offset: 0) }
        }
    }

    @Test func claudeSyncOnlyCapturesVisibleChat() {
        let rows = ChatArchive.webMessages(["chat_messages": [
            ["sender":"human", "text":"q"], ["sender":"system", "text":"x"],
            ["sender":"assistant", "content":[["type":"thinking","text":"x"],["type":"text","text":"answer"]]]
        ]])
        #expect(rows.map(\.text) == ["q", "answer"])
    }
}
