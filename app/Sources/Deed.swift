import MapKit
import SwiftUI

/// 在手机上替对方办成的一件事：日程、待办、提醒、闹钟、路线。同一个回复里办的几件并成一张卡（见 Talk 的 prep）
nonisolated struct Deed: Equatable, Sendable {
    enum Kind: String, Sendable { case calendar, todo, remind, alarm, follow, call, place, route }
    var kind: Kind
    var title: String
    var when: String
    var gone = false
    var link: String? = nil      // 点开去哪：日历的那一天、地图

    /// 没办成的、只是看看的，回 nil
    init?(_ a: Act) {
        let kinds: [String: Kind] = ["calendar_add": .calendar, "reminder_add": .todo, "remind_at": .remind, "alarm": .alarm, "follow_up": .follow, "call_back": .call, "remind_near": .place, "maps": .route]
        guard let kind = kinds[a.name], !a.result.isEmpty, let d = JSON.read(a.input) else { return nil }
        func s(_ k: String) -> String { (d[k] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
        /// 头一次是哪天几点；重复的写规则
        func time(_ raw: String) -> (String, Date?) {
            guard let w = Phone.when(raw) else { return ("", nil) }
            if (d["every"] as? Int ?? 1) < 2, let r = Rule(d, at: w.date), !w.allDay { return (r.shown, w.date) }
            return (w.allDay ? w.date.formatted(Date.FormatStyle(locale: Locale.shown).month().day().weekday(.abbreviated)) : Receipt.label(w.date), w.date)
        }
        self.kind = kind
        switch kind {
        case .calendar, .todo:
            guard a.result.hasPrefix("加好了") else { return nil }
            let (words, date) = time(s(kind == .calendar ? "start" : "due"))
            (title, when) = (s("title"), words)
            link = kind == .calendar ? date.map { "calshow:\(Int($0.timeIntervalSinceReferenceDate))" } : "x-apple-reminderkit://"
        case .remind, .alarm, .follow, .call:
            guard a.ticket != nil, let at = a.at else { return nil }
            (title, when, gone) = (a.gist, a.rule?.shown ?? Receipt.label(Date(timeIntervalSince1970: at)), a.gone == true)
        case .place:
            guard a.spot != nil else { return nil }
            (title, when, gone) = (s("text"), s("place"), a.gone == true)
        case .route:
            guard let hit = a.result.firstMatch(of: /^路程：(\d+) 分钟/) else { return nil }
            let n = String(hit.output.1), by = s("by")
            title = s("place")
            when = by == "walk" ? String(localized: "步行 \(n) 分钟") : by == "transit" ? String(localized: "公共交通 \(n) 分钟") : String(localized: "驾车 \(n) 分钟")
            var c = URLComponents(string: "https://maps.apple.com/")
            c?.queryItems = [URLQueryItem(name: "daddr", value: title), URLQueryItem(name: "dirflg", value: by == "walk" ? "w" : by == "transit" ? "r" : "d")]
            link = a.road ?? c?.url?.absoluteString
        }
    }

    /// 那一行写的：是什么、什么时候（整句一起翻，英文的单复数和冒号才对）
    var line: String {
        switch kind {
        case .calendar: String(localized: "日程：\(when)")
        case .todo: when.isEmpty ? String(localized: "待办事项") : String(localized: "待办事项：\(when)")
        case .remind: String(localized: "提醒：\(when)")
        case .alarm: String(localized: "闹钟：\(when)")
        case .follow: String(localized: "跟进：\(when)")
        case .call: String(localized: "语音通话：\(when)")
        case .place: String(localized: "位置提醒：\(when)")
        case .route: String(localized: "路线：\(when)")
        }
    }

    var icon: String {
        switch kind {
        case .calendar: "calendar"
        case .todo: "checklist"
        case .remind: "bell"
        case .alarm: "alarm"
        case .follow: "eye"
        case .call: "phone.arrow.up.right"
        case .place: "mappin.and.ellipse"
        case .route: "arrow.triangle.turn.up.right.diamond"
        }
    }

    /// 整张卡叫什么：只有一个日程（待办）就用它的名字，几样说的是同一件事；各是各的就写办了几项
    static func title(_ all: [Deed]) -> String {
        let main = all.filter { [.calendar, .todo].contains($0.kind) && !$0.title.isEmpty }
        if main.count == 1, let one = main.first { return one.title }
        let names = Set(all.map(\.title))
        if names.count == 1, let one = names.first, !one.isEmpty { return one }
        return String(localized: "已安排 \(all.count) 项")
    }
}

/// 办成的几件并成的一张卡：一件一行，点开能改、能取消、去看
struct DeedCard: View {
    struct Item: Identifiable {
        let id: String
        let bubble: Bubble
        let act: Act
        let deed: Deed
    }
    let items: [Item]
    var live = false      // 这个回复还在做后面的
    @State private var opened: Item?

    var body: some View {
        let title = Deed.title(items.map(\.deed))
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(title).font(.ui(.headline))
                Spacer(minLength: 8)
                Text(live ? "进行中" : "已完成").font(.ui(.footnote)).foregroundStyle(.secondary).contentTransition(.opacity).animation(Motion.pick(Motion.fade), value: live)
            }
            .accessibilityElement(children: .combine)
            ForEach(items) { i in row(i, title).transition(AnyTransition.swap) }
        }
        .padding(14)
        .frame(maxWidth: 480, alignment: .leading)
        .clipped()      // 正在长高、缩回去的时候，字不露到卡外面
        .card()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("办好的事")
        .sheet(item: $opened) { i in ReceiptSheet(item: i).modifier(Follow()) }
    }

    private func row(_ i: Item, _ title: String) -> some View {
        Button { tap(i) } label: {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: i.deed.icon).font(.ui(.subheadline)).frame(width: 20).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(i.deed.line).font(.ui(.subheadline)).strikethrough(i.deed.gone)
                    if i.deed.gone { Text("已取消").font(.ui(.caption)).foregroundStyle(.secondary) }
                    else if !i.deed.title.isEmpty, i.deed.title != title { Text(i.deed.title).font(.ui(.caption)).foregroundStyle(.secondary).lineLimit(2) }
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 8)
                if i.act.ticket != nil || i.deed.link != nil { Image(systemName: "chevron.right").font(.ui(.caption2).weight(.semibold)).foregroundStyle(.tertiary).accessibilityHidden(true) }
            }
            .frame(minHeight: 28)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .allowsHitTesting(i.act.ticket != nil || i.deed.link != nil)      // 到地方提醒没有可改的：点了没反应，也不变灰
        .accessibilityElement(children: .combine)
    }

    private func tap(_ i: Item) {
        if i.act.ticket != nil { opened = i } else if let l = i.deed.link { Task { _ = await People.open(l) } }
    }
}

