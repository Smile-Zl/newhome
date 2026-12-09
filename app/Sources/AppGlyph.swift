import SwiftUI
import PhotosUI

/// 应用自己的图标：一个 Emoji（或照片）放在一块圆角色块上。AI 做应用时会起一个；没起的按名字挑一个、颜色按编号配
struct AppGlyph: View {
    @Environment(Home.self) private var home
    let thing: Thing
    var side: CGFloat = 60

    var body: some View {
        let c = thing.tint.flatMap { RGB($0) } ?? AppGlyph.color(thing.root)
        ZStack {
            if let n = thing.icon, n.hasPrefix("pic:"), let d = home.picture(String(n.dropFirst(4))), let img = UIImage(data: d) {
                Image(uiImage: img).resizable().scaledToFill()
            } else {
                LinearGradient(colors: [c.mix(.white, 0.22).color, c.color], startPoint: .top, endPoint: .bottom)
                let m = AppGlyph.mark(thing)
                if AppGlyph.isEmoji(m) {
                    Text(m).font(.system(size: side * 0.5))
                } else {
                    Text(m).font(.system(size: side * 0.42, weight: .semibold, design: .rounded))
                        .foregroundStyle(c.contrast(.white) >= 3 ? Color.white : Color.black.opacity(0.75))
                }
            }
        }
        .frame(width: side, height: side)
        .clipShape(.rect(cornerRadius: side * 0.23, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: side * 0.23, style: .continuous).strokeBorder(.primary.opacity(0.08), lineWidth: 0.5) }
        .accessibilityHidden(true)
    }

    static func isEmoji(_ s: String) -> Bool { s.unicodeScalars.contains { $0.properties.isEmojiPresentation || ($0.properties.isEmoji && $0.value > 0x2000) } }

    /// 图标上画什么：自己起的；没起就按名字猜一个；猜不到用名字第一个字
    static func mark(_ t: Thing) -> String {
        if let i = t.icon, !i.isEmpty, !i.hasPrefix("pic:") { return i }
        let rules: [(String, [String])] = [
            ("💰", ["记账", "账本", "花销", "存钱", "预算"]), ("📔", ["日记", "手账"]), ("✅", ["待办", "清单", "任务", "todo"]),
            ("⏳", ["倒数", "倒计时", "纪念日"]), ("⏱️", ["计时", "番茄", "秒表"]), ("💧", ["喝水"]), ("🌤️", ["天气"]),
            ("📅", ["打卡", "习惯", "日历", "课表"]), ("♟️", ["棋"]), ("🎮", ["游戏", "闯关", "消除", "跑酷"]), ("🎵", ["音乐", "歌", "节拍"]),
            ("📚", ["读书", "书单", "阅读"]), ("🔤", ["单词", "背词", "英语"]), ("🏃", ["健身", "运动", "跑步", "锻炼"]), ("🌙", ["睡眠", "睡觉", "晚安"]),
            ("🧘", ["冥想", "呼吸", "放松"]), ("🍳", ["菜谱", "食谱", "做饭", "吃什么"]), ("🛒", ["购物", "买菜"]), ("✈️", ["旅行", "行程"]),
            ("🎨", ["画", "涂鸦", "配色"]), ("📝", ["笔记", "便签", "备忘"]), ("🧮", ["计算", "汇率", "换算"]), ("🎲", ["抽签", "骰子", "随机", "转盘"]),
            ("🐱", ["猫", "宠物", "狗"]), ("😊", ["心情", "情绪"]), ("💌", ["情书", "信"]), ("🌸", ["经期", "姨妈"]),
        ]
        for (e, words) in rules where words.contains(where: { t.name.localizedCaseInsensitiveContains($0) }) { return e }
        return String(t.name.prefix(1))
    }

