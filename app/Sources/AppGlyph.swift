import SwiftUI
import PhotosUI

/// 应用自己的图标：跟整个 App 一样的线条图标，放在主题色的浅底上（自己挑的颜色、照片也行）。
/// AI 做应用时会挑一个；没挑的按名字猜一个，猜不到写名字头一个字
struct AppGlyph: View {
    @Environment(Home.self) private var home
    @Environment(\.paint) private var paint
    let thing: Thing
    var side: CGFloat = 60

    var body: some View {
        let own = thing.tint.flatMap { RGB($0) }      // 自己挑过颜色的照挑的来；没挑过就是单色（深色模式白、浅色模式黑）
        let c = own?.clear(on: [paint.ground[1]], 1.6) ?? paint.ink      // 挑的颜色跟底几乎一样（白图标遇上白底）：压深、提亮一点，不然就没了
        let m = AppGlyph.mark(thing)
        let pic = thing.icon.flatMap { n in n.hasPrefix("pic:") ? home.picture(String(n.dropFirst(4))).flatMap { UIImage(data: $0) } : nil }
        let plate = pic == nil && paint.surface != "native"      // 选了卡片材质（浮雕、霓虹……）：所有图标底都跟卡片一样，挑过的颜色留在图标上
        ZStack {
            if let img = pic {
                Image(uiImage: img).resizable().scaledToFill()
            } else {
                if !plate { c.color.opacity(own == nil ? 0.09 : 0.14) }
                if AppGlyph.isSymbol(m) {
                    Image(systemName: m).font(.system(size: side * 0.42, weight: .regular)).foregroundStyle(c.color)
                } else if AppGlyph.isEmoji(m) {
                    Text(m).font(.system(size: side * 0.48))      // 以前挑过的 Emoji：照旧
                } else {
                    Text(m).font(.system(size: side * 0.4, weight: .medium)).foregroundStyle(c.color)
                }
            }
        }
        .frame(width: side, height: side)
        .clipShape(.rect(cornerRadius: side * 0.23, style: .continuous))
        .background { if plate { SurfaceFill(shape: RoundedRectangle(cornerRadius: side * 0.23, style: .continuous), dense: side < 50 || paint.surface == "neon").environment(\.neonSlot, thing.root).environment(\.frosted, false) } }      // 画在裁切外面：影子不被切掉
        .accessibilityHidden(true)
    }

    static func isEmoji(_ s: String) -> Bool { s.unicodeScalars.contains { $0.properties.isEmojiPresentation || ($0.properties.isEmoji && $0.value > 0x2000) } }
    static func isSymbol(_ s: String) -> Bool { s.count > 1 && s.allSatisfy { $0.isASCII } && UIImage(systemName: s) != nil }

    /// 按名字猜图标用的：关键词 → 线条图标
    static let guesses: [(String, [String])] = [
        ("yensign.circle", ["记账", "账本", "花销", "存钱", "预算", "budget", "expense", "spending", "savings", "ledger"]), ("book.closed", ["日记", "手账", "diary", "journal"]), ("checklist", ["待办", "清单", "任务", "todo", "to-do", "checklist", "task"]),
        ("hourglass", ["倒数", "倒计时", "纪念日", "countdown", "anniversary"]), ("timer", ["计时", "番茄", "秒表", "timer", "pomodoro", "stopwatch"]), ("drop", ["喝水", "water", "hydration"]), ("cloud.sun", ["天气", "weather"]),
        ("calendar", ["打卡", "习惯", "日历", "课表", "habit", "calendar", "schedule", "timetable"]), ("checkerboard.rectangle", ["棋", "chess", "checkers", "gomoku"]), ("gamecontroller", ["游戏", "闯关", "消除", "跑酷", "game", "puzzle"]),
        ("music.note", ["音乐", "歌", "节拍", "music", "song", "rhythm", "metronome"]), ("books.vertical", ["读书", "书单", "阅读", "reading", "books", "bookshelf"]), ("character.book.closed", ["单词", "背词", "英语", "vocab", "flashcard", "english"]),
        ("figure.run", ["健身", "运动", "跑步", "锻炼", "fitness", "workout", "exercise", "running"]), ("moon.zzz", ["睡眠", "睡觉", "晚安", "sleep", "bedtime", "good night"]), ("wind", ["冥想", "呼吸", "放松", "meditation", "breathing", "relax"]),
        ("fork.knife", ["菜谱", "食谱", "做饭", "吃什么", "recipe", "cooking", "meal"]), ("cart", ["购物", "买菜", "shopping", "grocery", "groceries"]), ("airplane", ["旅行", "行程", "travel", "trip", "itinerary"]),
        ("paintpalette", ["画", "涂鸦", "配色", "drawing", "paint", "doodle", "palette"]), ("note.text", ["笔记", "便签", "备忘", "note", "memo"]), ("function", ["计算", "汇率", "换算", "calculator", "currency", "converter"]),
        ("dice", ["抽签", "骰子", "随机", "转盘", "dice", "random", "spinner", "roulette"]), ("pawprint", ["猫", "宠物", "狗", "pets", "kitten", "puppy"]), ("face.smiling", ["心情", "情绪", "mood", "emotion", "feeling"]),
        ("envelope", ["情书", "信", "love letter", "letter"]), ("drop.circle", ["经期", "姨妈", "period", "menstrual"]),
    ]

