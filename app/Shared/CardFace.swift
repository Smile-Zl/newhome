import EventKit
import SwiftUI
import WidgetKit

/// 小组件的大小（App 里预览也用）
nonisolated enum CardSize: String, CaseIterable, Identifiable, Sendable {
    case small, medium, large, circle, rect
    var id: String { rawValue }
    var name: String {
        switch self {
        case .small: String(localized: "小")
        case .medium: String(localized: "中")
        case .large: String(localized: "大")
        case .circle: String(localized: "锁屏圆形")
        case .rect: String(localized: "锁屏长条")
        }
    }
    /// 这么大放得下几块积木
    var room: Int {
        switch self {
        case .small: 2
        case .medium: 3
        case .large: 6
        case .circle, .rect: 1
        }
    }
    var lock: Bool { self == .circle || self == .rect }
    /// 日程显示几条
    var lines: Int {
        switch self {
        case .small, .medium: 3
        case .large: 5
        case .rect: 2
        case .circle: 0
        }
    }

    init(_ f: WidgetFamily) {
        switch f {
        case .systemSmall: self = .small
        case .systemMedium: self = .medium
        case .accessoryCircular: self = .circle
        case .accessoryRectangular, .accessoryInline: self = .rect
        default: self = .large
        }
    }
}

/// 画卡要的外面的东西：天气、今天的日程（小组件自己去拿；App 里预览也自己拿）
nonisolated struct Outside: Equatable, Sendable {
    nonisolated struct Line: Equatable, Sendable { var time: String; var title: String; var end: Date? = nil }
    var weather: [String: Sky.Brief] = [:]
    var agenda: [Line] = []
    var calendar = true      // 允许看日历了没有

    /// room：这个大小放得下几块。放不下的不查；几个地方一起查，十二秒还没回来的不等了，别的内容先出来
    static func fetch(for card: Card, room: Int = .max) async -> Outside {
        var o = Outside()
        let bricks = card.bricks.prefix(room)
        let places = Set(bricks.filter { $0.kind == .weather }.map { ($0.text ?? "").trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty })
        if !places.isEmpty {
            o.weather = await withTaskGroup(of: (place: String?, now: Sky.Brief?).self) { g in
                for p in places { g.addTask { (p, await Sky.brief(p)) } }
                g.addTask { try? await Task.sleep(for: .seconds(12)); return (nil, nil) }
                var got: [String: Sky.Brief] = [:], left = places.count
                while left > 0, let r = await g.next(), let p = r.place { left -= 1; got[p] = r.now }
                g.cancelAll()
                return got
            }
        }
        if bricks.contains(where: { $0.kind == .agenda }) { (o.agenda, o.calendar) = today() }
        return o
    }

    /// 今天还没过的日程和提醒（最多 5 条）
    static func today(_ now: Date = .now) -> ([Line], Bool) {
        guard EKEventStore.authorizationStatus(for: .event) == .fullAccess else { return ([], false) }
        let store = EKEventStore(), cal = Calendar.current
        let end = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: now)) ?? now
        let events = store.events(matching: store.predicateForEvents(withStart: now, end: end, calendars: nil))
            .filter { $0.isAllDay || $0.endDate > now }      // 正好这一刻结束的不算
            .sorted { $0.startDate < $1.startDate }
        let shown = Bundle.main.preferredLocalizations.first?.hasPrefix("zh") == true ? Locale(identifier: "zh_CN") : Locale.autoupdatingCurrent      // 中文界面照旧 24 小时制，英文跟着系统
        return (events.prefix(5).map { Line(time: $0.isAllDay ? String(localized: "全天") : $0.startDate.formatted(Date.FormatStyle(date: .omitted, time: .shortened, locale: shown)), title: $0.title ?? "", end: $0.isAllDay ? nil : $0.endDate) }, true)
    }
}

/// 一张卡画出来的样子
struct CardFace: View {
    let card: Card
    let glance: Glance
    let size: CardSize
    var outside = Outside()
    var inApp = false       // 摆在 App 首页上的：小号也一样一样点得开（桌面上的小号，系统只让整张点）
    var now = Date.now      // 画的是哪一刻的：小组件会把过了零点的那张先画好
    @Environment(\.colorScheme) private var scheme

    private var colors: Glance.Colors { scheme == .dark ? glance.dark : glance.light }
    var accent: Color { Color(hex: card.tint ?? colors.accent) }
    /// 锁屏上用白字：系统照明暗来染，深色的字会几乎看不见
    var ink: Color { size.lock ? .white : Color(hex: card.ground.map { Self.ink(colors.ink, on: $0) } ?? colors.ink) }

