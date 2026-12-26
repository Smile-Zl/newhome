import AppIntents
import SwiftUI
import WidgetKit

/// 新家的桌面、锁屏小组件：长按「编辑小组件」选一张在新家里拼好的卡
@main struct NewhomeWidgets: WidgetBundle {
    var body: some Widget {
        CardWidget()
        ReplyLiveWidget()
        ChatControl()
        AskControl()
        CameraControl()
    }
}

struct CardWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "card", intent: PickCard.self, provider: Feed()) { e in
            Face(entry: e)
        }
        .configurationDisplayName("Yowo")
        .description("显示你在 Yowo 中创建的小组件。可在 App 的「设置 → 外观 → 桌面小组件」中新建和修改。")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .accessoryCircular, .accessoryRectangular])
    }
}

/// 选哪张卡
struct CardEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "小组件"
    static let defaultQuery = CardQuery()
    let id: String
    let name: String
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }
}

struct CardQuery: EntityQuery {
    func entities(for identifiers: [String]) async throws -> [CardEntity] {
        let all = Board.cards      // 在 App 里删掉的也照样交回去：交不出来的话系统当没选过，会换成列表第一张
        return identifiers.map { id in CardEntity(id: id, name: all.first { $0.id == id }?.name ?? String(localized: "已删除")) }
    }
    func suggestedEntities() async throws -> [CardEntity] { Board.cards.map { CardEntity(id: $0.id, name: $0.name) } }
    func defaultResult() async -> CardEntity? { Board.cards.first.map { CardEntity(id: $0.id, name: $0.name) } }
}

struct PickCard: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "选择小组件"
    static let description = IntentDescription("选择一个在 Yowo 中创建的小组件。")
    @Parameter(title: "小组件") var card: CardEntity?
}

struct Entry: TimelineEntry {
    let date: Date
    let card: Card?
    var gone = false      // 选过的那张在 App 里删了
    let glance: Glance
    let outside: Outside
}

struct Feed: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> Entry {
        Entry(date: .now, card: Card(name: String(localized: "示例"), bricks: [Brick(kind: .text, text: "Yowo")]), glance: Glance(), outside: Outside())
    }

    func snapshot(for configuration: PickCard, in context: Context) async -> Entry { await entry(configuration, CardSize(context.family)) }

    func timeline(for configuration: PickCard, in context: Context) async -> WidgetKit.Timeline<Entry> {
        let size = CardSize(context.family), e = await entry(configuration, size), cal = Calendar.current
        // 天气、日程每半小时换一次；倒数日过了零点要换
        let half = e.date.addingTimeInterval(30 * 60)
        let midnight = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: e.date)) ?? half
        // 系统不一定按时来叫：两天里要变的那几刻（过零点、小应用写好的以后几条）先画好放着，到点自己换
        let bricks = (e.card?.bricks ?? []).prefix(size.room)      // 这个大小放得下的那几块
        let last = cal.date(byAdding: .day, value: 1, to: midnight) ?? midnight      // 照日历往后数，不加死的二十四小时：夏令时那天会偏
        var turns: Set<Date> = [midnight, last]
        for b in bricks where b.kind == .note { if let r = b.app { for l in e.glance.notes[String(r)]?.later ?? [] { turns.insert(l.at) } } }
        let agenda = bricks.contains { $0.kind == .agenda }
        func ends(_ l: [Outside.Line]) { turns.formUnion(l.prefix(size.lines).compactMap(\.end)) }      // 看得见的日程一结束就从卡上拿掉
        if agenda { ends(e.outside.agenda) }
        var ahead: [Entry] = [], at = e.date
        while ahead.count < 12, let next = turns.filter({ $0 > at && $0 <= last }).min() {
            at = ahead.count == 11 && at < midnight ? midnight : next      // 只剩一格了：留给过零点
            var o = e.outside
            if agenda {
                (o.agenda, o.calendar) = Outside.today(at)
                ends(o.agenda)      // 补上来的那几件，什么时候结束也要排
            }
            ahead.append(Entry(date: at, card: e.card, gone: e.gone, glance: e.glance, outside: o))
        }
        return WidgetKit.Timeline(entries: [e] + ahead, policy: .after(min(half, midnight)))
    }

    private func entry(_ c: PickCard, _ size: CardSize) async -> Entry {
        let cards = Board.cards
        let card = c.card.map { p in cards.first { $0.id == p.id } } ?? cards.first      // 选过又删了的：空着，不换成别的
        var outside = Outside()
        if let card { outside = await Outside.fetch(for: card, room: size.room) }
        return Entry(date: .now, card: card, gone: c.card != nil && card == nil, glance: Board.glance, outside: outside)
    }
}

struct Face: View {
    let entry: Entry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        let size = CardSize(family)
        Group {
            if let card = entry.card {
                CardFace(card: card, glance: entry.glance, size: size, outside: entry.outside, now: entry.date)
                    .widgetURL(size == .small || size.lock ? card.bricks.prefix(size.room).lazy.compactMap { Board.link($0, entry.glance) }.first : nil)      // 只认看得见的那几块
            } else {
                VStack(spacing: 6) {
                    Image(systemName: "square.dashed").font(.title2)
                    Text(entry.gone ? "已删除。长按可重新选择" : "在 Yowo 的「设置 → 外观 → 桌面小组件」中创建").font(.caption).multilineTextAlignment(.center)
                }
                .foregroundStyle(.secondary)
            }
        }
        .containerBackground(for: .widget) { Back(card: entry.card, glance: entry.glance) }
    }
}

/// 底色：卡自己定的，或者跟着 App 的外观
struct Back: View {
    let card: Card?
    let glance: Glance
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        Color(hex: card?.ground ?? (scheme == .dark ? glance.dark : glance.light).ground)
    }
}
