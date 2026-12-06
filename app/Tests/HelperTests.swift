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
