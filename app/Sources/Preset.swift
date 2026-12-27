import CryptoKit
import SwiftUI

/// 作品页「推荐」：几个现成的小程序（随 App 带着，Presets 文件夹里）。点一下装，装下来就是自己的，能改
struct Preset: Identifiable, Sendable {
    let name: String
    let icon: String
    let about: String
    var data = ""      // 数据怎么存的：告诉 AI，它才能替对方往里记
    var whole = false  // 那个键里存的是一整个对象（设置），不是一条条记录
    var id: String { name }
    /// 界面上显示的名字（name 是内置文件名、装好后的应用名，也给 AI 用，不改）
    var title: String { String(localized: String.LocalizationValue(name)) }
    /// 英文界面里装的，应用就叫英文名（列表、通知、跟 AI 说话都用这个名字）。跟 design/界面文字 里的译名一样
    static let english = ["记账": "Budget", "倒数日": "Countdown", "番茄钟": "Pomodoro Timer", "习惯打卡": "Habit Tracker", "反馈": "Feedback"]
    /// 装好以后可能叫的名字：装的时候是哪种语言就是哪个
    var names: [String] { [name] + (Preset.english[name].map { [$0] } ?? []) }
    @MainActor var called: String { Plug.lang == "en" ? Preset.english[name] ?? name : name }
    /// 现成应用的另一个名字（「记账」和 Budget 是同一个）
    static func other(_ n: String) -> String? { english[n] ?? english.first { $0.value == n }?.key }
    /// 存在哪个键里
    var key: String? { data.split(separator: " ").dropFirst().first.map(String.init) }

    /// 以前发出去过的每一版的指纹：装着的跟其中一版一模一样，就是没改过，能换成新的。
    /// 改了 Presets 里哪个文件，把改之前那版的指纹加进来（python tools/preset_past.py 会列出来）
    /// 按应用分开：把倒数日的代码拿去做成自己的「记账」，不会被换成现成的账本
    static let past: [String: Set<String>] = [
        "记账": ["4345b74f1d196f91", "f9a9388130025e82", "722613e2cbe20a39", "b69338dac9cfe8f4", "f39ce97c65b26aa6", "139953795ee60aef", "83d8da3408c70381", "4ffff3a15f7602fd", "8a9245dc835c869f", "9270b6df709cebd4", "8cb64eaec3e5f703", "4f4377771c3cef1f", "8a2feaf2222262ab", "48f12e2620f222b0", "be412faa7821694c"],
        "倒数日": ["3d4e4396e5b1e5fd", "728df474fdc51d50", "cddb6263de0d469d", "0efcb65d095cbe25", "8b47cdae0e71890e", "ab2731371ccffad4", "ffc4e5080ce5bfff", "2a67e164f4c5cf4a", "e38100ee1164adcf"],
        "番茄钟": ["1c625d51ad963eca", "98c2323bbf0eaaa0", "5734e278266c46fe", "211e813de2349072", "f234e7fbd2da73a3", "77703f811ceebdfc", "eef414633fd755e8", "780a43a641983ffe", "0b4c6928eb6fd9f8", "aa67b0ba44063c00", "ec14dd5f84fa7672", "ea35a021fefd9534"],
        "习惯打卡": ["934948f49c3037ff", "4725bfcc050b7c4a", "ab74391f3cb2db0c", "4a1ca7a221edffea", "dade4f450f9d3160", "7a2856e4f2e034b0", "822a1c51720b8823", "713c9f3bc16a2df1"],
        "反馈": ["7610cd263d684ae7", "0efd6523109f5b49", "9f5cd625ad6de799", "845fa634ddc3260e"],
    ]
    nonisolated static func fingerprint(_ d: Data) -> String { SHA256.hash(data: d).prefix(8).map { String(format: "%02x", $0) }.joined() }

