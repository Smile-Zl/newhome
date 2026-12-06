import SwiftUI
import WebKit

/// 小程序存的数据：app 这边替每个小程序（按 root，改过的每一版共用）管一份。
/// 页面里的 localStorage 换成一层壳，只报「改了哪一项」；这边按到的先后改，再告诉同一个小程序开着的别的页面（背景和全屏可能同时开着）。
/// 落到 things/data/<root>.json，跟着备份走。以前存在浏览器里的，头一回打开前先搬一次，搬成了才记下。
@MainActor final class Stash {
    nonisolated static let limit = 5_000_000      // 跟浏览器差不多：所有键和值加起来的字数（按 UTF-16 数，跟页面里一样）

    let box: Box
    private var held: [Int: [String: String]] = [:]
    private var used: [Int: Int] = [:]
    private var dirty: Set<Int> = []
    private var dropped: Set<Int> = []
    private var pages: [Int: [Weak]] = [:]
    private var writing: Task<Void, Never>?
    private var moving: [Int: Task<Void, Never>] = [:]
    private let defaults: UserDefaults
    /// 读以前存在浏览器里的那份；测试时换成假的
    var readOld: (Int) async -> [String: String]? = { await Mover.read($0) }

    private struct Weak { weak var plug: Plug? }

    init(_ box: Box, defaults: UserDefaults = .standard) {
        self.box = box
        self.defaults = defaults
        if defaults.object(forKey: "stashSince") == nil { defaults.set(Date.now, forKey: "stashSince") }      // 这之前做的小程序，数据可能还在浏览器里
    }

    private var since: Date { defaults.object(forKey: "stashSince") as? Date ?? .distantPast }
    private var moved: Set<Int> {
        get { Set(defaults.array(forKey: "stashMoved") as? [Int] ?? []) }
        set { defaults.set(Array(newValue).sorted(), forKey: "stashMoved") }
    }

    nonisolated static func size(_ s: [String: String]) -> Int { s.reduce(0) { $0 + $1.key.utf16.count + $1.value.utf16.count } }

    /// 现在的样子（还没落盘的也算）
    func state(_ root: Int) -> [String: String] {
        if let s = held[root] { return s }
        var s: [String: String] = [:]
        if let d = try? Data(contentsOf: box.data(root)) {
            if let o = try? JSONDecoder().decode([String: String].self, from: d) { s = o }
            else { try? FileManager.default.moveItem(at: box.data(root), to: box.data(root).appendingPathExtension("bad-\(Int(Date.now.timeIntervalSince1970))")) }      // 读不懂的挪开留着
        }
        held[root] = s
        used[root] = Stash.size(s)
        return s
    }

    /// 只看不动：试跑用，碰到读不懂的也不挪
    func peek(_ root: Int) -> [String: String] {
        held[root] ?? (try? Data(contentsOf: box.data(root))).flatMap { try? JSONDecoder().decode([String: String].self, from: $0) } ?? [:]
    }

    func join(_ root: Int, _ plug: Plug) {
        pages[root, default: []].removeAll { $0.plug == nil }
        pages[root, default: []].append(Weak(plug: plug))
    }

    func leave(_ root: Int, _ plug: Plug) { pages[root]?.removeAll { $0.plug == nil || $0.plug === plug } }

    /// 页面报来的改动：一项项照做，做了的告诉同一个小程序开着的别的页面
    func apply(_ root: Int, _ raw: Any, from plug: Plug?) {
        guard !dropped.contains(root), let ops = raw as? [[String: Any]], ops.count <= 10_000 else { return }
        var s = state(root), u = used[root] ?? Stash.size(s)
        var done: [[String: String]] = []
        for o in ops {
            switch o["op"] as? String {
            case "set":
                guard let k = o["k"] as? String, let v = o["v"] as? String, s[k] != v else { continue }
                let next = u - (s[k].map { k.utf16.count + $0.utf16.count } ?? 0) + k.utf16.count + v.utf16.count
                guard next <= Stash.limit else { continue }
                s[k] = v; u = next
                done.append(["op": "set", "k": k, "v": v])
            case "remove":
                guard let k = o["k"] as? String, let was = s.removeValue(forKey: k) else { continue }
                u -= k.utf16.count + was.utf16.count
                done.append(["op": "remove", "k": k])
            case "clear":
                guard !s.isEmpty else { continue }
                s = [:]; u = 0
                done.append(["op": "clear"])
            default: continue
            }
        }
        guard !done.isEmpty else { return }
        held[root] = s
        used[root] = u
        dirty.insert(root)
        later()
        guard let d = try? JSONEncoder().encode(done) else { return }
        let js = "window.__stash&&__stash(" + Plug.literal(String(decoding: d, as: UTF8.self)) + ")"
        for w in pages[root] ?? [] { if let p = w.plug, p !== plug { p.run(js) } }
    }

    /// AI 改的：改之前把原来的整份挪进 chats/trash 留一份，开着的页面都跟着变
    func change(_ root: Int, set: [String: String], remove: [String], clear: Bool) -> String {
        guard !dropped.contains(root) else { return "这个小程序删掉了" }
        let before = state(root)
        let trash = box.home.deletingLastPathComponent().appending(path: "trash/data-\(root)-\(Int(Date.now.timeIntervalSince1970)).json")
        if !before.isEmpty, let d = try? JSONEncoder().encode(before) {
            try? FileManager.default.createDirectory(at: trash.deletingLastPathComponent(), withIntermediateDirectories: true)
            guard (try? d.write(to: trash, options: .atomic)) != nil else { return "没法先留一份原来的，没改" }
        }
        var ops: [[String: Any]] = clear ? [["op": "clear"]] : []
        ops += remove.map { ["op": "remove", "k": $0] }
        ops += set.sorted { $0.key < $1.key }.map { ["op": "set", "k": $0.key, "v": $0.value] }
        apply(root, ops, from: nil)
        flush()
        let after = state(root)
        if after == before { return "没有变化" }
        return "改好了，开着的页面也跟着变了。原来的那份留在 trash/\(trash.lastPathComponent)，要改回去跟对方说一声就行"
    }

