import ActivityKit
import SwiftUI
import WidgetKit

struct ReplyLiveWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: ReplyLive.self) { ctx in
            LockLive(a: ctx.attributes, s: ctx.state, idle: ctx.isStale && !ctx.state.done)
                .padding(16)
                .activityBackgroundTint(Color.black.opacity(0.75))
                .activitySystemActionForegroundColor(.white)
                .widgetURL(ctx.attributes.link)
        } dynamicIsland: { ctx in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) { Mark(a: ctx.attributes, size: 36) }
                DynamicIslandExpandedRegion(.center) {
                    Text(ctx.attributes.name).font(.headline).lineLimit(1)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    if ctx.state.done { Image(systemName: "checkmark.circle.fill").foregroundStyle(Color(hex: ctx.attributes.tint)) }
                    else if !ctx.isStale { Text(ctx.state.started, style: .timer).font(.caption.monospacedDigit()).frame(width: 44) }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    Text(ctx.isStale && !ctx.state.done ? String(localized: "回复已暂停") : ctx.state.done && ctx.state.line.isEmpty ? String(localized: "回复完成") : ctx.state.line.isEmpty ? (ctx.state.doing.isEmpty ? String(localized: "正在回复…") : ctx.state.doing + "…") : ctx.state.line)
                        .font(.subheadline).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
                }
            } compactLeading: {
                Mark(a: ctx.attributes, size: 22)
            } compactTrailing: {
                if ctx.state.done { Image(systemName: "checkmark").foregroundStyle(Color(hex: ctx.attributes.tint)) }
                else if ctx.isStale { Text("已暂停").font(.caption2).foregroundStyle(.secondary) }
                else { Text(ctx.state.doing.isEmpty ? String(localized: "回复中") : IslandWords.short(ctx.state.doing)).font(.caption2).foregroundStyle(.secondary) }
            } minimal: {
                Mark(a: ctx.attributes, size: 22)
            }
            .keylineTint(Color(hex: ctx.attributes.tint))
            .widgetURL(ctx.attributes.link)
        }
    }
}

/// 锁屏：谁、在干什么、进度条、最后一句
struct LockLive: View {
    let a: ReplyLive
    let s: ReplyLive.ContentState
    var idle = false      // App 被系统停了，没在回了
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Mark(a: a, size: 24)
                Text(s.done ? "\(a.name) 回复了" : idle ? "\(a.name) 回复已暂停" : s.doing.isEmpty ? "\(a.name) 正在回复" : "\(a.name) \(s.doing)").font(.subheadline.weight(.semibold)).lineLimit(1)
                Spacer()
                if !s.done, !idle { Text(s.started, style: .timer).font(.caption.monospacedDigit()).foregroundStyle(.secondary) }
            }
            if s.done { ProgressView(value: 1).tint(Color(hex: a.tint)) }
            else if !idle { ProgressView(timerInterval: s.started...s.started.addingTimeInterval(90), countsDown: false) { EmptyView() } currentValueLabel: { EmptyView() }.tint(Color(hex: a.tint)) }
            if !s.line.isEmpty { Text(s.line).font(.caption).foregroundStyle(.secondary).lineLimit(2) }
        }
        .foregroundStyle(.white)
    }
}

struct Mark: View {
    let a: ReplyLive
    let size: CGFloat
    var body: some View {
        Text(a.mark ?? String(a.name.prefix(1)))
            .font(.system(size: size * (a.mark == nil ? 0.45 : 0.6), weight: .semibold)).foregroundStyle(.white)
            .frame(width: size, height: size).background(Color(hex: a.tint), in: .circle)
    }
}

nonisolated enum IslandWords {
    /// 灵动岛缩小时那几个字：中文去掉「正在」留四个字（写代码、检索记忆），英文留第一个词（Writing、Searching）
    static func short(_ doing: String) -> String {
        if doing.first?.isASCII == true { return String(doing.split(separator: " ").first ?? "") }
        return String((doing.hasPrefix("正在") ? doing.dropFirst(2) : Substring(doing)).prefix(4))
    }
}
