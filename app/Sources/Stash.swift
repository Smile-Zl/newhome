import SwiftUI
import WebKit

/// 小程序存的数据：app 这边替每个小程序（按 root，改过的每一版共用）管一份。
/// 页面里的 localStorage 换成一层壳，只报「改了哪一项」；这边按到的先后改，再告诉同一个小程序开着的别的页面（背景和全屏可能同时开着）。
/// 落到 things/data/<root>.json，跟着备份走。以前存在浏览器里的，头一回打开前先搬一次，搬成了才记下。
@MainActor final class Stash {
    nonisolated static let notMoved = "这个应用以前存的数据这会儿读不出来，没看也没改（空着改，以前的记录会被盖掉）。过一会儿再试，或者请对方打开这个应用点「重试」"
    nonisolated static let limit = 5_000_000      // 跟浏览器差不多：所有键和值加起来的字数（按 UTF-16 数，跟页面里一样）

    let box: Box
    private var held: [Int: [String: String]] = [:]
    private var used: [Int: Int] = [:]
    private var dirty: Set<Int> = []
    private var dropped: Set<Int> = []
    private var pages: [Int: [Weak]] = [:]
    private(set) var edits: [Int: Int] = [:]      // 页面自己改过几回：关掉时对一下，改过才重拍封面
    private var writing: Task<Void, Never>?
    private var warned: Set<Int> = []
    /// 有个小程序的数据写不进手机（多半是满了）：头一回写不成时说一声，腾出空间写成了再算下一回
    var stuck: ((Int) -> Void)?
    private var moving: [Int: Task<Bool, Never>] = [:]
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

    /// 读得准的那份：文件在、却读不出来的回 nil，不当成空的
    func sure(_ root: Int) -> [String: String]? {
        if let s = held[root] { return s }
        guard Backup.exists(box.data(root)) else { return [:] }
        return (try? Data(contentsOf: box.data(root))).flatMap { try? JSONDecoder().decode([String: String].self, from: $0) }
    }
    /// 有没有页面正开着。铺着的背景不算：它一直开着
    func open(_ root: Int) -> Bool { pages[root]?.contains { $0.plug.map { !$0.thing.scene } == true } == true }

    /// 应用改成动态背景的那一刻，里面存着什么。背景自己还一直在存东西，那些各台是各台的；同步只认冻住的这一份，改回应用时才不会丢（design/同步方案.md 第九步）
    private func ice(_ root: Int) -> URL { box.home.appending(path: "data/\(root).scene.json") }
    func frozen(_ root: Int) -> [String: String]? { (try? Data(contentsOf: ice(root))).flatMap { try? JSONDecoder().decode([String: String].self, from: $0) } }
    func freeze(_ root: Int, _ s: [String: String]) -> Bool { write(s, to: ice(root)) }

