import SwiftUI

/// 让 AI 画图：对方接着的哪一家会画就用哪一家，密钥、中转跟着那家走。画好的摆在聊天里，也进作品的媒体。
/// 各家的写法是 12-17 照它们文档对的：多半是 OpenAI 那套 images/generations，Gemini 和 MiniMax 各走各的
nonisolated struct Brush: Sendable {
    enum Kind: String, Sendable { case openai, qwen, silicon, glm, gemini, minimax, plain, ark, fal, sd }      // plain：中转、自己电脑上的，按 OpenAI 那套试
    let client: Client
    let kind: Kind

    init?(_ client: Client) {
        guard let k = Brush.kind(client.base, client.style) else { return nil }
        (self.client, kind) = (client, k)
    }

    /// 这家会不会画。回 nil 是明知道不会的
    static func kind(_ base: String, _ style: Provider.Style) -> Kind? {
        guard style == .openai, let h = URL(string: base)?.host()?.lowercased() else { return nil }
        func at(_ s: String) -> Bool { h == s || h.hasSuffix("." + s) }
        if at("deepseek.com") || at("moonshot.cn") || at("moonshot.ai") || at("anthropic.com") { return nil }
        if at("volces.com") { return .ark }
        if at("fal.run") { return .fal }
        if URL(string: base)?.path().contains("/sdapi/") == true { return .sd }      // 自己电脑上的 Stable Diffusion
        if at("openai.com") { return .openai }
        if at("aliyuncs.com") { return .qwen }
        if at("siliconflow.cn") || at("siliconflow.com") { return .silicon }
        if at("bigmodel.cn") || at("z.ai") { return .glm }
        if at("googleapis.com") { return .gemini }
        if at("minimaxi.com") || at("minimax.io") || at("minimax.cn") { return .minimax }
        return .plain
    }

    // MARK: 用哪个型号

    /// 名单里能画图的。MiniMax 新出的几个走另一套接口，先只认 image-01
    static func drawing(_ models: [String], _ kind: Kind = .plain) -> [String] {
        if kind == .fal || kind == .sd { return models }      // 名单是我们自己写的，都能画
        let yes = ["gpt-image", "chatgpt-image", "dall-e", "imagen", "nano-banana", "-image", "image-0", "flux", "seedream", "kolors", "cogview", "z-image", "stable-diffusion", "sdxl", "wanx", "t2i", "hidream", "ideogram", "recraft", "grok-imagine"]
        let no = ["embed", "video", "vision", "understanding", "i2v", "t2v", "layered", "upscal"]
        return models.filter { m in
            let l = m.lowercased()
            return yes.contains { l.contains($0) } && !no.contains { l.contains($0) } && (kind != .minimax || l.hasPrefix("image-01")) && (kind != .qwen || l.hasPrefix("qwen-image"))      // 千问家的万相走另一套，先只认千问画图
        }
    }

    /// 只会改图、不会凭空画的
    static func edits(_ model: String) -> Bool { ["edit", "kontext"].contains { model.lowercased().contains($0) } }

    /// 挑一个：照偏好在名单里找；名单里没写（有的家只列聊天的），用那一家文档里写着的
    static func pick(_ kind: Kind, _ models: [String], photo: Bool) -> String? {
        let all = drawing(models, kind)
        let likes: [String] = switch kind {
        case .openai: ["gpt-image-2.6-flare", "gpt-image-2.5-flare", "gpt-image-2", "gpt-image-1.5", "gpt-image"]
        case .qwen: ["qwen-image-2.1-pro", "qwen-image-2.1-turbo", "qwen-image-3.0"]
        case .silicon: photo ? ["Qwen/Qwen-Image-Edit-2509", "Qwen/Qwen-Image-Edit"] : ["Qwen/Qwen-Image", "Tongyi-MAI/Z-Image-Turbo", "Kwai-Kolors/Kolors"]
        case .glm: ["glm-image", "cogview-4", "cogview-3-flash"]
        case .gemini: ["gemini-nano-banana-3", "gemini-3.1-flash-image", "gemini-nano-banana", "gemini-2.5-flash-image"]
        case .minimax: ["image-01"]
        case .ark: ["doubao-seedream-5-5", "doubao-seedream-5", "doubao-seedream"]
        case .fal: photo ? ["fal-ai/nano-banana-2/edit"] : ["blackforestlabs/flux-3.1", "fal-ai/flux-2"]
        case .sd: ["Stable Diffusion"]
        case .plain: ["gpt-image", "gemini-nano-banana", "nano-banana", "seedream", "qwen-image"]
        }
        func bare(_ m: String) -> String { (m.hasPrefix("models/") ? String(m.dropFirst(7)) : m).lowercased() }
        let able = all.filter { photo || !edits($0) }
        for l in likes {
            let w = l.lowercased()
            if let m = able.first(where: { bare($0) == w }) ?? able.first(where: { bare($0).hasPrefix(w) }) ?? (kind == .plain ? able.first(where: { bare($0).contains(w) }) : nil) { return m }
        }
        if let m = able.first { return m }
        return kind == .plain ? nil : likes.first
    }

    /// 能不能照着一张图改
    func canEdit(_ model: String) -> Bool {
        switch kind {
        case .openai, .gemini, .qwen, .ark, .sd: true
        case .fal: Brush.edits(model)
        case .silicon: Brush.edits(model) || model.contains("Kolors")
        case .plain: !model.lowercased().contains("dall-e-3")
        case .glm, .minimax: false
        }
    }

    // MARK: 怎么问

    /// 画幅：方、竖、横、长竖（手机壁纸）、宽横
    static let shapes = ["square", "portrait", "landscape", "tall", "wide"]

    static func ratio(_ shape: String) -> String { ["portrait": "3:4", "landscape": "4:3", "tall": "9:16", "wide": "16:9"][shape] ?? "1:1" }

    static func size(_ kind: Kind, _ model: String, _ shape: String) -> String {
        let m = model.lowercased()
        let all: [String: String] = if kind == .ark {      // 都在 260 万像素以内：再大贵一档
            ["square": "1536x1536", "portrait": "1344x1792", "landscape": "1792x1344", "tall": "1152x2048", "wide": "2048x1152"]
        } else if kind == .sd {      // 12-19 在 8G 显存的笔记本上量的：896×1152 一张两分多钟，640×832 不到半分钟
            ["square": "768x768", "portrait": "704x896", "landscape": "896x704", "tall": "576x1024", "wide": "1024x576"]
        } else if kind == .fal {
            ["square": "1024x1024", "portrait": "896x1152", "landscape": "1152x896", "tall": "768x1344", "wide": "1344x768"]
        } else if kind == .glm, m.contains("glm-image") {
            ["square": "1280x1280", "portrait": "1088x1472", "landscape": "1472x1088", "tall": "960x1728", "wide": "1728x960"]
        } else if kind == .glm {
            ["square": "1024x1024", "portrait": "864x1152", "landscape": "1152x864", "tall": "768x1344", "wide": "1344x768"]
        } else if m.contains("qwen-image") {
            ["square": "1328x1328", "portrait": "1140x1472", "landscape": "1472x1140", "tall": "928x1664", "wide": "1664x928"]
        } else if kind == .silicon {
            ["square": "1024x1024", "portrait": "768x1024", "landscape": "1024x768", "tall": "576x1024", "wide": "1024x576"]
        } else {
            ["square": "1024x1024", "portrait": "1024x1536", "landscape": "1536x1024", "tall": "1024x1536", "wide": "1536x1024"]
        }
        return all[shape] ?? all["square"]!
    }

    static func embed(_ photo: Data) -> String { "data:image/jpeg;base64," + photo.base64EncodedString() }

    /// 发过去的样子。lean：它嫌多写了什么（尺寸、格式），只留非要不可的再试一次
    static func ask(_ kind: Kind, _ model: String, _ prompt: String, _ shape: String, photo: Data?, lean: Bool = false) -> (path: String, body: [String: Any]) {
        switch kind {
        case .gemini:
            var input: [[String: Any]] = [["type": "text", "text": prompt]]
            if let photo { input.append(["type": "image", "mime_type": "image/jpeg", "data": photo.base64EncodedString()]) }
            var body: [String: Any] = ["model": model.hasPrefix("models/") ? String(model.dropFirst(7)) : model, "input": input, "store": false]      // 不让它替我们留着
            body["response_format"] = lean ? ["type": "image"] : ["type": "image", "aspect_ratio": ratio(shape)]
            return ("interactions", body)
        case .fal:
            var body: [String: Any] = ["prompt": prompt]
            if let photo { body["image_urls"] = [embed(photo)] }
            guard !lean else { return (model, body) }
            body["output_format"] = "jpeg"
            if model.hasPrefix("fal-ai/flux") {      // 这两个认宽高，别的认比例
                let wh = size(kind, model, shape).split(separator: "x").compactMap { Int($0) }
                body["image_size"] = ["width": wh[0], "height": wh[1]]
            } else if photo == nil { body["aspect_ratio"] = ratio(shape) }      // 照着改的：默认跟原图一样
            return (model, body)
        case .sd:
            let wh = size(kind, model, shape).split(separator: "x").compactMap { Int($0) }
            var body: [String: Any] = ["prompt": prompt, "steps": 20]
            if let photo {
                body["init_images"] = [photo.base64EncodedString()]
                body["denoising_strength"] = 0.75      // 0.55 几乎改不动：让白猫变黑猫，还是白的
            }
            if !lean { (body["width"], body["height"]) = (wh[0], wh[1]) }
            return (photo == nil ? "txt2img" : "img2img", body)
        case .minimax:
            return ("image_generation", ["model": model, "prompt": String(prompt.prefix(1500)), "aspect_ratio": ratio(shape), "response_format": "base64", "n": 1])
        case .qwen:      // 走它自己那套：平常那个地址上没有 images/generations（12-24 敲过，404）
            var content: [[String: Any]] = [["text": prompt]]
            if let photo { content.insert(["image": embed(photo)], at: 0) }
            var body: [String: Any] = ["model": model, "input": ["messages": [["role": "user", "content": content] as [String: Any]]]]
            if !lean {
                var more: [String: Any] = ["n": 1, "watermark": false]
                if photo == nil { more["size"] = size(kind, model, shape).replacingOccurrences(of: "x", with: "*") }
                body["parameters"] = more
            }
            return ("services/aigc/multimodal-generation/generation", body)
        default:
            var body: [String: Any] = ["model": model, "prompt": prompt]
            if let photo, kind == .ark { body["image"] = embed(photo) }
            if let photo, kind == .silicon { body["images"] = [["url": embed(photo)]] }
            if kind == .ark { body["watermark"] = false; body["response_format"] = "b64_json" }
            guard !lean else { return ("images/generations", body) }
            switch kind {
            case .silicon: if photo == nil || model.contains("Kolors") { body["image_size"] = size(kind, model, shape) }
            case .glm: body["size"] = size(kind, model, shape)
            case .ark: if photo == nil { body["size"] = size(kind, model, shape) }
            default: body["n"] = 1; body["size"] = size(kind, model, shape)
            }
            return ("images/generations", body)
        }
    }

    /// 图在回的东西里哪儿：各家放的地方不一样，有的给原图、有的给一个会过期的链接
    enum Got: Equatable { case data(Data), link(URL) }
    static func find(_ any: Any?) -> Got? {
        if let all = any as? [Any] {
            for x in all {
                if let s = x as? String, s.count > 400, let d = Data(base64Encoded: s.hasPrefix("data:") ? String(s.drop { $0 != "," }.dropFirst()) : s, options: .ignoreUnknownCharacters), d.count > 200 { return .data(d) }      // 电脑上的 Stable Diffusion：图直接是一串字
                if let g = find(x) { return g }
            }
            return nil
        }
        guard let d = any as? [String: Any], d["type"] as? String != "thought" else { return nil }
        func raw(_ s: Any?) -> Got? { (s as? String).flatMap { Data(base64Encoded: $0.hasPrefix("data:") ? String($0.drop { $0 != "," }.dropFirst()) : $0, options: .ignoreUnknownCharacters) }.flatMap { $0.count > 100 ? Got.data($0) : nil } }
        func link(_ s: Any?) -> Got? {
            guard var t = s as? String else { return nil }
            if t.hasPrefix("data:") { return raw(t) }
            if t.hasPrefix("http://") { t = "https://" + t.dropFirst(7) }      // 有的给的是没加密的，同一个地方加密的也能下
            return t.hasPrefix("https://") ? URL(string: t).map { Got.link($0) } : nil
        }
        if let g = raw(d["b64_json"]) ?? raw((d["image_base64"] as? [Any])?.first) ?? raw((d["inlineData"] as? [String: Any])?["data"]) { return g }
        if d["type"] as? String == "image", let g = raw(d["data"]) { return g }
        if let g = link(d["url"]) ?? link((d["image_urls"] as? [Any])?.first) ?? link(d["image"]) ?? link((d["image_url"] as? [String: Any])?["url"]) { return g }
        for k in ["data", "images", "output", "choices", "message", "content", "steps", "candidates", "parts"] { if let g = find(d[k]) { return g } }
        return nil
    }

    /// 被它的规矩拦下的：换个尺寸再问也没用
    static func refused(_ body: String) -> Bool { ["safety", "policy", "moderation", "sensitive", "inappropriate", "inspection", "违规", "敏感", "不合规"].contains { body.localizedCaseInsensitiveContains($0) } }

    /// 是嫌多写了什么（尺寸、格式），还没开始画：去掉再问一次不会多花钱
    static func picky(_ body: String) -> Bool { ["size", "response_format", "aspect", "param", "unsupported", "not support", "不支持", "参数"].contains { body.localizedCaseInsensitiveContains($0) } }

    /// 画好了（钱已经花了），图没下载下来。gone：链接已经失效，再下也没用
    struct Left: Error { let url: URL; let gone: Bool }

    /// 照链接把图拿回来：链接过一阵就失效，马上拿；网断了多试几回。不带密钥
    static func fetch(_ u: URL, by session: URLSession = .shared) async throws -> Data {
        for wait in [0.0, 2, 5, 10] {
            if Task.isCancelled { break }      // 点了停：链接留着，下回接着下
            try? await Task.sleep(for: .seconds(wait))
            guard let (img, r) = try? await session.data(for: URLRequest(url: u, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 60)) else { continue }
            let status = (r as? HTTPURLResponse)?.statusCode ?? 0
            if status == 200 {
                guard img.count < 60_000_000 else { throw Trouble.other("画好了，可是图太大，没存") }
                return img
            }
            if [401, 403, 404, 410].contains(status) { throw Left(url: u, gone: true) }
        }
        throw Left(url: u, gone: false)
    }

    /// 画一张。photo：照着改的那张（JPEG）
    func paint(_ prompt: String, model: String, shape: String, photo: Data?) async throws -> Data {
        var lean = false
        while true {
            let (session, sent) = try letter(prompt, model: model, shape: shape, photo: photo, lean: lean)
            defer { session.finishTasksAndInvalidate() }
            let (data, response) = try await session.data(for: sent, delegate: Seek.Stay())      // 不跟着跳转：密钥和照片不能被带去别处
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0, text = status == 200 ? "" : String(decoding: data.prefix(4000), as: UTF8.self)
            if status != 200 {
                if text.contains("ModelNotOpen") { throw Trouble.other("这个型号还没开通：请对方到火山方舟控制台的「开通管理」里开通 \(model)") }
                if text.contains("AccountOverdue") || text.contains("ServiceOverdue") { throw Trouble.money }
                if Brush.refused(text) { throw Trouble.other("这个画面它不肯画（被那一家的内容规定拦下了）") }
                if !lean, [400, 422].contains(status), Brush.picky(text) { lean = true; continue }
                if kind == .sd { throw status == 401 || status == 403 ? Trouble.key : Trouble.other("那边报错了（\(status)）") }      // 自己填的地址：原话不带给 AI，里面可能有密码
                throw Trouble(status: status, body: text)
            }
            let all = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            if let r = all?["base_resp"] as? [String: Any], let code = r["status_code"] as? Int, code != 0 {      // MiniMax 出错也回 200
                let said = r["status_msg"] as? String ?? "\(code)"
                throw code == 1004 ? Trouble.key : code == 1008 ? .money : Brush.refused(said) || code == 1026 ? .other("这个画面它不肯画（被那一家的内容规定拦下了）") : .other(said)
            }
            switch Brush.find(all) {
            case .data(let d): return d
            case .link(let u):
                return try await Brush.fetch(u, by: session)
            case nil: throw Trouble.other("它回了话，可是里面没有图")
            }
        }
    }

    /// 那边的报错原话要给 AI 看：里面要是把密钥念了回来，先抹掉，也别太长
    func hush(_ s: String) -> String { Brush.hush(s, client.key) }
    static func hush(_ s: String, _ key: String) -> String {
        var t = s
        for k in [key, Data(key.utf8).base64EncodedString()] + key.split(separator: ":").map(String.init) where k.count >= 4 { t = t.replacingOccurrences(of: k, with: "***") }
        return t.count > 300 ? String(t.prefix(300)) + "…" : t
    }

    private func letter(_ prompt: String, model: String, shape: String, photo: Data?, lean: Bool) throws -> (URLSession, URLRequest) {
        var c = client
        if kind == .gemini, c.base.hasSuffix("/openai") { c.base.removeLast(7) }
        if kind == .qwen, let h = URL(string: c.base)?.host() { c.base = "https://" + h + "/api/v1" }
        let (path, body) = Brush.ask(kind, model, prompt, shape, photo: photo, lean: lean)
        if let photo, kind == .openai || kind == .plain {      // 改图：这套要当文件传
            var (session, r) = try c.open("images/edits", wait: 240)
            r.httpMethod = "POST"
            let mark = "yowo-" + UUID().uuidString
            r.setValue("multipart/form-data; boundary=" + mark, forHTTPHeaderField: "Content-Type")
            var form = Data()
            for (k, v) in body.sorted(by: { $0.key < $1.key }) { form.append(Data("--\(mark)\r\nContent-Disposition: form-data; name=\"\(k)\"\r\n\r\n\(v)\r\n".utf8)) }
            form.append(Data("--\(mark)\r\nContent-Disposition: form-data; name=\"image\"; filename=\"photo.jpg\"\r\nContent-Type: image/jpeg\r\n\r\n".utf8))
            form.append(photo)
            form.append(Data("\r\n--\(mark)--\r\n".utf8))
            r.httpBody = form
            return (session, r)
        }
        var (session, r) = try c.open(path, wait: kind == .sd ? 900 : 240)      // 自己电脑上画：显卡慢的一张要好几分钟（12-19 在 3070 Ti 笔记本上量的，头一张连加载三分钟）
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if kind == .gemini {      // 它自己这套认的是这个头；带着 Bearer 会当成别的凭证
            r.setValue(nil, forHTTPHeaderField: "Authorization")
            r.setValue(c.key, forHTTPHeaderField: "x-goog-api-key")
            r.setValue("2026-05-20", forHTTPHeaderField: "Api-Revision")
        }
        if kind == .fal { r.setValue("Key " + c.key, forHTTPHeaderField: "Authorization") }
        if kind == .sd { r.setValue(Studio.basic(c.key), forHTTPHeaderField: "Authorization") }      // 没设密码就不带
        r.httpBody = Data(JSON.write(body).utf8)
        return (session, r)
    }
}