    /// 攒一下再写，写的时候拿当时的整份
    private func later() {
        guard writing == nil else { return }
        writing = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            self?.writing = nil
            self?.flush()
        }
    }

    /// 没落盘的都写下去（退到后台、备份之前也叫这个）。写不成的留着下回再写
    func flush() {
        for root in dirty {
            guard let s = held[root], let d = try? JSONEncoder().encode(s) else { continue }
            let to = box.data(root)
            let ok = Box.disk.sync { () -> Bool in
                (try? FileManager.default.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)) != nil
                    && (try? d.write(to: to, options: .atomic)) != nil
            }
            if ok { dirty.remove(root) }
        }
    }

    /// 小程序删掉了：数据跟着删，还开着的页面再报来的也不收
    func drop(_ root: Int) {
        dropped.insert(root)
        held[root] = nil; used[root] = nil; dirty.remove(root); pages[root] = nil
        let dir = box.data(root).deletingLastPathComponent(), name = "\(root).json"
        Box.disk.async {
            for f in (try? FileManager.default.contentsOfDirectory(atPath: dir.path(percentEncoded: false))) ?? [] where f == name || f.hasPrefix(name + ".bad") {
                try? FileManager.default.removeItem(at: dir.appending(path: f))
            }
        }
    }

    /// 打开之前：这个小程序要是早先做的、数据还在浏览器里，先搬过来。搬成了才记下；没成下回再搬
    func prepare(_ t: Thing) async {
        guard t.date < since, !moved.contains(t.root), !dropped.contains(t.root) else { return }
        if let m = moving[t.root] { return await m.value }
        let task = Task { [weak self] in
            guard let self, let old = await self.readOld(t.root) else { return }
            var s = self.state(t.root), u = self.used[t.root] ?? 0
            for (k, v) in old where s[k] == nil {
                let next = u + k.utf16.count + v.utf16.count
                if next <= Stash.limit { s[k] = v; u = next }
            }
            self.held[t.root] = s
            self.used[t.root] = u
            self.dirty.insert(t.root)
            self.flush()
            if !self.dirty.contains(t.root) { self.moved.insert(t.root) }      // 落了盘才算搬完
        }
        moving[t.root] = task
        await task.value
        moving[t.root] = nil
    }

    /// 备份之前：早先做的都搬一遍，再全部落盘
    func settle(_ things: [Thing]) async {
        var seen = Set<Int>()
        for t in things.sorted(by: { $0.date < $1.date }) where seen.insert(t.root).inserted { await prepare(t) }
        flush()
    }
}

/// 搬家工：开一个看不见的页面，跟那个小程序同一个来处，只读出它以前存在浏览器里的东西。AI 写的代码一行都不跑
final class Mover: NSObject, WKURLSchemeHandler, WKScriptMessageHandler {
    private let root: Int
    private var got: CheckedContinuation<[String: String]?, Never>?

    init(_ root: Int) { self.root = root }

    static func read(_ root: Int) async -> [String: String]? { await Mover(root).run() }

    private func run() async -> [String: String]? {
        let c = WKWebViewConfiguration()
        c.setURLSchemeHandler(self, forURLScheme: "plug")
        c.userContentController.add(self, name: "old")
        let w = WKWebView(frame: CGRect(x: 0, y: 0, width: 1, height: 1), configuration: c)
        w.alpha = 0.01
        let window = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first
        window?.insertSubview(w, at: 0)
        defer {
            w.stopLoading()
            w.removeFromSuperview()
            c.userContentController.removeScriptMessageHandler(forName: "old")
        }
        return await withCheckedContinuation { k in
            got = k
            w.load(URLRequest(url: URL(string: "plug://r\(root)/0")!))
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(10))
                self?.finish(nil)
            }
        }
    }

    private func finish(_ v: [String: String]?) {
        got?.resume(returning: v)
        got = nil
    }

    func userContentController(_ c: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let s = message.body as? String, s != "!", let d = try? JSONDecoder().decode([String: String].self, from: Data(s.utf8)) else { return finish(nil) }
        finish(d)
    }

    func webView(_ w: WKWebView, start task: any WKURLSchemeTask) {
        let url = URL(string: "plug://r\(root)/0")!
        guard task.request.url == url, let answer = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "text/html; charset=utf-8"]) else {
            return task.didFailWithError(URLError(.fileDoesNotExist))
        }
        let html = "<!doctype html><script>try{const o={};for(let i=0;i<localStorage.length;i++){const k=localStorage.key(i);o[k]=localStorage.getItem(k)}webkit.messageHandlers.old.postMessage(JSON.stringify(o))}catch(e){webkit.messageHandlers.old.postMessage('!')}</script>"
        task.didReceive(answer)
        task.didReceive(Data(html.utf8))
        task.didFinish()
    }

    func webView(_ w: WKWebView, stop task: any WKURLSchemeTask) {}
}