    /// 自己定了底色的：App 的字色在这个底上看不清（对比不到 4.5），就换成深字或者浅字，还不够就纯黑纯白
    nonisolated static func ink(_ now: String, on ground: String) -> String {
        func glow(_ hex: String) -> Double {
            let v = UInt64(hex.drop { $0 == "#" }, radix: 16) ?? 0x888888
            func line(_ n: UInt64) -> Double { let c = Double(n & 0xff) / 255; return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
            return 0.2126 * line(v >> 16) + 0.7152 * line(v >> 8) + 0.0722 * line(v)
        }
        let b = glow(ground)
        return [now, "#1f1f1f", "#f2f2f2", "#000000"].first { let a = glow($0); return (max(a, b) + 0.05) / (min(a, b) + 0.05) >= 4.5 } ?? "#ffffff"
    }
    var ground: Color { Color(hex: card.ground ?? colors.ground) }
    private var shown: [Brick] { Array(card.bricks.prefix(size.room)) }

    var body: some View {
        if size.lock { lock } else { home }
    }

    // MARK: 桌面

    @ViewBuilder private var home: some View {
        if shown.isEmpty {
            Label("长按进行编辑，选择一个已创建的小组件", systemImage: "square.dashed").font(.caption).foregroundStyle(ink.opacity(0.6))
        } else if size == .medium, shown.allSatisfy({ [.chat, .app, .ask].contains($0.kind) }) {
            HStack(spacing: 10) { ForEach(shown) { tile($0) } }      // 一排入口
        } else {
            VStack(alignment: .leading, spacing: size == .large ? 12 : 8) {
                ForEach(shown) { b in
                    piece(b)
                    if b.id != shown.last?.id, size == .large { Divider().overlay(ink.opacity(0.08)) }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    @ViewBuilder private func piece(_ b: Brick) -> some View {
        if ![.chat, .app, .ask].contains(b.kind), let u = Board.link(b, glance), size != .small || inApp { Link(destination: u) { brick(b) } } else { brick(b) }      // 那三样入口自己带着链接（tile），不套两层
    }

    @ViewBuilder private func brick(_ b: Brick) -> some View {
        switch b.kind {
        case .text:
            Text(b.text ?? "").font(size == .small ? .headline : .title3.weight(.semibold)).foregroundStyle(ink).lineLimit(4)
        case .reply:
            if let r = glance.reply(b.ai) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        mark(glance.mind(r.ai), 20)
                        Text(r.name).font(.caption.weight(.medium)).foregroundStyle(ink)
                        Text(r.at, style: .relative).font(.caption2).foregroundStyle(ink.opacity(0.5)).lineLimit(1)
                    }
                    Text(r.text).font(.subheadline).foregroundStyle(ink).lineLimit(size == .large ? 5 : 3)
                }
            } else { faint(String(localized: "AI 的最新回复会显示在这里"), "text.bubble") }
        case .chat, .ask, .app:
            tile(b)
        case .weather:
            if let w = outside.weather[(b.text ?? "").trimmingCharacters(in: .whitespaces)] {
                HStack(spacing: 8) {
                    Image(systemName: Sky.icon(w.code)).symbolRenderingMode(.multicolor).font(.title2)
                    VStack(alignment: .leading, spacing: 0) {
                        Text("\(Sky.local(w.temp))°").font(.title2.weight(.semibold)).foregroundStyle(ink)
                        Text(verbatim: "\(Sky.words(w.code)) \(Sky.local(w.lo))~\(Sky.local(w.hi))° \(w.place)").font(.caption).foregroundStyle(ink.opacity(0.6)).lineLimit(1)
                        if size == .large { Text("天气数据：Open-Meteo（CC BY 4.0）").font(.system(size: 9)).foregroundStyle(ink.opacity(0.4)) }
                    }
                }
            } else { let place = b.text ?? ""; faint(place.isEmpty ? String(localized: "天气：请设置地点") : String(localized: "\(place) 天气暂不可用"), "cloud.sun") }
        case .agenda:
            if !outside.calendar { faint(String(localized: "允许访问日历后显示今日日程"), "calendar") }
            else if outside.agenda.isEmpty { faint(String(localized: "今天没有更多日程"), "calendar") }
            else {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(Array(outside.agenda.prefix(size.lines).enumerated()), id: \.offset) { _, l in
                        HStack(spacing: 6) {
                            Text(l.time).font(.caption.monospacedDigit()).foregroundStyle(accent)
                            Text(l.title).font(.subheadline).foregroundStyle(ink).lineLimit(1)
                        }
                    }
                }
            }
        case .usage:
            VStack(alignment: .leading, spacing: 2) {
                Text("今日 token").font(.caption).foregroundStyle(ink.opacity(0.6))
                Text(Self.count(glance.used(now).today)).font(.title2.weight(.semibold).monospacedDigit()).foregroundStyle(ink)
                Text("本月 \(Self.count(glance.used(now).month))").font(.caption).foregroundStyle(ink.opacity(0.6))
            }
        case .countdown:
            if let d = b.when {
                let n = Board.days(to: d, from: now)
                VStack(alignment: .leading, spacing: 0) {
                    Text(b.text ?? String(localized: "倒数日")).font(.caption).foregroundStyle(ink.opacity(0.6)).lineLimit(1)
                    Text(n == 0 ? "就在今天" : n > 0 ? "还有 \(n) 天" : "已过 \(-n) 天").font(.title3.weight(.semibold)).foregroundStyle(ink)
                }
            } else { faint(String(localized: "倒数日：请设置日期"), "hourglass") }
        case .note:
            if let r = b.app, let n = glance.notes[String(r)]?.shown(now) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(n.title).font(.caption).foregroundStyle(ink.opacity(0.6)).lineLimit(1)
                    Text(n.value).font(.title3.weight(.semibold)).foregroundStyle(ink).lineLimit(2)
                }
            } else { faint(String(localized: "小程序暂无数据"), "doc.text") }
        }
    }

    /// 入口：大圆头像或者图标 + 名字
    @ViewBuilder private func tile(_ b: Brick) -> some View {
        let inner = VStack(spacing: 6) {
            switch b.kind {
            case .chat: mark(glance.mind(b.ai), size == .small ? 52 : 40)
            case .ask: circle("mic.fill", size == .small ? 52 : 40)
            default: circle("square.grid.2x2.fill", size == .small ? 52 : 40)
            }
            Text(title(b)).font(.caption).foregroundStyle(ink).lineLimit(1)
        }
        .frame(maxWidth: .infinity, maxHeight: size == .small ? .infinity : nil)
        if let u = Board.link(b, glance), size != .small || inApp { Link(destination: u) { inner } } else { inner }
    }

    private func title(_ b: Brick) -> String {
        switch b.kind {
        case .chat: glance.mind(b.ai)?.name ?? (b.ai != nil && !glance.minds.isEmpty ? String(localized: "已断开") : String(localized: "对话"))
        case .ask: String(localized: "语音提问")
        case .app: glance.apps.first { $0.root == b.app }?.name ?? String(localized: "小程序")
        default: b.kind.name
        }
    }

    private func circle(_ icon: String, _ d: CGFloat) -> some View {
        Image(systemName: icon).font(.system(size: d * 0.42, weight: .semibold)).foregroundStyle(.white)
            .frame(width: d, height: d).background(accent, in: .circle)
    }

    @ViewBuilder private func mark(_ m: Glance.Mind?, _ d: CGFloat) -> some View {
        let s = m?.mark ?? String((m?.name ?? "AI").prefix(1))
        Text(s).font(.system(size: d * (m?.mark == nil ? 0.45 : 0.6), weight: .semibold)).foregroundStyle(.white)
            .frame(width: d, height: d).background(accent, in: .circle)
    }

    /// 没有内容时：跟系统的空状态一样，居中一个图标、一行说明
    private func faint(_ s: String, _ icon: String) -> some View {
        VStack(spacing: 6) {
            Image(systemName: icon).font(size == .small ? .title2 : .title3).foregroundStyle(ink.opacity(0.35))
            Text(s).font(.footnote).foregroundStyle(ink.opacity(0.6)).multilineTextAlignment(.center).lineLimit(3)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: 锁屏（系统会染成一种颜色）

    @ViewBuilder private var lock: some View {
        if let b = card.bricks.first {
            switch (size, b.kind) {
            case (.circle, .countdown):
                VStack(spacing: 0) { Text("\(b.when.map { Board.days(to: $0, from: now) } ?? 0)").font(.title3.weight(.semibold)); Text("天").font(.caption2) }
            case (.circle, .weather):
                VStack(spacing: 0) {
                    let w = outside.weather[(b.text ?? "").trimmingCharacters(in: .whitespaces)]
                    Image(systemName: Sky.icon(w?.code ?? 3))
                    Text(w.map { "\(Sky.local($0.temp))°" } ?? "--").font(.caption.weight(.semibold))
                }
            case (.circle, _):
                Image(systemName: b.kind == .chat ? "bubble.left.fill" : b.kind.icon).font(.title2)
            case (_, .reply):
                if let r = glance.reply(b.ai) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(r.name).font(.caption2.weight(.semibold))
                        Text(r.text).font(.caption).lineLimit(2)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                } else { Text("暂无回复").font(.caption) }
            case (_, .agenda):
                VStack(alignment: .leading, spacing: 1) {
                    ForEach(Array(outside.agenda.prefix(size.lines).enumerated()), id: \.offset) { _, l in Text(l.time + " " + l.title).font(.caption).lineLimit(1) }
                    if !outside.calendar { Text("允许访问日历后显示今日日程").font(.caption) }
                    else if outside.agenda.isEmpty { Text("今天没有更多日程").font(.caption) }
                }.frame(maxWidth: .infinity, alignment: .leading)
            case (_, .usage):
                Text("今日 \(Self.count(glance.used(now).today)) token").font(.caption)
            default:
                brick(b)
            }
        } else {
            Image(systemName: "square.dashed")
        }
    }

    nonisolated static func count(_ n: Int) -> String {
        func short(_ v: Double, _ u: String) -> String { (String(format: "%.1f", v).replacing(".0", with: "")) + u }
        if n < 1000 { return "\(n)" }
        if n < 999_950 { return short(Double(n) / 1000, "k") }
        return short(Double(n) / 1_000_000, "M")
    }
}

extension Color {
    /// #RRGGBB；认不出来是灰色
    init(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        let v = UInt64(s, radix: 16) ?? 0x888888
        self.init(red: Double((v >> 16) & 0xff) / 255, green: Double((v >> 8) & 0xff) / 255, blue: Double(v & 0xff) / 255)
    }
}