extension Ability {
    /// 画图用哪家。空＝自动（先用正在聊的，不会就找别家），none＝不画
    nonisolated static var draw: String { UserDefaults.standard.string(forKey: "ability.draw") ?? "" }
    /// 指定了哪家以后，指定的型号。空＝自动
    nonisolated static var drawModel: String { UserDefaults.standard.string(forKey: "ability.draw.model") ?? "" }
}

extension Home {
    struct Easel { var mind: Mind; var brush: Brush; var model: String }

    /// 可能会画图的几家：设置里指定的就它一家；自动时正在聊的排前面
    var painters: [Mind] {
        let pick = Ability.draw
        guard pick != "none", pick != "apple" else { return [] }
        let studios = Studio.all, all = minds.filter { Brush.kind($0.base, $0.style) != nil } + studios
        if !pick.isEmpty { return all.filter { $0.id == pick } }
        let now = (speaker ?? mind)?.id
        let mine = all.filter { $0.id == now }, direct = Set(studios.map(\.id)), sure = all.filter { $0.id != now && !direct.contains($0.id) && Brush.kind($0.base, $0.style) != .plain }, maybe = all.filter { $0.id != now && Brush.kind($0.base, $0.style) == .plain }
        return mine + studios + sure + maybe      // 正在聊的自己会画就它画；专门接来画图的排在别家 AI 前面
    }

