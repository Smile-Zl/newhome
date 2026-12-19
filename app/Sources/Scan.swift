import SwiftUI
import VisionKit

/// 用户填进来、扫进来的一段：不管它是中转站还是自己的服务器，我们来认
nonisolated enum Road {
    /// 扫到、贴进来的一段里，挑出地址和密钥
    static func parse(_ raw: String) -> (address: String?, key: String?, trouble: String?) {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let s = t.split(separator: ":").first.map({ $0.lowercased() }), ["ss", "ssr", "vmess", "vless", "trojan", "hysteria", "hysteria2", "hy2", "tuic"].contains(s), t.contains("://") {
            return (nil, nil, String(localized: "这是代理工具的节点链接，无法在此使用。请填写中转或代理服务的地址。"))
        }
        // JSON：{"base_url": "...", "api_key": "..."} 这类
        if let d = t.data(using: .utf8), let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] {
            let pick = { (names: [String]) in names.lazy.compactMap { n in o.first { $0.key.lowercased() == n }?.value as? String }.first }
            let a = pick(["base_url", "baseurl", "url", "api_base", "endpoint", "address", "host", "proxy"])
            let k = pick(["api_key", "apikey", "key", "token", "secret"])
            if a != nil || k != nil { return (a, k, nil) }
        }
        // 一段字里：带 :// 的当地址，像密钥的当密钥
        var address: String?, key: String?
        for w in t.split(whereSeparator: { $0.isWhitespace || $0 == "," || $0 == "，" || $0 == ";" }) {
            let s = String(w).trimmingCharacters(in: CharacterSet(charactersIn: "\"'<>()（）"))
            if address == nil, s.contains("://") || looksLikeHost(s) {
                // 地址里带着 ?key=xxx 的，密钥一起拿
                if var c = URLComponents(string: s), let k = c.queryItems?.first(where: { ["key", "api_key", "apikey", "token"].contains($0.name.lowercased()) })?.value {
                    key = key ?? k
                    c.queryItems = nil
                    address = c.string
                } else { address = s }
            } else if key == nil, s.count >= 16, !s.contains("://"), s.allSatisfy({ $0.isASCII && !$0.isWhitespace }) {
                key = s
            }
        }
        if address == nil, key == nil { return (nil, nil, String(localized: "未识别到地址或密钥")) }
        return (address, key, nil)
    }

    /// 1.2.3.4:1080、example.com:8443 这种
    static func looksLikeHost(_ s: String) -> Bool {
        guard let i = s.lastIndex(of: ":"), let port = Int(s[s.index(after: i)...]), (1...65535).contains(port) else { return false }
        let host = s[..<i]
        return !host.isEmpty && host.contains(".") && host.allSatisfy { $0.isLetter || $0.isNumber || $0 == "." || $0 == "-" }
    }

    /// 这一段该怎么试：空的就直连；socks 就是代理；
    /// 「http://主机:端口」「主机:端口」两头都说得通的，先当代理（只是条通道，密钥加密着直接到官方，通道那头看不见），不通再当中转站；
    /// 带路径、https 的网址只当中转站
    static func tries(_ entry: String, own: Bool) -> [(address: String, proxy: String)] {
        let e = entry.trimmingCharacters(in: .whitespacesAndNewlines)
        if e.isEmpty { return own ? [] : [("", "")] }
        let scheme = e.range(of: "://").map { e[..<$0.lowerBound].lowercased() }
        if scheme == "socks5" || scheme == "socks" { return own ? [] : [("", e)] }
        var out: [(String, String)] = []
        if !own, Client.road(e) != nil { out.append(("", e)) }
        out.append((e, ""))
        return out
    }

    /// 只当代理用的那条（给小浏览器）：socks、或者长得像代理的；中转站网址不算
    static func proxy(_ entry: String) -> String {
        let e = entry.trimmingCharacters(in: .whitespacesAndNewlines)
        return Client.road(e) != nil ? e : ""
    }
}

extension Home {
    /// 接上：填的那一段挨个试，先通的算数。都不通就报最像真原因的那个（密钥不对、没钱优先）
    func connect(_ p: Provider, key: String, entry: String) async throws {
        let ways = Road.tries(entry, own: p.own)
        guard !ways.isEmpty else { throw Trouble.address }
        var seen: [Trouble] = []
        for w in ways {
            do { try await connect(p, key: key, address: w.address, proxy: w.proxy); return }
            catch is CancellationError { throw CancellationError() }      // 没同意：别的路也不试了
            catch {
                let t = Trouble(error)
                if t == .key || t == .money { throw error }
                seen.append(t)
            }
        }
        throw seen.first ?? Trouble.road
    }
}

/// 扫二维码：中转站、服务器给的码
struct Scan: View {
    @Environment(\.dismiss) private var dismiss
    let got: (String) -> Void
    @State private var broken = false      // 相机没让用、半路停了

    var body: some View {
        NavigationStack {
            Group {
                if DataScannerViewController.isSupported && DataScannerViewController.isAvailable && !broken {
                    Camera(got: { code in got(code); dismiss() }, broken: { broken = true }).ignoresSafeArea()
                } else {
                    ContentUnavailableView {
                        Label("无法扫描二维码", systemImage: "qrcode.viewfinder")
                    } description: {
                        Text("此设备无法扫描二维码，或未授予相机权限。可在「设置」中开启相机权限，或复制二维码内容后粘贴到此处。")
                    } actions: {
                        Button("前往设置") { if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) } }
                    }
                }
            }
            .navigationTitle("扫描二维码").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(role: .close) { dismiss() } } }
        }
    }

    private struct Camera: UIViewControllerRepresentable {
        let got: (String) -> Void
        let broken: () -> Void

        func makeCoordinator() -> Catch { Catch(got, broken) }

        func makeUIViewController(context: Context) -> DataScannerViewController {
            let v = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])], qualityLevel: .balanced, isHighlightingEnabled: true)
            v.delegate = context.coordinator
            do { try v.startScanning() } catch { Task { @MainActor in broken() } }
            return v
        }

        func updateUIViewController(_ v: DataScannerViewController, context: Context) {}

        final class Catch: NSObject, DataScannerViewControllerDelegate {
            let got: (String) -> Void
            let broken: () -> Void
            private var done = false
            init(_ got: @escaping (String) -> Void, _ broken: @escaping () -> Void) { self.got = got; self.broken = broken }

            func dataScanner(_ v: DataScannerViewController, becameUnavailableWithError e: DataScannerViewController.ScanningUnavailable) { broken() }

            func dataScanner(_ v: DataScannerViewController, didAdd items: [RecognizedItem], allItems: [RecognizedItem]) {
                guard !done else { return }
                for case .barcode(let b) in items { if let s = b.payloadStringValue, !s.isEmpty { done = true; v.stopScanning(); got(s); return } }
            }
        }
    }
}