/// 卡上点开的一条提醒：还是原来那张回执，能改时间、能取消
private struct ReceiptSheet: View {
    @Environment(\.dismiss) private var dismiss
    let item: DeedCard.Item

    var body: some View {
        NavigationStack {
            ScrollView {
                Receipt(bubble: item.bubble, act: item.bubble.acts.first { $0.id == item.act.id } ?? item.act).padding(20)      // 改过时间的：写现在的
            }
            .modifier(Floor())
            .navigationTitle("详情").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(role: .close) { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }
}

extension Home {
    /// maps 的 time：路上要多久。不打开地图，说给对方听、排出门时间用
    static func travel(_ to: NearSpot, from: NearSpot?, by: String) async -> String {
        guard by != "ride" else { return "没算骑车的时间：地图只给开车、公交、走路的" }
        let r = MKDirections.Request()
        r.source = .forCurrentLocation()
        if let from { r.source = MKMapItem(placemark: MKPlacemark(coordinate: CLLocationCoordinate2D(latitude: from.lat, longitude: from.lon))) }
        r.destination = MKMapItem(placemark: MKPlacemark(coordinate: CLLocationCoordinate2D(latitude: to.lat, longitude: to.lon)))
        r.transportType = by == "walk" ? .walking : by == "transit" ? .transit : .automobile
        guard let e = try? await MKDirections(request: r).calculateETA() else { return "没算出来路上要多久，可能没有合适的路线" }
        return "路程：\(max(1, Int((e.expectedTravelTime / 60).rounded(.up)))) 分钟，\(NearSpot.far(e.distance))（" + (from.map { "从「\($0.name)」" } ?? "从对方现在的位置") + "去「\(to.name)」" + (to.address.isEmpty ? "" : "，\(to.address)") + "，按现在的路况）"
    }
}