    /// 那一家名单里能画图的（问一次，记在这次打开里）
    func drawing(_ m: Mind) async -> [String]? {
        let k = Home.eye(m)
        if let s = Studio.of(m) { return s.models }
        if let had = drawModels[k] { return had }
        guard let all = try? await m.client.models() else { return nil }
        let got = Brush.drawing(all, Brush.kind(m.base, m.style) ?? .plain)
        drawModels[k] = got
        return got
    }

    /// 支起画架：哪一家、哪个型号。photo：要照着改一张
    func easel(photo: Bool) async -> Easel? {
        for m in painters {
            guard let brush = Brush(m.client) else { continue }
            let list = await drawing(m) ?? []
            if Task.isCancelled { return nil }
            let want = Ability.draw == m.id ? Ability.drawModel : ""
            guard let model = !want.isEmpty && (photo ? brush.canEdit(want) : !Brush.edits(want)) ? want : Brush.pick(brush.kind, list, photo: photo), !photo || brush.canEdit(model) else { continue }
            return Easel(mind: m, brush: brush, model: model)
        }
        return nil
    }

    /// 这段聊天里最近画的那张：眼前这截没有，往早的几截里找
    func lastDrawn(before: Bubble? = nil) -> String? {
        func shot(_ acts: [Act]) -> String? { acts.last(where: { $0.name == "draw" && $0.shot != nil })?.shot }
        for b in upTo(before).reversed() where !b.mine { if let n = shot(b.acts) { return n } }
        return earlierLine { $0.mine ? nil : shot($0.acts ?? []) }
    }

