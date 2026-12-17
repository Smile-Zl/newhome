// 手机自带的多语言模型（NLContextualEmbedding，中日韩那个）按意思找记忆准不准：swift tools/sense.swift app/Tests/MemoryEval.swift
// 在测试机的 Mac 上跑：跟 iOS 用的是同一批模型，模拟器里不一定下得到
import Foundation
import NaturalLanguage

struct M: Decodable { var id: Int; var text: String; var cues: String }
struct Q: Decodable { var q: String; var need: [Int]; var type: String }
struct P: Decodable { var memories: [M]; var questions: [Q] }
let src = try String(contentsOfFile: CommandLine.arguments[1], encoding: .utf8)
let body = src.components(separatedBy: "##\"\"\"\n")[1].components(separatedBy: "\n\"\"\"##")[0]
let p = try JSONDecoder().decode(P.self, from: Data(body.utf8))

guard let e = NLContextualEmbedding(language: .simplifiedChinese) else { print("没有中文的"); exit(0) }
print("模型 \(e.modelIdentifier) 版本 \(e.revision) 维数 \(e.dimension) 最长 \(e.maximumSequenceLength) 现成的 \(e.hasAvailableAssets)")
if !e.hasAvailableAssets {
    let t = Date()
    do { let r = try await e.requestAssets(); print("要来了 \(r == .available) 花了 \(Int(Date().timeIntervalSince(t))) 秒") } catch { print("没要到 \(error)"); exit(0) }
}
do { try e.load() } catch { print("装不起来 \(error)"); exit(0) }

func vec(_ s: String) -> [Double] {
    guard let r = try? e.embeddingResult(for: s, language: .simplifiedChinese) else { return [] }
    var sum = [Double](repeating: 0, count: e.dimension), n = 0.0
    r.enumerateTokenVectors(in: s.startIndex..<s.endIndex) { v, _ in for i in v.indices { sum[i] += v[i] }; n += 1; return true }
    return n > 0 ? sum.map { $0 / n } : []
}
func unit(_ v: [Double]) -> [Double] { let n = v.reduce(0) { $0 + $1 * $1 }.squareRoot(); return n > 0 ? v.map { $0 / n } : v }
func dot(_ a: [Double], _ b: [Double]) -> Double { zip(a, b).reduce(0) { $0 + $1.0 * $1.1 } }

let began = Date()
let mv = p.memories.map { vec($0.text) }, mc = p.memories.map { vec($0.text + "（" + $0.cues + "）") }, qv = p.questions.map { vec($0.q) }
print("算一句 \(Int(Date().timeIntervalSince(began) * 1000 / Double(mv.count + mc.count + qv.count))) 毫秒")
func mean(_ a: [[Double]]) -> [Double] { var s = [Double](repeating: 0, count: e.dimension); for v in a { for i in v.indices { s[i] += v[i] / Double(a.count) } }; return s }
func less(_ a: [[Double]], _ m: [Double]) -> [[Double]] { a.map { v in unit(zip(v, m).map { $0 - $1 }) } }

