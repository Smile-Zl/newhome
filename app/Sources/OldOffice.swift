import Foundation

/// 一串字节，按位置取数（小端）。越界的当 0：坏文件不至于闪退
nonisolated struct Bytes: Sendable {
    let b: [UInt8]
    init(_ b: some Sequence<UInt8>) { self.b = Array(b) }
    var count: Int { b.count }
    func u8(_ i: Int) -> Int { i >= 0 && i < b.count ? Int(b[i]) : 0 }
    func u16(_ i: Int) -> Int { u8(i) | u8(i + 1) << 8 }
    func u32(_ i: Int) -> Int { u16(i) | u16(i + 2) << 16 }
    func real(_ i: Int) -> Double { Double(bitPattern: UInt64(u32(i)) | UInt64(u32(i + 4)) << 32) }
    func part(_ from: Int, _ n: Int) -> ArraySlice<UInt8> {
        let a = min(max(from, 0), b.count)
        return b[a..<min(a + max(n, 0), b.count)]
    }
}

/// 2007 年以前的 Word、Excel、PowerPoint（.doc .xls .ppt），WPS 自己的 .wps .et .dps 也是：一个文件里分着几份东西，像个小硬盘。
/// 只要最外面那层的，里面嵌着的别的文档不看
nonisolated struct Ole {
    private(set) var files: [String: Bytes] = [:]

    init?(_ data: Data) {
        guard data.count > 512, data.starts(with: [0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1]) else { return nil }
        let d = Bytes(data)
        guard [9, 12].contains(d.u16(30)), d.u16(32) == 6, d.u32(56) == 4096 else { return nil }
        let size = 1 << d.u16(30), stop = 0xFFFF_FFFA      // 比这大的编号都是「没有了」
        // 每一格后面接着哪一格
        var tables = (0..<109).map { d.u32(76 + 4 * $0) }.filter { $0 < stop }, more = d.u32(68), n = 0
        while more < stop, n <= d.count / size {
            let at = (more + 1) * size
            tables += (0..<size / 4 - 1).map { d.u32(at + 4 * $0) }.filter { $0 < stop }
            more = d.u32(at + size - 4)
            n += 1
        }
        guard tables.count <= d.count / size + 1 else { return nil }
        let next = tables.flatMap { t in (0..<size / 4).map { d.u32((t + 1) * size + 4 * $0) } }
        func chain(_ first: Int, _ most: Int = .max) -> Bytes {
            var out: [UInt8] = [], s = first, k = 0
            while s < stop, k <= data.count / size, out.count < most {      // 一份东西不会比整个文件还长：接成圈的坏文件到这儿为止
                out += d.part((s + 1) * size, size)
                s = s < next.count ? next[s] : stop
                k += 1
            }
            return Bytes(out)
        }
        // 目录：一条 128 字节，左右兄弟、孩子记的是第几条
        let list = chain(d.u32(48)), small = chain(d.u32(60))
        guard list.u8(66) == 5 else { return nil }
        let pool = chain(list.u32(116), list.u32(120))      // 小东西都挤在这里，64 字节一格
        var todo = [list.u32(76)], seen = Set<Int>()
        while let i = todo.popLast() {
            let at = i * 128
            guard i < stop, at + 128 <= list.count, seen.insert(i).inserted else { continue }
            todo += [list.u32(at + 68), list.u32(at + 72)]
            guard list.u8(at + 66) == 2 else { continue }
            let name = String(decoding: stride(from: 0, to: min(max(list.u16(at + 64) - 2, 0), 62), by: 2).map { UInt16(list.u16(at + $0)) }, as: UTF16.self)
            let long = list.u32(at + 120)
            if long >= 4096 { files[name] = Bytes(chain(list.u32(at + 116), long).part(0, long)); continue }
            var out: [UInt8] = [], s = list.u32(at + 116), k = 0
            while s < stop, out.count < long, k <= small.count / 4 {
                out += pool.part(s * 64, 64)
                s = s * 4 + 4 <= small.count ? small.u32(s * 4) : stop
                k += 1
            }
            files[name] = Bytes(out.prefix(long))
        }
    }
}

