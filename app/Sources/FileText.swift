import AVFoundation
import Compression
import Foundation
import PDFKit
import UIKit
import Vision

/// 把一份文件变成 AI 读得了的字，都在手机上做，不管接的是哪一家都能读：
/// 文字文件原样（UTF-8 以外的编码也认）；PDF 取文字层，扫描件一页页认字；Word、Excel、PowerPoint 拆开取里面的字；
/// RTF、网页去掉格式；图片认字。实在读不出来是 nil
nonisolated enum FileText {
    static let most = 2_000_000      // 取出来的字最多留这么多字节
    static let wordy: Set<String> = ["txt", "text", "csv", "tsv", "md", "log", "json", "xml", "yaml", "yml", "ini", "srt", "lrc", "tex"]

    static func text(_ data: Data, name: String) -> String? {
        let ext = name.split(separator: ".").last.map { $0.lowercased() } ?? ""
        let got: String? = switch ext {
        case "pdf": pdf(data)
        case "docx": docx(data)
        case "pptx": pptx(data)
        case "xlsx": xlsx(data)
        case "rtf": (try? NSAttributedString(data: data, options: [.documentType: NSAttributedString.DocumentType.rtf], documentAttributes: nil))?.string
        case "html", "htm": plain(data).map(web)
        case "png", "jpg", "jpeg", "heic", "heif", "gif", "webp", "bmp", "tiff": Home.letters(data)
        // 后缀看着是文字的才去猜别的编码；不认识的后缀只认 UTF-8（不然几个字节的二进制也会被猜成字）
        default: String(data: data, encoding: .utf8) ?? (wordy.contains(ext) ? plain(data) : nil)
        }
        guard let t = got?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { return nil }
        return Hold.cut(t, most)
    }

    /// 文字文件：UTF-8、带标记的 UTF-16、国标码都认。里面有一堆怪字符的不算文字
    static func plain(_ d: Data) -> String? {
        if let s = String(data: d, encoding: .utf8) { return s }
        if d.starts(with: [0xFF, 0xFE]) || d.starts(with: [0xFE, 0xFF]), let s = String(data: d, encoding: .utf16) { return s }
        let gb = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)))
        guard !d.prefix(4096).contains(0), let s = String(data: d, encoding: gb) else { return nil }
        return s
    }

    // MARK: PDF

    /// 一页一页看：这一页有文字层就取文字，没有（扫描的、拍照存的、整页是图）就画出来认字。
    /// 一份里有的页是字、有的页是图也都读得到；多少页都读完。加了密的要给密码，不给读不了
    static func pdf(_ d: Data, password: String? = nil) -> String? {
        guard let doc = PDFDocument(data: d), doc.pageCount > 0 || doc.isLocked else { return nil }
        if doc.isLocked { guard let password, doc.unlock(withPassword: password) else { return nil } }
        var out: [String] = []
        for i in 0..<doc.pageCount {
            autoreleasepool {
                guard let page = doc.page(at: i) else { return }
                var t = (page.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if t.filter({ !$0.isWhitespace }).count < 8, let cg = image(page, side: 1600).cgImage {      // 这一页没什么字：当成图来认
                    let read = words(in: cg)
                    if read.count > t.count { t = read }
                }
                if !t.isEmpty { out.append(doc.pageCount > 1 ? "第 \(i + 1) 页\n" + t : t) }
            }
        }
        return out.isEmpty ? nil : out.joined(separator: "\n\n")
    }

    /// 这份 PDF 是不是加了密、还没解开
    static func locked(_ d: Data) -> Bool { PDFDocument(data: d)?.isLocked == true }

    /// 把一页画成图，长边 side 个点
    static func image(_ page: PDFPage, side: CGFloat) -> UIImage {
        let box = page.bounds(for: .mediaBox)
        let k = side / max(box.width, box.height, 1)
        return page.thumbnail(of: CGSize(width: box.width * k, height: box.height * k), for: .mediaBox)
    }

    nonisolated enum Kind: Sendable { case audio, video }

    /// 是不是录音、视频（这两样要转写，不在 text() 里取）
    static func media(_ name: String) -> Kind? {
        switch name.split(separator: ".").last.map({ $0.lowercased() }) ?? "" {
        case "mp3", "m4a", "wav", "aac", "caf", "aiff", "flac": .audio
        case "mp4", "mov", "m4v": .video
        default: nil
        }
    }

    static func isImage(_ name: String) -> Bool {
        ["png", "jpg", "jpeg", "heic", "heif", "gif", "webp", "bmp", "tiff"].contains(name.split(separator: ".").last.map { $0.lowercased() } ?? "")
    }

    /// 一份文件的画面，给 AI 亲眼看：PDF 的第几页、视频的第几秒、图片本身。回来的是图和一句说明；没有画面可看是 nil。
    /// url 要带着原来的后缀名（系统靠后缀认类型）
    static func picture(of url: URL, name: String, page: Int, second: Double) async -> (data: Data, note: String)? {
        if isImage(name) { return (try? Data(contentsOf: url)).map { ($0, "图片「\(name)」") } }
        if name.lowercased().hasSuffix(".pdf") {
            guard let doc = PDFDocument(url: url), !doc.isLocked, page >= 1, page <= doc.pageCount,      // 页数先查：越界了系统会直接崩
                  let p = doc.page(at: page - 1), let d = image(p, side: 1800).jpegData(compressionQuality: 0.85) else { return nil }
            return (d, "「\(name)」第 \(page) 页，一共 \(doc.pageCount) 页")
        }
        guard media(name) == .video else { return nil }
        let asset = AVURLAsset(url: url)
        guard let long = try? await asset.load(.duration).seconds, long.isFinite, long > 0, second.isFinite else { return nil }
        let maker = AVAssetImageGenerator(asset: asset)
        maker.appliesPreferredTrackTransform = true
        maker.maximumSize = CGSize(width: 1600, height: 1600)
        let at = min(max(second, 0), max(long - 0.1, 0))
        guard let got = try? await maker.image(at: CMTime(seconds: at, preferredTimescale: 600)), let d = UIImage(cgImage: got.image).jpegData(compressionQuality: 0.85) else { return nil }
        let real = got.actualTime.seconds.isFinite ? got.actualTime.seconds : at      // 系统给的是最近的一帧：报它真的时间
        return (d, "「\(name)」第 \(Int(real)) 秒，全长 \(Int(long)) 秒")
    }

    /// 视频里的声音单独存成一份录音（转写用）。没有声音、存不出来是 nil
    static func sound(of video: URL) async -> URL? {
        let asset = AVURLAsset(url: video)
        guard let tracks = try? await asset.loadTracks(withMediaType: .audio), !tracks.isEmpty,
              let out = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A) else { return nil }
        let to = video.deletingPathExtension().appendingPathExtension("m4a")
        try? FileManager.default.removeItem(at: to)
        do { try await out.export(to: to, as: .m4a) } catch { return nil }
        return to
    }

    /// 一张图里的字
    static func words(in cg: CGImage) -> String {
        let read = VNRecognizeTextRequest()
        read.recognitionLevel = .accurate
        read.recognitionLanguages = ["zh-Hans", "zh-Hant", "en-US"]
        read.usesLanguageCorrection = true
        try? VNImageRequestHandler(cgImage: cg).perform([read])
        return (read.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
    }

    // MARK: Word、PowerPoint、Excel（都是压缩包里装着 XML）

    static func docx(_ d: Data) -> String? {
        let list = Zip.list(d)
        guard let e = list["word/document.xml"], let x = Zip.read(d, e) else { return nil }
        return strip(String(decoding: x, as: UTF8.self), lines: ["</w:p>", "<w:br/>", "</w:tr>"], tabs: ["<w:tab/>", "</w:tc>"])
    }

    static func pptx(_ d: Data) -> String? {
        let list = Zip.list(d)
        let slides = list.keys.filter { $0.hasPrefix("ppt/slides/slide") && $0.hasSuffix(".xml") }.sorted { number($0) < number($1) }
        let out = slides.enumerated().compactMap { i, n -> String? in
            guard let e = list[n], let x = Zip.read(d, e) else { return nil }
            let t = strip(String(decoding: x, as: UTF8.self), lines: ["</a:p>", "<a:br/>"], tabs: []).trimmingCharacters(in: .whitespacesAndNewlines)
            return t.isEmpty ? nil : "第 \(i + 1) 页\n" + t
        }
        return out.isEmpty ? nil : out.joined(separator: "\n\n")
    }

    static func xlsx(_ d: Data) -> String? {
        let list = Zip.list(d)
        // 文字单元格存的是编号，真的字在共用的那张表里
        let shared: [String] = list["xl/sharedStrings.xml"].flatMap { Zip.read(d, $0) }.map { x in
            all("<si>(.*?)</si>", String(decoding: x, as: UTF8.self)).map { m in all("<t[^>]*>([^<]*)</t>", m[1]).map { unescape($0[1]) }.joined() }
        } ?? []
        let sheets = list.keys.filter { $0.hasPrefix("xl/worksheets/sheet") && $0.hasSuffix(".xml") }.sorted { number($0) < number($1) }
        let out = sheets.enumerated().compactMap { i, n -> String? in
            guard let e = list[n], let x = Zip.read(d, e) else { return nil }
            let rows = all("<row[^>]*>(.*?)</row>", String(decoding: x, as: UTF8.self)).prefix(5000).map { r in
                // 空着的格子文件里不写：按每格的位置（A1、C1…）放回原来那一列
                var cells: [String] = []
                for c in all("<c([^>]*?)(?:/>|>(.*?)</c>)", r[1]) {
                    let raw = all("<v>([^<]*)</v>", c[2]).first?[1] ?? all("<t[^>]*>([^<]*)</t>", c[2]).map { $0[1] }.joined()
                    let v: String = if c[1].contains("t=\"s\""), let k = Int(raw), shared.indices.contains(k) { shared[k] } else { unescape(raw) }
                    let at = all("r=\"([A-Z]+)[0-9]+\"", c[1]).first.map { column($0[1]) } ?? cells.count
                    while cells.count < min(at, 200) { cells.append("") }
                    cells.append(v)
                }
                return cells.joined(separator: "\t")
            }.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            return rows.isEmpty ? nil : (sheets.count > 1 ? "工作表 \(i + 1)\n" : "") + rows.joined(separator: "\n")
        }
        return out.isEmpty ? nil : out.joined(separator: "\n\n")
    }

    /// 列的字母换成第几列（A → 0，C → 2，AA → 26）
    static func column(_ letters: String) -> Int {
        letters.unicodeScalars.reduce(0) { $0 * 26 + Int($1.value) - 64 } - 1
    }

    /// 这些格式就算读得成 UTF-8，也要去掉格式再给 AI（不然读到的是一堆标签、控制码）
    static func marked(_ name: String) -> Bool {
        ["html", "htm", "rtf"].contains(name.split(separator: ".").last.map { $0.lowercased() } ?? "")
    }

    /// 加密的 PDF：这个密码打不打得开
    static func opens(_ d: Data, password: String) -> Bool {
        guard let doc = PDFDocument(data: d) else { return false }
        return !doc.isLocked || doc.unlock(withPassword: password)
    }

    /// 文件名里的数字（slide12.xml → 12），排顺序用
    static func number(_ name: String) -> Int { Int(name.split(separator: "/").last?.filter(\.isNumber) ?? "") ?? 0 }

    /// 去掉标签，只留字。lines：这些记号换成换行；tabs：换成制表符
    static func strip(_ xml: String, lines: [String], tabs: [String]) -> String {
        var s = xml
        for l in lines { s = s.replacingOccurrences(of: l, with: "\n") }
        for t in tabs { s = s.replacingOccurrences(of: t, with: "\t") }
        s = s.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        return unescape(s)
    }

    /// 网页：脚本、样式整段去掉，段落换行，再去标签
    static func web(_ html: String) -> String {
        var s = html.replacingOccurrences(of: "<(script|style)[^>]*>[\\s\\S]*?</(script|style)>", with: "", options: [.regularExpression, .caseInsensitive])
        s = s.replacingOccurrences(of: "<(br|/p|/div|/li|/tr|/h[1-6])[^>]*>", with: "\n", options: [.regularExpression, .caseInsensitive])
        s = s.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        s = unescape(s.replacingOccurrences(of: "&nbsp;", with: " "))
        return s.replacingOccurrences(of: "\n[ \t]*\n[\\s]*", with: "\n\n", options: .regularExpression)
    }

    static func unescape(_ s: String) -> String {
        guard s.contains("&") else { return s }
        return s.replacingOccurrences(of: "&lt;", with: "<").replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"").replacingOccurrences(of: "&apos;", with: "'").replacingOccurrences(of: "&amp;", with: "&")
    }

    /// 所有匹配：每个是 [整段, 第一个括号, 第二个括号…]，没匹配上的括号是空字
    static func all(_ pattern: String, _ s: String) -> [[String]] {
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators]) else { return [] }
        let ns = s as NSString
        return re.matches(in: s, range: NSRange(location: 0, length: ns.length)).map { m in
            (0..<m.numberOfRanges).map { m.range(at: $0).location == NSNotFound ? "" : ns.substring(with: m.range(at: $0)) }
        }
    }
}

