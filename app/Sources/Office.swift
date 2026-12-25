import Foundation

/// 一个标签一个标签地读 XML。名字去掉前缀（w:t 就是 t），属性名照原样
nonisolated final class Sax: NSObject, XMLParserDelegate {
    private let open: (String, [String: String]) -> Void
    private let close: (String) -> Void
    private let text: (String) -> Void

    private init(open: @escaping (String, [String: String]) -> Void, close: @escaping (String) -> Void, text: @escaping (String) -> Void) {
        (self.open, self.close, self.text) = (open, close, text)
    }

    static func read(_ d: Data, open: @escaping (String, [String: String]) -> Void, close: @escaping (String) -> Void = { _ in }, text: @escaping (String) -> Void = { _ in }) {
        let one = Sax(open: open, close: close, text: text)      // 解析器不替我们留着它
        let p = XMLParser(data: d)
        p.delegate = one
        p.parse()
        p.delegate = nil
    }

    private static func bare(_ n: String) -> String { n.lastIndex(of: ":").map { String(n[n.index(after: $0)...]) } ?? n }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        open(Sax.bare(elementName), attributeDict)
    }
    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) { close(Sax.bare(elementName)) }
    func parser(_ parser: XMLParser, foundCharacters string: String) { text(string) }
}

/// Word、PowerPoint、Excel、ePub：都是压缩包里装着 XML
nonisolated extension FileText {
    private static func part(_ d: Data, _ list: [String: Zip.Entry], _ name: String) -> Data? { list[name].flatMap { Zip.read(d, $0) } }

    // MARK: Word、PowerPoint

    static func docx(_ d: Data) -> String? { part(d, Zip.list(d), "word/document.xml").map(paragraphs) }

    static func pptx(_ d: Data) -> String? {
        let list = Zip.list(d)
        var slides = ordered(d, list, book: "ppt/presentation.xml", tag: "sldId").map(\.path)
        if slides.isEmpty { slides = list.keys.filter { $0.hasPrefix("ppt/slides/slide") && $0.hasSuffix(".xml") }.sorted { number($0) < number($1) } }
        var left = most      // 一共只取这么多：几十份解开都是几十 MB 的，全堆在内存里会把 App 挤掉
        let out = slides.enumerated().compactMap { i, n -> String? in
            guard left > 0, let t = part(d, list, n).map(paragraphs)?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { return nil }
            left -= t.utf8.count
            return "第 \(i + 1) 页\n" + t
        }
        return out.isEmpty ? nil : out.joined(separator: "\n\n")
    }

    /// 正文里的字：一段一行；表格一排一行，格子之间用制表符。
    /// 不要的：修订里删掉的、挪走的，目录和页码那种域的代码，文本框为老版本多存的那一份，段落格式里的制表位
    static func paragraphs(_ d: Data) -> String {
        let drop: Set<String> = ["del", "moveFrom", "delText", "instrText", "Fallback", "pPr", "rPr"]
        var out = "", skip = 0, taking = false, cells = 0
        Sax.read(d, open: { n, _ in
            if skip > 0 || drop.contains(n) { skip += 1; return }
            switch n {
            case "t": taking = true
            case "tab": out += "\t"
            case "br", "cr": out += cells > 0 ? " " : "\n"
            case "tc": cells += 1
            default: break
            }
        }, close: { n in
            if skip > 0 { skip -= 1; return }
            switch n {
            case "t": taking = false
            case "p": out += cells > 0 ? " " : "\n"
            case "tc":
                cells -= 1
                while out.last == " " { out.removeLast() }
                out += "\t"
            case "tr":
                while out.last == "\t" { out.removeLast() }
                out += cells > 0 ? " " : "\n"
            default: break
            }
        }, text: { if taking, skip == 0 { out += $0 } })
        return out
    }

    /// 幻灯片、工作表真正的先后和名字。文件名里的号是新建时的，挪过位置就对不上
    private static func ordered(_ d: Data, _ list: [String: Zip.Entry], book: String, tag: String) -> [(name: String, path: String)] {
        let dir = String(book.prefix { $0 != "/" }), file = String(book.dropFirst(dir.count + 1))
        guard let b = part(d, list, book), let r = part(d, list, "\(dir)/_rels/\(file).rels") else { return [] }
        var to: [String: String] = [:], out: [(name: String, path: String)] = []
        Sax.read(r, open: { n, a in
            if n == "Relationship", let id = a["Id"], let t = a["Target"] { to[id] = t.hasPrefix("/") ? String(t.dropFirst()) : dir + "/" + t }
        })
        Sax.read(b, open: { n, a in
            if n == tag, let id = a.first(where: { $0.key.hasSuffix(":id") })?.value, let p = to[id], list[p] != nil { out.append((a["name"] ?? "", p)) }
        })
        return out
    }

    /// 文件名里的数字（slide12.xml → 12），排顺序用
    private static func number(_ name: String) -> Int { Int(name.split(separator: "/").last?.filter(\.isNumber) ?? "") ?? 0 }

    // MARK: Excel

    static let rowsMost = 20_000      // 一张工作表最多取这么多行

    static func xlsx(_ d: Data) -> String? {
        let list = Zip.list(d)
        // 文字单元格存的是编号，真的字在共用的那张表里（日文注音那一份不要）
        var words: [String] = []
        if let x = part(d, list, "xl/sharedStrings.xml") {
            var now = "", taking = false, ruby = 0
            Sax.read(x, open: { n, _ in
                switch n { case "si": now = ""; case "t": taking = true; case "rPh": ruby += 1; default: break }
            }, close: { n in
                switch n { case "si": words.append(now); case "t": taking = false; case "rPh": ruby -= 1; default: break }
            }, text: { if taking, ruby == 0 { now += $0 } })
        }
        // 每种格子的写法：日期存的也是数，得看写法才知道是不是
        var codes: [Int: String] = [:], styles: [Int] = [], inside = false
        if let x = part(d, list, "xl/styles.xml") {
            Sax.read(x, open: { n, a in
                switch n {
                case "numFmt": if let id = a["numFmtId"].flatMap({ Int($0) }) { codes[id] = a["formatCode"] }
                case "cellXfs": inside = true
                case "xf": if inside { styles.append(a["numFmtId"].flatMap { Int($0) } ?? 0) }
                default: break
                }
            }, close: { if $0 == "cellXfs" { inside = false } })
        }
        let forms = styles.map { moment(id: $0, code: codes[$0]) }
        var late = false      // 老的苹果电脑版从 1904 年数起
        if let x = part(d, list, "xl/workbook.xml") {
            Sax.read(x, open: { n, a in if n == "workbookPr" { late = ["1", "true"].contains(a["date1904"] ?? "") } })
        }
        var sheets = ordered(d, list, book: "xl/workbook.xml", tag: "sheet")
        if sheets.isEmpty { sheets = list.keys.filter { $0.hasPrefix("xl/worksheets/sheet") && $0.hasSuffix(".xml") }.sorted { number($0) < number($1) }.map { ("", $0) } }
        let from1904 = late, all = words
        var left = most - 200      // 留一点写「后面还有几行」。同一段长字能被几万个格子引用：文件很小，摊开几个 G
        let out = sheets.enumerated().compactMap { i, s -> String? in
            guard left > 0, let x = part(d, list, s.path), let t = sheet(x, words: all, forms: forms, late: from1904, most: left) else { return nil }
            left -= t.utf8.count
            return (sheets.count > 1 ? "工作表 \(i + 1)\(s.name.isEmpty ? "" : "「\(s.name)」")\n" : "") + t
        }
        return out.isEmpty ? nil : out.joined(separator: "\n\n")
    }

    private static func sheet(_ d: Data, words: [String], forms: [Moment?], late: Bool, most: Int) -> String? {
        var rows: [String] = [], more = 0, cells: [String] = [], used = 0, here = 0, full = false, any = false      // here：这一行已经多少字节；any：这一行有没有字
        var at = 0, spot = "", kind = "", style = -1, raw = "", taking = false, ruby = 0
        Sax.read(d, open: { n, a in
            switch n {
            case "row": (cells, here, any) = ([], 0, false)
            case "c":
                // 空着的格子文件里不写：按每格的位置（A1、C1…）放回原来那一列
                let letters = a["r"].map { String($0.prefix { $0.isASCII && $0.isLetter }.prefix(3)).uppercased() } ?? ""
                (at, spot) = (letters.isEmpty ? cells.count : column(letters), letters)
                (kind, style, raw) = (a["t"] ?? "", a["s"].flatMap { Int($0) } ?? -1, "")
            case "v", "t": taking = true
            case "rPh": ruby += 1
            default: break
            }
        }, close: { n in
            switch n {
            case "v", "t": taking = false
            case "rPh": ruby -= 1
            case "c":
                var v = raw
                switch kind {
                case "s": v = Int(raw).flatMap { words.indices.contains($0) ? words[$0] : nil } ?? raw
                case "b": v = raw == "1" ? "TRUE" : raw == "0" ? "FALSE" : raw
                case "", "n":
                    let form: Moment? = forms.indices.contains(style) ? forms[style] : nil
                    if let form, let x = Double(raw), let t = when(x, form, late: late) { v = t }
                default: break
                }
                while cells.count < min(at, 200) { cells.append("") }
                let far = cells.count < at ? spot + "=" : ""      // 太宽、空格子补不过来了：写明是哪一列
                any = any || !v.isEmpty
                guard !full, used + here <= most else { return }      // 取够了：后面的只数有几行
                let one = far + v.split(whereSeparator: { $0.isNewline || $0 == "\t" }).joined(separator: " ")      // 格子里换的行，不能把这一排拆成两行
                here += one.utf8.count
                cells.append(one)
            case "row":
                while cells.last == "" { cells.removeLast() }
                guard any else { return }
                let line = cells.joined(separator: "\t")
                full = full || rows.count >= rowsMost || used + line.utf8.count > most
                if full { more += 1 } else { rows.append(line); used += line.utf8.count + 1 }
            default: break
            }
        }, text: { if taking, ruby == 0 { raw += $0 } })
        guard !rows.isEmpty || more > 0 else { return nil }
        return rows.joined(separator: "\n") + (more > 0 ? "\n（这张表太长，后面还有 \(more) 行没有取出来）" : "")
    }

    /// 列的字母换成第几列（A → 0，C → 2，AA → 26）
    static func column(_ letters: String) -> Int {
        letters.unicodeScalars.reduce(0) { $0 * 26 + Int($1.value) - 64 } - 1
    }

    nonisolated enum Moment: Equatable, Sendable { case day, time, long }      // 日期、钟点、累计的时长

    /// 这种写法是日期还是时间，都不是就是 nil。id 是系统自带的编号，自己定的写法在 code 里
    static func moment(id: Int, code: String?) -> Moment? {
        guard let code else {
            switch id {
            case 14...17, 22, 27...31, 36, 50...54, 57, 58: return .day
            case 46: return .long
            case 18...21, 32...35, 45, 47, 55, 56: return .time
            default: return nil
            }
        }
        // 引号里的字、转义的字不算；分号后面是负数的写法
        let bare = code.replacingOccurrences(of: "\"[^\"]*\"|\\\\.|_.|\\*.", with: "", options: .regularExpression).prefix { $0 != ";" }.lowercased()
        if bare.range(of: "\\[(h+|m+|s+)\\]", options: .regularExpression) != nil { return .long }
        let c = bare.replacingOccurrences(of: "\\[[^\\]]*\\]", with: "", options: .regularExpression)      // 方括号里的颜色、地区也不算
        if c.contains("general") { return nil }
        if c.contains("y") || c.contains("d") { return .day }
        if c.contains("h") || c.contains("s") { return .time }
        return c.contains("m") ? .day : nil
    }

    private static let utc: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = .gmt
        return c
    }()

    /// 表格里存的数（从 1900 年数起的天数，小数是一天里的几分之几）写成日期、时间
    static func when(_ v: Double, _ form: Moment, late: Bool = false) -> String? {
        guard v.isFinite, v >= 0, v < 2_900_000 else { return nil }
        let secs = Int((v * 86400).rounded())
        func clock(_ s: Int) -> String {
            let hm = "\(s / 3600):" + String(format: "%02d", s / 60 % 60)
            return s % 60 == 0 ? hm : hm + String(format: ":%02d", s % 60)
        }
        if form == .time { return clock(secs % 86400) }      // 只写钟点：前面的日子不算
        if form == .long || (v < 1 && !late) { return clock(secs) }
        var days = secs / 86400
        if late { days += 1462 } else if days < 60 { days += 1 }      // 它当 1900 年有 2 月 29 日，那之前差一天
        let c = utc.dateComponents([.year, .month, .day], from: Date(timeIntervalSince1970: Double(days - 25569) * 86400))
        let day = String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
        return secs % 86400 == 0 ? day : day + " " + clock(secs % 86400)
    }

    // MARK: ePub 电子书

    /// 照书里排的先后一章一章取。加了版权锁的章节解不开，读不了
    static func epub(_ d: Data) -> String? {
        let list = Zip.list(d)
        guard let box = part(d, list, "META-INF/container.xml") else { return nil }
        var opf = ""
        Sax.read(box, open: { n, a in if n == "rootfile", opf.isEmpty { opf = a["full-path"] ?? "" } })
        guard let o = part(d, list, opf) else { return nil }
        let dir = opf.split(separator: "/").dropLast().map(String.init)
        var files: [String: String] = [:], order: [String] = []
        Sax.read(o, open: { n, a in
            if n == "item", let id = a["id"] { files[id] = a["href"] }
            if n == "itemref", let id = a["idref"] { order.append(id) }
        })
        var left = most
        let out = order.compactMap { files[$0] }.compactMap { href -> String? in
            guard left > 0 else { return nil }
            var at = dir
            for p in (href.removingPercentEncoding ?? href).split(separator: "/") {
                if p == ".." { _ = at.popLast() } else if p != "." { at.append(String(p)) }
            }
            guard let s = part(d, list, at.joined(separator: "/")).flatMap({ String(data: $0, encoding: .utf8) ?? ($0.starts(with: [0xFF, 0xFE]) || $0.starts(with: [0xFE, 0xFF]) ? String(data: $0, encoding: .utf16) : nil) }) else { return nil }
            let t = web(s.replacingOccurrences(of: "<head\\b[\\s\\S]*?</head>", with: "", options: [.regularExpression, .caseInsensitive])).trimmingCharacters(in: .whitespacesAndNewlines)
            left -= t.utf8.count
            return t.isEmpty ? nil : t
        }
        return out.isEmpty ? nil : out.joined(separator: "\n\n")
    }
}
