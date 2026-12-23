import SwiftUI

/// 标签版底下那一排：自己画的，没有底板，跟页面的底融在一起。
/// 轻点换页；按住左右滑，选中的那块跟着手指走，头顶冒名字，上面的页面先暗下去——
/// 停在原来那个标签上页面还在，滑到别的标签换成空底加一个淡淡的大图标（滑的时候不去开页面，所以不卡），松手才真的换过去
struct TabStrip: View {
    @Environment(\.paint) private var paint
    @Environment(\.groundBehind) private var groundBehind
    @Environment(Home.self) private var home
    @Binding var tab: Int
    @Binding var hover: Int?      // 按着的时候停在哪个标签上（没按是 nil）
    @Binding var pull: CGFloat      // 手指从按下的地方滑出去多远（一格算 1，往右为正）：上面的页面跟着往反方向淡出去
    @State private var width: CGFloat = 0
    @State private var finger: CGFloat?      // 手指的横坐标
    @GestureState private var pressing = false      // 手还按着：手势被系统打断（来电、下拉通知）时它自己回到 false，好把状态收干净

    static let items: [(name: String, icon: String)] = [("首页", "house"), ("对话", "bubble.left.and.bubble.right"), ("作品", "square.grid.2x2")]
    static let keys = ["home", "chats", "works"]      // 换成自己图片时用的名字

    private var slot: CGFloat { width / CGFloat(TabStrip.items.count) }
    private func index(_ x: CGFloat) -> Int { min(max(Int(x / max(slot, 1)), 0), TabStrip.items.count - 1) }

    var body: some View {
        let now = hover ?? tab
        let center = finger.map { min(max($0, slot / 2), width - slot / 2) } ?? (CGFloat(now) + 0.5) * slot
        ZStack(alignment: .topLeading) {
            Capsule().fill(paint.ink.color.opacity(paint.dark ? 0.16 : 0.08))
                .frame(width: finger == nil ? 68 : 76, height: 40)
                .position(x: center, y: 22)
            HStack(spacing: 0) {
                ForEach(TabStrip.items.indices, id: \.self) { i in
                    let on = i == now, dot = i == 1 && tab != 1 && home.unseenChats > 0      // 有没看过的新消息：图标右上角一个点（已经在这一页的，列表上看得到）
                    Group {
                        if let pic = paint.icons[TabStrip.keys[i]] {
                            ButtonPic(name: pic, side: 28).opacity(on ? 1 : 0.55).scaleEffect(on ? 1.08 : 1)      // 换成自己的图：选中的亮一点、大一点
                        } else {
                            Image(systemName: TabStrip.items[i].icon + (on ? ".fill" : ""))
                                .font(.system(size: 19, weight: .medium))
                                .foregroundStyle(paint.ink.color.opacity(on ? 1 : 0.5))
                        }
                    }
                        .overlay { if dot { Circle().fill(paint.accent.color).frame(width: 8, height: 8).offset(x: 15, y: -11) } }
                        .frame(maxWidth: .infinity).frame(height: 44)
                        .contentShape(.rect)
                        .accessibilityElement()
                        .accessibilityValue(dot ? String(localized: "未读") : "")
                        .accessibilityLabel(String(localized: String.LocalizationValue(TabStrip.items[i].name)))
                        .accessibilityAddTraits(i == tab ? [.isButton, .isSelected] : .isButton)
                        .accessibilityAction { tab = i }
                        .accessibilityIdentifier("标签." + TabStrip.items[i].name)
                }
            }
        }
        .frame(height: 44)
        .overlay(alignment: .topLeading) {
            if finger != nil {      // 按着的时候头顶冒名字
                Text(LocalizedStringKey(TabStrip.items[now].name))
                    .font(.ui(.footnote).weight(.semibold))
                    .foregroundStyle(paint.ground[1].color)
                    .padding(.horizontal, 12).padding(.vertical, 5)
                    .background(paint.ink.color.opacity(0.88), in: .capsule)
                    .fixedSize()
                    .position(x: center, y: -20)
                    .transition(.opacity)
                    .allowsHitTesting(false)
            }
        }
        .contentShape(.rect)
        .gesture(
            DragGesture(minimumDistance: 0)
                .updating($pressing) { _, state, _ in state = true }
                .onChanged { v in
                    if finger == nil { withAnimation(Motion.pick(Motion.fade)) { finger = v.location.x } } else { finger = v.location.x }
                    pull = min(max((v.location.x - v.startLocation.x) / max(slot, 1), -1), 1)
                    let i = index(v.location.x)
                    if hover != i {
                        hover = i
                        if home.look.haptics != false { Home.buzz("light") }
                    }
                }
                .onEnded { v in
                    let i = index(v.location.x)
                    let away = abs(v.translation.height) > 50      // 往上划走了：不算换页
                    withAnimation(Motion.pick(Motion.layout)) {
                        if !away { tab = i }
                        finger = nil
                        hover = nil
                        pull = 0
                    }
                }
        )
        .onChange(of: pressing) { _, now in
            if !now, finger != nil || hover != nil || pull != 0 { withAnimation(Motion.pick(Motion.layout)) { finger = nil; hover = nil; pull = 0 } }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .frame(maxWidth: 480)
        .padding(.horizontal, 28).padding(.top, 8).padding(.bottom, 2)
        .frame(maxWidth: .infinity)
        .background { if groundBehind { glassFade } else { fade } }
    }

    /// iPad 分栏：底下这一排在玻璃上，垫一层同样的磨砂、从上往下渐渐变实，不另起一截颜色
    private var glassFade: some View {
        Rectangle().fill(.ultraThinMaterial)
            .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.4)], startPoint: .top, endPoint: .bottom))
            .ignoresSafeArea(edges: .bottom)
            .allowsHitTesting(false)
    }

    /// 底下那一截：跟页面的底同一个颜色，从上往下慢慢变实（内容滚到下面不压着图标，也看不出有一块板子）
    private var fade: some View {
        let c = paint.ground[2].color
        // 没放照片的页面：到图标那么高就基本盖实了，不然列表最后一行的字跟图标叠在一起。放了照片的：慢一点、淡一点，照片还看得见
        let stops: [Gradient.Stop] = paint.photo == nil
            ? [.init(color: c.opacity(0), location: 0), .init(color: c.opacity(0.6), location: 0.1), .init(color: c.opacity(0.97), location: 0.22)]
            : [.init(color: c.opacity(0), location: 0), .init(color: c.opacity(0.82), location: 0.5)]
        return LinearGradient(stops: stops, startPoint: .top, endPoint: .bottom)
            .ignoresSafeArea(edges: .bottom)
            .allowsHitTesting(false)
    }
}

