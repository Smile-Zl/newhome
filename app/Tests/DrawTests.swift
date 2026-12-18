import Foundation
import Testing
@testable import Newhome

/// 让 AI 画图：认得出哪家会画、挑哪个型号、发过去什么样、图在回的东西里哪儿
@MainActor struct DrawTests {
    @Test func 认得出哪家会画() {
        func k(_ id: String) -> Brush.Kind? { Provider.all.first { $0.id == id }.flatMap { Brush.kind($0.base, $0.style) } }
        #expect(k("openai") == .openai && k("gemini") == .gemini && k("qwen") == .qwen && k("glm") == .glm && k("silicon") == .silicon && k("minimax") == .minimax)
        #expect(k("deepseek") == nil && k("claude") == nil && k("kimi") == nil)
        #expect(Brush.kind("https://relay.example.com/v1", .openai) == .plain && Brush.kind("https://notopenai.com/v1", .openai) == .plain)
    }

    @Test func 挑得对型号() {
        let many = ["gpt-5.5", "gpt-image-1-mini", "gpt-image-2.5-flare", "gpt-image-2.6-sunburst", "gpt-image-2.6-flare", "whisper-1"]
        #expect(Brush.drawing(many).count == 4 && Brush.pick(.openai, many, photo: false) == "gpt-image-2.6-flare")
        #expect(Brush.pick(.openai, [], photo: false) == "gpt-image-2.6-flare")      // 名单没拿到：用文档里写着的
        #expect(Brush.pick(.plain, ["deepseek-chat"], photo: false) == nil)      // 中转的名单里没有能画的
        #expect(Brush.pick(.plain, ["deepseek-chat", "google/gemini-nano-banana-3"], photo: false) == "google/gemini-nano-banana-3")
        #expect(Brush.pick(.gemini, ["models/gemini-3.1-flash-image", "models/gemini-pro-latest"], photo: false) == "models/gemini-3.1-flash-image")
        let sili = ["Qwen/Qwen-Image-Edit-2509", "Qwen/Qwen-Image", "Qwen/Qwen3-VL-Embedding"]
        #expect(Brush.pick(.silicon, sili, photo: false) == "Qwen/Qwen-Image" && Brush.pick(.silicon, sili, photo: true) == "Qwen/Qwen-Image-Edit-2509")
        #expect(Brush(Client(base: "https://open.bigmodel.cn/api/paas/v4", style: .openai, key: ""))?.canEdit("glm-image") == false)
    }

    @Test func 各家的写法() {
        let photo = Data(repeating: 7, count: 300)
        let glm = Brush.ask(.glm, "glm-image", "猫", "tall", photo: nil)
        #expect(glm.path == "images/generations" && glm.body["size"] as? String == "960x1728" && glm.body["n"] == nil)
        let mini = Brush.ask(.minimax, "image-01", String(repeating: "猫", count: 2000), "wide", photo: nil)
        #expect(mini.path == "image_generation" && mini.body["aspect_ratio"] as? String == "16:9" && (mini.body["prompt"] as? String)?.count == 1500)
        let gem = Brush.ask(.gemini, "models/gemini-nano-banana-3", "改成夜里", "square", photo: photo)
        let parts = gem.body["input"] as? [[String: Any]]
        #expect(gem.path == "interactions" && gem.body["model"] as? String == "gemini-nano-banana-3" && parts?.count == 2 && parts?[1]["data"] as? String == photo.base64EncodedString())
        let sili = Brush.ask(.silicon, "Qwen/Qwen-Image-Edit-2509", "改", "square", photo: photo)
        #expect((sili.body["image"] as? String)?.hasPrefix("data:image/jpeg;base64,") == true && sili.body["image_size"] == nil)
        let lean = Brush.ask(.openai, "gpt-image-2.6-flare", "猫", "wide", photo: nil, lean: true)
        #expect(gem.body["store"] as? Bool == false && Brush.drawing(["MiniMax-H3-Image", "image-01"], .minimax) == ["image-01"])
        #expect(lean.body.count == 2)      // 嫌多写了什么：只留型号和画面
    }

    @Test func 画的进媒体() throws {
        let s = Shelf(.temporaryDirectory.appending(path: UUID().uuidString)), chat = UUID()
        var a = Page.Line(id: UUID(), mine: true, text: "画只猫"), b = Page.Line(id: UUID(), mine: false, text: "画好了")
        a.pictures = ["\(UUID().uuidString).jpg"]
        var act = Act(id: "1", name: "draw", input: #"{"prompt":"猫"}"#, result: "画好了")
        act.shot = "\(UUID().uuidString).jpg"
        var look = Act(id: "2", name: "look_at_screen", input: "{}", result: "截好了")
        look.shot = "\(UUID().uuidString).jpg"
        b.acts = [act, look]
        try s.save(Page(id: chat, lines: [a, b]), [Entry(id: chat, title: "猫", date: .now, who: nil)])
        let h = Home(shelf: s)
        #expect(h.media() == [act.shot!])      // 对方自己发的、截的屏都不算
        h.open(chat)
        #expect(h.lastDrawn() == act.shot && h.media() == [act.shot!])
        #expect(Home.hints("帮我画一张海报").contains("draw") && Act(id: "3", name: "draw", input: #"{"prompt":"夜里","from":"drawn"}"#).brief == String(localized: "修改图片：\("夜里")"))
    }

    @Test func 找得到回来的图() throws {
        let img = Data((0..<400).map { UInt8($0 % 251) }), b = img.base64EncodedString()
        func find(_ s: String) -> Brush.Got? { (try? JSONSerialization.jsonObject(with: Data(s.utf8))).flatMap { Brush.find($0) } }
        #expect(find(#"{"created":1,"data":[{"b64_json":"\#(b)"}]}"#) == .data(img))
        #expect(find(#"{"images":[{"url":"https://a.com/1.png"}],"seed":3}"#) == .link(URL(string: "https://a.com/1.png")!))
        #expect(find(#"{"data":{"image_base64":["\#(b)"]},"base_resp":{"status_code":0}}"#) == .data(img))
        #expect(find(#"{"steps":[{"type":"thought","content":[{"type":"image","data":"AAAA"}]},{"type":"model_output","content":[{"type":"text","text":"好"},{"type":"image","mime_type":"image/png","data":"\#(b)"}]}]}"#) == .data(img))
        #expect(find(#"{"output":{"choices":[{"message":{"content":[{"image":"http://b.com/x.png"}]}}]}}"#) == .link(URL(string: "https://b.com/x.png")!))
        #expect(find(#"{"error":{"message":"no"}}"#) == nil && Brush.refused("Your request was rejected by our safety system") && !Brush.refused("Unknown parameter: 'size'") && Brush.picky("Unknown parameter: 'size'") && !Brush.picky("Insufficient balance"))
    }
}
