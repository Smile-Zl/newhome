import AVFoundation
import SwiftUI

/// 生成视频：走图片服务里的火山方舟（Seedance）或 fal（Happy Wan），用同一把密钥。
/// 一段要做几分钟、几块钱：每次都先问；交上去就不让 AI 干等，手机自己隔一会儿去看一眼，做好了下载下来，聊天里那张卡片变成能放的。
/// 写法 12-19 照官方文档对的：火山方舟 docs/82379/1520757、1521309；fal alibaba/happy-wan 的 llms.txt 和 queue 那一页
nonisolated struct Reel: Codable, Equatable, Identifiable, Sendable {
    var id: String { file }
    var studio: String          // ark、fal
    var ask: String             // 去哪儿看做好了没有
    var take = ""               // fal：做好了去哪儿取
    var file: String            // 做好以后叫什么（作品文件夹里的名字）
    var at = Date.now
    var oops: String? = nil     // 没做成：为什么

    static let makers: [Studio] = [.ark, .fal]
    static let good: TimeInterval = 7 * 86400      // 隔了一个礼拜还取不回来的，不再等

    static var kept: [Reel] {
        get { UserDefaults.standard.data(forKey: "films").flatMap { try? JSONDecoder().decode([Reel].self, from: $0) } ?? [] }
        set { UserDefaults.standard.set(try? JSONEncoder().encode(Array(newValue.suffix(30))), forKey: "films") }
    }

    /// 用过的名字：删掉以后也不再给别的视频用，不然以前那张卡片会放出后来的视频
    static var used: [String] {
        get { UserDefaults.standard.stringArray(forKey: "films.used") ?? [] }
        set { UserDefaults.standard.set(Array(newValue.suffix(500)), forKey: "films.used") }
    }

    /// 方舟照着图做视频，图太小、太长都不收（12-19 照文档：短边 300 以上，宽高比 0.4 到 2.5）。先看一眼，别让对方点了头才被退回来
    static func fits(_ size: CGSize) -> Bool { min(size.width, size.height) >= 300 && (0.4...2.5).contains(size.width / max(size.height, 1)) }

    /// 大概多少钱，给对方看一眼再点头（12-19 查的价：Seedance 2.0 720p 五秒 4.97 元；Happy Wan 720p 一秒 0.1 美元）
    static func price(_ s: Studio, _ seconds: Int) -> String { s == .ark ? "¥\(seconds)" : "$" + String(format: "%.2f", Double(seconds) * 0.1) }

    static func order(_ s: Studio, _ prompt: String, shape: String, seconds: Int, photo: Data?) -> (url: String, body: [String: Any]) {
        if s == .ark {
            var content: [[String: Any]] = [["type": "text", "text": prompt]]
            if let photo { content.append(["type": "image_url", "image_url": ["url": Brush.embed(photo)], "role": "first_frame"]) }
            var body: [String: Any] = ["model": "doubao-seedance-2-0-260128", "content": content, "resolution": "720p", "duration": seconds, "watermark": false]
            if photo == nil { body["ratio"] = Brush.ratio(shape) }      // 照着图做的：跟图一样
            return (s.mind.base + "/contents/generations/tasks", body)
        }
        var body: [String: Any] = ["prompt": prompt, "resolution": "720p", "duration": seconds]
        if let photo { body["start_image_url"] = Brush.embed(photo) } else { body["aspect_ratio"] = Brush.ratio(shape) }
        return ("https://queue.fal.run/alibaba/happy-wan/" + (photo == nil ? "text-to-video" : "image-to-video"), body)
    }

    /// 交上去以后回的单子：往后去哪儿看、去哪儿取。fal 给的是整条地址，只认它自己的
    static func slip(_ s: Studio, _ d: [String: Any]) -> (ask: String, take: String)? {
        if s == .ark {
            guard let n = d["id"] as? String, !n.isEmpty, n.count <= 80, n.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }) else { return nil }
            return (s.mind.base + "/contents/generations/tasks/" + n, "")
        }
        func own(_ k: String) -> String? { (d[k] as? String).flatMap { t in URL(string: t).flatMap { $0.scheme == "https" && $0.host() == "queue.fal.run" ? t : nil } } }
        guard let a = own("status_url"), let b = own("response_url") else { return nil }
        return (a, b)
    }

    enum Step: Equatable { case wait, fetch, done(URL), failed(String) }

    /// 看一眼回来的是什么
    static func step(_ s: Studio, _ d: [String: Any]) -> Step {
        func link(_ any: Any?) -> Step { (any as? String).flatMap { URL(string: $0) }.flatMap { $0.scheme == "https" ? Step.done($0) : nil } ?? Step.failed("") }
        func why(_ any: Any?) -> String { (any as? [String: Any])?["message"] as? String ?? any as? String ?? "" }
        if let v = (d["video"] as? [String: Any])?["url"] { return link(v) }
        let now = (d["status"] as? String ?? "").lowercased()
        switch now {
        case "succeeded": return link((d["content"] as? [String: Any])?["video_url"])
        case "failed", "cancelled", "expired": return .failed(why(d["error"]))
        case "completed": return d["error"] == nil || d["error"] is NSNull ? .fetch : .failed(why(d["error"]))
        default: return .wait
        }
    }

    /// 没做成的原因，说成人话
    static func plain(_ said: String) -> String {
        said.isEmpty ? String(localized: "视频未能生成") : Brush.refused(said) ? String(localized: "内容未通过该服务的审核") : said
    }

    static func call(_ s: Studio, _ key: String, _ url: String, _ body: Data? = nil) async throws -> (status: Int, text: String) {
        guard let u = URL(string: url) else { throw Trouble.address }
        var r = URLRequest(url: u, timeoutInterval: body == nil ? 30 : 120)
        r.setValue((s == .ark ? "Bearer " : "Key ") + key, forHTTPHeaderField: "Authorization")
        if let body {
            r.httpMethod = "POST"
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
            r.httpBody = body
        }
        let session = URLSession(configuration: .ephemeral, delegate: Seek.Stay(), delegateQueue: nil)      // 不跟跳转：密钥不外带
        defer { session.finishTasksAndInvalidate() }
        let (d, resp) = try await session.data(for: r)
        return ((resp as? HTTPURLResponse)?.statusCode ?? 0, String(decoding: d.prefix(200_000), as: UTF8.self))
    }

    /// 卡片上那份叫什么
    static func named(_ result: String) -> String? {
        guard result.hasPrefix("交上去了「"), let a = result.firstIndex(of: "「"), let b = result.firstIndex(of: "」"), a < b else { return nil }
        return String(result[result.index(after: a)..<b])
    }
}