    static func color(_ root: Int) -> RGB {
        let all = ["FF6B6B", "F59E0B", "10B981", "3B82F6", "8B5CF6", "EC4899", "14B8A6", "F97316", "6366F1", "84CC16"]
        return RGB(all[abs(root) % all.count]) ?? RGB(r: 0.2, g: 0.5, b: 1)
    }

    static func hex(_ c: Color) -> String {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(c).getRed(&r, green: &g, blue: &b, alpha: &a)
        let k = { (v: CGFloat) in Int((min(max(v, 0), 1) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", k(r), k(g), k(b))
    }
}

/// 作品详情里「更换图标」：Emoji、底色，或者用一张照片
struct IconEdit: View {
    @Environment(Home.self) private var home
    @Environment(\.dismiss) private var dismiss
    let thing: Thing
    @State private var mark: String
    @State private var color: Color
    @State private var photo: PhotosPickerItem?
    @State private var pic: String?          // 选好的照片（还没保存）
    @State private var reset = false         // 点了恢复默认（还没保存）
    @State private var loading = 0           // 第几次选照片：晚到的旧那张不要

    init(thing: Thing) {
        self.thing = thing
        _mark = State(initialValue: thing.icon?.hasPrefix("pic:") == true ? "" : AppGlyph.mark(thing))      // 用的是照片：框里空着
        _color = State(initialValue: (thing.tint.flatMap { RGB($0) } ?? AppGlyph.color(thing.root)).color)
    }

    private var sample: Thing {
        var t = thing
        if reset { t.icon = nil; t.tint = nil; return t }
        if let pic { t.icon = "pic:" + pic; t.tint = AppGlyph.hex(color); return t }
        let m = mark.trimmingCharacters(in: .whitespaces)
        t.icon = m.isEmpty ? (thing.icon?.hasPrefix("pic:") == true ? thing.icon : nil) : m      // 没输新的：照片图标留着
        t.tint = AppGlyph.hex(color)
        return t
    }

    var body: some View {
        NavigationStack {
            Form {
                Section { AppGlyph(thing: sample, side: 96).frame(maxWidth: .infinity).padding(.vertical, 8) }.listRowBackground(Color.clear)
                Section {
                    TextField("图标", text: $mark, prompt: Text("输入一个 Emoji，例如 💧"))
                        .onChange(of: mark) { _, v in
                            if v.count > 1 { mark = String(v.suffix(1)) }      // 只留一个（新输入的那个）
                            if !mark.isEmpty { pic = nil; reset = false; loading += 1 }
                        }
                    ColorPicker("底色", selection: Binding { color } set: { color = $0; reset = false }, supportsOpacity: false)
                } footer: { Text("也可以让 AI 帮你换图标。") }
                Section {
                    PhotosPicker(selection: $photo, matching: .images) { Label("选择照片", systemImage: "photo") }
                    if thing.icon != nil || thing.tint != nil || pic != nil {
                        Button("恢复默认图标", systemImage: "arrow.counterclockwise") { loading += 1; mark = ""; pic = nil; reset = true }
                    }
                }
            }
            .modifier(Floor())
            .navigationTitle("更换图标").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消", role: .cancel) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { home.setIcon(thing.root, icon: sample.icon, tint: sample.tint); dismiss() }
                }
            }
            .onChange(of: photo) { _, item in
                guard let item else { return }
                loading += 1
                let mine = loading
                Task {
                    if let d = try? await item.loadTransferable(type: Data.self), let small = await Task.detached(operation: { Home.slim(d, side: 512) }).value,
                       mine == loading, let name = home.keepPicture(small) {
                        pic = name; reset = false; mark = ""
                    }
                    photo = nil
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

extension Home {
    /// 换图标：这个应用的每一版都换（退回旧版也还是这个图标）
    func setIcon(_ root: Int, icon: String?, tint: String?) {
        _ = keepThings { all in
            for i in all.indices where all[i].root == root { all[i].icon = icon; all[i].tint = tint }
        }
    }
}
