import Foundation

/// 分享小应用：拆开的文件、装在 App 里的游戏引擎都并进一个网页，别人用浏览器打开就能跑。存的数据不带
nonisolated enum Portable {
    /// 装不下（见 put）回空的：缺了文件的网页打不开，不如不给分享。light、dark：两种深浅色下的颜色（页面里 var(--ink) 那几个），平常由外壳给，单独打开时要自己带着
    static func page(_ html: String, name: String, files: [String: String], light: String, dark: String, most: Int = 100_000_000, engine: (String) -> String? = Portable.engine) -> String {
        var done: [String: String] = [:], spent = 0
        /// 一个文件变成 data: 地址。脚本里又引了别的，先把那些也换好
        func packed(_ path: String, _ trail: [String]) -> String? {
            if let d = done[path] { return d }
            guard !trail.contains(path), var text = path.hasPrefix("/f/") ? files[String(path.dropFirst(3))] : path.hasPrefix("/lib/") ? engine(String(path.dropFirst(5))) : nil else { return nil }
            let kind = Box.kinds[path.split(separator: ".").last.map { $0.lowercased() } ?? ""] ?? "text/plain"
            if kind == "text/javascript" { text = linked(text, path, trail + [path]) }
            if kind == "text/css" { text = styled(text, path, trail + [path]) }
            let d = "data:\(kind);charset=utf-8;base64," + Data(text.utf8).base64EncodedString()
            done[path] = d
            return d
        }
        /// 放进去的一共不超过 most：几十个文件一个引一个，每套一层大三分之一，很小的代码也会撑到几个 G、把 App 挤掉
        func put(_ path: String, _ trail: [String]) -> String? {
            guard spent <= most, let d = packed(path, trail) else { return nil }
            spent += d.utf8.count
            return spent <= most ? d : nil
        }
        /// import … from './b.js'：换成那个文件的 data: 地址
        func linked(_ text: String, _ path: String, _ trail: [String]) -> String {
            change(text, #"(\bfrom\s*|\bimport\s*\(?\s*)(["'])((?:/|\./|\.\./)[^"'\n]+)\2"#) { m in
                put(full(m[3], from: path), trail).map { m[1] + m[2] + $0 + m[2] }
            }
        }
        /// 样式里的 url(…)、@import "…"
        func styled(_ text: String, _ path: String, _ trail: [String]) -> String {
            let one = change(text, #"(\burl\(\s*)(["']?)([^"')\s:]+)\2(\s*\))"#) { m in put(full(m[3], from: path), trail).map { m[1] + m[2] + $0 + m[2] + m[4] } }      // 引号照原来的：这一段可能写在 style="…"、JS 的字符串里
            return change(one, #"(@import\s+)(["'])([^"'\n:]+)\2"#) { m in put(full(m[3], from: path), trail).map { m[1] + m[2] + $0 + m[2] } }
        }
        var body = styled(linked(html, "/", []), "/", [])
        body = change(body, #"(\b(?:src|href)\s*=\s*)(["']?)((?:\./|/)?(?:f|lib)/[^"'\s>]+)\2"#) { m in
            put(full(m[3], from: "/"), []).map { m[1] + m[2] + $0 + m[2] }
        }
        guard spent <= most else { return "" }
        let loose = files.filter { !["js", "mjs", "css"].contains($0.key.split(separator: ".").last.map { $0.lowercased() } ?? "") }      // 页面里 fetch('/f/levels/1.json') 要拿的
        let json = (try? JSONEncoder().encode(loose)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
        let title = name.replacing("&", with: "&amp;").replacing("<", with: "&lt;")
        return "<!doctype html><meta charset=utf-8><meta name=viewport content=\"width=device-width,initial-scale=1\"><title>\(title)</title>"
            + "<style>:root{\(light)}@media(prefers-color-scheme:dark){:root{\(dark)}}html,body{margin:0;height:100%}body{font-family:var(--font);color:var(--ink);background:var(--ground);-webkit-tap-highlight-color:transparent}</style>"
            + "<script>(()=>{const files=JSON.parse(\(Plug.literal(json)));const no=()=>Promise.reject(new Error('unavailable')),skip=()=>{};"
            + "const get=window.fetch;window.fetch=(u,o)=>{let p='';try{p=new URL(typeof u==='string'?u:(u.url||String(u)),'http://x/').pathname}catch(e){}if(p.startsWith('/f/')){const k=decodeURIComponent(p.slice(3));if(k in files)return Promise.resolve(new Response(files[k]))}return get(u,o)};"
            + "window.newhome=Object.freeze({lang:(navigator.language||'').startsWith('zh')?'zh':'en',haptic:skip,screen:skip,widget:skip,remind:skip,unremind:skip,board:no,ai:Object.freeze({turn:no})})})();" + Plug.ids + "</script>\n"
            + body
    }

    /// 相对的路径接到它所在的那一层上：/f/a/b.js 里的 ../c.js 是 /f/c.js
    static func full(_ p: String, from path: String) -> String {
        var at = p.hasPrefix("/") ? [] : path.split(separator: "/").dropLast(path.hasSuffix("/") ? 0 : 1).map(String.init)
        for s in p.split(separator: "/") where s != "." { if s == ".." { _ = at.popLast() } else { at.append(String(s)) } }
        return "/" + at.joined(separator: "/")
    }

    static func engine(_ name: String) -> String? {
        Plug.engines[name].flatMap { Bundle.main.url(forResource: $0, withExtension: "js", subdirectory: "Engines") }.flatMap { try? String(contentsOf: $0, encoding: .utf8) }
    }

    /// 对得上的一处处换掉；回 nil 的那处不动
    private static func change(_ s: String, _ pattern: String, _ make: ([String]) -> String?) -> String {
        guard let re = try? NSRegularExpression(pattern: pattern) else { return s }
        let ns = s as NSString, out = NSMutableString(string: s)
        for m in re.matches(in: s, range: NSRange(location: 0, length: ns.length)).reversed() {
            let g = (0..<m.numberOfRanges).map { m.range(at: $0).location == NSNotFound ? "" : ns.substring(with: m.range(at: $0)) }
            if let new = make(g) { out.replaceCharacters(in: m.range, with: new) }
        }
        return out as String
    }
}