    /// 问过一次就记住。认的是「哪一家 + 哪个地址」，跟借眼睛一样；拿照片去改的另外问
    private func mayDraw(_ m: Mind, photo: Bool) async -> Bool {
        let key = photo ? "painters.photo" : "painters", ok = Set(UserDefaults.standard.stringArray(forKey: key) ?? [])
        if ok.contains(Home.eye(m)) { return true }
        let own = Studio.of(m) == .mine
        if own, Provider.inside(m.base) { return true }      // 家里的电脑：不花钱，也不出家门
        let host = Home.place(m.base) ?? m.name
        let what = own ? (photo ? String(localized: "将此图片发送至 \(host) 进行修改。允许后将不再询问。") : String(localized: "将图片描述发送至 \(host) 生成图片。允许后将不再询问。"))      // 填的是外面的地址
            : photo ? String(localized: "将此图片发送给「\(m.name)」进行修改。修改按张计费，费用由该服务收取。允许后将不再询问。") : String(localized: "使用「\(m.name)」生成图片。生成按张计费，费用由该服务收取。允许后将不再询问。")
        guard await sure(what) else { return false }
        UserDefaults.standard.set(Array(ok.union([Home.eye(m)])), forKey: key)
        return true
    }

    /// 工具 draw：画一张，或者照着一张改
    func draw(_ one: Act, _ d: [String: Any], in b: Bubble) async -> String {
        let chat = id, prompt = (d["prompt"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if d["again"] as? Bool == true { return await again(prompt, one, in: b, chat) }
        guard !prompt.isEmpty else { return "没写要画什么，prompt 写上完整的画面" }
        guard Ability.draw != "none" else { return "对方把图片生成关了，没画。要画就请对方到 设置 → 服务配置 → 图片生成 里打开" }
        let asked = bubbles.last(where: \.mine)?.id ?? chat      // 对方这一句让画了几张：别自己没完没了地重画，张张都花钱
        guard drawTries[asked, default: 0] < 4 else { return "对方这一句已经画了 4 次，没再画。先说说怎么样了，对方说了再接着画" }
        var photo: Data?, like = ""      // like：照着的那张叫什么
        switch d["from"] as? String ?? "" {
        case "photo":
            let nth = Home.nth(d)
            guard let n = lastPhoto(nth), let p = flat(n) else { return nth.map { "对方最近发的那条里没有第 \($0) 张，没画" } ?? "这段聊天里对方没发过图，没画" }
            (photo, like) = (p, n)
        case "drawn":
            guard let n = lastDrawn(), let p = picture(n) else { return "这段聊天里还没画过，没画" }
            (photo, like) = (p, n)
        default: break
        }
        if Playground.ok, Ability.draw == "apple" || Ability.draw.isEmpty && painters.isEmpty { return await play(prompt, photo, one, in: b) }      // 选了图乐园，或者一家会画的都没接
        guard let e = await easel(photo: photo != nil) else {
            if Task.isCancelled || id != chat { return "停下了" }
            if Playground.ok, Ability.draw.isEmpty { return await play(prompt, photo, one, in: b) }      // 接着的几家里挑不出能画的
            return painters.isEmpty
                ? "没画：对方接着的几家都不会画图。照实告诉对方：到 设置 → 服务配置 → 图片服务 里直接接一个画图的（火山方舟、fal、自己的电脑），或者到 设置 → AI 连接 接一家会画的（GPT、Gemini、Qwen、GLM、SiliconFlow、MiniMax）"
                : photo == nil ? "没画：接着的几家里没找到能画图的型号" : "没画：接着的几家只会从头画，不会照着图改。可以问对方要不要把画面说清楚，从头画一张（不写 from）"
        }
        guard await mayDraw(e.mind, photo: photo != nil) else { return "对方没同意，没画" }
        guard !Task.isCancelled, id == chat else { return "停下了" }
        // 等的时候关了开关、断开了那一家、换了地址：不发
        guard !off.contains(.make), !gripsOff.contains(.draw), painters.contains(where: { $0.id == e.mind.id && Home.eye($0) == Home.eye(e.mind) }) else { return "刚才关掉了，没画" }
        // 上回画好了、没拿到手的：接着拿那一张，不重新画、不再花钱
        let same = chat.uuidString + "|" + like + "|" + prompt
        if drawKept[same] != nil || drawLeft[same] != nil { return await fetchLeft(same, one, in: b, chat) }
        brushing.insert(b.id)      // 从这儿起花着钱：对方去别的对话也接着画完（见 leave）
        defer { brushing.remove(b.id) }
        drawTries[asked, default: 0] += 1
        let shape = (d["shape"] as? String).flatMap { Brush.shapes.contains($0) ? $0 : nil } ?? "square"
        let data: Data
        do { data = try await e.brush.paint(prompt, model: e.model, shape: shape, photo: photo) } catch {
            if let left = error as? Brush.Left, !left.gone { drawLeft[same] = left.url; return Task.isCancelled ? "停下了" : Home.undelivered }
            if Task.isCancelled || (error as? URLError)?.code == .cancelled { return "停下了" }
            let cut = (error as? URLError)?.code == .networkConnectionLost
            let why = cut ? "连接中断了，多半是锁屏、切到别的 App 太久，或者换了网。那边收到没有、收没收费都不知道" : e.brush.hush(Trouble(error).words)
            return "没画成（\(e.mind.name) 的 \(e.model)）：" + why + "。照实告诉对方，别自己一直重试"
        }
        let said = await hang(data, one, in: b, chat, by: "\(e.mind.name) 的 \(e.model)")
        if !hung(one, in: b), Home.slim(data, side: 64) != nil { drawKept[same] = data }      // 钱花了，没存下：先留在手上
        return said
    }

    private func hung(_ one: Act, in b: Bubble) -> Bool { b.acts.contains { $0.id == one.id && $0.shot != nil } }

    /// 对方说接着下：提示词跟上回不一样也认，别重新画一张收两遍钱。等着的不止一张、又对不上是哪张：问清楚，不乱拿
    private func again(_ prompt: String, _ one: Act, in b: Bubble, _ chat: UUID) async -> String {
        let mine = chat.uuidString + "|", all = Set(drawKept.keys).union(drawLeft.keys).filter { $0.hasPrefix(mine) }.sorted()
        func asked(_ k: String) -> String { k.split(separator: "|", maxSplits: 2, omittingEmptySubsequences: false).dropFirst(2).joined() }
        if let k = all.first(where: { asked($0) == prompt }) ?? (all.count == 1 ? all[0] : nil) { return await fetchLeft(k, one, in: b, chat) }
        guard !all.isEmpty else { return "没画：没有等着接着下载的图。对方要重新画就去掉 again 再调一次，会收费" }
        let names = all.map { "「" + asked($0) + "」" }
        return "没画：等着接着下的不止一张，prompt 照抄要的那张，again 照写：" + names.joined(separator: "；")
    }

    /// 把画好没拿到手的那张拿回来：先看手上有没有，没有就照链接下
    private func fetchLeft(_ key: String, _ one: Act, in b: Bubble, _ chat: UUID) async -> String {
        brushing.insert(b.id)
        defer { brushing.remove(b.id) }
        if drawKept[key] == nil, let u = drawLeft[key] {
            var by = URLSession.shared
            let edited = key.split(separator: "|", maxSplits: 2, omittingEmptySubsequences: false).dropFirst().first?.isEmpty == false      // 照着一张改的：当初用的是会改图的那家，路也跟着它走
            if let e = await easel(photo: edited), let s = try? e.brush.client.open("images", wait: 60) { by = s.0 }      // 填了代理的照样走代理
            do {
                let got = try await Brush.fetch(u, by: by)
                guard Home.slim(got, side: 64) != nil else { return Home.undelivered }      // 回来的不是图（多半是一页报错）：链接留着，下回再拿
                drawKept[key] = got
            } catch {
                if Task.isCancelled { return "停下了" }
                if (error as? Brush.Left)?.gone == false { return Home.undelivered }
                drawLeft[key] = nil
                return "没拿回来：上回画好的那张，链接已经失效了。告诉对方：要的话得重新画一张，会再收一次费；对方答应了再画"
            }
        }
        guard let data = drawKept[key] else { return Home.undelivered }
        let said = await hang(data, one, in: b, chat, by: "上回画好的那张，没有重新收费")
        if hung(one, in: b) { (drawKept[key], drawLeft[key]) = (nil, nil) }      // 真存下了才划掉
        return said
    }

    /// 付过钱还没下载下来的，App 关了也记着（下好了、链接失效了就拿掉）
    static var leftKept: [String: URL] {
        get { UserDefaults.standard.data(forKey: "draw.left").flatMap { try? JSONDecoder().decode([String: URL].self, from: $0) } ?? [:] }
        set { UserDefaults.standard.set(newValue.isEmpty ? nil : try? JSONEncoder().encode(newValue), forKey: "draw.left") }
    }
    static let undelivered = "画好了，费用已经产生，可是网断了，图没下载下来。照实告诉对方；等对方说网络好了，再调一次 draw，写上 again: true，会接着下载这一张，不会重新收费"
    static let unstored = "画好了，费用已经产生，可是手机空间不够，图没存下来。照实告诉对方；等对方腾出空间，再调一次 draw，写上 again: true，会接着存这一张，不会重新收费"

    /// 对方那条里的第几张
    static func nth(_ d: [String: Any]) -> Int? { d["which"] as? Int ?? (d["which"] as? String).flatMap(Int.init) }

    /// 用苹果的图乐园画
    private func play(_ prompt: String, _ photo: Data?, _ one: Act, in b: Bubble) async -> String {
        let chat = id
        guard !calling else { return "正在通话，没打开图乐园。挂断以后再画" }
        guard let d = await Playground.paint(prompt, photo: photo) else { return Task.isCancelled ? "停下了" : "打开了苹果的图乐园，对方没有选图，没画成。别自己再打开一次" }
        guard !Task.isCancelled, id == chat else { return "停下了" }
        let said = await hang(d, one, in: b, chat, by: "苹果图乐园，对方自己挑的")
        return said == Home.unstored ? "没存下：手机空间不够。照实告诉对方，腾出空间再画一次" : said
    }

    /// 画好的摆进聊天
    private func hang(_ data: Data, _ one: Act, in b: Bubble, _ chat: UUID, by: String) async -> String {
        let blind = (minds.first { $0.id == b.who } ?? speaker ?? mind)?.blind == true, note = blind ? "\n你看不了图，手机替你看了一眼：" + (await Task.detached { Home.letters(data) }.value) : ""
        guard !Task.isCancelled, id == chat || away(chat, b) else { return "停下了" }
        guard let name = keepPicture(data, side: 2048, quality: 0.92) else {
            return Home.slim(data, side: 64) == nil ? "没画成：那边给回来的不是一张能打开的图。照实告诉对方，别自己一直重试" : Home.unstored
        }
        if let i = b.acts.firstIndex(where: { $0.id == one.id }) { b.acts[i].shot = name }
        shotFor[one.id] = name
        filesVersion += 1      // 作品页的媒体跟着刷新
        return "画好了，已经摆在聊天里，对方看得到，图也在这次结果里（\(by)）。别再贴链接，也别自己重画；哪里不对就说一句，等对方说了再改" + note
    }
}

/// 聊天里 AI 画的那张：按原来的长宽摆，点开看大的
struct DrawnPicture: View {
    @Environment(Home.self) private var home
    let name: String
    @State private var open = false
    @State private var spot = UUID().uuidString      // 同一张图可能在一段里出现两处：从点的那处放大、缩回那处

    var body: some View {
        if let img = home.small(name, 340) {
            let k = min(280 / max(img.size.width, 1), 340 / max(img.size.height, 1))      // 按原来的长宽，最宽 280、最高 340
            Image(uiImage: img).resizable()
                .frame(width: img.size.width * k, height: img.size.height * k)
                .clipShape(.rect(cornerRadius: 16))
                .contentShape(.rect(cornerRadius: 16))
                .onTapGesture { open = true }
                .zoomSource(spot)
                .accessibilityLabel("生成的图片").accessibilityAddTraits(.isButton)
                .fullScreenCover(isPresented: $open) { PictureViewer(name: name).zoomTarget(spot) }
        }
    }
}

/// 能放大的大图：双指放大、拖着看，双击放大、再双击还原。用系统的滚动视图，手感跟照片 App 一样
private struct ZoomPicture: UIViewRepresentable {
    let image: UIImage

    func makeUIView(context: Context) -> Pane { Pane(image) }
    func updateUIView(_ v: Pane, context: Context) {}

    final class Pane: UIScrollView, UIScrollViewDelegate {
        private let picture: UIImageView
        private var room = CGSize.zero      // 上次按多大的地方摆的

        init(_ image: UIImage) {
            picture = UIImageView(image: image)
            super.init(frame: .zero)
            delegate = self
            clipsToBounds = false      // 放大了铺到屏幕边上，不在安全区那儿切一刀
            showsVerticalScrollIndicator = false
            showsHorizontalScrollIndicator = false
            contentInsetAdjustmentBehavior = .never
            picture.isAccessibilityElement = true
            picture.accessibilityLabel = String(localized: "图片")
            picture.accessibilityTraits = .image
            addSubview(picture)
            let twice = UITapGestureRecognizer(target: self, action: #selector(tapped))
            twice.numberOfTapsRequired = 2
            addGestureRecognizer(twice)
        }

        required init?(coder: NSCoder) { fatalError() }

        func viewForZooming(in scrollView: UIScrollView) -> UIView? { picture }

        override func layoutSubviews() {
            super.layoutSubviews()
            let size = picture.image?.size ?? .zero
            guard bounds.width > 0, bounds.height > 0, size.width > 0, size.height > 0 else { return }
            if room != bounds.size {      // 头一次、转了屏：整张放得下，放大从头来
                room = bounds.size
                zoomScale = 1
                let fit = min(bounds.width / size.width, bounds.height / size.height)
                picture.frame = CGRect(x: 0, y: 0, width: size.width * fit, height: size.height * fit)
                contentSize = picture.frame.size
                maximumZoomScale = max(4, 1 / fit)      // 至少能放大四倍；原图更大的能放到原大
            }
            // 没占满的那个方向摆在正中
            picture.frame.origin = CGPoint(x: max(0, (bounds.width - picture.frame.width) / 2), y: max(0, (bounds.height - picture.frame.height) / 2))
        }

        @objc private func tapped(_ g: UITapGestureRecognizer) {
            guard zoomScale < 1.05 else { setZoomScale(1, animated: true); return }
            let k = max(2.5, min(maximumZoomScale, bounds.width / max(picture.frame.width, 1)))      // 长截图：一下放到跟屏幕一样宽
            let p = g.location(in: picture), w = bounds.width / k, h = bounds.height / k
            zoom(to: CGRect(x: p.x - w / 2, y: p.y - h / 2, width: w, height: h), animated: true)
        }
    }
}

/// 看大图：能放大、分享、存到相册（系统分享面板里有）
struct PictureViewer: View {
    @Environment(Home.self) private var home
    @Environment(\.dismiss) private var dismiss
    let name: String
    var remove: (() -> Void)? = nil      // 从资料库点开的：能从资料库移除
    @State private var asking = false

    var body: some View {
        ZStack(alignment: .top) {
            Color.black.ignoresSafeArea()
            if let d = home.picture(name), let img = UIImage(data: d) { ZoomPicture(image: img) }
            HStack {
                Button { dismiss() } label: { Image(systemName: "xmark") }.accessibilityLabel("关闭")
                Spacer()
                if let u = home.pictureURL(name) { Button { Share.present(u) } label: { Image(systemName: "square.and.arrow.up") }.accessibilityLabel("分享") }
                if let remove {
                    Button { asking = true } label: { Image(systemName: "trash") }.accessibilityLabel("从资料库移除")
                        .alert("从资料库移除此图片？", isPresented: $asking) {
                            Button("移除", role: .destructive) { remove(); dismiss() }
                            Button("取消", role: .cancel) {}
                        } message: { Text("对话中的原图会保留。") }
                }
            }
            .buttonStyle(.glass).buttonBorderShape(.circle).controlSize(.large).foregroundStyle(.white)
            .padding()
            .environment(\.colorScheme, .dark)      // 黑底上：跟着系统浅色的话按钮是深的，看不见
        }
    }
}

/// 设置 → 服务配置 → 图片生成
struct DrawSection: View {
    @Environment(Home.self) private var home
    @AppStorage("ability.draw") private var draw = ""
    @AppStorage("ability.draw.model") private var model = ""
    @State private var models: [String] = []

    var body: some View {
        let able = home.minds.filter { Brush.kind($0.base, $0.style) != nil } + Studio.all
        Section {
            Picker("服务", selection: $draw) {
                Text("自动").tag("")
                ForEach(able) { Text($0.name).tag($0.id) }
                if Playground.ok || draw == "apple" { Text("Apple 图乐园").tag("apple") }
                if !draw.isEmpty, draw != "none", draw != "apple", !able.contains(where: { $0.id == draw }) { Text("不可用的服务").tag(draw) }
                Text("关闭").tag("none")
            }
            if let m = able.first(where: { $0.id == draw }), !models.isEmpty || !model.isEmpty {
                Picker("模型", selection: $model) {
                    Text("自动").tag("")
                    ForEach(models, id: \.self) { Text($0.hasPrefix("models/") ? String($0.dropFirst(7)) : $0).tag($0) }
                    if !model.isEmpty, !models.contains(model) { Text(model).tag(model) }
                }
                .id(m.id)
            }
            NavigationLink { StudiosPage() } label: { Text("图片服务") }.accessibilityIdentifier("图片服务")
        } header: { Text("图片生成").head() } footer: { Group {
            Text(able.isEmpty && Playground.ok ? "未连接其他服务时，使用 Apple 图乐园生成图片，不产生费用。" : able.isEmpty ? "当前没有可用的服务。可在「图片服务」中直接连接，或连接支持图片生成的 AI。" : "按张计费，费用由所选服务收取。使用自己的电脑时不产生费用。") }.foot() }
        .onChange(of: draw) { model = ""; models = [] }
        .task(id: draw) {
            guard let m = (home.minds + Studio.all).first(where: { $0.id == draw }) else { return }
            let got = await home.drawing(m) ?? []
            if !Task.isCancelled, draw == m.id { models = got }
        }
    }
}