// 按字找的大概样子：两字一组、单字，常见的不值钱
let thin = Set("的了是我你他她它在不有和就都也要会能好很这那个们吗呢吧啊呀哦嗯么什怎哪谁几多少没还再又把被给跟对从到去来上下里外前后中大小一二三四五六七八九十百千万两天日月年时分点次件条块回得着过地而但或与及之为以于所如此其可想说看听做用让叫请帮先才只更最太真挺算像样家人事话东西行完起出进开关因果每半")
func terms(_ s: String) -> [String] {
    let c = Array(s.lowercased()); var out: [String] = []
    for i in c.indices where c[i].isLetter { if !thin.contains(c[i]) { out.append(String(c[i])) }; if i + 1 < c.count, c[i + 1].isLetter { out.append(String(c[i...(i + 1)])) } }
    return out
}
func lexical(_ docs: [String]) -> (String) -> [Double] {
    let sets = docs.map { Set(terms($0)) }; var df: [String: Int] = [:]
    for s in sets { for t in s { df[t, default: 0] += 1 } }
    return { q in let w = Set(terms(q)); return sets.map { s in w.intersection(s).reduce(0) { $0 + log(1 + Double(docs.count) / Double(df[$1]!)) * ($1.count == 1 ? 0.6 : 1) } } }
}
func show(_ name: String, _ rank: (Int) -> [Double]) {
    var hit: [String: (Int, Int, Int)] = [:]
    for (i, q) in p.questions.enumerated() where !q.need.isEmpty {
        let s = rank(i), order = s.indices.sorted { s[$0] > s[$1] }.map { p.memories[$0].id }
        for k in [q.type, "all"] { var h = hit[k] ?? (0, 0, 0); h.0 += q.need.filter(order.prefix(5).contains).count; h.1 += q.need.filter(order.prefix(10).contains).count; h.2 += q.need.count; hit[k] = h }
    }
    print(name + "：" + hit.keys.sorted().map { "\($0) 前五 \(hit[$0]!.0) 前十 \(hit[$0]!.1) / \(hit[$0]!.2)" }.joined(separator: "，"))
}
func fuse(_ a: [Double], _ b: [Double]) -> [Double] {      // 两边的名次合起来
    func place(_ s: [Double]) -> [Int] { var r = [Int](repeating: 0, count: s.count); for (k, i) in s.indices.sorted(by: { s[$0] > s[$1] }).enumerated() { r[i] = k }; return r }
    let x = place(a), y = place(b); return a.indices.map { 1 / Double(20 + x[$0]) + 1 / Double(20 + y[$0]) }
}
let m0 = mean(mv), c0 = mean(mc), q0 = mean(qv)
let raw = mv.map(unit), rq = qv.map(unit), cm = less(mv, m0), cq = less(qv, q0), cc = less(mc, c0), cqm = less(qv, m0)
// App 里真用的那套：问的减平常问话的平均，记忆减记忆自己的平均；门槛多高、带几条
let asks = ["今天晚上吃什么好", "帮我看看这个怎么弄", "明天要带什么东西", "我有点累了", "你还记得我说过的那件事吗", "周末想出去走走", "这个多少钱合适", "帮我写一段话发给同事", "最近总是睡不好", "孩子明天上学要准备什么", "我妈刚打电话来", "这件衣服好看吗", "下班路上堵车了", "要不要买这个", "你觉得呢", "帮我想个办法", "他怎么还不回消息", "今天天气不错", "我想换个工作", "身体有点不舒服", "刚看完一部电影", "家里东西坏了找谁修", "下个月有什么安排", "给朋友挑个礼物"]
let a0 = mean(asks.map(vec)), qa = less(qv, a0)
show("App 里那套") { i in cc.map { dot($0, qa[i]) } }
let richer = lexical(p.memories.map { $0.text + " " + $0.cues })
for floor in [0.0, 0.1, 0.15, 0.2, 0.25, 0.3, 0.35] {
    var hit = 0, all = 0, brought = 0, idle = 0, alone = 0
    for (i, q) in p.questions.enumerated() {
        let s = cc.map { dot($0, qa[i]) }, near = s.indices.filter { s[$0] >= floor }.sorted { s[$0] > s[$1] }.prefix(12)
        let w = richer(q.q), top = w.max() ?? 0, words = w.indices.filter { w[$0] > 0 && w[$0] >= top * 0.3 }.sorted { w[$0] > w[$1] }.prefix(40)
        var score: [Int: Double] = [:]
        for (k, j) in near.enumerated() { score[j, default: 0] += 1 / Double(20 + k) }
        for (k, j) in words.enumerated() { score[j, default: 0] += 1 / Double(20 + k) }
        let ids = Set(score.sorted { $0.value > $1.value }.prefix(10).map { p.memories[$0.key].id })
        if q.need.isEmpty { idle += ids.count; continue }
        brought += ids.count; all += q.need.count; hit += q.need.filter(ids.contains).count; alone += q.need.filter { n in near.contains { p.memories[$0].id == n } }.count
    }
    print("门槛 \(floor)：合起来 \(hit)/\(all)，每句带 \(brought / 60) 条，没答案的带 \(idle / 10) 条；光按意思 \(alone)/\(all)")
}
show("只按意思（原样）") { i in raw.map { dot($0, rq[i]) } }
show("只按意思（减掉共同的部分）") { i in cm.map { dot($0, cqm[i]) } }
show("只按意思（两边各减各的）") { i in cm.map { dot($0, cq[i]) } }
show("只按意思（记忆带联想词）") { i in cc.map { dot($0, cq[i]) } }
let plain = lexical(p.memories.map(\.text)), rich = lexical(p.memories.map { $0.text + " " + $0.cues })
show("按字") { i in plain(p.questions[i].q) }
show("按字和联想词") { i in rich(p.questions[i].q) }
show("按字 + 按意思") { i in fuse(plain(p.questions[i].q), cm.map { dot($0, cq[i]) }) }
show("按字和联想词 + 按意思") { i in fuse(rich(p.questions[i].q), cc.map { dot($0, cq[i]) }) }

