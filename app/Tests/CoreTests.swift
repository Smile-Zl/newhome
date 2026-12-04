import Foundation
import Testing
@testable import Newhome

struct CoreTests {
    @Test func 两种流里的字都认得() throws {
        #expect(try Chunk.words(in: #"data: {"choices":[{"delta":{"content":"你好"}}]}"#) == "你好")
        #expect(try Chunk.words(in: #"data: {"type":"content_block_delta","delta":{"type":"text_delta","text":"在"}}"#) == "在")
        #expect(try Chunk.words(in: #"data: {"type":"content_block_delta","delta":{"type":"thinking_delta","thinking":"嗯"}}"#) == nil)
        #expect(try Chunk.words(in: "data: [DONE]") == nil)
        #expect(try Chunk.words(in: "event: ping") == nil)
        #expect(throws: Trouble.other("太忙")) { try Chunk.words(in: #"data: {"type":"error","error":{"message":"太忙"}}"#) }
    }

    @Test func 毛病分得清() {
        #expect(Trouble(status: 401, body: "") == .key)
        #expect(Trouble(status: 400, body: "Please pass a valid API key") == .key)
        #expect(Trouble(status: 403, body: #"{"error":{"message":"Request not allowed"}}"#) == .road)
        #expect(Trouble(status: 403, body: #"{"error":{"code":"unsupported_country_region_territory"}}"#) == .road)
        #expect(Trouble(status: 429, body: "insufficient_quota") == .money)
        #expect(Trouble(URLError(.timedOut)) == .road)
        #expect(Trouble(URLError(.notConnectedToInternet)) == .offline)
    }

    @Test func 地址怎么贴都能用() {
        #expect(Client.tidy("api.a.com") == "https://api.a.com/v1")
        #expect(Client.tidy(" https://api.a.com/v1/chat/completions/ ") == "https://api.a.com/v1")
        #expect(Client.tidy("http://127.0.0.1:8099/v1/") == "http://127.0.0.1:8099/v1")
    }

    @Test func 代理地址() {
        #expect(Client.road("127.0.0.1:1080") != nil)
        #expect(Client.road("http://a:b@host.com:8080") != nil)
        #expect(Client.road("ss://abc@host:1") == nil)
        #expect(Client.road("host") == nil)
    }

    @Test func 默认挑对模型() throws {
        let claude = try #require(Provider.all.first { $0.id == "claude" })
        #expect(claude.pick(["claude-haiku-5-5", "claude-opus-5-5"]) == "claude-opus-5-5")
        #expect(Provider.talking(["gpt-x", "gpt-x-audio-preview", "text-embedding-3"]) == ["gpt-x"])
        #expect(Provider.named(in: "我想用 Claude")?.id == "claude")
        #expect(Provider.named(in: "今天吃什么") == nil)
    }

    @Test func 话拆成段() {
        #expect(Piece.split("一\n二\n\n三") == [.text("一\n二"), .text("三")])
        #expect(Piece.split("## 标题\n- 甲\n2. 乙") == [.title("标题"), .item("•", "甲"), .item("2.", "乙")])
        #expect(Piece.split("看\n```swift\na\n\nb\n```\n好") == [.text("看"), .code("a\n\nb"), .text("好")])
        #expect(Piece.split("```\n写到一半") == [.code("写到一半")])
        #expect(Piece.split("**重点**在这") == [.text("**重点**在这")])
        #expect(Piece.split("3.5 元") == [.text("3.5 元")])
    }

    @Test func 聊天存得住删得掉() throws {
        let shelf = Shelf(.temporaryDirectory.appending(path: UUID().uuidString))
        let page = Page(id: UUID(), lines: [.init(id: UUID(), mine: true, text: "在吗")])
        try shelf.save(page, [Entry(id: page.id, title: "在吗", date: .now)])
        #expect(shelf.page(page.id) == page)
        #expect(shelf.entries().count == 1)
        try shelf.drop(page.id, [])
        #expect(shelf.page(page.id) == nil)
    }

    @Test func 密钥进钥匙串() {
        #expect(Keychain.write("试试", "abc"))
        #expect(Keychain.read("试试") == "abc")
        Keychain.write("试试", "")
        #expect(Keychain.read("试试") == "")
    }
}