extension Home {
    /// 能做视频的：图片生成里指定了它俩之一就先用它
    var filmers: [Studio] {
        let all = Reel.makers.filter(\.ready)
        return all.filter { $0.spot == Ability.draw } + all.filter { $0.spot != Ability.draw }
    }

    /// 工具 film：做一段视频
    func film(_ one: Act, _ d: [String: Any], in b: Bubble) async -> String {
        let chat = id, prompt = (d["prompt"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty else { return "没写要拍什么，prompt 写上画面和动作" }
        guard Ability.draw != "none" else { return "对方把图片生成关了，没做。要做就请对方到 设置 → 服务配置 → 图片生成 里打开" }
        guard let s = filmers.first else { return "没做：还没接能做视频的服务。照实告诉对方：到 设置 → 服务配置 → 图片服务 里接火山方舟或者 fal，都要密钥、按秒收费；自己电脑的和苹果图乐园只能画图" }
        guard films.filter({ $0.oops == nil && !filmLost.contains($0.file) }).count + filmSending < 3 else { return "没做：已经有三段在做了，等它们好了再说" }
        var photo: Data?
        switch d["from"] as? String ?? "" {
        case "photo":
            let nth = Home.nth(d)
            guard let n = lastPhoto(nth), let p = flat(n) else { return nth.map { "对方最近发的那条里没有第 \($0) 张，没做" } ?? "这段聊天里对方没发过图，没做" }
            photo = p
        case "drawn":
            guard let n = lastDrawn(), let p = picture(n) else { return "这段聊天里还没画过，没做" }
            photo = p
        default: break
        }
        if s == .ark, let photo, let img = UIImage(data: photo), !Reel.fits(CGSize(width: img.size.width * img.scale, height: img.size.height * img.scale)) { return "没做：这张图太小或者太长太扁，「\(s.name)」不收（短边要 300 像素以上，长宽比别超过 2.5）。请对方换一张" }
        let long = (d["seconds"] as? Int ?? 5) > 7 ? 10 : 5, cost = Reel.price(s, long), key = Keychain.read(s.spot)
        let what = photo == nil ? String(localized: "使用「\(s.name)」生成一段 \(long) 秒的视频？预计费用 \(cost)，由该服务收取，以实际账单为准。")
            : String(localized: "将此图片发送给「\(s.name)」，生成一段 \(long) 秒的视频？预计费用 \(cost)，由该服务收取，以实际账单为准。")
        guard await sure(what) else { return "对方没同意，没做" }      // 几块钱一段：每次都问
        guard !Task.isCancelled, id == chat else { return "停下了" }
        guard !off.contains(.make), !gripsOff.contains(.draw), Ability.draw != "none", Keychain.read(s.spot) == key else { return "刚才关掉了，没做" }
        let shape = (d["shape"] as? String).flatMap { Brush.shapes.contains($0) ? $0 : nil } ?? "landscape"
        let (url, body) = Reel.order(s, prompt, shape: shape == "landscape" ? "wide" : shape == "portrait" ? "tall" : shape, seconds: long, photo: photo)      // 视频的横竖是 16:9、9:16
        // 交单子单独跑：对方这会儿换了对话、点了停，也要等到回信把单号记下来，不然钱花了视频找不回来
        let name = filmName(d["name"] as? String ?? "", prompt), sent = Data(JSON.write(body).utf8)
        filmSending += 1      // 还没等到回信的也占一个名额
        brushing.insert(b.id)      // 对方这会儿去别的对话：等单子交完，卡片留在这段里（见 leave）
        defer { brushing.remove(b.id) }
        let got = await Task { () -> (status: Int, text: String)? in
            defer { filmSending -= 1 }
            guard let r = try? await Reel.call(s, key, url, sent) else { return nil }
            if (200..<300).contains(r.status), let slip = JSON.read(r.text).flatMap({ Reel.slip(s, $0) }) {
                films.append(Reel(studio: s.rawValue, ask: slip.ask, take: slip.take, file: name))
                tagNew(name)      // 几台都认的编号：卡片上记的是它
                watchFilms()
            }
            return r
        }.value
        guard let got else {
            return "没等到回信，不知道交上去没有，说不定已经开始做、会收费。照实告诉对方，让对方到「\(s.name)」的控制台看一眼，别自己再交一次"
        }
        guard (200..<300).contains(got.status) else {
            if got.text.contains("ModelNotOpen") { return "没做成：这个型号还没开通。请对方到火山方舟控制台的「开通管理」里开通 Seedance 2.0" }
            if got.text.contains("AccountOverdue") || got.text.contains("ServiceOverdue") { return "没做成：「\(s.name)」的账户欠费了" }
            if Brush.refused(got.text) { return "没做成：这个画面它不肯做（被那一家的内容规定拦下了）" }
            return "没做成（\(s.name)）：" + Brush.hush(Trouble(status: got.status, body: got.text).words, key) + "。照实告诉对方，别自己一直重试"
        }
        guard films.contains(where: { $0.file == name }) else { return "交上去了，可是没拿到单号，取不回来。请对方到「\(s.name)」的控制台看，别自己再交一次" }
        return "交上去了「\(name)」，正在做，一般要几分钟。做好会自己出现在聊天里这张卡片上，也在作品页的文档里。你不用等，也别再交一次；对方问好了没有，就请对方看卡片"
    }

    /// 名字只留安全的字；跟已经有的、正在做的重了就排个号
    private func filmName(_ raw: String, _ prompt: String) -> String {
        let clean = (raw.isEmpty ? String(prompt.prefix(16)) : raw).filter { !"/\\:*?\"<>|「」.".contains($0) && !$0.isNewline }.trimmingCharacters(in: .whitespaces)
        let stem = clean.isEmpty ? String(localized: "视频") : String(clean.prefix(40))
        var name = stem + ".mp4", n = 2
        let used = Set(Reel.used)
        while fileURL(name) != nil || used.contains(name) { name = "\(stem) (\(n)).mp4"; n += 1 }
        Reel.used.append(name)
        return name
    }

    /// 还有没做好的：隔一会儿去看一眼。App 在后台停着的时候不看，回来接着看
    func watchFilms() {
        guard filming == nil, films.contains(where: { $0.oops == nil }) else { return }
        filming = Task {
            defer { filming = nil }
            while films.contains(where: { $0.oops == nil }) {
                for f in films where f.oops == nil && !filmAsking.contains(f.file) {      // 各问各的：一段问得慢，不耽误别的
                    filmAsking.insert(f.file)
                    Task { await peek(f); filmAsking.remove(f.file) }
                }
                try? await Task.sleep(for: .seconds(8))
            }
        }
    }

    private func peek(_ f: Reel) async {
        func end(_ why: String) { if let i = films.firstIndex(of: f) { films[i].oops = why } }
        let age = Date.now.timeIntervalSince(f.at)
        guard age < Reel.good else { return end(String(localized: "视频已过期，无法取回")) }
        guard let s = Studio(rawValue: f.studio), s.ready, !filmLoading.contains(f.file) else { return }      // 服务移除了：先放着，接回来再取
        if let t = filmSeen[f.file], Date.now.timeIntervalSince(t) < (age < 1200 ? 7 : 120) { return }      // 二十分钟还没好的，两分钟看一回
        filmSeen[f.file] = .now
        let key = Keychain.read(s.spot)
        guard var got = try? await Reel.call(s, key, f.ask) else { return }      // 没网：下回再看。401、404 也许只是换了密钥，同样下回再看
        func lost() { if [401, 403, 404].contains(got.status) { filmLost.insert(f.file) } else if filmLost.contains(f.file) { filmLost.remove(f.file) } }
        lost()
        guard (200..<300).contains(got.status), let d = JSON.read(got.text) else { return }
        var step = Reel.step(s, d)
        if step == .fetch {
            guard let r = try? await Reel.call(s, key, f.take) else { return }
            got = r
            lost()
            if [401, 403, 404].contains(got.status) { return }      // 刚好这会儿换了密钥：单子留着，换回来再取
            if got.status >= 500 || got.status == 429 {      // 说做好了却取不出来：多试几回，一直这样就是没做成
                filmTries[f.file, default: 0] += 1
                return filmTries[f.file, default: 0] < 6 ? () : end(Reel.plain(""))
            }
            let d = JSON.read(got.text) ?? [:]
            step = got.status < 300 ? Reel.step(s, d) : .failed((d["detail"] as? [[String: Any]])?.first?["msg"] as? String ?? d["detail"] as? String ?? "")
        }
        switch step {
        case .wait, .fetch: return
        case .failed(let why): end(Reel.plain(Brush.hush(why, key)))
        case .done(let u):
            filmReady.insert(f.file)
            filmLoading.insert(f.file)      // 下载另外跑：一段下得慢，不耽误看别的做好了没有
            Task { await bring(f, u); filmLoading.remove(f.file) }
        }
    }

    /// 把做好的下载到作品里。不带密钥；断了下回再下
    private func bring(_ f: Reel, _ u: URL) async {
        guard let (t, r) = try? await URLSession.shared.download(from: u) else {
            let room = (try? fileDir.deletingLastPathComponent().resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage ?? .max
            if room < 50_000_000 { filmFull.insert(f.file) }
            filmSeen[f.file] = .now.addingTimeInterval(20)      // 断了、手机满了：缓一缓再下，不连着白跑流量
            return
        }
        let status = (r as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            if [403, 404, 410].contains(status), Date.now.timeIntervalSince(f.at) > 86400, let i = films.firstIndex(of: f) { films[i].oops = String(localized: "视频已过期，无法取回") }
            return
        }
        let to = fileDir.appending(path: f.file)
        do {
            try FileManager.default.createDirectory(at: fileDir, withIntermediateDirectories: true)
            if !FileManager.default.fileExists(atPath: to.path(percentEncoded: false)) { try FileManager.default.moveItem(at: t, to: to) }
        } catch {
            filmFull.insert(f.file)
            filmSeen[f.file] = .now.addingTimeInterval(600)      // 单子留着：腾出空间，过一会儿再取
            flash(String(localized: "存储空间不足，视频未能保存"))
            return
        }
        films.removeAll { $0.file == f.file }
        filmReady.remove(f.file)
        filmFull.remove(f.file)
        filesVersion += 1
        flash(String(localized: "视频已生成"), ok: true)
    }
}

/// 聊天里的视频：在做的时候转圈，做好了是一张能放的封面
struct FilmCard: View {
    @Environment(Home.self) private var home
    let name: String
    var uid: String? = nil
    var far = false      // 在别的设备上做的
    @State private var open: URL?
    @State private var cover: UIImage?

    var body: some View {
        let _ = home.filesVersion      // 刚同步过来的：当场变成能放的
        if let u = home.filmURL(name, uid: uid, far: far) {
            let size = cover?.size ?? CGSize(width: 16, height: 9), k = min(280 / max(size.width, 1), 340 / max(size.height, 1))
            Button { open = u } label: {
                ZStack {
                    if let cover { Image(uiImage: cover).resizable() } else { Color(.secondarySystemFill) }
                    Image(systemName: "play.fill").font(.ui(.title2)).foregroundStyle(.white).frame(width: 52, height: 52).glassEffect(.regular, in: .circle)
                }
                .frame(width: size.width * k, height: size.height * k)
                .clipShape(.rect(cornerRadius: 16))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(String(localized: "播放视频：\(name)"))
            .contextMenu { Button("分享", systemImage: "square.and.arrow.up") { Task { try? await Task.sleep(for: .milliseconds(250)); Share.present(u) } } }      // 等菜单收起来
            .doc($open)
            .task(id: u) {
                let g = AVAssetImageGenerator(asset: AVURLAsset(url: u))
                g.appliesPreferredTrackTransform = true
                g.maximumSize = CGSize(width: 840, height: 840)
                cover = (try? await g.image(at: .zero)).map { UIImage(cgImage: $0.image) }
            }
        } else if far {
            Away(name: name).padding(12).card()
        } else if let f = home.films.first(where: { $0.file == name }) {
            if let why = f.oops {
                Label(why, systemImage: "exclamationmark.circle").font(.ui(.subheadline)).foregroundStyle(.secondary)
            } else if let s = Studio(rawValue: f.studio), !s.ready || home.filmLost.contains(name) {
                Label("重新连接「\(s.name)」后取回视频", systemImage: "exclamationmark.circle").font(.ui(.subheadline)).foregroundStyle(.secondary)
            } else if home.filmFull.contains(name) {
                Label("存储空间不足，释放空间后将自动保存", systemImage: "exclamationmark.circle").font(.ui(.subheadline)).foregroundStyle(.secondary)
            } else {
                HStack(spacing: 10) {
                    ProgressView()
                    Text(home.filmReady.contains(name) ? "正在下载视频" : "正在生成视频").font(.ui(.subheadline))
                    Text(f.at, style: .timer).font(.ui(.subheadline)).monospacedDigit().foregroundStyle(.secondary)
                }
                .padding(12)
                .card()
                .accessibilityElement(children: .combine)
            }
        } else {
            Label("视频已删除", systemImage: "trash").font(.ui(.subheadline)).foregroundStyle(.secondary)
        }
    }
}