// 以前的原话：60 句平常聊天，20 个「上次那个……」的问法，要的那句排进前四就算
if CommandLine.arguments.count > 2, let t = try? String(contentsOfFile: CommandLine.arguments[2], encoding: .utf8) {
    let talk = t.components(separatedBy: "static let talk = \"\"\"\n")[1].components(separatedBy: "\"\"\"")[0].split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    let part = t.components(separatedBy: "static let asks")[1].components(separatedBy: "static let talk")[0]
    let asks = part.matches(of: #/\("([^"]+)", "([^"]+)"\)/#).map { (String($0.output.1), String($0.output.2)) }
    let filler = ["还记得吗", "来着", "上次", "上回", "之前", "以前", "我说过", "我跟你说过", "记得我", "那次", "叫什么", "是什么", "什么时候", "在哪", "多少", "几号", "哪个", "哪项", "？"]
    let docs = talk.map(vec), lex = lexical(talk), dm = mean(docs), flat = less(docs, dm)
    let short = asks.map { a in filler.reduce(a.0) { $0.replacingOccurrences(of: $1, with: "") } }, whole = less(asks.map { vec($0.0) }, q0)
    for keep in [false, true] {      // App 里的做法：按字用去掉虚词的，按意思用整句；keep：两边的头一名都留着
        var hit = 0, lost: [String] = []
        for (i, a) in asks.enumerated() {
            let x = lex(short[i]), y = flat.map { dot($0, whole[i]) }, s = fuse(x, y)
            var top = Array(s.indices.sorted { s[$0] > s[$1] }.prefix(4))
            if keep { for b in [x.indices.max { x[$0] < x[$1] }!, y.indices.max { y[$0] < y[$1] }!] where !top.contains(b) { top.insert(b, at: 3); top.removeLast() } }
            if top.contains(where: { talk[$0].contains(a.1) }) { hit += 1 } else { lost.append(a.0) }
        }
        print("原话 App 的做法\(keep ? "，各留头一名" : "")：\(hit)/\(asks.count) 没想起来：\(lost.joined(separator: "、"))")
    }
    for trim in [false, true] {
        let qs = asks.map { a in trim ? filler.reduce(a.0) { $0.replacingOccurrences(of: $1, with: "") } : a.0 }
        let qe = qs.map(vec), qq = less(qe, q0)
        func line(_ name: String, _ rank: (Int) -> [Double]) {
            var hit = 0, lost: [String] = []
            for (i, a) in asks.enumerated() { let s = rank(i); if s.indices.sorted(by: { s[$0] > s[$1] }).prefix(4).contains(where: { talk[$0].contains(a.1) }) { hit += 1 } else { lost.append(a.0) } }
            print("原话\(trim ? "（去掉虚词）" : "") \(name)：\(hit)/\(asks.count) 没想起来：\(lost.joined(separator: "、"))")
        }
        line("按字") { i in lex(qs[i]) }
        line("按意思") { i in flat.map { dot($0, qq[i]) } }
        line("合起来") { i in fuse(lex(qs[i]), flat.map { dot($0, qq[i]) }) }
    }
}