/// 按着底下那一排的时候盖在页面上的：整页暗一层；滑到别的标签，那个标签的大图标从手指那边淡进来
/// （原来那页的内容自己跟着手指往反方向淡出去，见 TabSlide）
struct TabGhost: View {
    @Environment(\.paint) private var paint
    @Environment(\.accessibilityReduceMotion) private var still
    let tab: Int
    let hover: Int
    var pull: CGFloat = 0

    var body: some View {
        let k = min(abs(pull), 1)
        ZStack {
            Color.black.opacity(paint.dark ? 0.35 : 0.16).ignoresSafeArea()
            if hover != tab {
                Image(systemName: TabStrip.items[hover].icon + ".fill")
                    .font(.system(size: 54, weight: .regular))
                    .foregroundStyle(paint.ink.color.opacity(0.22))
                    .opacity(0.3 + 0.7 * k)
                    .offset(x: still ? 0 : (hover > tab ? 1 : -1) * (1 - k) * 48)      // 从那个标签所在的一边进来（不看手指往哪拖，回拖时不跳）
            }
        }
        .accessibilityHidden(true)
    }
}

extension EnvironmentValues {
    /// 按着底下那一排滑出去多远（一格算 1，往右为正；没按是 0）
    @Entry var tabPull: CGFloat = 0
}

/// 三个标签的第一页挂上它：按着底下那一排往右滑，页面上的东西跟着往左淡出去（往左滑就往右）；滑回来又回来。
/// 只动内容，不动页面的底（照片跟着挪会出重影）
struct TabSlide: ViewModifier {
    @Environment(\.tabPull) private var pull
    @Environment(\.accessibilityReduceMotion) private var still
    func body(content: Content) -> some View {
        content
            .offset(x: still ? 0 : -pull * 44)
            .opacity(1 - min(abs(pull), 1) * 0.9)
    }
}

extension TabGhost {
    /// 盖着也不挡手：万一没收掉，页面照样能点
    func passThrough() -> some View { allowsHitTesting(false) }
}

/// 底下那一排待的地方。键盘开着就让开，不然它跟输入框一起挤在键盘上面。
/// 键盘的开关自己听：放在最外面听，标签页里头不一定跟着重画
struct StripSeat<Strip: View>: View {
    let on: Bool
    let drop: () -> Void      // 键盘把它顶掉的时候，正按着滑的那一下也作废（不然页面停在淡出去的样子）
    @ViewBuilder let strip: () -> Strip
    @State private var keys = false

    var body: some View {
        VStack(spacing: 0) {
            Color.clear.frame(height: 0)      // 空着也留一条：不然收起以后听不到键盘落下
            if on, !keys { strip() }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
            drop()
            withAnimation(Motion.pick(Motion.fade)) { keys = true }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in withAnimation(Motion.pick(Motion.fade)) { keys = false } }
    }
}
