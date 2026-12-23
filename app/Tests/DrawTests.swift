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
        #expect((sili.body["images"] as? [[String: String]])?.first?["url"]?.hasPrefix("data:image/jpeg;base64,") == true && sili.body["image"] == nil && sili.body["image_size"] == nil)
        // 千问走它自己那套：图在前、话在后，尺寸用星号
        let qw = Brush.ask(.qwen, "qwen-image-2.1-pro", "改成夜里", "tall", photo: photo)
        let words = (((qw.body["input"] as? [String: Any])?["messages"] as? [[String: Any]])?.first?["content"] as? [[String: Any]]) ?? []
        #expect(qw.path == "services/aigc/multimodal-generation/generation" && words.count == 2 && words[0]["image"] is String && words[1]["text"] as? String == "改成夜里")
        #expect((Brush.ask(.qwen, "qwen-image-2.1-pro", "猫", "tall", photo: nil).body["parameters"] as? [String: Any])?["size"] as? String == "928*1664")
        #expect(Brush.ask(.qwen, "qwen-image-2.1-pro", "猫", "tall", photo: nil, lean: true).body["parameters"] == nil && Brush.drawing(["wan2.6-t2i", "qwen-image-3.0"], .qwen) == ["qwen-image-3.0"])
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

    /// 没开着的对话里的图：在后台翻出来，按列表的先后排；没变过的不重读
    @MainActor @Test func 别的对话里的图也翻得到() async throws {
        let s = Shelf(.temporaryDirectory.appending(path: UUID().uuidString)), one = UUID(), two = UUID()
        func page(_ id: UUID, _ shot: String) -> Page {
            var b = Page.Line(id: UUID(), mine: false, text: "画好了"), act = Act(id: "1", name: "draw", input: "{}", result: "画好了")
            act.shot = shot
            b.acts = [act]
            return Page(id: id, lines: [Page.Line(id: UUID(), mine: true, text: "画一张"), b])
        }
        let first = Entry(id: one, title: "先", date: .now.addingTimeInterval(-60), who: nil), last = Entry(id: two, title: "后", date: .now, who: nil)
        let a = "\(UUID().uuidString).jpg", b = "\(UUID().uuidString).jpg"
        try s.save(page(one, a), [first])
        try s.save(page(two, b), [last, first])
        let h = Home(shelf: s)
        await h.findMedia()
        #expect(h.media() == [b, a])
        let book = h.mediaBook
        await h.findMedia()
        #expect(h.mediaBook == book && Shots.read(s, one, book?[one] ?? Shots()).all == [a])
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

    @Test func 直接接来画图的几家() throws {
        #expect(Brush.kind("https://ark.cn-beijing.volces.com/api/v3", .openai) == .ark && Brush.kind("https://fal.run", .openai) == .fal)
        #expect(Brush.kind("http://192.168.1.5:7860/sdapi/v1", .openai) == .sd && Brush.kind("https://api.deepseek.com/v1", .openai) == nil)
        let photo = Data([1, 2, 3])
        let ark = Brush.ask(.ark, "doubao-seedream-5-5-261028", "猫", "tall", photo: nil)
        #expect(ark.path == "images/generations" && ark.body["size"] as? String == "1152x2048" && ark.body["watermark"] as? Bool == false)
        #expect((Brush.ask(.ark, "m", "猫", "square", photo: photo).body["image"] as? String)?.hasPrefix("data:image/jpeg;base64,") == true)
        let fal = Brush.ask(.fal, "blackforestlabs/flux-3.1/text-to-image", "猫", "tall", photo: nil)
        #expect(fal.path == "blackforestlabs/flux-3.1/text-to-image" && fal.body["aspect_ratio"] as? String == "9:16" && fal.body["model"] == nil)
        #expect((Brush.ask(.fal, "fal-ai/flux-2", "猫", "wide", photo: nil).body["image_size"] as? [String: Int]) == ["width": 1344, "height": 768])
        #expect(Brush.pick(.fal, Studio.fal.models, photo: true) == "fal-ai/nano-banana-2/edit" && Brush.pick(.fal, Studio.fal.models, photo: false) == "blackforestlabs/flux-3.1/text-to-image")
        let sd = Brush.ask(.sd, "Stable Diffusion", "cat", "square", photo: photo)
        #expect(sd.path == "img2img" && (sd.body["init_images"] as? [String])?.count == 1 && sd.body["width"] as? Int == 768 && Brush.ask(.sd, "x", "cat", "square", photo: nil).path == "txt2img")
        let raw = Data(repeating: 7, count: 900)
        #expect(Brush.find(["images": [raw.base64EncodedString()]] as [String: Any]) == .data(raw))      // 电脑上的：图直接是一串字
        #expect(Brush.find(["images": [["url": "https://v3.fal.media/a.jpg"]]] as [String: Any]) == .link(URL(string: "https://v3.fal.media/a.jpg")!))
    }

    @Test func 试密钥不花钱也分得清() {
        #expect(Studio.read(.ark, 401, "") == .key && Studio.read(.ark, 400, "") == .ok && Studio.read(.ark, 404, #"{"error":{"code":"ModelNotOpen"}}"#) == .closed)
        #expect(Studio.read(.fal, 422, "") == .ok && Studio.read(.fal, 401, "") == .key && Studio.read(.mine, 200, "[]") == .ok && Studio.read(.mine, 500, "") == .odd("500"))
        #expect(Studio.tidy("192.168.1.5:7860/") == "http://192.168.1.5:7860/sdapi/v1" && Studio.tidy("http://example.com:7860") == nil && Studio.tidy("") == nil)
        #expect(Studio.tidy("http://192.168.1.5:7860/?__theme=dark#x") == "http://192.168.1.5:7860/sdapi/v1" && Studio.tidy("https://me:pw@sd.example.com/") == "https://sd.example.com/sdapi/v1")
        #expect(Studio.read(.mine, 200, "<!doctype html>") == .away)
        #expect(Brush.hush("bad key sk-abcdef123 (me)", "sk-abcdef123") == "bad key *** (me)" && Brush.hush("没事", "") == "没事" && Brush.hush("Basic bWU6cGFzcw==, pass", "me:pass") == "Basic ***, ***")
        #expect(Studio.basic("me:pw") == "Basic bWU6cHc=" && Studio.basic("") == nil)
    }

    @Test func 生成视频() {
        let a = Reel.order(.ark, "猫跑过屋顶", shape: "tall", seconds: 5, photo: nil)
        #expect(a.url == "https://ark.cn-beijing.volces.com/api/v3/contents/generations/tasks" && a.body["ratio"] as? String == "9:16" && a.body["duration"] as? Int == 5)
        let b = Reel.order(.ark, "动起来", shape: "wide", seconds: 10, photo: Data([1, 2, 3]))
        #expect((b.body["content"] as? [[String: Any]])?.last?["role"] as? String == "first_frame" && b.body["ratio"] == nil)
        let c = Reel.order(.fal, "猫", shape: "wide", seconds: 5, photo: nil), d = Reel.order(.fal, "猫", shape: "wide", seconds: 5, photo: Data([1]))
        #expect(c.url.hasSuffix("/text-to-video") && c.body["aspect_ratio"] as? String == "16:9" && d.url.hasSuffix("/image-to-video") && d.body["start_image_url"] != nil)
        // 单子：地址只认它自己的，密钥不会被带去别处
        #expect(Reel.slip(.ark, ["id": "cgt-2026_ab"])?.ask.hasSuffix("/tasks/cgt-2026_ab") == true && Reel.slip(.ark, ["id": "../x"]) == nil)
        #expect(Reel.slip(.fal, ["status_url": "https://queue.fal.run/a/status", "response_url": "https://queue.fal.run/a"])?.take == "https://queue.fal.run/a")
        #expect(Reel.slip(.fal, ["status_url": "https://evil.example/a", "response_url": "https://queue.fal.run/a"]) == nil)
        // 看一眼
        let v = URL(string: "https://x.example/a.mp4")!
        #expect(Reel.step(.ark, ["status": "running"]) == .wait && Reel.step(.ark, ["status": "succeeded", "content": ["video_url": v.absoluteString]]) == .done(v))
        #expect(Reel.step(.ark, ["status": "failed", "error": ["message": "x"]]) == .failed("x") && Reel.step(.fal, ["status": "IN_PROGRESS"]) == .wait)
        #expect(Reel.step(.fal, ["status": "COMPLETED"]) == .fetch && Reel.step(.fal, ["video": ["url": v.absoluteString]]) == .done(v) && Reel.step(.fal, ["status": "COMPLETED", "error": "bad"]) == .failed("bad"))
        #expect(Reel.price(.ark, 5) == "¥5" && Reel.price(.fal, 5) == "$0.50")
        #expect(Reel.named("交上去了「雨夜.mp4」，正在做") == "雨夜.mp4" && Reel.named("没做成") == nil)
        #expect(Home.hints("帮我生成视频").contains("film") && Grip.draw.tools.contains("film") && Tool.all.contains { $0.name == "film" })
        #expect(Reel.fits(CGSize(width: 900, height: 1600)) && !Reel.fits(CGSize(width: 200, height: 400)) && !Reel.fits(CGSize(width: 3000, height: 600)))
        let f = Reel(studio: "fal", ask: "a", file: "b.mp4")
        #expect((try? JSONDecoder().decode(Reel.self, from: JSONEncoder().encode(f))) == f)
    }
}