    /// 图标上画什么：自己挑的；没挑就按名字猜一个；猜不到用名字第一个字
    static func mark(_ t: Thing) -> String {
        if let i = t.icon, !i.isEmpty, !i.hasPrefix("pic:") { return i }
        for (sym, words) in guesses where words.contains(where: { t.name.localizedCaseInsensitiveContains($0) }) { return sym }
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

/// 作品详情里「更换图标」：挑一个线条图标、换颜色，或者用一张照片。都是草稿，点「保存」才算
struct IconEdit: View {
    @Environment(Home.self) private var home
    @Environment(\.paint) private var paint
    @Environment(\.dismiss) private var dismiss
    let thing: Thing
    @State private var mark: String
    @State private var color: Color?
    @State private var photo: PhotosPickerItem?
    @State private var pic: String?          // 选好的照片（还没保存）
    @State private var loading = 0           // 第几次选照片：晚到的旧那张不要

    init(thing: Thing) {
        self.thing = thing
        _mark = State(initialValue: thing.icon?.hasPrefix("pic:") == true ? "" : AppGlyph.mark(thing))
        _color = State(initialValue: thing.tint.flatMap { RGB($0) }?.color)
    }

    private static let symbols = Array(Set(AppGlyph.guesses.map(\.0))).sorted() + ["heart", "star", "sparkles", "leaf", "flame", "bolt", "house", "camera", "photo", "map", "graduationcap", "briefcase"]

    private var sample: Thing {
        var t = thing
        if let pic { t.icon = "pic:" + pic } else { t.icon = mark.isEmpty ? (thing.icon?.hasPrefix("pic:") == true ? thing.icon : nil) : mark }
        t.tint = color.map(AppGlyph.hex)
        return t
    }

    var body: some View {
        NavigationStack {
            Form {
              Group {
                Section { AppGlyph(thing: sample, side: 88).frame(maxWidth: .infinity).padding(.vertical, 8) }.listRowBackground(Color.clear)
                Section(header: Text("图标").head()) {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 6), spacing: 14) {
                        ForEach(IconEdit.symbols, id: \.self) { s in
                            Button { mark = s; pic = nil; loading += 1 } label: {
                                Image(systemName: s).font(.ui(.title3)).frame(width: 40, height: 40)
                                    .foregroundStyle(mark == s && pic == nil ? (color.flatMap { RGB($0) } ?? paint.accent).mark.color : (color.flatMap { RGB($0) }?.clear(on: [paint.ground[1]], 1.6).color ?? paint.accent.color))
                                    .background(mark == s && pic == nil ? (color ?? paint.accent.color) : Color.clear, in: .rect(cornerRadius: 10))
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(s)
                            .accessibilityAddTraits(mark == s && pic == nil ? .isSelected : [])
                        }
                    }
                    .padding(.vertical, 4)
                }
                Section {
                    ColorPicker("颜色", selection: Binding { color ?? paint.accent.color } set: { color = $0 }, supportsOpacity: false)
                    if color != nil { Button("跟随主题色") { color = nil } }
                }
                Section {
                    PhotosPicker(selection: $photo, matching: .images) { Label("选择照片", systemImage: "photo") }
                    Button("恢复默认图标", systemImage: "arrow.counterclockwise") {
                        loading += 1; pic = nil; color = nil
                        mark = AppGlyph.mark(Thing(id: thing.id, root: thing.root, name: thing.name, scene: thing.scene, date: thing.date))
                    }
                } footer: { Text("也可以让 AI 为你更换图标。").foot() }
              }
              .themedRow()      // 行底跟着「表面」走
            }
            .modifier(Floor())
            .navigationTitle("更换图标").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消", role: .cancel) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        let s = sample
                        let auto = AppGlyph.mark(Thing(id: thing.id, root: thing.root, name: thing.name, scene: thing.scene, date: thing.date))
                        home.setIcon(thing.root, icon: s.icon == auto ? nil : s.icon, tint: s.tint)      // 跟猜的一样：不记，名字改了还能跟着猜
                        dismiss()
                    }
                }
            }
            .onChange(of: photo) { _, item in
                guard let item else { return }
                loading += 1
                let mine = loading
                Task {
                    if let d = try? await item.loadTransferable(type: Data.self), let small = await Task.detached(operation: { Home.slim(d, side: 512) }).value,
                       mine == loading, let name = home.keepPicture(small) {
                        pic = name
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