/// 读压缩包里的文件（办公文档用的那种：不加密，存着或者 deflate 压的）。只读不写
nonisolated enum Zip {
    struct Entry: Sendable, Equatable {
        var method: Int      // 0 原样存着，8 deflate
        var packed: Int
        var size: Int
        var local: Int       // 这个文件在包里从哪儿开始
    }

    private static func u16(_ d: Data, _ i: Int) -> Int { Int(d[d.startIndex + i]) | Int(d[d.startIndex + i + 1]) << 8 }
    private static func u32(_ d: Data, _ i: Int) -> Int { u16(d, i) | u16(d, i + 2) << 16 }

    /// 包里有哪些文件。不是压缩包、坏了的回空
    static func list(_ d: Data) -> [String: Entry] {
        guard d.count >= 22 else { return [:] }
        // 目录在最后：从尾巴往前找它的结尾记号
        var end = d.count - 22
        let low = max(0, d.count - 22 - 65_535)
        while end >= low, u32(d, end) != 0x0605_4b50 { end -= 1 }
        guard end >= low else { return [:] }
        let count = u16(d, end + 10)
        var out: [String: Entry] = [:], p = u32(d, end + 16)
        for _ in 0..<count {
            guard p >= 0, p + 46 <= d.count, u32(d, p) == 0x0201_4b50 else { break }
            let name = u16(d, p + 28), extra = u16(d, p + 30), note = u16(d, p + 32)
            guard p + 46 + name <= d.count else { break }
            let key = String(decoding: d[(d.startIndex + p + 46)..<(d.startIndex + p + 46 + name)], as: UTF8.self)
            out[key] = Entry(method: u16(d, p + 10), packed: u32(d, p + 20), size: u32(d, p + 24), local: u32(d, p + 42))
            p += 46 + name + extra + note
        }
        return out
    }

    /// 取出一个文件。太大（解开超过 most 字节）、格式不认的回 nil
    static func read(_ d: Data, _ e: Entry, most: Int = 40_000_000) -> Data? {
        let p = e.local
        guard p >= 0, p + 30 <= d.count, u32(d, p) == 0x0403_4b50, e.size <= most, e.packed >= 0 else { return nil }
        let from = p + 30 + u16(d, p + 26) + u16(d, p + 28)
        guard from + e.packed <= d.count else { return nil }
        let body = d.subdata(in: (d.startIndex + from)..<(d.startIndex + from + e.packed))
        if e.method == 0 { return body }
        guard e.method == 8 else { return nil }
        guard e.size > 0, !body.isEmpty else { return Data() }
        var out = Data(count: e.size)
        let got = out.withUnsafeMutableBytes { (o: UnsafeMutableRawBufferPointer) -> Int in
            body.withUnsafeBytes { (i: UnsafeRawBufferPointer) -> Int in
                guard let to = o.bindMemory(to: UInt8.self).baseAddress, let src = i.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                return compression_decode_buffer(to, e.size, src, body.count, nil, COMPRESSION_ZLIB)
            }
        }
        return got == e.size ? out : nil
    }
}