    /// 以前的记法换成现在的：账本早先按元存在 a 里，现在按分存在 f 里
    func tidy(_ any: Any) -> Any {
        guard name == "记账", var o = any as? [String: Any], o["f"] == nil, let a = (o["a"] as? NSNumber)?.doubleValue, a.isFinite, abs(a) < 1e12 else { return any }
        o["f"] = Int((a * 100).rounded())
        o["a"] = nil
        return o
    }

    /// 一条记录写得对不对：写歪一条，应用整个打不开
    func fits(_ any: Any) -> Bool {
        guard let o = any as? [String: Any] else { return false }
        func day(_ s: Any?) -> Bool { (s as? String).map { $0.wholeMatch(of: #/\d{4}-\d{2}-\d{2}/#) != nil && DayKey.date($0).map(DayKey.key) == $0 } == true }      // 真有这一天的
        switch name {
        case "记账": return o["t"] is NSNumber && day(o["d"]) && ["out", "in"].contains(o["k"] as? String ?? "") && o["c"] is String && (o["f"] as? NSNumber).map { $0.doubleValue == $0.doubleValue.rounded() && (1...99_999_999_999).contains($0.doubleValue) } == true && (o["n"] == nil || o["n"] is String)
        case "倒数日": return o["i"] is NSNumber && o["n"] is String && day(o["d"]) && (o["y"] == nil || o["y"] is Bool)
        case "习惯打卡": return o["id"] is NSNumber && o["n"] is String && (o["days"] as? [Any])?.allSatisfy { day($0) } == true
        case "番茄钟": return ["f", "s", "l"].allSatisfy { k in (o[k] as? NSNumber).map { $0.doubleValue == $0.doubleValue.rounded() && (1...180).contains($0.doubleValue) } == true }
        default: return true
        }
    }

    static let all = [
        Preset(name: "记账", icon: "yensign.circle", about: String(localized: "记录支出和收入，按月查看开销"),
               data: "记在 items 这个键里，是个数组，一笔一条：{\"t\": \"now\", \"d\": \"2026-12-17\", \"k\": \"out\", \"c\": \"餐饮\", \"f\": 3800, \"n\": \"午饭\"}。d 是哪天；k 是 out 支出或 in 收入；c 支出只有 餐饮、交通、购物、娱乐、生活、其他，收入只有 工资、红包、其他；f 是金额，单位是分（38 元写 3800）；n 是备注"),
        Preset(name: "倒数日", icon: "hourglass", about: String(localized: "查看距离考试、生日、纪念日还有几天"),
               data: "记在 days 这个键里，是个数组，一个日子一条：{\"i\": \"now\", \"n\": \"生日\", \"d\": \"2027-03-08\", \"y\": true}。n 是名称（20 字以内）；d 是哪天；y 是每年重复，生日、纪念日写 true"),
        Preset(name: "番茄钟", icon: "timer", about: String(localized: "专注和休息计时，时长可调整"),
               data: "记在 lens 这个键里，是一个对象，不是数组：{\"f\": 25, \"s\": 5, \"l\": 15}。f 是专注、s 是短休息、l 是长休息各几分钟，1 到 180 的整数。改时长用 change_data 的 set 写回整个对象，别的键（pomo，正在走的计时）不要动", whole: true),
        Preset(name: "习惯打卡", icon: "checkmark.circle", about: String(localized: "每天打卡，查看连续天数"),
               data: "记在 habits 这个键里，是个数组，一个习惯一条：{\"id\": \"now\", \"n\": \"背单词\", \"days\": [\"2026-12-17\"]}。days 是打过卡的日子，今天打卡就把今天加进去（先 read_data 看现在的，再用 set 写回整个数组）。有的一条里还有 more，是更早的连续天数，原样留着"),
        Preset(name: Forum.app, icon: "bubble.left.and.text.bubble.right", about: String(localized: "发帖反馈问题和建议，查看开发者的回复")),      // 反馈区（见 Forum）：设置里的「反馈」也打开它
    ].filter { Bundle.main.url(forResource: $0.name, withExtension: "html", subdirectory: "Presets") != nil }
}

extension Home {
    /// 这个应用是不是装的现成的（名字一样、存数据的写法也还是那样）。对方自己做的同名应用不算
    func preset(_ t: Thing) -> Preset? {
        guard let p = Preset.all.first(where: { $0.names.contains(t.name) && !$0.data.isEmpty }), let key = p.key,
              let html = try? String(contentsOf: box.page(t.id), encoding: .utf8), html.contains("setItem('\(key)'") else { return nil }
        return p
    }

    /// 是装的现成的：存数据的写法还是那样，或者整个没改过
    func stock(_ t: Thing) -> Bool {
        if preset(t) != nil { return true }
        guard let p = Preset.all.first(where: { $0.names.contains(t.name) }), let had = try? Data(contentsOf: box.page(t.id)) else { return false }
        let now = Bundle.main.url(forResource: p.name, withExtension: "html", subdirectory: "Presets").flatMap { try? Data(contentsOf: $0) }
        return had == now || Preset.past[p.name]?.contains(Preset.fingerprint(had)) == true
    }

    /// 以前装的现成应用，还是原样没改过的：换成现在这版。改过的不动
    func freshenPresets() {
        let d = UserDefaults.standard
        for p in Preset.all {
            guard let u = Bundle.main.url(forResource: p.name, withExtension: "html", subdirectory: "Presets"), let new = try? Data(contentsOf: u) else { continue }
            for t in apps where p.names.contains(t.name) {
                guard let had = try? Data(contentsOf: box.page(t.id)), Preset.past[p.name]?.contains(Preset.fingerprint(had)) == true else { continue }
                if Board.glance.notes[String(t.root)] != nil { d.set(((d.array(forKey: Backup.redoRoots) as? [Int]) ?? []) + [t.root], forKey: Backup.redoRoots) }      // 放过东西在小组件上的：照新版重写那一条（先记下再换：换完就被关掉的，下次还知道要重写）
                try? new.write(to: box.page(t.id), options: .atomic)
            }
        }
        let changed = (d.array(forKey: Backup.redoRoots) as? [Int]) ?? []      // 换了新版的
        var shown: [Int] = []
        if d.bool(forKey: Backup.redo) { shown = Board.cards.flatMap(\.bricks).filter { $0.kind == .note }.compactMap(\.app) + Slabs.load().compactMap(\.app) }      // 刚换回一份备份：摆在桌面和首页上的，照换回来的数据重写
        let all = Set(shown + changed), roots = apps.map(\.root).filter(all.contains)
        guard !roots.isEmpty else { for k in [Backup.redo, Backup.redoRoots] { d.removeObject(forKey: k) }; return }
        Task {      // 一个跑完再跑下一个；都跑过了才算：半路关掉的，下次打开再来一遍
            for r in roots { reshoot(r, after: .seconds(2)); await shooting[r]?.value }
            for k in [Backup.redo, Backup.redoRoots] { d.removeObject(forKey: k) }
        }
    }

    /// 工具 make 写 preset：对方要的正好有现成的，直接装，不用从头写
    func takePreset(_ name: String) async -> String {
        guard let p = Preset.all.first(where: { $0.names.contains(name) }) else { return "没有叫「\(name)」的现成应用。有：" + Preset.all.map(\.name).joined(separator: "、") + "。name 照着写" }
        let how = p.data.isEmpty ? "" : "。数据" + p.data + (p.whole ? "" : "。加一条用 change_data 的 append")
        if let had = made(name) { return preset(had) != nil ? "已经有「\(name)」了，直接用" + how : "已经有一个叫「\(name)」的，是对方自己的，不是现成的那个。要记就先 read_data 看它怎么存的，照着加" }
        let r = await install(p)
        return r + (r.hasPrefix("做好了") ? how : "")
    }

    /// 装一个现成的：跟 AI 做的一样走一遍试跑，装好就在作品页里
    func install(_ p: Preset) async -> String {
        guard let u = Bundle.main.url(forResource: p.name, withExtension: "html", subdirectory: "Presets"),
              let html = try? String(contentsOf: u, encoding: .utf8) else { return "找不到这个应用" }
        guard made(p.name) == nil, !things.contains(where: { $0.name == p.called }), draftFiles[p.called] == nil else { return "已有同名作品「\(p.name)」，请先在作品中重命名或删除" }      // 不覆盖她自己的
        return await make(["name": p.called, "kind": "page", "html": html])
    }
}

/// 作品页最上面那张：今天推荐的现成应用
struct FeaturedCard: View {
    @Environment(Home.self) private var home
    let preset: Preset
    @State private var busy = false
    @State private var said: String?

    private var tint: RGB { AppGlyph.color(abs(preset.name.unicodeScalars.reduce(0) { $0 &+ Int($1.value) })) }

    var body: some View {
        let c = tint
        let ink: Color = c.contrast(.white) >= c.contrast(.black) ? .white : .black
        let deep = c.clear(on: [.white]).color      // 白底上的图标和「获取」：够深才看得清
        VStack(alignment: .leading, spacing: 14) {
            Text("今日推荐").font(.ui(.footnote).weight(.semibold)).foregroundStyle(ink)
            HStack(spacing: 14) {
                Image(systemName: preset.icon).font(.system(size: 30, weight: .medium)).foregroundStyle(deep)
                    .frame(width: 64, height: 64).background(.white, in: .rect(cornerRadius: 15, style: .continuous))
                VStack(alignment: .leading, spacing: 4) {
                    Text(preset.title).font(.ui(.title2).weight(.bold)).foregroundStyle(ink)
                    Text(said ?? preset.about).font(.ui(.subheadline)).foregroundStyle(ink).lineLimit(2)
                }
                Spacer(minLength: 0)
            }
            Button {
                busy = true
                Task {
                    let r = await home.install(preset)
                    busy = false
                    said = r.hasPrefix("做好了") ? nil : (r.hasPrefix("已有同名") ? String(localized: "已有同名作品「\(preset.title)」，请先在作品中重命名或删除") : String(localized: "获取失败，请稍后重试"))
                }
            } label: {
                Group { if busy { ProgressView() } else { Text("获取") } }
                    .font(.ui(.body).weight(.semibold)).frame(maxWidth: .infinity).frame(height: 44)
                    .foregroundStyle(deep).background(.white, in: .capsule)
            }
            .buttonStyle(Press(depth: 0.97))
            .disabled(busy)
            .accessibilityLabel(busy ? "正在获取\(preset.title)" : "获取\(preset.title)")
        }
        .padding(20)
        .background(LinearGradient(colors: [c.mix(.white, 0.12).color, c.color], startPoint: .topLeading, endPoint: .bottomTrailing), in: .rect(cornerRadius: 24, style: .continuous))
    }
}

struct PresetRow: View {
    @Environment(Home.self) private var home
    let preset: Preset
    @State private var busy = false
    @State private var said: String?

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: preset.icon).font(.ui(.title3)).foregroundStyle(.tint).frame(width: 40, height: 40).background(.tint.opacity(0.12), in: .rect(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 2) {
                Text(preset.title)
                Text(said ?? preset.about).font(.ui(.caption)).foregroundStyle(said == nil ? Color.secondary : Color.red).lineLimit(2)
            }
            Spacer()
            if busy { ProgressView() } else {
                Button("获取") {
                    busy = true
                    Task {
                        let r = await home.install(preset)
                        busy = false
                        said = r.hasPrefix("做好了") ? nil : (r.hasPrefix("已有同名") ? String(localized: "已有同名作品「\(preset.title)」，请先在作品中重命名或删除") : String(localized: "获取失败，请稍后重试"))
                    }
                }
                .buttonStyle(.bordered).buttonBorderShape(.capsule)
            }
        }
        .accessibilityElement(children: .combine)
    }
}