nonisolated extension FileText {
    /// 老格式的后缀
    static let aged: Set<String> = ["doc", "dot", "wps", "xls", "xlt", "et", "ppt", "pps", "pot", "dps"]

    /// 看里面到底是什么，不看后缀：网站、单位的系统导出来的「.xls」「.doc」，常常其实是网页、RTF，或者新格式改了个名
    static func old(_ d: Data) -> String? {
        if let o = Ole(d) {
            if let w = o.files["WordDocument"] { return word(w, o.files) }
            if let w = o.files["Workbook"] { return excel(w) }
            if let w = o.files["PowerPoint Document"], let now = o.files["Current User"] { return slides(w, now) }
            return nil
        }
        if d.starts(with: [0x50, 0x4B]) { return docx(d) ?? xlsx(d) ?? pptx(d) }
        if d.starts(with: Data("{\\rtf".utf8)) { return text(d, name: "a.rtf") }
        return plain(d).map { s in s.range(of: "<(table|html|workbook)\\b", options: [.regularExpression, .caseInsensitive]) == nil ? s : web(s) }
    }

    // MARK: Word

    /// 老编码里 0x80 到 0x9F 那几个：引号、破折号、欧元
    private static let western: [UInt16] = [0x20AC, 0x81, 0x201A, 0x0192, 0x201E, 0x2026, 0x2020, 0x2021, 0x02C6, 0x2030, 0x0160, 0x2039, 0x0152, 0x8D, 0x017D, 0x8F,
                                            0x90, 0x2018, 0x2019, 0x201C, 0x201D, 0x2022, 0x2013, 0x2014, 0x02DC, 0x2122, 0x0161, 0x203A, 0x0153, 0x9D, 0x017E, 0x0178]

    /// 正文和文本框里的字：一段一行，表格一排一行。修订里删掉的、目录和链接的代码不要。加了密的读不了
    private static func word(_ w: Bytes, _ files: [String: Bytes]) -> String? {
        let flags = w.u16(10)
        guard w.u16(0) == 0xA5EC, w.u16(2) >= 0xC1, flags & 0x100 == 0, let t = files[flags & 0x200 != 0 ? "1Table" : "0Table"] else { return nil }
        // 正文切成好几块存着：每块从第几个字起、在哪儿、一个字占一个还是两个字节
        var at = w.u32(0x1A2)
        let end = min(at + w.u32(0x1A6), t.count)
        while at < end, t.u8(at) == 1 { at += 3 + t.u16(at + 1) }
        guard at < end, t.u8(at) == 2 else { return nil }
        let n = (min(t.u32(at + 1), end - at - 5) - 4) / 12, p = at + 5
        guard n > 0 else { return nil }
        // 每个位置上的记号：1 删掉的，2 一排到头，4 表格里的一段到头
        var marks = [UInt8](repeating: 0, count: w.count + 2)
        properties(w, t, at: 0x102, paragraphs: true) { _, z, s in marks[z] |= (s[0x2417] == 1 ? 2 : 0) | (s[0x2416] == 1 ? 4 : 0) }
        properties(w, t, at: 0xFA, paragraphs: false) { a, z, s in if s[0x0800] == 1 || s[0x0800] == 0x81 { for i in a..<z { marks[i] |= 1 } } }

        func say(_ from: Int, _ to: Int) -> String {
            var out: [UInt16] = [], fields: [Bool] = []      // fields：一层层的域，过了分界的才是显示出来的字
            for i in 0..<n {
                let first = t.u32(p + 4 * i), after = t.u32(p + 4 * i + 4), fc = t.u32(p + 4 * (n + 1) + 8 * i + 2)
                let thin = fc & 0x4000_0000 != 0, base = thin ? (fc & 0x3FFF_FFFF) / 2 : fc, wide = thin ? 1 : 2
                let lo = max(first, from), hi = min(after, to)
                guard lo < hi else { continue }
                for k in lo..<hi {
                    let x = base + (k - first) * wide
                    guard x + wide <= w.count else { break }
                    if marks[x] & 1 != 0 { continue }
                    let c = thin ? w.u8(x) : w.u16(x)
                    switch c {
                    case 0x13: fields.append(false)
                    case 0x14: if !fields.isEmpty { fields[fields.count - 1] = true }
                    case 0x15: _ = fields.popLast()
                    case _ where fields.contains(false): break
                    case 7:      // 一格到头；一排到头的那个另有记号
                        if marks[x + wide] & 2 != 0 { while out.last == 9 { out.removeLast() }; out.append(10) } else { out.append(9) }
                    case 0x0B, 0x0C, 0x0D: out.append(marks[x + wide] & 4 != 0 ? 32 : 10)      // 格子里换的行，不能把这一排拆成两行
                    case 0x1E: out.append(45)
                    case 9, 10: out.append(UInt16(c))
                    case 0..<32: break      // 图、脚注、批注占的位置
                    case 0x80...0x9F where thin: out.append(western[c - 0x80])
                    default: out.append(UInt16(c))
                    }
                }
            }
            return String(decoding: out, as: UTF16.self)
        }
        let body = w.u32(0x4C), box = w.u32(0x64), skip = [0x50, 0x54, 0x58, 0x5C, 0x60].reduce(0) { $0 + w.u32($1) }      // 中间隔着脚注、页眉、批注
        return say(0, body) + (box > 0 ? say(body + skip, body + skip + box) : "")
    }

    /// 一段段、一截截字的格式指令：从哪到哪、写了哪几条（只留第一个字节，够看开没开）
    private static func properties(_ w: Bytes, _ t: Bytes, at spot: Int, paragraphs: Bool, _ got: (Int, Int, [Int: Int]) -> Void) {
        let from = w.u32(spot), size = w.u32(spot + 4)
        guard size >= 12, from + size <= t.count else { return }
        let n = (size - 4) / 8
        for i in 0..<n {
            let page = (t.u32(from + 4 * (n + 1) + 4 * i) & 0x3F_FFFF) * 512, k = w.u8(page + 511)
            guard page + 512 <= w.count else { continue }
            for j in 0..<k {
                let a = w.u32(page + 4 * j), z = w.u32(page + 4 * j + 4), o = w.u8(page + 4 * (k + 1) + (paragraphs ? 13 * j : j)) * 2
                guard o > 0, a < z, z <= w.count else { continue }
                var at = page + o, long = w.u8(at)
                if paragraphs {
                    if long > 0 { long = long * 2 - 1; at += 1 } else { long = w.u8(at + 1) * 2; at += 2 }
                    at += 2      // 前两个字节是用的哪种样式
                    long -= 2
                } else { at += 1 }
                let end = at + long
                var s: [Int: Int] = [:]
                while at + 2 < end {
                    let op = w.u16(at)
                    at += 2
                    s[op] = w.u8(at)
                    if op == 0xD608 { at += w.u16(at) + 1; continue }
                    if op == 0xC615, w.u8(at) == 255 { break }      // 特别长的一串制表位：后面的不看了
                    at += [1, 1, 2, 4, 2, 2, w.u8(at) + 1, 3][op >> 13]
                }
                got(a, z, s)
            }
        }
    }

    // MARK: Excel

    private static func excel(_ d: Bytes) -> String? {
        var all: [(kind: Int, at: Int, size: Int)] = [], p = 0
        while p + 4 <= d.count {
            let kind = d.u16(p), size = d.u16(p + 2)
            if kind == 0, size == 0 { break }
            all.append((kind, p + 4, size))
            p += 4 + size
        }
        guard let first = all.first, first.kind == 0x809, d.u16(first.at) == 0x600, !all.contains(where: { $0.kind == 0x2F }) else { return nil }      // 95 年以前的、加了密的读不了

        /// 从第 i 条的 at 处读一段字。一条装不下的接在下一条，接着的那条开头又写一遍一个字占几个字节。读完停在哪也说
        func words(_ i: inout Int, _ at: inout Int, head: Int) -> String {
            let n = head == 2 ? d.u16(at) : d.u8(at)
            at += head
            let flags = d.u8(at)
            at += 1
            var extra = 0
            if flags & 8 != 0 { extra += d.u16(at) * 4; at += 2 }
            if flags & 4 != 0 { extra += d.u32(at); at += 4 }
            func turn() -> Bool {
                guard i + 1 < all.count, all[i + 1].kind == 0x3C else { return false }
                i += 1
                at = all[i].at
                return true
            }
            var out: [UInt16] = [], wide = flags & 1 != 0
            while out.count < n {
                if at >= all[i].at + all[i].size {
                    guard turn() else { break }
                    wide = d.u8(at) & 1 != 0
                    at += 1
                    continue
                }
                out.append(UInt16(wide ? d.u16(at) : d.u8(at)))
                at += wide ? 2 : 1
            }
            while extra > 0 {      // 粗体、拼音那些记号：跳过去
                let step = min(extra, max(all[i].at + all[i].size - at, 0))
                at += step
                extra -= step
                if extra > 0, !turn() { break }
            }
            return String(decoding: out, as: UTF16.self)
        }
        func one(_ i: Int, _ at: Int, head: Int) -> String {
            var i = i, at = at
            return words(&i, &at, head: head)
        }

        var shared: [String] = [], sheets: [(name: String, at: Int)] = [], codes: [Int: String] = [:], styles: [Int] = [], late = false
        for (i, r) in all.enumerated() {
            switch r.kind {
            case 0xFC:
                var j = i, at = r.at + 8
                for _ in 0..<d.u32(r.at + 4) {
                    if at >= all[j].at + all[j].size {
                        guard j + 1 < all.count, all[j + 1].kind == 0x3C else { break }
                        j += 1
                        at = all[j].at
                    }
                    shared.append(words(&j, &at, head: 2))
                }
            case 0x85: if d.u8(r.at + 5) == 0 { sheets.append((one(i, r.at + 6, head: 1), d.u32(r.at))) }      // 图表页没有格子，不算
            case 0x41E: codes[d.u16(r.at)] = one(i, r.at + 2, head: 2)
            case 0xE0: styles.append(d.u16(r.at + 2))
            case 0x22: late = d.u16(r.at) == 1
            default: break
            }
        }
        let forms = styles.map { moment(id: $0, code: codes[$0]) }, wrong = [0: "#NULL!", 7: "#DIV/0!", 15: "#VALUE!", 23: "#REF!", 29: "#NAME?", 36: "#NUM!", 42: "#N/A"]
        func number(_ x: Double, _ style: Int) -> String {
            if forms.indices.contains(style), let f = forms[style], let t = when(x, f, late: late) { return t }
            return String(format: "%.15g", x)
        }
        func packed(_ v: Int) -> Double {      // 省地方的写法：30 位整数，或者小数的前一半；末位说要不要除以一百
            let x = v & 2 != 0 ? Double(Int32(truncatingIfNeeded: v) >> 2) : Double(bitPattern: UInt64(v & 0xFFFF_FFFC) << 32)
            return v & 1 != 0 ? x / 100 : x
        }
        let starts = Dictionary(all.enumerated().map { ($0.element.at - 4, $0.offset) }, uniquingKeysWith: { a, _ in a })
        let out = sheets.enumerated().compactMap { k, s -> String? in
            guard var i = starts[s.at] else { return nil }
            var rows: [Int: [Int: String]] = [:], more = Set<Int>(), waiting: (Int, Int)?, depth = 0
            func put(_ r: Int, _ c: Int, _ v: @autoclosure () -> String) {
                if rows[r] == nil, rows.count >= rowsMost { more.insert(r); return }      // 太长的表：后面的只数有几行
                let t = v()
                if !t.isEmpty, c < 256 { rows[r, default: [:]][c] = t.split(whereSeparator: { $0.isNewline || $0 == "\t" }).joined(separator: " ") }
            }
            while i < all.count {
                let (kind, at, size) = all[i]
                let r = d.u16(at), c = d.u16(at + 2), style = d.u16(at + 4)
                if kind == 0x809 { depth += 1 } else if kind == 0x0A { depth -= 1; if depth <= 0 { break } } else if depth == 1 {      // 里面嵌着的图表另有开头结尾，不看
                    switch kind {
                    case 0xFD: let n = d.u32(at + 6); if shared.indices.contains(n) { put(r, c, shared[n]) }
                    case 0x204: put(r, c, one(i, at + 6, head: 2))
                    case 0x203: put(r, c, number(d.real(at + 6), style))
                    case 0x27E: put(r, c, number(packed(d.u32(at + 6)), style))
                    case 0xBD: for m in 0..<max((size - 6) / 6, 0) { put(r, c + m, number(packed(d.u32(at + 6 + 6 * m)), d.u16(at + 4 + 6 * m))) }
                    case 0x205: put(r, c, d.u8(at + 7) == 0 ? (d.u8(at + 6) == 1 ? "TRUE" : "FALSE") : wrong[d.u8(at + 6)] ?? "")
                    case 0x06:      // 算式：要的是算好的结果
                        if d.u16(at + 12) != 0xFFFF { put(r, c, number(d.real(at + 6), style)); break }
                        switch d.u8(at + 6) {
                        case 0: waiting = (r, c)      // 结果是字，写在后面那条里
                        case 1: put(r, c, d.u8(at + 8) == 1 ? "TRUE" : "FALSE")
                        case 2: put(r, c, wrong[d.u8(at + 8)] ?? "")
                        default: break
                        }
                    case 0x207: if let w = waiting { put(w.0, w.1, one(i, at, head: 2)); waiting = nil }
                    default: break
                    }
                }
                i += 1
            }
            guard !rows.isEmpty else { return nil }
            let lines = rows.keys.sorted().map { r -> String in
                let row = rows[r] ?? [:]
                return (0...(row.keys.max() ?? 0)).map { row[$0] ?? "" }.joined(separator: "\t")
            }
            return (sheets.count > 1 ? "工作表 \(k + 1)\(s.name.isEmpty ? "" : "「\(s.name)」")\n" : "") + lines.joined(separator: "\n")
                + (more.isEmpty ? "" : "\n（这张表太长，后面还有 \(more.count) 行没有取出来）")
        }
        return out.isEmpty ? nil : out.joined(separator: "\n\n")
    }

    // MARK: PowerPoint

    /// 每存一次都往后接一份改动，旧的还留在前面：从最后一次往回找，每一页只认最新的
    private static func slides(_ d: Bytes, _ now: Bytes) -> String? {
        guard now.u32(12) != 0xF3D1_C4DF else { return nil }      // 加了密
        var at = now.u32(16), live: [Int: Int] = [:], book: Int?, seen = Set<Int>()
        while at > 0, at + 36 <= d.count, d.u16(at + 2) == 0x0FF5, seen.insert(at).inserted {
            if book == nil { book = d.u32(at + 24) }
            let p = d.u32(at + 20)
            if d.u16(p + 2) == 0x1772 {
                var x = p + 8
                let end = min(x + d.u32(p + 4), d.count)
                while x + 4 <= end {
                    let v = d.u32(x)
                    x += 4
                    for k in 0..<(v >> 20) where x + 4 <= end {
                        if live[v & 0xF_FFFF + k] == nil { live[v & 0xF_FFFF + k] = d.u32(x) }
                        x += 4
                    }
                }
            }
            at = d.u32(at + 16)
        }
        /// 里面一条条的：哪种、第几号、内容从哪到哪
        func inside(_ from: Int, _ to: Int) -> [(kind: Int, note: Int, from: Int, to: Int)] {
            var a = from, out: [(kind: Int, note: Int, from: Int, to: Int)] = []
            while a + 8 <= to {
                let end = a + 8 + d.u32(a + 4)
                out.append((d.u16(a + 2), d.u16(a), a + 8, min(end, to)))
                a = end
            }
            return out
        }
        func said(_ kind: Int, _ a: Int, _ z: Int) -> String? {
            switch kind {
            case 0x0FA0: String(decoding: stride(from: a, to: z - 1, by: 2).map { UInt16(d.u16($0)) }, as: UTF16.self)
            case 0x0FA8: String(decoding: d.part(a, z - a).map { UInt16($0) }, as: UTF16.self)
            default: nil
            }
        }
        func dig(_ a: Int, _ z: Int, _ deep: Int = 0) -> [String] {
            inside(a, z).flatMap { r -> [String] in
                if let t = said(r.kind, r.from, r.to) { return [t] }
                return r.note & 15 == 15 && deep < 30 ? dig(r.from, r.to, deep + 1) : []
            }
        }
        guard let book, let top = live[book] else { return nil }
        var pages: [(id: Int, words: [String])] = []
        for r in inside(top + 8, min(top + 8 + d.u32(top + 4), d.count)) where r.kind == 0x0FF0 && r.note >> 4 == 0 {      // 这一份是幻灯片的先后；母版、备注另有
            for x in inside(r.from, r.to) {
                if x.kind == 0x03F3 { pages.append((d.u32(x.from), [])) } else if !pages.isEmpty, let t = said(x.kind, x.from, x.to) { pages[pages.count - 1].words.append(t) }
            }
        }
        let out = pages.enumerated().compactMap { i, p -> String? in
            let own = live[p.id].map { dig($0 + 8, min($0 + 8 + d.u32($0 + 4), d.count)) } ?? []
            let t = (p.words + own).map { $0.replacingOccurrences(of: "\r", with: "\n").replacingOccurrences(of: "\u{0B}", with: "\n").trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
            return t.isEmpty ? nil : "第 \(i + 1) 页\n" + t.joined(separator: "\n")
        }
        return out.isEmpty ? nil : out.joined(separator: "\n\n")
    }
}
