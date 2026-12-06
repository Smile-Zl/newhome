import Foundation
import Testing
@testable import Newhome

struct HelperTests {
    @Test func 代理地址多写的不收() {
        #expect(Client.road("socks5://127.0.0.1:7890") != nil)
        #expect(Client.road("http://me:pw@10.0.0.2:8080/") != nil)
        #expect(Client.road("127.0.0.1:7890") != nil)
        #expect(Client.road("socks5://127.0.0.1:7890/path") == nil)
        #expect(Client.road("http://127.0.0.1:7890?x=1") == nil)
        #expect(Client.road("socks5://127.0.0.1:0") == nil)
        #expect(Client.road("https://127.0.0.1:7890") == nil)
        #expect(Client.road("socks5://127.0.0.1") == nil)
    }

    @Test func 聊天里不留代理的名字密码() {
        #expect(Home.hideSecrets("我的是 socks5://me:p4ss@1.2.3.4:1080 你填吧") == "我的是 socks5://***@1.2.3.4:1080 你填吧")
        #expect(Home.hideSecrets("socks5://1.2.3.4:1080") == "socks5://1.2.3.4:1080")
    }
}

struct RoadTests {
    @Test func 扫到贴进来的都认得() {
        #expect(Road.parse("https://relay.example.com/v1 sk-abcdefghijklmnop1234").address == "https://relay.example.com/v1")
        #expect(Road.parse("https://relay.example.com/v1 sk-abcdefghijklmnop1234").key == "sk-abcdefghijklmnop1234")
        let j = Road.parse(#"{"base_url":"https://r.example.com","api_key":"sk-1234567890abcdef"}"#)
        #expect(j.address == "https://r.example.com" && j.key == "sk-1234567890abcdef")
        let q = Road.parse("https://r.example.com/v1?key=sk-1234567890abcdef")
        #expect(q.address == "https://r.example.com/v1" && q.key == "sk-1234567890abcdef")
        #expect(Road.parse("socks5://me:pw@1.2.3.4:1080").address == "socks5://me:pw@1.2.3.4:1080")
        #expect(Road.parse("1.2.3.4:1080").address == "1.2.3.4:1080")
        #expect(Road.parse("vmess://eyJhZGQiOiIxLjIuMy40In0=").trouble != nil)      // 梯子的节点码用不了
        #expect(Road.parse("你好").trouble != nil)
    }

    @Test func 一个空先当中转再当代理() {
        #expect(Road.tries("", own: false).map { "\($0.address)|\($0.proxy)" } == ["|"])
        #expect(Road.tries("", own: true).isEmpty)
        #expect(Road.tries("socks5://1.2.3.4:1080", own: false).map { "\($0.address)|\($0.proxy)" } == ["|socks5://1.2.3.4:1080"])
        #expect(Road.tries("https://relay.example.com/v1", own: false).map { "\($0.address)|\($0.proxy)" } == ["https://relay.example.com/v1|"])
        #expect(Road.tries("http://1.2.3.4:8080", own: false).map { "\($0.address)|\($0.proxy)" } == ["|http://1.2.3.4:8080", "http://1.2.3.4:8080|"])      // 两头说得通的先当代理：密钥不先送去陌生地址
        #expect(Road.tries("http://1.2.3.4:8080", own: true).count == 1)
        #expect(Road.proxy("https://relay.example.com/v1") == "" && Road.proxy("1.2.3.4:1080") == "1.2.3.4:1080")
    }
}