    /// 别的设备上改过的要换上来：数据和清单是两个文件，写到一半被关掉，就成了新数据配旧代码，接着在上面改的会算错。
    /// 先把原来的留一份，都写好了再扔；没写成，或者下次打开时见它还在，就换回去。tag：照哪一条换的
    private struct Brace: Codable { var tag: String, data: [String: String], ice: [String: String]? }
    private func brace(_ root: Int) -> URL { box.home.appending(path: "data/\(root).brace.json") }
    func brace(_ root: Int, _ tag: String) -> Bool {
        guard let s = sure(root), let d = try? JSONEncoder().encode(Brace(tag: tag, data: s, ice: frozen(root))) else { return false }
        return (try? FileManager.default.createDirectory(at: brace(root).deletingLastPathComponent(), withIntermediateDirectories: true)) != nil && (try? d.write(to: brace(root), options: .atomic)) != nil
    }
    func unbrace(_ root: Int, landed: Bool) {
        if !landed, let b = (try? Data(contentsOf: brace(root))).flatMap({ try? JSONDecoder().decode(Brace.self, from: $0) }) {
            guard restore(root, b.data) else { return }      // 这会儿写不进去：留着，下次打开再换
            if let i = b.ice { guard freeze(root, i) else { return } } else { try? FileManager.default.removeItem(at: ice(root)) }
        }
        try? FileManager.default.removeItem(at: brace(root))
    }
    /// 打开时：上回换到一半的换回去
    func mend(_ landed: (Int, String) -> Bool) {
        let dir = box.home.appending(path: "data")
        for f in (try? FileManager.default.contentsOfDirectory(atPath: dir.path(percentEncoded: false))) ?? [] where f.hasSuffix(".brace.json") {
            guard let root = Int(f.dropLast(11)) else { continue }
            let b = (try? Data(contentsOf: dir.appending(path: f))).flatMap { try? JSONDecoder().decode(Brace.self, from: $0) }
            unbrace(root, landed: b.map { landed(root, $0.tag) } ?? true)
        }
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

    /// 一批改动在一份副本上算：哪项超了就跳过（页面报来的）或者整批不做（AI 改的，strict）
    private func compute(_ root: Int, _ ops: [[String: Any]], strict: Bool) -> (state: [String: String], used: Int, touched: Set<String>, cleared: Bool)? {
        var s = state(root), u = used[root] ?? Stash.size(s)
        var touched = Set<String>(), cleared = false
        for o in ops {
            switch o["op"] as? String {
            case "set":
                guard let k = o["k"] as? String, let v = o["v"] as? String else { if strict { return nil }; continue }
                if s[k] == v { continue }
                let next = u - (s[k].map { k.utf16.count + $0.utf16.count } ?? 0) + k.utf16.count + v.utf16.count
                guard next <= Stash.limit else { if strict { return nil }; continue }
                s[k] = v; u = next; touched.insert(k)
            case "remove":
                guard let k = o["k"] as? String else { if strict { return nil }; continue }
                guard let was = s.removeValue(forKey: k) else { continue }
                u -= k.utf16.count + was.utf16.count; touched.insert(k)
            case "clear":
                guard !s.isEmpty else { continue }
                touched.formUnion(s.keys); s = [:]; u = 0; cleared = true
            default: if strict { return nil }
            }
        }
        return (s, u, touched, cleared)
    }

    /// 改完以后，把这几项「现在到底是什么」告诉这个小程序开着的每个页面（连报来的那页也说）：
    /// 两页同时改同一项时，大家最后都停在这边按先后定下的那个值上
    private func tell(_ root: Int, _ keys: Set<String>, cleared: Bool) {
        let s = held[root] ?? [:]
        var ops: [[String: String]] = cleared ? [["op": "all", "v": (try? JSONEncoder().encode(s)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"]] : []
        if !cleared { for k in keys.sorted() { ops.append(s[k].map { ["op": "set", "k": k, "v": $0] } ?? ["op": "remove", "k": k]) } }
        guard !ops.isEmpty, let d = try? JSONEncoder().encode(ops) else { return }
        let js = "window.__stash&&__stash(" + Plug.literal(String(decoding: d, as: UTF8.self)) + ")"
        for w in pages[root] ?? [] { w.plug?.run(js) }
    }

    /// 页面刚载好：把整份补一遍，载入和装壳之间别的页面改的也就对上了
    func resync(_ root: Int, _ plug: Plug) {
        guard !dropped.contains(root), let d = try? JSONEncoder().encode([["op": "all", "v": (try? JSONEncoder().encode(state(root))).map { String(decoding: $0, as: UTF8.self) } ?? "{}"]]) else { return }
        plug.run("window.__stash&&__stash(" + Plug.literal(String(decoding: d, as: UTF8.self)) + ")")
    }

    /// 页面报来的改动
    func apply(_ root: Int, _ raw: Any, from plug: Plug?) {
        guard !dropped.contains(root), let ops = raw as? [[String: Any]], ops.count <= 2_000,
              let r = compute(root, ops, strict: false), !r.touched.isEmpty else { return }
        held[root] = r.state
        used[root] = r.used
        edits[root, default: 0] += 1
        dirty.insert(root)
        later()
        tell(root, r.touched, cleared: r.cleared)
    }

    /// AI 改的：整批在副本上算，有一项不行就一项都不改；改之前把原来的整份留一份；真落了盘才说改好了
    func change(_ root: Int, set: [String: String], remove: [String], clear: Bool) -> String {
        guard !dropped.contains(root) else { return "这个应用删掉了" }
        var ops: [[String: Any]] = clear ? [["op": "clear"]] : []
        ops += remove.map { ["op": "remove", "k": $0] }
        ops += set.sorted { $0.key < $1.key }.map { ["op": "set", "k": $0.key, "v": $0.value] }
        let before = state(root)
        guard let r = compute(root, ops, strict: true) else { return "这样改会超出它能存的大小（或者写得不对），一项都没改" }
        if r.state == before { return "没有变化" }
        let stamp = Date.now.formatted(.iso8601.year().month().day().time(includingFractionalSeconds: false).timeSeparator(.omitted)) + "-" + String(UUID().uuidString.prefix(4))
        let trash = box.home.deletingLastPathComponent().appending(path: "trash/data-\(root)-\(stamp).json")
        do {      // 改之前是空的也留一份，撤销才回得去
            guard let d = try? JSONEncoder().encode(before),
                  (try? FileManager.default.createDirectory(at: trash.deletingLastPathComponent(), withIntermediateDirectories: true)) != nil,
                  (try? d.write(to: trash, options: .atomic)) != nil else { return "没法先留一份原来的，没改" }
        }
        // 改完是什么样也先留着：撤销前对一下，之后又改过就不撤
        guard let a = try? JSONEncoder().encode(r.state), (try? a.write(to: Stash.after(trash), options: .atomic)) != nil else { try? FileManager.default.removeItem(at: trash); return "没法先留一份，没改" }
        guard write(root, r.state) else {
            for u in [trash, Stash.after(trash)] { try? FileManager.default.removeItem(at: u) }      // 没改成：留的这份也没用
            return "手机没写进去，没改"
        }
        Stash.thin(trash.deletingLastPathComponent(), root)
        held[root] = r.state
        used[root] = r.used
        dirty.remove(root)
        tell(root, r.touched, cleared: r.cleared)
        return "改好了，开着的页面也跟着变了。原来的那份留在 trash/\(trash.lastPathComponent)，要改回去跟对方说一声就行"
    }

    /// 往一个 JSON 数组后面加一条；还没有就从空的开始，存的不是数组回 nil。写 now 的换成现在的毫秒时间戳（带点小数，连着加几条也不重）
    nonisolated static func append(_ old: String?, _ item: Any) -> String? {
        var list: [Any] = []
        if let old, !old.isEmpty {
            guard let a = try? JSONSerialization.jsonObject(with: Data(old.utf8)) as? [Any] else { return nil }
            list = a
        }
        var one = item
        if let s = item as? String, let o = try? JSONSerialization.jsonObject(with: Data(s.utf8)) { one = o }      // 有的 AI 会把那一条写成字符串
        if var o = one as? [String: Any] {
            for (k, v) in o where v as? String == "now" { o[k] = (Date.now.timeIntervalSince1970 * 1000).rounded() + Double(Int.random(in: 1...999)) / 1000 }
            one = o
        }
        if one is NSNull || (list.last is [String: Any]) != (one is [String: Any]) && !list.isEmpty { return nil }      // 里面都是一条条的记录，塞个别的进去应用就打不开了
        list.append(one)
        guard JSONSerialization.isValidJSONObject(list), let d = try? JSONSerialization.data(withJSONObject: list, options: [.withoutEscapingSlashes, .sortedKeys]) else { return nil }
        return String(decoding: d, as: UTF8.self)
    }

    /// 整份换回（撤销用）：落了盘才算，再告诉开着的页面
    func restore(_ root: Int, _ s: [String: String]) -> Bool {
        guard !dropped.contains(root) else { return false }
        guard write(root, s) else { return false }
        let old = state(root)
        held[root] = s
        used[root] = Stash.size(s)
        dirty.remove(root)
        tell(root, Set(old.keys).union(s.keys), cleared: true)
        return true
    }

    /// 只写这一个小程序（先落盘，成了再换内存；别的小程序写不成不连累它）
    private func write(_ root: Int, _ s: [String: String]) -> Bool { write(s, to: box.data(root)) }
    private func write(_ s: [String: String], to: URL) -> Bool {
        guard let d = try? JSONEncoder().encode(s) else { return false }
        return Box.disk.sync { () -> Bool in
            (try? FileManager.default.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)) != nil
                && (try? d.write(to: to, options: .atomic)) != nil
        }
    }

    /// 改完那一刻的样子，跟改之前那份放一起
    /// 一个应用只留最近二十次改之前的样子：天天让 AI 记几笔、数据又大的，一个月能攒出几百 MB
    nonisolated static func thin(_ trash: URL, _ root: Int, keep: Int = 20) {
        let fm = FileManager.default, all = ((try? fm.contentsOfDirectory(atPath: trash.path(percentEncoded: false))) ?? []).filter { $0.hasPrefix("data-\(root)-") }
        let old = Set(all.filter { !$0.hasSuffix(".after.json") }.sorted().dropLast(keep).map { String($0.dropLast(5)) })      // 名字里写着时间，排得出先后
        for n in all where old.contains(String(n.dropLast(n.hasSuffix(".after.json") ? 11 : 5))) { try? fm.removeItem(at: trash.appending(path: n)) }
    }

    static func after(_ trash: URL) -> URL { trash.deletingPathExtension().appendingPathExtension("after.json") }

    /// 攒一下再写，写的时候拿当时的整份。没写成的说一声，隔一会儿自己再试
    private func later(_ wait: Duration = .milliseconds(300)) {
        guard writing == nil else { return }
        writing = Task { [weak self] in
            try? await Task.sleep(for: wait)
            guard let self else { return }
            writing = nil
            let bad = flush()
            for root in bad where warned.insert(root).inserted { stuck?(root) }
            if !bad.isEmpty { later(.seconds(10)) }
        }
    }

    /// 没落盘的都写下去（退到后台、备份之前也叫这个）。写不成的留着下回再写，回没写成的
    @discardableResult func flush() -> [Int] {
        for root in dirty {
            guard let s = held[root], let d = try? JSONEncoder().encode(s) else { continue }
            let to = box.data(root)
            let ok = Box.disk.sync { () -> Bool in
                (try? FileManager.default.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)) != nil
                    && (try? d.write(to: to, options: .atomic)) != nil
            }
            if ok { dirty.remove(root); warned.remove(root) }
        }
        return dirty.sorted()
    }

    /// 小程序删掉了：数据跟着删，还开着的页面再报来的也不收
    func drop(_ root: Int) {
        dropped.insert(root)
        held[root] = nil; used[root] = nil; dirty.remove(root); warned.remove(root); pages[root] = nil
        let dir = box.data(root).deletingLastPathComponent(), name = "\(root).json"
        Box.disk.async {
            for f in (try? FileManager.default.contentsOfDirectory(atPath: dir.path(percentEncoded: false))) ?? [] where f == name || f.hasPrefix(name + ".bad") || ["\(root).scene.json", "\(root).brace.json"].contains(f) {
                try? FileManager.default.removeItem(at: dir.appending(path: f))
            }
        }
    }

    /// 从别的设备上收来的：数据已经在这儿了，打开时不用再去浏览器里找
    func arrived(_ root: Int) { moved.insert(root) }

    /// 打开之前：这个小程序要是早先做的（first 是它头一版的日子）、数据还在浏览器里，先搬过来。
    /// 全都搬进来、落了盘才记下；读不出来、装不下、半路被删都不算，下回再搬。回搬成没有
    @discardableResult func prepare(_ root: Int, first: Date) async -> Bool {
        guard first < since, !moved.contains(root) else { return true }
        guard !dropped.contains(root) else { return true }
        if let m = moving[root] { return await m.value }
        let task = Task { [weak self] () -> Bool in
            guard let self, let old = await self.readOld(root) else { return false }
            guard !self.dropped.contains(root) else { return true }
            var s = self.state(root), u = self.used[root] ?? 0
            for (k, v) in old where s[k] == nil {
                let next = u + k.utf16.count + v.utf16.count
                guard next <= Stash.limit else { return false }      // 装不下：一项都不搬，留着下回
                s[k] = v; u = next
            }
            guard self.write(root, s) else { return false }      // 先落盘再算数：写不成就当没搬过，这边还是原来的样子
            self.held[root] = s
            self.used[root] = u
            self.dirty.remove(root)
            self.warned.remove(root)
            self.moved.insert(root)
            return true
        }
        moving[root] = task
        let ok = await task.value
        moving[root] = nil
        return ok
    }

    /// 备份之前：早先做的都搬一遍，再全部落盘。回没搬成、没写成的小程序编号
    func settle(_ things: [Thing]) async -> [Int] {
        var bad: [Int] = []
        let roots = Dictionary(grouping: things, by: \.root).mapValues { $0.map(\.date).min() ?? .now }
        for (root, first) in roots.sorted(by: { $0.key < $1.key }) where !(await prepare(root, first: first)) { bad.append(root) }
        return Array(Set(bad + flush())).sorted()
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
        let html = "<!doctype html><script>try{const o=Object.create(null);for(let i=0;i<localStorage.length;i++){const k=localStorage.key(i);o[k]=localStorage.getItem(k)}webkit.messageHandlers.old.postMessage(JSON.stringify(o))}catch(e){webkit.messageHandlers.old.postMessage('!')}</script>"
        task.didReceive(answer)
        task.didReceive(Data(html.utf8))
        task.didFinish()
    }

    func webView(_ w: WKWebView, stop task: any WKURLSchemeTask) {}
}
