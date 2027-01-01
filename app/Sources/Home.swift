import SwiftUI
import AVFoundation
import UserNotifications

@Observable final class Bubble: Identifiable {
    let id: UUID
    let mine: Bool
    var text: String
    var trouble: Trouble?
    var acts: [Act] = []                       // 说完这句动的手
    var up = true         // 这句话浮上来了没有
    var thought = ""      // 这一回它想了什么、做了什么
    var usage: Usage?     // 这一回用了多少 token（几次请求加起来）
    @ObservationIgnored var model = ""
    @ObservationIgnored var base = ""
    var doing = ""        // 正在动哪只手
    @ObservationIgnored var raw = ""           // 服务商发来的原样
    @ObservationIgnored var by = ""            // 是谁发的
    @ObservationIgnored var memo = ""          // 她这句发出去时贴的记忆
    @ObservationIgnored var memoBy = ""        // 替哪个 AI 翻的（群里各家不共用）
    @ObservationIgnored var memoAt = 0         // 贴的时候忘掉过几次
    @ObservationIgnored var searched = false   // 它这句自己联网搜过
    var sources: [Source] = []                 // 它标出来的网页出处：回复底下那行「来源」
    @ObservationIgnored var ears: [String] = []      // 群聊：说这句时在场的有谁（之后拉进来、请出去都不变）
    var pictures: [String] = []                // 带的图（pictures/ 里的文件名）
    var files: [String] = []                   // 带的文件（「资料」里的文件名）
    @ObservationIgnored var fileIDs: [String] = []      // 它们的编号，一一对着；以前发的没有
    var meme = ""                              // 发的是一张表情（表情包库里的编号）
    var marks: [FaceMark] = []                 // 对方给这句（AI 说的）贴的表情
    var gave: FaceNote?                         // AI 这段回复给对方哪句贴了什么（跟着回复走：删了、重新说，贴的也跟着没）
    @ObservationIgnored var felt: [FaceNote] = []      // 跟着这句告诉 AI 的：这之前给它哪句贴了什么
    @ObservationIgnored var sight = ""         // 手机从图里认出的字
    @ObservationIgnored var at: Date?          // 什么时候说的
    @ObservationIgnored var when = ""          // 说的时候按当时的时区写好的时间（以后原样带，换时区也不变）
    var quote: String?                          // 她引用的那句（谁说的：开头写着）
    @ObservationIgnored var quoteOf: UUID?      // 引用的是哪一句
    var edited = false                          // 她改过这句（AI 的话被她改了，AI 会知道）
    var versions: [String] = []                 // 「重新说」以后，以前那几版也留着（连同现在这版）
    var pick = 0                                // 现在用的是第几版
    @ObservationIgnored var faces: [FaceSet] = [] // 每一版各自贴的表情（现在这版的以 marks、gave 为准）
    /// 跟 versions 一样多，现在这版的填进去
    var allFaces: [FaceSet] {
        let n = max(versions.count, 1)
        var f = Array((faces + Array(repeating: FaceSet(), count: max(n - faces.count, 0))).prefix(n))
        f[f.indices.contains(pick) ? pick : n - 1] = FaceSet(marks: marks, gave: gave, sources: sources.isEmpty ? nil : sources)
        return f
    }
    @ObservationIgnored var kin: [UUID] = []    // 最新那版分了几段说：前面那几段是哪几句
    @ObservationIgnored var who = ""            // 群聊里是哪一家说的
    var called = false                          // 在语音通话里说的
    var cue = false                             // 不是她说的：新家替 AI 起的头（约好的回聊接通时），显示成一行说明
    @ObservationIgnored var tone = ""           // 通话里手机听出的语气（跟她平时比），只附这一句
    var log = ""                                // 通话记录小气泡：「通话时长 03:12」「已取消」「未接通」；这种 text 是空的，不发给 AI
    var voice = ""                              // 她发的语音条（voices/ 里的文件名）；text 是手机转出来的字
    var seconds = 0.0
    var hearing = false                         // 语音条还在转字
    @ObservationIgnored var far = false         // 在别的设备上说的，同步过来的
    @ObservationIgnored var hid: String?        // 正文是别的设备合好的、盖过字的（见 Page.Line.hid）
    @ObservationIgnored var kb = ""             // 这一回她提到关键词带上的知识库条目（不存：只跟着这一回）
    var gate = false                            // 群里补话的：第一行先写 SAY 或 PASS，那行不给人看
    /// 给人看的字：补话的那行 SAY / PASS 藏起来
    var shown: String { gate ? Crowd.strip(text) : text }
    init(id: UUID = UUID(), mine: Bool, text: String = "") { self.id = id; self.mine = mine; self.text = text }

    /// 存着的一句，摆出来
    convenience init(_ l: Page.Line) {
        self.init(id: l.id, mine: l.mine, text: l.text)
        // 存着的步骤没有结果：做到那儿 App 被关掉了，不能打勾
        acts = (l.acts ?? []).map { a in var a = a; if a.result.isEmpty { a.result = Act.lost }; return a }
        (raw, by) = (l.raw ?? "", l.by ?? "")
        trouble = l.trouble.map { .other($0) }
        thought = l.thought ?? ""
        (usage, model, base) = (l.usage, l.model ?? "", l.base ?? "")
        (memo, memoAt, memoBy, searched) = (l.memo ?? "", l.memoAt ?? 0, l.memoBy ?? "", l.searched ?? false)
        (pictures, sight, at) = (l.pictures ?? [], l.sight ?? "", l.at)
        (files, fileIDs) = (l.files ?? [], l.fileIDs ?? [])
        sources = l.sources ?? []
        meme = l.meme ?? ""
        (marks, gave, felt) = (l.marks ?? [], l.gave, l.felt ?? [])
        when = l.when ?? (l.at.map(Home.stamp) ?? "")
        (quote, quoteOf, ears) = (l.quote, l.quoteOf, l.ears ?? [])
        (edited, versions, pick) = (l.edited ?? false, l.versions ?? [], l.pick ?? 0)
        kin = l.kin ?? []
        faces = l.faces ?? []
        who = l.who ?? ""
        called = l.call ?? false
        cue = l.cue ?? false
        log = l.log ?? ""
        (voice, seconds) = (l.voice ?? "", l.seconds ?? 0)
        (far, hid) = (l.far ?? false, l.hid)
    }
    var empty: Bool { text.isEmpty && acts.isEmpty && pictures.isEmpty && files.isEmpty && meme.isEmpty && voice.isEmpty && gave == nil }
    /// Claude 在官方那边搜到一半停了一下，还一个字没说：没什么可看的，可下一次要原样带回去，它才接得上
    var halfway: Bool { !mine && empty && !raw.isEmpty }
    /// 只贴了个表情、没说话的那一回：不占一行
    var nod: Bool { gave != nil && text.isEmpty && acts.isEmpty && trouble == nil && thought.isEmpty }
    func key(_ a: Act) -> String { id.uuidString + a.id }
    /// 人看得见的一条消息：有字、有图（画的也算）、有文件、有表情、有语音。只动了手没说话的那几段不算（多选时不单独给它一个圈）
    var solid: Bool { !shown.isEmpty || !pictures.isEmpty || !files.isEmpty || !meme.isEmpty || !voice.isEmpty || acts.contains { $0.meme != nil || $0.name == "draw" && $0.shot != nil } }
}

@Observable final class Home {
    private(set) var id = UUID()
    var bubbles: [Bubble] = []
    private(set) var top = 0         // 画面上从第几句画起（再前面的翻上去再画）
    @ObservationIgnored private var view: (was: (Int, Int?), now: (Int, Int?))?      // 删之前、删之后画到哪（撤销时还原）
    @ObservationIgnored var hopping: UUID?      // 正要跳到哪一句（还没滚过去）
    var selecting: Passage?                     // 正在选哪一段里的字：跟 lineEdit 一样挂在最外层
    var lineEdit: Bubble?                       // 正在改哪一条消息：编辑页挂在最外层，转屏、拉窗口把聊天页换掉时它还在
    // iPad 转屏、拉窗口跨过分栏那条线，聊天页会重建一个。这几样让新的那个接得上
    @ObservationIgnored var inputOn = false     // 输入框里正打着字
    @ObservationIgnored var refocus: Date?      // 刚重建：把光标放回输入框
    @ObservationIgnored var atEnd = true        // 聊天正停在最底下
    @ObservationIgnored var inView: [UUID] = []   // 屏幕上看得见的是哪几句
    private(set) var foot: Int?      // 画到第几句为止（不含）。nil 是一直到最后；跳到以前某一句时，后面隔太远的先不画
    private(set) var skip = 0      // 再早的还有几截没拿出来（bubbles 是从第 skip 截起的）
    @ObservationIgnored private(set) var parts: [Page.Part] = []      // 早的那几截
    @ObservationIgnored var tidying: Task<Pressed?, Never>?      // 正在后台压前情提要
    @ObservationIgnored var tidyStuck = false      // 后台压过一次没成：这段先不再试，等真装不下了再压
    @ObservationIgnored var squeezeWait: (until: Date, by: String)?      // 发之前压过一次没成：到这个时候以前，这个模型不再试，不然每说一句都多等一回、多花一次
    private(set) var entries: [Entry]
    private(set) var minds: [Mind]
    private(set) var using: String
    private(set) var writing = false
    private(set) var head: Bubble?      // 正在答的这一回，从哪句开始的
    private(set) var looks: [Look]      // 换过的样子，最后一个是现在的
    @ObservationIgnored private var noted: Look?      // 上一回存盘时的样子：看这回动了哪一页的装饰
    var themes: [Look] = []             // 自己的主题：起了名字的样子，单独存着（不靠上面那三十条历史，换得再多也不丢）
    private(set) var worn = ""          // 现在这样是哪次动手换的
    var connecting: Provider?      // 正在接哪一家
    var site: Provider?            // 小帮手替人打开了哪一家的官网
    var helping = false            // 小帮手正在说
    var helperTrouble: String?     // 小帮手替人接时上一次报的错
    var spent = 0                  // 记了一笔用量，用量页跟着刷新
    var consentVersion = 0         // 允许、撤回过：卡片和工具页跟着变
    var covers = 0                 // 小应用的封面重拍过几回：卡片跟着换
    @ObservationIgnored var shooting: [Int: Task<Void, Never>] = [:]      // 正在重拍封面的
    @ObservationIgnored var shotLine: Task<Void, Never>?      // 排在最后的那张：一张一张拍
    @ObservationIgnored var glancing: Task<Void, Never>?      // 等着补交给小组件的那一回
    var undoNote: String?          // 撤销没成的原因
    var asking = false             // 正问着「允许将内容发送给……」
    var roads = 0                  // 小帮手替人填过代理，接入页要重新读
    var helperBroken = false       // 模型装不起来：这次打开先不用它
    @ObservationIgnored var helperTask: Task<Void, Never>?
    var choosing = false           // 正在挑接哪一家
    @ObservationIgnored var vault: Vault?      // 锁着屏在后台醒来时打不开：解锁回到前台再开（wakeVault）
    @ObservationIgnored var saidIndex: SaidIndex?      // 以前原话的目录，用 echoes() 拿
    @ObservationIgnored var freshening = false
    @ObservationIgnored var drawModels: [String: [String]] = [:]      // 各家能画图的型号，问过一次的
    @ObservationIgnored var unsavedAt = Date.distantPast      // 上回说「聊天未能保存」的时候：别每存一次说一遍
    @ObservationIgnored var drawLeft: [String: URL] = Home.leftKept { didSet { Home.leftKept = drawLeft } }      // 画好了（钱花了）没下载下来的：哪段对话|画什么 → 图在哪
    @ObservationIgnored var drawKept: [String: Data] = [:]      // 画好了（钱花了）、手机没空间没存下的：腾出地方接着存
    @ObservationIgnored var drawTries: [UUID: Int] = [:]      // 对方这句话已经让画了几张（发出去就算，不管成没成）
    var vaultTrouble: String?          // 记忆库出的事
    var memoryVersion = 0              // 记忆变了，记忆页重新拿
    @ObservationIgnored var epoch = 0      // 记忆改过几次：之前翻出来的作废
    @ObservationIgnored var stamped: [String: Int] = [:]
    @ObservationIgnored var seen: [String: [Grant]] = [:]
    /// 「允许 AI 使用工具」关了，换样子也一起不给
    var toolsOff: Set<Part> { off.contains(.make) ? off.union([.look]) : off }
    @ObservationIgnored var pageEntry = ""      // 接入页第二格眼下填的（小帮手替人接时用这个，不往别处发密钥）      // 这次读到私人原文的那一下：读的是哪一份、给的哪个 AI      // 每次翻记忆、记东西时是第几次
    @ObservationIgnored var turn: (chat: UUID, lines: [(id: UUID, mine: Bool, text: String)])?      // 这一回答的是哪段聊天、她说了哪几句
    private(set) var off: Set<Part>      // 关掉的
    private(set) var gripsOff: Set<Grip>  // 总开关开着、里面单独关掉的
    var switching = false          // 正在看开关
    var recalling = false          // 正在看记忆
    @ObservationIgnored var recallFocus = ""      // 打开记忆时先找这一条（点了「已保存到记忆」）
    @ObservationIgnored var recallAI: String?     // 打开记忆时直接看这个 AI 的「关于它」
    var orphan = false             // 眼前这段单聊的 AI 已经断开（不让别的 AI 接着这段说）
    var toast: String?             // 底下一闪而过的一句（已拷贝）
    var toastOK = false            // 办成了的打勾，没办成、要等等的是叹号
    var layers: [UUID] = []        // 现在盖着的弹页（见 ToastLayer），最后一个在最上面：提示出在那一层，没有就出在主页面
    @ObservationIgnored var toastID = UUID()
    var halted: Set<UUID> = []      // 转字的时候点了停：这几条转好了不接着答
    @ObservationIgnored var renaming: Task<Void, Never>?      // 改了名，正给排着的提醒换标题：一回一回来
    private(set) var tweaking = false      // 正在自己调样子
    var bit: Bit?                  // 自己调的时候，正在调哪一块
    var styling = false            // 聊天里点了「手动调整」：把外观页升上来
    @ObservationIgnored private var beforeWorn = ""      // 进来调之前，是哪次动手换的
    @ObservationIgnored private var pushed = false       // 这次调已经在换过的样子末尾占了一条
    private(set) var tweakSteps: [Look] = []             // 这次调的每一步之前的样子：撤销一步退一步
    private(set) var tweakOn: String? = "chat"           // 这次是在哪一页上点着改：chat、home、past、works；nil 是在主题页里改
    var tweakInChat: Bool { tweakOn == "chat" }
    var front = "home"                                    // 现在露在最前面的是哪一页（从设置进「在页面上改」时就改它）
    @ObservationIgnored var tweakWanted = false           // 跳到某一页以后是进「点着改」，不是进贴纸装饰
    private var unusedTweakInChat = true                  // 这次调是在聊天页上点着调（主题页里调的话，聊天页不进编辑样子）
    /// 聊天页正在被就地编辑（主题页开着时不算）
    var editingChat: Bool { tweaking && tweakOn == "chat" }
    /// 正在这一页上点着改
    func editing(_ page: String) -> Bool { tweaking && tweakOn == page }
    /// 已经定下的那些样子（不含正在调、还没点完成的那条）
    var savedLooks: [Look] { tweaking && pushed ? Array(looks.dropLast()) : looks }
    @ObservationIgnored private var tweakStart = Look()  // 进来时的样子：「还原本次更改」回到这儿
    @ObservationIgnored private var stepAt = Date.distantPast      // 拖着滑块那一阵只算一步
    var decorating: String?                               // 正在真页面上装饰哪一页
    var decorSteps: [Dress] = []             // 装饰时的每一步（撤销用，只记各页装饰和通话样式）
    @ObservationIgnored var decorStart: Look?
    @ObservationIgnored var decorPushed = false
    var pageAsk = 0                                       // 设置里点了「装饰某一页」：App 那边跳过去
    @ObservationIgnored var pageWanted = ""
    private(set) var things: [Thing]
    var playing: Thing?            // 正开着哪个小程序
    @ObservationIgnored private(set) var playNext: (thing: Thing, from: String?)?      // 等眼前这一页收好了再打开的小程序
    @ObservationIgnored var playUp = false      // 小程序那一页还在屏幕上：从弹出来到完全收好
    @ObservationIgnored private var playAt: ContinuousClock.Instant?      // 不看墙上的钟：手机时间往回调过也不受影响
    @ObservationIgnored private var playHop = 0      // 第几次等：计时只管自己那次
    /// 眼前这一页收好了再打开：一边收一边开，系统会不弹。没等到「收好了」的，过一会儿也开
    func playLater(_ t: Thing, from spot: String? = nil) {
        playNext = (t, spot)
        playHop += 1
        let mine = playHop
        Task { try? await Task.sleep(for: .seconds(1.5)); if mine == playHop, playNext != nil { playUp = false; playWaiting() } }
    }
    func playWaiting() {
        guard let n = playNext else { return }
        (playNext, zoomFrom, playing) = (nil, n.from, n.thing)
    }
    /// 点了一个小应用：打开它。上一个还在往下收，就等它收好；
    /// 能点到图标、说明上面没盖着东西，记录里却还写着开着一个，就是系统上次没把它弹出来：先清掉再开，不然记录没变化，怎么点都没反应
    func play(_ t: Thing, from spot: String? = nil) {
        if playing != nil, let a = playAt, ContinuousClock.now - a < .seconds(1) { return }      // 刚点过、正弹出来：连点两下不算
        playAt = ContinuousClock.now
        if playing == nil, playUp { playLater(t, from: spot); return }
        playNext = nil
        zoomFrom = spot
        guard playing != nil else { playing = t; return }
        playing = nil
        playHop += 1
        let mine = playHop
        Task { try? await Task.sleep(for: .milliseconds(200)); if mine == playHop, playing == nil { playing = t } }
    }
    /// 要去聊天了：开着的收起来，等着要开的也不开了
    func stopPlaying() { playHop += 1; playNext = nil; playing = nil }
    var mutedApp = false           // 开着的这个小程序定了到点提醒，可通知关着，响不了：在它那一页上说
    @ObservationIgnored var mutedTold = false      // 说过一次就行，不每按一下「开始」都说
    var unrungWhy: String?         // 小应用的提醒没排上，为什么
    @ObservationIgnored var unrung: Set<Int> = []      // 说过的那几个应用
    var unsavedApp: String?        // 开着的这个小程序，数据写不进手机：在它那一页上说
    var playFull = false           // 开着的游戏要全屏（藏起标题栏和状态栏）
    @ObservationIgnored var drafts: [String: String] = [:]      // 跑起来有错、还在改的
    @ObservationIgnored var dataRead: [String: Int] = [:]      // 哪个 AI 上回看某个应用的数据时，里面是什么样（指纹）：之后又变了，照旧的整份写回去会盖掉
    @ObservationIgnored var typedPictures: [UUID: [Data]] = [:]   // 每段对话里挑好还没发的图
    @ObservationIgnored var typedFiles: [UUID: [String]] = [:]    // 每段对话里挑好还没发的文件
    var memeTurn = 0                                               // 表情包库动过了（面板跟着重读）
    @ObservationIgnored var memeReading: Task<Void, Never>?      // 正在挨张给表情写描述
    var effortTurn = 0                                             // 思考强度改过了（胶囊的菜单跟着重画）
    @ObservationIgnored var memeFor: [String: String] = [:]       // AI 这一步发的是哪张表情
    @ObservationIgnored var typedQuotes: [UUID: (text: String, mine: Bool, of: UUID)] = [:]      // 每段对话里挂着的引用
    @ObservationIgnored var leftBlank: UUID?      // 刚离开的那段是新建了还没说话的：它的草稿也要留
    @ObservationIgnored var blankDraft: UUID?     // 新建了、写了一半没发就走开的那段：再点新建时接着写（见 Unsent）
    @ObservationIgnored var draftFiles: [String: [String: String]] = [:]      // 跑起来有错的那一版拆开的文件

    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored let shelf: Shelf
    @ObservationIgnored let stash: Stash          // 小程序存的数据
    @ObservationIgnored private let disk = DispatchQueue(label: "disk")      // 排着队在后台写
    @ObservationIgnored private var saved: [Page.Line] = []
    var recap: Recap?                            // 这段聊天的前情提要
    @ObservationIgnored var prompt: Int?         // 上一次发过去多少 token
    @ObservationIgnored var promptModel: String? // 那是哪个模型数的
    /// 忘掉过几次（记忆里撤回、忘掉）：以前贴过的记忆里可能有，就不再贴
    var forgets: Int {
        get { UserDefaults.standard.integer(forKey: "forgets") }
        set { UserDefaults.standard.set(newValue, forKey: "forgets"); memoEdits += 1 }
    }
    /// 记忆改过、忘过几次：贴在她那句上的记忆是哪一次翻的，对不上就不再贴（改正一条也算，前情提要不跟着作废）
    /// 以前没有这个数时，从 forgets 接着数，旧的贴法照样能接上缓存
    /// 换了一天：以前贴的记忆里可能有今天已经过期的，都不再贴（一天作废一次）
    func newDay() {
        if UserDefaults.standard.string(forKey: "memoDay") != Recall.day(.now) { UserDefaults.standard.set(Recall.day(.now), forKey: "memoDay"); memoEdits += 1 }
    }

    var memoEdits: Int {
        get { UserDefaults.standard.object(forKey: "memoEdits") as? Int ?? UserDefaults.standard.integer(forKey: "forgets") }
        set { UserDefaults.standard.set(newValue, forKey: "memoEdits") }
    }
    @ObservationIgnored private var savedRecap: (Recap?, Int?) = (nil, nil)
    var showingRecap = false
    @ObservationIgnored var zoomFrom: String?      // 刚点开的应用是从哪个图标、卡片点的（放大转场用）
    var goChat = 0                               // 从设置里点「自己调样子」：回到聊天页
    @ObservationIgnored var erased: Set<UUID> = []      // 这次打开以后删掉的句子：后台正在整理的那批里有它，也不记成记忆
    var lineTurn = 0                             // 来过新消息、改过、删过几回：列表上搜出来的跟着重搜
    var picking: Set<UUID>?                      // 正在挑几句分享（挑中的）
    @ObservationIgnored var jumpAt: Double?      // 要看的字在那句的几分之几：长长一条，跳到那儿，不是跳到正中间
    var jumpTo: UUID?                            // 搜到、按日子点到的那句：聊天页滚过去
    var finding = false                          // 开着「找聊过的」
    @ObservationIgnored var loadedTools: Set<String> = []   // 这段对话里 AI 已经拿过说明、用过的本事
    @ObservationIgnored var toolsOf: [UUID: Set<String>] = [:]      // 每段真带过哪些说明：切走再回来还一样，不用重读前面
    @ObservationIgnored var offered: Set<String>?           // 这一步请求里真带了说明的（没带的不让直接调）
    var removed: (chat: UUID, groups: [(at: Int, lines: [Bubble])], token: UUID)?      // 刚删的：几秒内能撤销
    @ObservationIgnored var held: [UNNotificationRequest] = []      // 刚删的话里先撤下的提醒，撤销时排回去
    @ObservationIgnored var heldWatches: [Watch] = []
    @ObservationIgnored var heldRecap: Recap?      // 删的那句在前情提要里、提要跟着作废了：撤销时放回来
    @ObservationIgnored var album: [UUID: [Album.Hit]] = [:]      // 每段对话在相册里找到过的：编号是第几个（只在这次打开 App 期间算数，别的对话用不了）
    @ObservationIgnored var sifting: Task<Void, Never>?      // 正在理刚聊完的那些
    @ObservationIgnored var siftNext: [UUID] = []             // 排着等理的
    @ObservationIgnored var siftRest: [UUID: Date] = [:]      // 没理成的那段：歇到什么时候
    @ObservationIgnored var siftMuddle: [String: Int] = [:]   // 没听懂几次了
    var jots: [Jot] = []                                      // AI 的手记
    @ObservationIgnored var jotStuck = false                  // 手记的文件读不懂又挪不开
    @ObservationIgnored var heldRings: [String: Ringer.Kept] = [:]
    var quoting: (text: String, mine: Bool, of: UUID)?     // 输入框上面正挂着要引用的那句
    var films: [Reel] = Reel.kept { didSet { Reel.kept = films } }      // 正在做的、没做成的视频
    @ObservationIgnored var filmSeen: [String: Date] = [:]      // 每段上回什么时候看的
    @ObservationIgnored var filmTries: [String: Int] = [:]
    @ObservationIgnored var filmLoading: Set<String> = []      // 正在下载的
    @ObservationIgnored var filmAsking: Set<String> = []      // 正在问做好了没有的
    @ObservationIgnored var filmSending = 0      // 交出去了、还没等到回信的
    var mediaBook: [UUID: Shots]?      // 各段对话里 AI 给的图（见 findMedia）。nil：还没翻过
    var inviting: String?              // 扫了电脑上的配对码进来的：打开「连接电脑」，邀请先填好
    var inviteWaiting: String?         // 刚扫来、还没打开那一页的：开着的页收好了再打开（见 App 的 invite）
    var mediaRoom = 300                // 先摆这么多张，翻到底再多摆三百
    @ObservationIgnored var ledgerKept: Ledger?      // 读进来的用量账本（见 ledger）
    var restoring = false               // 正从 iCloud 下备份
    var filmReady: Set<String> = []     // 那边做好了，正往手机上下
    var filmFull: Set<String> = []      // 手机满了存不下的
    var filmLost: Set<String> = []      // 那边不认这张单子的（多半换成了别的账号的密钥）
    @ObservationIgnored var brushing: Set<UUID> = []      // 哪几个泡泡正画着图、交着视频单子
    @ObservationIgnored let smalls: NSCache<NSString, UIImage> = { let c = NSCache<NSString, UIImage>(); c.totalCostLimit = 80_000_000; return c }()      // 解好的小图（见 small）
    @ObservationIgnored var filming: Task<Void, Never>?      // 隔一会儿去看一眼做好了没有
    var filesVersion = 0                         // 带出去的文件变了，作品页跟着刷新
    var lookAsk: Mind?                           // 正在问要不要借它看图
    @ObservationIgnored var lookAnswer: CheckedContinuation<Bool, Never>?
    @ObservationIgnored var sighting = false             // 手机正在旁边认图里的字
    @ObservationIgnored var lookOdd: Set<UUID> = []      // 哪几条的图，借来看的那家不收
    @ObservationIgnored var lookDeclined: Set<String> = []      // 这次打开 app 里说过不借的
    var helpAsk: HelpAsk?                        // 正在问要不要让它找别家帮忙
    @ObservationIgnored var helpAnswer: CheckedContinuation<Bool, Never>?
    @ObservationIgnored var helpDeclined: Set<String> = []      // 这次打开 app 里说过不让问的
    var members: [String] = []                   // 群聊：这段里有哪几家（两家以上才算群）
    var groupName: String?                       // 群聊：起的名字
    var calling = false                          // 正在语音通话
    @ObservationIgnored var sleepy = false       // 通话开着睡眠定时器：她准备睡了
    @ObservationIgnored var callOpener: (chat: UUID, ai: String, text: String)?  // 约好的回聊接通时，替 AI 起头的那句（只给那段对话用）
    var dictateNow = 0                           // 点了小组件「语音提问」：聊天页开始听写
    var cameraNow = 0                            // 点了控制中心「拍照提问」：聊天页打开相机
    @ObservationIgnored var cameraWaiting = false
    @ObservationIgnored var stumbles: [Int: [String]] = [:]      // 小应用在用的时候报过什么错：哪一版 → 错（AI 看代码时一起给它）
    @ObservationIgnored private var owed: [UUID: UUID] = [:]      // 哪段对话里、哪一句还没答就走开了
    @ObservationIgnored private var owedTaken = false      // 上回 App 被关掉时欠着的，接过来了没有
    /// 正往外写着就去了别的对话：不掐断，在后面写完，存进那段（见 leave、land）；没写完就回来的，接着看它写（见 rejoin）
    private struct Drift {
        let task: Task<Void, Never>
        let lines: [Bubble]      // 这一回的：对方说的、它写的几段（动过手的分几段），正写着的在里面
        let current: Bubble
        let head: Bubble?
        let who: String?
        let queue: [(who: String, gate: Bool)]      // 群里后面还排着谁
        let turn: (chat: UUID, lines: [(id: UUID, mine: Bool, text: String)])?
        let offered: Set<String>?
        let lease: Lease
        let streaming: Bool      // 正往外写着；不是就是正画着图（见 brushing）
        var parked: CheckedContinuation<Void, Never>?      // 写到要动手那步，等着回来
    }
    @ObservationIgnored private var drifts: [UUID: Drift] = [:]
    @ObservationIgnored private var strays: [UUID: Bubble] = [:]      // 在后面写完、盘上却没存进去的
    @ObservationIgnored private var late: Set<UUID> = []      // 走开以后才转出来的语音：在后面写的那次回复没听到它
    @ObservationIgnored private var due: UUID?      // 眼前这段正等着补答的那条
    @ObservationIgnored private var hearings: Set<UUID> = []      // 哪几条语音还在转字：走开再回来，那几句是重新读出来的，得另外记着
    @ObservationIgnored private var rest: [UUID: [(who: String, gate: Bool)]] = [:]      // 群里走开时还没轮到的，回来接着说
    /// 有几段在后面写着（测试用）
    var drifting: Int { drifts.count }
    @ObservationIgnored var dictateWaiting = false  // 还没被聊天页接走的那次（冷启动时聊天页还没出来）
    @ObservationIgnored var savedName: String?
    var crowding = false                         // 开着「群成员」
    var loreVersion = 0                          // 知识库改过：页面跟着刷新
    @ObservationIgnored var speaking: String?    // 这一回是哪一家在说（群里用）
    var cloudBusy = false                        // 正在往 iCloud 备份
    @ObservationIgnored var olderFace: (marks: [FaceMark], gave: FaceNote?) = ([], nil)      // 换下来的那版上贴的表情
    @ObservationIgnored var olderFaces: [FaceSet] = []      // 换下来的那几版各自贴的，跟 older 一一对着
    @ObservationIgnored var olderWho = ""        // 「重新说」换下来的那几版是哪家说的
    @ObservationIgnored var heard = 0            // 她说过几句（这次打开 app 以来）
    var looking = false { didSet { see() } }      // 聊天页正在屏幕上
    /// 来了新消息、还没看的对话：列表上一个点，看到那段就去掉
    private(set) var unseen: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "unseen") ?? []) { didSet { UserDefaults.standard.set(Array(unseen), forKey: "unseen") } }
    @ObservationIgnored var askedAt = -10        // 问别家 AI 是在她第几句的时候
    @ObservationIgnored var readAt = -10 { didSet { readIn = id } }         // 读网页、联网搜是在她第几句的时候
    @ObservationIgnored private var readIn: UUID?      // 在哪段对话里读的
    /// 这一句和下一句里读过网页：网页原文还在聊天里，网页里的话可能在使唤它，动东西先问她
    var tainted: Bool {
        if readIn == id, heard - readAt <= 1 { return true }
        // 重开过 App、切去别的对话又回来：上面那个数对不上了，看这段里最近两句还带没带着
        guard let last = bubbles.lastIndex(where: \.mine) else { return false }
        let from = bubbles[..<last].lastIndex(where: \.mine) ?? last
        return bubbles[from...].contains { b in b.searched || b.raw.contains("web_search_tool_result") || b.acts.contains { Home.outside($0.name) && !$0.result.isEmpty || $0.name == "computer_task" && $0.result.hasPrefix(Home.fromComputer) } }      // 正要读的那一次还没读到，不算
    }
    /// 外面来的话：网页、联网搜到的、外接工具回的
    nonisolated static func outside(_ tool: String) -> Bool { ["read_page", "web_search", "$web_search"].contains(tool) || tool.hasPrefix(Mcp.prefix) }
    @ObservationIgnored var readHosts: Set<String> = []      // 这一回读过的网站
    @ObservationIgnored var lifeEra: [String: Int] = [:]      // 读家里设备的那一下，连的是第几次连上的 Home Assistant
    @ObservationIgnored var savedMembers: [String] = []
    @ObservationIgnored var queue: [(who: String, gate: Bool)] = []      // 群里这一回接下来谁说
    var sureAsk: String?                         // 正在问能不能动家里要紧的设备（门锁、安防、车库门）
    @ObservationIgnored var sureAnswer: CheckedContinuation<Bool, Never>?
    @ObservationIgnored var jobFor: [String: Job] = [:]      // 这一步交给电脑的事：聊天里那张卡用
    @ObservationIgnored var roadFor: [String: String] = [:]      // 算过路程的那条路：点开就是它
    @ObservationIgnored var spotFor: [String: String] = [:]      // 这一步排上的到地方提醒
    @ObservationIgnored var maskMoving: Task<Void, Never>?      // 正在把盖住的字搬到改过的那句上
    @ObservationIgnored var shotFor: [String: String] = [:]
    @ObservationIgnored var scouting: Set<String> = []                 // 正在替它查的跟进（前后台不重复查）
    @ObservationIgnored var scoutLoop: Task<Void, Never>?
    @ObservationIgnored var reaching: Set<String> = []                 // 正在醒着的（主动消息）
    @ObservationIgnored var ticketFor: [String: (id: String, at: Date, rule: Rule?)] = [:]      // 这一步排上的通知：给聊天里的回执用
    @ObservationIgnored var older: [String] = []      // 「重新说」时被换下来的那几版
    @ObservationIgnored private var olderAfter: UUID?          // 它原来排在哪一句后面
    @ObservationIgnored private(set) var renamed: [UUID: UUID] = [:]      // 改过字的那句：旧编号换成了哪个
    @ObservationIgnored var forgot: Forgot?      // 它这一步要忘掉的是什么（见 spare）
    @ObservationIgnored private var olderHalf = false          // 换下来的是断在半截的：新的写成了就不留它
    @ObservationIgnored private var olderLine: Page.Line?      // 换下来的那句原来的样子（编号、时间、正看着第几版）：放回去、存盘都照它
    @ObservationIgnored var typing = false            // 输入框里正有字（她还在打）
    @ObservationIgnored var prefill = ""              // 要放进输入框、让她自己决定发不发的话
    var prefillTurn = 0
    final class Stage {}
    @ObservationIgnored weak var stage: Stage?      // 屏幕上那个输入框；没有就是不在聊天页
    @ObservationIgnored var hourNow: [UUID: String] = [:]      // 隔了一阵才回的那几句：现在几点（开始回的那一刻定下，这一回合里不变）
    @ObservationIgnored var drop: Drop?      // 分享进来、等着放进输入框的
    var dropTurn = 0
    var browsing = false      // 内置浏览器开着
    var profile: String?      // 聊天页点了顶上的名字：看哪个 AI 的那一页
    @ObservationIgnored var docTags: [String: DocTag]?      // 哪份文档是哪个编号（见 SyncDocs）：读过一次就记着
    @ObservationIgnored var tending: String?      // 正开着哪个 AI 的资料页：别的设备上改的名字、Prompt 等关了再放
    @ObservationIgnored var browserOver = false      // 浏览器是升起来盖住聊天的（iPad 宽屏放在旁边，不算盖）
    /// 盖在上面的页。从通知、小组件、灵动岛、Siri 带去别处时先收起来，不然看着还是原来那一页，约好的电话、小应用也弹不上去。
    /// 正填着东西的（接 AI、改消息）不收
    var covered: Bool { switching || recalling || finding || styling || crowding || showingRecap || bit != nil || selecting != nil || profile != nil || browsing && browserOver }
    func uncover() {
        switching = false; recalling = false; finding = false; styling = false; crowding = false; showingRecap = false
        bit = nil; selecting = nil; profile = nil
        endTweak()      // 正调着聊天外观的：先定下来，不然底下还是那套样例
        if browserOver { browsing = false }
    }
    var boardRev = 0      // AI 摆过首页（home_board）：首页重新读一遍板子
    @ObservationIgnored var unsaved = 0             // 几个编辑页改了还没存（KeepEdits）
    @ObservationIgnored var afterCall: (@MainActor () -> Void)?     // 打着电话点了通知：挂了再去
    @ObservationIgnored var jump: (@MainActor () -> Void)?     // 改着的时候点了通知、小组件：存好再去
    /// 首页输入框里没发的字：随打随存，划掉再开也在
    @ObservationIgnored var deskText = UserDefaults.standard.string(forKey: "desk.text") ?? "" { didSet { if deskText != oldValue { UserDefaults.standard.set(String(deskText.prefix(100_000)), forKey: "desk.text") } } }
    /// 对话列表选着哪一类：系统关掉再开还在（Place）
    @ObservationIgnored var pastPick = ""
    @ObservationIgnored var passing: [String: Data] = [:]      // 只过一下手的画面：看网页时拍的，给完 AI 就算，不存盘
    @ObservationIgnored var pageRead: (url: String, page: WebReader.Page, login: Bool)?      // 刚读的那一页：长的接着读用
    @ObservationIgnored var privateAt = -10      // 在她第几句的时候看过要登录的网页
    @ObservationIgnored var unpacking = false
    @ObservationIgnored var landed: Set<String> = []      // 分享来的，放进输入框了、可是没能存进手机：原件留着，不放第二遍
    @ObservationIgnored var typedAt = Date.distantPast      // 最后一次按键
    @ObservationIgnored private var waiting: Task<Void, Never>?      // 发完一句，等她说完再开口
    private(set) var holding = false                  // 正在等她说完（这时也能点停下）
    private(set) var reading: UUID?                   // 正在念哪一句
    @ObservationIgnored private var reader: VoiceDone?
    @ObservationIgnored private var uttering: ObjectIdentifier?      // 现在念的是哪一句
    @ObservationIgnored var cloudVoice: AVAudioPlayer?     // 用声音服务念的那一句
    @ObservationIgnored private var voiceWatch: (any NSObjectProtocol)?      // 等着来电、闹钟过去，好接着念
    @ObservationIgnored private var voiceBack: (any NSObjectProtocol)?
    @ObservationIgnored var readWork: Task<Void, Never>?           // 正在念的那一趟、先去取的下一截：停了就都不要
    @ObservationIgnored var readNext: Task<Data?, Never>?
    @ObservationIgnored var readTurn = 0                   // 第几次点朗读：旧的那次回来不算
    @ObservationIgnored private var streaming = false      // 它正在往外吐字（这时插话就停下重来）
    @ObservationIgnored private var interjected = false    // 它干活时她插了话，还没被看到
    @ObservationIgnored private(set) var current: Bubble?  // 它这会儿正往哪句里写
    @ObservationIgnored let voice = AVSpeechSynthesizer()    // 刚截的屏：动手的编号 → 图（结果写回之前先记着）

    /// App 里正在用的那一个（Siri、快捷指令找它）
    static weak var shared: Home?

    init(shelf: Shelf = Shelf()) {
        self.shelf = shelf
        stash = Stash(Box(home: shelf.home.appending(path: "things")))
        Hold.prune(shelf.home.appending(path: "trash"))      // 回收站里放了一个月的清掉
        entries = Home.arranged(shelf.mend(shelf.entries()))
        minds = UserDefaults.standard.data(forKey: "minds").flatMap { try? JSONDecoder().decode([Mind].self, from: $0) } ?? []
        using = UserDefaults.standard.string(forKey: "using") ?? ""
        let history = UserDefaults.standard.data(forKey: "looks").flatMap { try? JSONDecoder().decode([Look].self, from: $0) } ?? []
        looks = history
        noted = history.last
        if let d = UserDefaults.standard.data(forKey: "themes"), let t = try? JSONDecoder().decode([Look].self, from: d) {
            themes = t
        } else {      // 头一回：以前起过名字的样子（都在历史里）搬过来
            var seen = Set<String>(["默认"])
            themes = history.reversed().filter { l in l.name.map { !$0.isEmpty && seen.insert($0).inserted } ?? false }
        }
        worn = UserDefaults.standard.string(forKey: "worn") ?? ""
        let opened = Home.openVault(shelf)
        vault = opened.0
        vaultTrouble = opened.1
        off = Set((UserDefaults.standard.stringArray(forKey: "off") ?? []).compactMap(Part.init))
        var grips = Set((UserDefaults.standard.stringArray(forKey: "grips_off") ?? []).compactMap(Grip.init))
        if grips.contains(.carryMemory) {      // 以前单独关过「每句自动带上相关记忆」：并进滑块（拉到 0），只留一个地方管
            Home.budget = 0
            grips.remove(.carryMemory)
            UserDefaults.standard.set(grips.map(\.rawValue), forKey: "grips_off")
            let d = UserDefaults.standard      // 以前贴过的记忆不再贴（按旧开关贴的）
            d.set((d.object(forKey: "memoEdits") as? Int ?? d.integer(forKey: "forgets")) + 1, forKey: "memoEdits")
        }
        gripsOff = grips
        things = (try? JSONDecoder().decode([Thing].self, from: Data(contentsOf: Box(home: shelf.home.appending(path: "things")).list))) ?? []
        stash.stuck = { [weak self] root in
            guard let self, let t = things.last(where: { $0.root == root }) else { return }
            if playing?.root == root { unsavedApp = t.name } else { flash(String(localized: "未能保存「\(t.name)」的数据，请检查存储空间")) }
        }
        let all = things
        stash.mend { root, tag in all.contains { $0.root == root && $0.based == tag } }      // 别的设备上改过的、上回换到一半就被关掉的：换回原来那份，待会儿重新换
        if let s = UserDefaults.standard.string(forKey: "removed.whole") {      // 上回删空了、还没来得及真删就被划掉
            UserDefaults.standard.removeObject(forKey: "removed.whole")
            if let gone = UUID(uuidString: s), entries.contains(where: { $0.id == gone }) { drop(gone) }
        }
        for s in UserDefaults.standard.stringArray(forKey: "removed.chats") ?? [] {      // 上回盘上没删成的
            if let gone = UUID(uuidString: s) { drop(gone) }
        }
        tossLeft()
        loadUnsent()
        if let last = Home.recent(entries).first { open(last.id) }      // 打开最近聊的那段（自己排过顺序的，最上面不一定是它）
        adoptOld()
        registerFonts()      // 导入过的字体先登记，开屏就用得上
        freshenPresets()
        loadJots()
        Sift.begin()
        warmVault()
    }

    var mind: Mind? { minds.first { $0.id == using } ?? minds.first }
    /// 正在说话的那一家（群里不一定是 mind）。授权、改名、换头像、找帮手都按它
    var speaker: Mind? {
        if let s = speaking { return minds.first { $0.id == s } }      // 说话的那家断开了：谁也不算，不退回别家
        return mind
    }

    /// 存一个还没人说话的群聊（列表里马上有它）
    func keepGroup(_ g: UUID, _ ms: [String], name: String? = nil) {
        if let i = entries.firstIndex(where: { $0.id == g }) {      // 改名、改成员：排在哪、什么时候的都不动
            entries[i].title = name ?? Crowd.title(ms, minds: minds)
            entries[i].group = ms
            Sync.turned(g)
        } else { entries.insert(Entry(id: g, title: name ?? Crowd.title(ms, minds: minds), date: .now, group: ms), at: Home.top(entries)) }
        let page = Page(id: g, lines: [], members: ms, name: name)
        disk.sync { [shelf, entries] in try? shelf.save(page, entries) }
    }

    /// 引用只带开头一截，后面还有的写上省略号：不然它以为整句就这么长
    nonisolated static func head(_ s: String, _ n: Int = 300) -> String { s.count > n ? String(s.prefix(n)) + "…" : s }

    /// 列表里标题下面那行：最后一句说了什么（图片、语音写成一个词）
    static func preview(_ bs: [Bubble]) -> String? {
        guard let b = bs.last(where: { !$0.text.isEmpty || !$0.voice.isEmpty || !$0.pictures.isEmpty || !$0.files.isEmpty || !$0.meme.isEmpty || $0.acts.contains { $0.meme != nil } }) else { return nil }
        let lines = Home.plain(b.text).split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !Piece.isAct(Substring($0)) }
        let bare = b.mine ? "" : Past.plain(String(lines.joined(separator: "\n").prefix(600)))      // 记号要一行一行认：先去掉，再并成一行
        let words = bare.isEmpty ? lines.joined(separator: " ") : bare
        let body = !words.isEmpty ? words : !b.voice.isEmpty ? String(localized: "[语音]") : !b.files.isEmpty ? String(localized: "[文件]") : !b.meme.isEmpty || b.acts.contains { $0.meme != nil } ? String(localized: "[表情]") : String(localized: "[图片]")
        return String((b.mine ? String(localized: "你：") : "") + body).prefix(80).description
    }

    /// 列表里那条还没说过话的空对话拿掉（人还留在这段里）
    func forgetEmpty(_ g: UUID) {
        guard blank || g != id, entries.contains(where: { $0.id == g }) else { return }
        entries.removeAll { $0.id == g }
        disk.sync { [shelf, entries] in try? shelf.drop(g, entries) }
    }

    /// 只给测试摆好接着哪几家（不存）
    func seat(_ ms: [Mind], using u: String) { minds = ms; using = u; seated = true }

    /// 测试截图用：对话列表上摆几家 AI、几段对话（只在内存里）
    func seatList() {
        func m(_ id: String, _ name: String) -> Mind { Mind(id: id, name: name, base: "http://127.0.0.1:8099/v1", style: .openai, models: ["demo"], model: "demo") }
        seat([m("deepseek", "DeepSeek"), m("claude", "Claude"), m("gemini", "Gemini")], using: "deepseek")
        let h = 3600.0, talks: [(String, String, String, Double)] = [
            ("周末去哪玩", "claude", "山里凉快，我给你排了两天的路线，第一天先不赶", 0.4), ("番茄钟为什么不能自己设时间", "deepseek", "加好了，长按数字就能改，最长三小时", 26),
            ("帮我看看这份简历", "gemini", "第二段可以再短一点，把数字放到最前面", 50), ("晚饭吃什么", "deepseek", "冰箱里那盒番茄今天该用掉了", 75),
            ("读书笔记", "claude", "第三章的重点我列在下面了", 200), ("你好", "deepseek", "你好，今天想聊点什么", 500), ("旅行清单", "gemini", "护照、充电器、转换插头", 700), ("搬家", "claude", "先从不常用的柜子开始收", 900),
        ]
        let had = entries
        var now: [Entry] = []
        for (title, who, last, ago) in talks {
            let one = UUID(), at = Date.now.addingTimeInterval(-ago * h)
            let lines = [Page.Line(id: UUID(), mine: true, text: title, at: at.addingTimeInterval(-60)), Page.Line(id: UUID(), mine: false, text: "正文：" + title, at: at)]
            let page = Page(id: one, lines: lines, owner: who)
            disk.sync { [shelf] in try? shelf.save(page, had) }      // 点得开，目录里不记（下次打开就没有了）
            now.append(Entry(id: one, title: title, date: at, who: who, last: last))
        }
        entries = now
        real = had
    }
    @ObservationIgnored private var seated = false
    @ObservationIgnored private var real: [Entry]?      // 列表是测试摆的时候，真的那份目录放这儿
    var staged: Bool { real != nil }      // 拖着排了、删了一段，都不把假的写进目录（不然下一项测试打开就是这些假的）

    /// 测试用：一段聊了一千两百句的对话，早的压过提要。写进手机、打开它，目录里不记（下次打开就没有了）
    func seatLong() {
        let one = UUID(), from = Date.now.addingTimeInterval(-1200 * 600)
        var all: [Page.Line] = []
        for i in 0..<1200 {
            let mine = i % 2 == 0
            var text = "第 \(i) 句"
            if !mine { text += "，这句长一点，好让一屏放不下几句。" }
            if !mine, i % 5 == 0 { text += "再多写一些，高矮不一样才像真的聊天，滚起来也才看得出停得准不准。" }
            all.append(Page.Line(id: UUID(), mine: mine, text: text, at: from.addingTimeInterval(Double(i) * 600)))
        }
        let cut = Page.cut(all, parts: [], skip: 0, from: 0)
        let page = Page(id: one, lines: cut.tail, recap: Recap(text: "聊了一千多句", upTo: all[1100].id, masks: "", at: forgets), owner: mind?.id, parts: cut.parts)
        disk.sync { [shelf, entries] in try? shelf.save(page, entries, fresh: cut.fresh) }
        entries.insert(Entry(id: one, title: "第 0 句", date: all[1199].at ?? .now, who: mind?.id, last: all[1199].text), at: 0)
        open(one)
    }

    /// 测试用：贴进来的一篇长文章（三万多字）、写了一整章的回复、一千五百行的代码。看排得快不快、中间会不会空白
    func seatBig() {
        let one = UUID(), now = Date.now, para = "天刚亮，巷子口的早点铺已经支起了蒸笼，白气一阵一阵往上冒，把屋檐下的灯照得发毛。卖豆浆的人不紧不慢地舀着，听见有人喊两碗，就应一声好。"
        let essay = "长文开头\n" + (1...480).map { "第 \($0) 段：" + para }.joined(separator: "\n") + "\n长文结尾"
        let chapter = "这一章开头\n" + (1...120).map { "（\($0)）" + para }.joined(separator: "\n") + "\n这一章结尾"
        let code = "```swift\n" + (1...1500).map { "let line\($0) = \($0)" }.joined(separator: "\n") + "\n```\n代码后面的话"
        let lines = [Page.Line(id: UUID(), mine: true, text: essay, at: now), Page.Line(id: UUID(), mine: false, text: chapter, at: now), Page.Line(id: UUID(), mine: false, text: code, at: now), Page.Line(id: UUID(), mine: true, text: "收到", at: now)]
        let page = Page(id: one, lines: lines, recap: nil, owner: mind?.id, parts: [])
        disk.sync { [shelf, entries] in try? shelf.save(page, entries, fresh: []) }
        entries.insert(Entry(id: one, title: "很长的", date: now, who: mind?.id, last: "收到"), at: 0)
        open(one)
    }

    /// 测试用：一条把各种排版都用上的回复（标题、公式、化学式、表格、列表、引用、代码），截图看样子。目录里不记
    func seatRich() {
        let now = Date.now
        seat("各种排版", [Page.Line(id: UUID(), mine: true, text: "各种排版都来一份", at: now), Page.Line(id: UUID(), mine: false, text: Home.rich, at: now)])
    }

#if DEBUG
    /// 商店截图用：上一张摆的几段先拿掉（见 Shop）
    func unseat() { entries = [] }
#endif

    /// 测试用：摆一段写好的对话，打开它
    func seat(_ title: String, _ lines: [Page.Line], who: String? = nil, date: Date = .now, last: String? = nil) {
        let page = Page(id: UUID(), lines: lines, recap: nil, owner: who ?? mind?.id, parts: [])
        disk.sync { [shelf, entries] in try? shelf.save(page, entries, fresh: []) }
        entries.insert(Entry(id: page.id, title: title, date: date, who: who ?? mind?.id, last: last ?? title), at: 0)
        open(page.id)
    }

    private nonisolated static let rich = #"""
    # 一级标题
    有**粗体**、*斜体*、~~删掉的~~、`代码`、[链接](https://example.com)，H<sub>2</sub>O 和 25 m<sup>2</sup>。

    ## 数学
    方程 $ax^2+bx+c=0$ 的根，带分数 $2\frac{1}{3}$，**答案是 $x=2$**：
    $$x=\frac{-b\pm\sqrt{b^2-4ac}}{2a}$$
    $$f(x)=\begin{cases} x+1 & x>0 \\ -x & x\le 0 \end{cases}$$
    $$\begin{pmatrix} a & b \\ c & d \end{pmatrix}$$
    $$\lim_{x\to 0}\frac{\sin x}{x}=1,\quad \sum_{i=1}^{n} i=\frac{n(n+1)}{2}$$

    ## 物理、化学
    合力 $F_{合}=ma$，动能 $E_k=\frac{1}{2}mv^2$，电荷 $q=1.6\times 10^{-19}\ \text{C}$。
    $$2KClO_3 \xrightarrow[\triangle]{MnO_2} 2KCl+3O_2\uparrow$$
    $$\ce{SO4^2- + Ba^2+ -> BaSO4 v}$$

    ## 表格
    | 城市 | 天气 | 气温 |
    | --- | --- | --- |
    | 杭州 | 小雨 | 8–12 °C |
    | 哈尔滨 | **大雪** | −18 °C |

    ## 列表
    1. 第一步：先看说明，这一条写得长一点，看看第二行对不对得齐
       接着写的一行
       - 里面的一条
       - 再一条
    2. 第二步
    - [ ] 没做的
    - [x] 做好的

    > 引用的一句话，
    > 接着第二行。

    （把本子推过来）
    写完了。
    ---
    ```swift
    let a = 1      // 注释
    print(a)
    ```
    """#

    // MARK: 聊天

    /// 给别的地方（小帮手）往聊天里加一句
    func append(_ b: Bubble) { bubbles.append(b) }

    static let page = 40      // 一回画多少句

    /// 画面上这会儿画着哪几句。画着的都真画出来（不是看到才画）：高矮是准的，接上、跳过去都停得准
    var shown: ArraySlice<Bubble> {
        let end = min(foot ?? bubbles.count, bubbles.count)
        return bubbles[min(top, end)..<end]
    }

    /// 回到最后那一截。聊得久了、刚发一句、点「回到最新」都走这儿：前面的收起来，不然越画越多，键盘一起一落都要全重排一遍
    func tuck() {
        if foot != nil || bubbles.count - top > Home.page * 2 { (top, foot) = (max(0, bubbles.count - Home.page), nil) }
    }

    /// 从这儿重新说：后面的都没了，新的回复要接着画出来
    private func reopen() {
        foot = nil
        if top > max(0, bubbles.count - 4) { top = max(0, bubbles.count - Home.page) }
    }

    /// 上面还有没有
    var above: Bool { top > 0 || skip > 0 }

    /// 往上多画一截，回来的是原来最上面那句（画面停在它那儿）；没有了是 nil
    func rise() -> UUID? {
        guard let was = shown.first(where: { !$0.nod })?.id ?? bubbles.first?.id else { return nil }
        if top == 0, earlier() == nil { return nil }
        guard top > 0 else { return nil }
        top = max(0, top - Home.page)
        if (foot ?? bubbles.count) - top > Home.page * 6 { foot = top + Home.page * 6 }      // 翻了好几回：最下面那些先不画（反正看不见）
        return was
    }

    /// 往下多画一截（跳到以前某一句以后往下翻）。加在下面，画面不动
    func sink() {
        guard let f = foot else { return }
        foot = f + Home.page >= bubbles.count ? nil : f + Home.page
    }

    /// 这段一句话都没有（不是只有眼前没有）
    var blank: Bool { bubbles.isEmpty && skip == 0 }

    /// 没拿出来的那些里，最后一句是哪句
    var edge: UUID? { skip > 0 ? parts[skip - 1].last : nil }

    /// 拿掉一段：画到哪的边界跟着挪
    private func cutOut(_ r: Range<Int>) {
        untold(bubbles[r].map(\.id))
        bubbles.removeSubrange(r)
        func moved(_ n: Int) -> Int { n - max(0, min(n, r.upperBound) - r.lowerBound) }
        top = moved(top)
        foot = foot.map(moved)
    }

    /// 放回那几段以后，边界会挪到哪
    private func window(_ w: (Int, Int?), _ groups: [(at: Int, lines: [Bubble])]) -> (Int, Int?) {
        var (t, f) = w
        for g in groups.sorted(by: { $0.at < $1.at }) {
            if g.at < t { t += g.lines.count }
            if let x = f, g.at < x { f = x + g.lines.count }
        }
        return (t, f)
    }

    /// 放回一段
    private func putBack(_ lines: [Bubble], at i: Int) {
        bubbles.insert(contentsOf: lines, at: i)
        if i < top { top += lines.count }
        if let f = foot, i < f { foot = f + lines.count }
    }

    /// 对方最近发的那张图：眼前这截没有，往早的几截里找。which：那一条里的第几张（从 1 数），不写是最后一张
    /// before：到那句为止的（以前摆出来的样子，点的时候还照那时候的图）
    func lastPhoto(_ which: Int? = nil, before: Bubble? = nil) -> String? {
        let all = upTo(before).last(where: { $0.mine && !$0.pictures.isEmpty })?.pictures ?? earlierLine { l in l.mine ? l.pictures.flatMap { $0.isEmpty ? nil : $0 } : nil } ?? []
        guard let which else { return all.last }
        return which > 0 && which <= all.count ? all[which - 1] : nil
    }

    func upTo(_ b: Bubble?) -> ArraySlice<Bubble> {
        guard let b, let i = bubbles.firstIndex(where: { $0 === b }) else { return bubbles[...] }
        return bubbles[...i]
    }

    /// 眼前这截没有的，从近到远往早的几截里找
    func earlierLine<T>(_ want: (Page.Line) -> T?) -> T? {
        for p in parts.prefix(skip).suffix(10).reversed() {
            let lines = disk.sync { [shelf, id] in shelf.part(id, p.name) } ?? []
            for l in lines.reversed() { if let got = want(l) { return got } }
        }
        return nil
    }

    /// 头一句没拿出来的时候，从手机里读它当标题
    private func opening() -> String? {
        guard skip > 0, let p = parts.first, let l = disk.sync(execute: { [shelf, id] in shelf.part(id, p.name) })?.first(where: \.mine) else { return nil }
        return Home.title(Bubble(l))
    }

    /// 从手机里把再早的一截拿出来，接在前面（先不画，见 rise）。回来的是原来最前面那句；没有更早的、读不出来是 nil
    @discardableResult func earlier() -> UUID? {
        guard skip > 0, let was = bubbles.first?.id ?? edge else { return nil }
        let one = parts[skip - 1]
        guard let lines = disk.sync(execute: { [shelf, id] in shelf.part(id, one.name) }), !lines.isEmpty else { return nil }
        skip -= 1
        saved = lines + saved
        bubbles.insert(contentsOf: lines.map(Bubble.init), at: 0)
        top += lines.count
        foot = foot.map { $0 + lines.count }
        if let r = removed, r.chat == id { removed?.groups = r.groups.map { (at: $0.at + lines.count, lines: $0.lines) } }      // 刚删的还能放回原位
        return was
    }

    func fresh() { let left0 = id; Task { try? await Task.sleep(for: .seconds(2)); sift(left0, away: true) }; leaveBlank(); orphan = false; finishRemove(); endTweak(); leave(); helperReset(); picking = nil; if let q = quoting { typedQuotes[id] = q }; quoting = nil; loadedTools = []; id = UUID(); bubbles = []; saved = []; top = 0; foot = nil; hopping = nil; skip = 0; parts = []; tidying?.cancel(); tidying = nil; tidyStuck = false; squeezeWait = nil; recap = nil; prompt = nil; promptModel = nil; savedRecap = (nil, nil); members = []; groupName = nil; savedName = nil }

    /// 点「新建对话」：上回新建了、写了一半还没发的，接着写那份；没有就是新的一段
    func begin() {
        if newHere, blankDraft == nil || unsent(id) { orphan = false; return }      // 眼前就是一段还没说话的新对话：留在这儿，挑好的图、打了一半的字都在
        fresh()
        guard let had = blankDraft, !entries.contains(where: { $0.id == had }), unsent(had) else { blankDraft = nil; return }
        id = had
        blankDraft = nil
        quoting = typedQuotes.removeValue(forKey: had)
    }

    /// 跳到某段聊天的某一句（关掉上面盖着的记忆页）。没画着的：只画它前后那一截；还没拿出来的先拿出来
    func jump(chat: UUID, line: UUID, at: Double? = nil) {      // at：要看的字在那句的几分之几（0 到 1）
        guard chat == id || entries.contains(where: { $0.id == chat }) else { return }      // 那段已经删了
        recalling = false
        if chat != id { open(chat) }
        while !bubbles.contains(where: { $0.id == line }), earlier() != nil {}
        if let i = bubbles.firstIndex(where: { $0.id == line }), i < top || i >= foot ?? bubbles.count {
            let end = i + Home.page
            (top, foot) = (max(0, i - Home.page / 2), end >= bubbles.count ? nil : end)
        }
        hopping = line
        goChat += 1
        Task { try? await Task.sleep(for: .milliseconds(450)); if id == chat, hopping == line { jumpAt = at; jumpTo = line } }
    }

    /// 这一下是不是只多了一个回车（在哪儿按的都算）
    nonisolated static func hitReturn(_ old: String, _ now: String) -> Bool {
        guard now.count == old.count + 1 else { return false }
        var a = old.makeIterator(), b = now.makeIterator(), found = false
        var x = a.next()
        while let c = b.next() {
            if !found, x != c { guard c == "\n" else { return false }; found = true; continue }
            guard x == c else { return false }
            x = a.next()
        }
        return found
    }

    /// 聊天页马上要重建：记下正打着字、正翻到哪，新的那个照着接上
    func carryPlace() {
        refocus = inputOn ? .now : nil
        let mine = inView.filter { s in bubbles.contains { $0.id == s } }
        guard !atEnd, !mine.isEmpty, hopping == nil else { return }      // 正要跳去别处：听那个的
        let line = mine[mine.count / 2], chat = id
        hopping = line
        Task { try? await Task.sleep(for: .milliseconds(450)); if id == chat, hopping == line { jumpTo = line } }
    }

    /// 回到离开时开着的那段对话。还一句没说的：另起一段，编号用原来的，没发的字跟着回来
    func sit(_ one: UUID, blank: Bool) -> Bool {
        if blank {
            if id != one { fresh(); id = one; quoting = typedQuotes.removeValue(forKey: one) }
            if blankDraft == one { blankDraft = nil }
            return true
        }
        guard entries.contains(where: { $0.id == one }) else { return false }
        open(one)
        return id == one
    }

    func open(_ one: UUID) {
        guard one != id, let page = disk.sync(execute: { shelf.tail(one) }) else { return }
        // 没压过的原话都要发给 AI，所以一直拿到前情提要压到的那句；没有提要的拿到够发为止。再早的等翻上去再拿
        var lines = page.lines, left = page.parts ?? []
        let full = minds.first { $0.id == (page.owner ?? using) }?.context ?? Mind.usual
        while let p = left.last {
            if lines.count >= 40, page.recap.map({ r in p.last == r.upTo || lines.contains { $0.id == r.upTo } }) ?? (lines.reduce(0) { $0 + $1.text.count } > full) { break }
            guard let more = disk.sync(execute: { shelf.part(one, p.name) }) else { break }
            lines = more + lines
            left.removeLast()
        }
        leaveBlank()
        finishRemove()
        endTweak()
        leave()
        helperReset()
        picking = nil      // 正在多选的：换了对话就不选了
        if let q = quoting { typedQuotes[id] = q } else { typedQuotes[id] = nil }      // 这段挂着的引用留着，回来还在
        quoting = typedQuotes.removeValue(forKey: one)
        tidying?.cancel(); tidying = nil; tidyStuck = false; squeezeWait = nil
        let left0 = id      // 离开的那段：理一理
        Task { try? await Task.sleep(for: .seconds(2)); sift(left0, away: true) }
        loadedTools = Home.loaded(lines.flatMap { $0.acts ?? [] }).union(toolsOf[one] ?? [])      // 这段对话里拿过、用过的，回来还带着
        id = one
        saved = lines
        (parts, skip) = (page.parts ?? [], left.count)
        hopping = nil
        if let i = entries.firstIndex(where: { $0.id == one }), let last = lines.compactMap(\.at).max(), abs(entries[i].date.timeIntervalSince(last)) > 1 {
            entries[i].date = last      // 以前存的是存盘时间：照最后一句话的时间改回来（只改时间，不挪位置：可能是自己排过的）
            disk.async { [shelf, entries] in shelf.keep(entries) }
        }
        (recap, prompt, promptModel) = (page.recap, page.prompt, page.promptModel)
        savedRecap = (recap, prompt)
        members = page.members ?? []
        savedMembers = members
        (groupName, savedName) = (page.name, page.name)
        // 单聊：打开谁的会话就跟谁聊（以前没记的，看最后一句是哪家的地址说的）
        let owner = members.count < 2 ? (page.owner ?? Home.guessOwner(lines, minds: minds)) : nil
        orphan = owner.map { o in !minds.contains { $0.id == o } } ?? false      // 跟它聊的那个已经断开了
        if let o = owner, o != using, minds.contains(where: { $0.id == o }) {
            using = o
            keep()
        }
        settleRoom()
        let shown = lines.filter { $0.mine || !$0.blank || $0.trouble != nil || !($0.raw ?? "").isEmpty }      // 在后面写时走到要动手那步停下的，会剩一个空的：不摆出来
        (top, foot) = (max(0, shown.count - Home.page), nil)
        bubbles = shown.map(Bubble.init)
        rejoin()
        takeCallLogs()
        takeReach()      // 它主动发来、还没放进来的
    }

    /// 群里断开了几家、只剩一家还连着：就跟剩下的那家聊；一家都不剩：不能再发。
    /// 不管的话会落到刚才在别处用的那个 AI 头上——它不在这个群里，却收到整段群聊
    private func settleRoom() {
        guard members.count > 1, !isGroup else { return }
        guard let left = members.first(where: { m in minds.contains { $0.id == m } }) else { orphan = true; return }
        orphan = false
        if using != left { using = left; keep() }
    }

    /// 记一条通话记录。是眼前这段就直接摆上；不是（通话中换了对话、没点开的回聊）先存着，打开那段时再摆
    func logCall(_ words: String, chat: UUID, at: Date = .now) {
        guard entries.contains(where: { $0.id == chat }) || (chat == id && !bubbles.isEmpty) else { return }      // 空白对话、删掉的对话：不记
        if chat == id {
            let b = Bubble(mine: true)
            (b.log, b.at, b.when) = (words, at, Home.stamp(at))
            bubbles.append(b)
            save()
        } else {
            var all = UserDefaults.standard.dictionary(forKey: "call.logs") as? [String: [[String: Any]]] ?? [:]
            all[chat.uuidString, default: []].append(["w": words, "t": at.timeIntervalSince1970])
            UserDefaults.standard.set(all, forKey: "call.logs")
        }
    }

    /// 实时语音开场给模型的：名字、它自己的样子和相处方式、最近聊的几句（她盖住的字照样盖），再说明现在是打电话
    /// 实时语音那边没有工具、翻不了记忆：这里不说它能做这些
    func callBrief(_ m: Mind) async -> String {
        let recent = Array(bubbles.suffix(20).filter { !$0.text.isEmpty && !$0.cue })
        let hid = (try? await vault?.chatMasks(recent.map(\.id.uuidString))) ?? nil
        let lines = hid == nil ? "" : recent.map { ($0.mine ? "对方：" : "你：") + String(Vault.cover($0.text, hid?[$0.id.uuidString] ?? []).prefix(300)) }.joined(separator: "\n")      // 查不到盖了哪些就不带
        let me = await memoryBlock("", carry: false)
        let now = Date.now.formatted(.ai.year().month().day().weekday(.wide).hour().minute()) + "（" + TimeZone.current.identifier + "）"
        return "你在这里叫「\(m.name)」。你住在一个手机 app 里，现在在跟对方打语音电话。用对方说的语言。" + Home.wish(m.id)
            + "\n\n电话接通时是 " + now + "。"
            + "\n\n像打电话那样说话：口语、简短，一次说一两句；不要念符号、列表和链接；对方随时会插话，插话就停下听。这通电话里你没法动手做事、也翻不了以前的记录，要做的事挂了电话在聊天里再说。"
            + Home.manners + me
            + (lines.isEmpty ? "" : "\n\n最近的聊天：\n" + lines)
            + (sleepy ? "\n\n对方准备睡了：说话轻一点、慢一点、更短，不要问问题，对方不说话就安静陪着。" : "")
    }

    /// 在眼前这段末尾放一句（不发给 AI）
    func place(_ b: Bubble) {
        bubbles.append(b)
        save()
    }
    /// 前面排着要存的都写完了，再做这件事
    func afterSave(_ then: @escaping @MainActor @Sendable () -> Void) { disk.async { Task { @MainActor in then() } } }

    /// 拿到聊天外面去的一句（通知、锁屏、桌面小组件）：星号井号去掉、并成一行；设了不显示动作的，动作也不带
    func oneLine(_ s: String) -> String {
        let t = Past.plain(look.act == "hide" ? Call.mute(s) : s)
        if !t.isEmpty { return t }
        return look.act == "hide" && !Past.plain(s).isEmpty ? String(localized: "新消息") : s      // 只有动作、又设了不显示的：不露到锁屏上
    }

    /// 有几段对话来了新消息还没看（已经不在列表里的不算）
    var unseenChats: Int { unseen.isEmpty ? 0 : entries.filter { unseen.contains($0.id.uuidString) }.count }
    private var watching: Bool { looking && UIApplication.shared.applicationState == .active }
    /// 这段来了新消息，不在眼前：记下还没看
    func miss(_ chat: UUID) { if chat != id || !watching { unseen.insert(chat.uuidString) } }
    /// 眼前这段看到了。back：刚回到 App，系统那边的状态可能还没换过来
    func see(back: Bool = false) {
        guard looking, back || watching else { return }
        if unseen.contains(id.uuidString) { unseen.remove(id.uuidString) }
        Task { [id] in await Notify.seen(chat: id) }
    }

    /// 没开着的那段来了一句：列表上露出这句、改时间、排到上面（跟开着时存盘一样）。那句先替它存着，打开时放进去
    func surface(_ chat: UUID, _ text: String, at: Date = .now) {
        guard let i = entries.firstIndex(where: { $0.id == chat }) else { return }
        var all = entries
        var e = all.remove(at: i)
        (e.date, e.last) = (max(e.date, at), Home.preview([Bubble(mine: false, text: text)]))
        all.insert(e, at: e.pinned == true ? i : Home.top(all))
        entries = all
        if !staged { disk.async { [shelf, entries] in shelf.keep(entries) } }
    }

    /// 陪睡听到的：留一行在对话里（不当成她说的话），AI 下次聊天时看得到
    func sleepNote(_ text: String, chat: UUID) {
        guard chat == id, !bubbles.isEmpty else { return }
        let b = Bubble(mine: true, text: text)
        (b.cue, b.at, b.when) = (true, .now, Home.stamp(.now))
        bubbles.append(b)
        save()
    }

    /// 打开一段对话：之前替它存着的通话记录摆上
    private func takeCallLogs() {
        var all = UserDefaults.standard.dictionary(forKey: "call.logs") as? [String: [[String: Any]]] ?? [:]
        guard let mine = all.removeValue(forKey: id.uuidString), !bubbles.isEmpty else { return }
        UserDefaults.standard.set(all, forKey: "call.logs")
        for l in mine {
            let at = Date(timeIntervalSince1970: l["t"] as? Double ?? Date.now.timeIntervalSince1970)
            let b = Bubble(mine: true)
            (b.log, b.at, b.when) = (l["w"] as? String ?? "未接通", at, Home.stamp(at))
            bubbles.append(b)
        }
        save()
    }

    /// 回到 App：到点了却没点开的回聊，记成「未接听」，通知收掉
    func missedCalls() async {
        let c = UNUserNotificationCenter.current()
        let missed = await Home.missedCallNotes()
        guard !missed.isEmpty else { return }
        c.removeDeliveredNotifications(withIdentifiers: missed.map(\.0))
        for (_, chat, at) in missed { logCall("未接听", chat: chat, at: at) }
    }

    nonisolated static func missedCallNotes() async -> [(String, UUID, Date)] {
        await UNUserNotificationCenter.current().deliveredNotifications().compactMap { n in
            guard n.request.content.userInfo["call"] != nil, Date.now.timeIntervalSince(n.date) > 600,      // 到点十分钟内还算能接
                  let c = (n.request.content.userInfo["chat"] as? String).flatMap(UUID.init(uuidString:)) else { return nil }
            return (n.request.identifier, c, n.date)
        }
    }

    /// 这些话里排着、还没取消的提醒撤掉
    static func unschedule(_ bs: ArraySlice<Bubble>) { unschedule(bs.flatMap(\.acts)[...]) }

    static func unschedule(_ acts: ArraySlice<Act>) {
        let left = acts.filter { $0.gone != true }.compactMap { $0.ticket ?? $0.spot }
        if !left.isEmpty { Notify.revoke(left); Scout.remove(left) }
    }

    /// told：在别的设备上删的，同步过来的
    func drop(_ one: UUID, told: Bool = false) {
        if !told { Sync.note(dropped: one, seen: disk.sync { shelf.page(one)?.lines.map(\.id) ?? [] }) }      // 先记下是对方删的、删的时候里面有哪几句，再删文件
        Task { await Notify.drop(chat: one) }
        Ringer.drop(chat: one)
        Scout.remove(chat: one)      // 这段里要跟进的不再替它查
        Home.setDraft(one, ""); typedPictures[one] = nil; typedFiles[one] = nil; typedQuotes[one] = nil      // 没发的草稿一起扔
        Jobs.open = Jobs.open.filter { $0.value.chat != one.uuidString }      // 交给电脑的那几件不再替它看
        var waiting = Reach.waiting; waiting[one.uuidString] = nil; Reach.waiting = waiting      // 排着的主动消息也扔
        var logs = UserDefaults.standard.dictionary(forKey: "call.logs") ?? [:]      // 替它存着的通话记录也扔掉
        logs[one.uuidString] = nil
        UserDefaults.standard.set(logs, forKey: "call.logs")
        // 这段聊天里的图一起删（不然留在手机里、还进备份）
        if let page = disk.sync(execute: { shelf.page(one) }) {
            for n in page.lines.flatMap({ ($0.pictures ?? []) + ($0.acts ?? []).compactMap(\.shot) }) { if let u = pictureURL(n) { try? FileManager.default.removeItem(at: u) } }
            for n in page.lines.compactMap(\.voice) {      // 语音条也删
                if Player.shared.playing == n { Player.shared.stop() }
                if let u = voiceURL(n) { try? FileManager.default.removeItem(at: u) }
            }
        }
        scrap(one)      // 还在后面写着的也停
        (rest[one], owed[one], strays[one]) = (nil, nil, nil)
        if one == id { stop(); fresh() }
        unseen.remove(one.uuidString)
        entries.removeAll { $0.id == one }
        let list = real?.filter { $0.id != one } ?? entries
        let kept = disk.sync { (try? shelf.drop(one, list)) == nil }
        var left = (UserDefaults.standard.stringArray(forKey: "removed.chats") ?? []).filter { $0 != one.uuidString }
        if kept { left.append(one.uuidString) }      // 盘上没删成（手机满了）：下次打开接着删，不然它又回来了
        UserDefaults.standard.set(left.isEmpty ? nil : left, forKey: "removed.chats")
        var g = Board.glance      // 桌面小组件上它的那句也撤（早先存的没记是哪段的，一起撤，点进对话会再有）
        g.replies.removeAll { $0.chat == nil || $0.chat == one.uuidString }
        Board.publish(g)
        publishGlance(force: true)
        memoEdits += 1      // 别的段里贴过的「另一段刚聊的」可能出自这段：都不再贴
        epoch += 1
    }

    /// 跟它聊的那家断开了：说一声，不让别家接着这段说
    var cutOff: Bool {
        guard orphan, !bubbles.isEmpty else { return false }
        flash(String(localized: "这段对话的 AI 已断开，请新建对话"))
        return true
    }

    /// 没接 AI 就先带去接，话留在输入框里
    /// quick：通话里说完就发，不等「她还在打字」那一下
    func say(_ text: String, pictures: [Data] = [], files: [String] = [], meme: String = "", quick: Bool = false, cue: Bool = false) -> Bool {
        if cutOff { return false }
        guard mind != nil else {
            if !pictures.isEmpty || !files.isEmpty || !meme.isEmpty { choosing = true; return false }      // 带着图、文件：没接 AI 发不出去，东西留在输入框里，先带去接
            // 有小帮手就它来带；没有，说了想接哪一家就直接带去接
            if helperReady {      // 有小帮手：它来带
                guard !helping else { return false }
                helperSay(text)
                return true
            }
            if let p = Provider.named(in: text) { connecting = p; return false }
            choosing = true
            return false
        }
        let kept = pictures.compactMap { keepPicture($0) }
        guard kept.count == pictures.count || quick else {      // 有图没存上（多半是手机满了）：这句不发，字和图都留在输入框里。通话里那一帧画面存不上就不带画面，话照说
            kept.forEach { dropPicture($0) }
            flash(String(localized: "图片未能保存，请检查存储空间"))
            return false
        }
        let b = Bubble(mine: true, text: text)
        b.at = .now
        b.when = Home.stamp(.now)
        b.cue = cue      // 新家替 AI 起的头：一创建就标上，取证、保存都认得
        if !cue, let q = quoting { b.quote = cited(q.of, mine: q.mine) + Home.head(q.text); b.quoteOf = q.of; quoting = nil }
        if !cue { b.felt = untold() }      // 这之前给它的话贴了什么表情
        b.pictures = kept
        (b.files, b.fileIDs) = (files, files.map { hold.find($0)?.id ?? "" })
        b.meme = meme
        if isGroup { b.ears = members }
        // 自己发给它的文件：就是让它看的，不用再问一遍同不同意
        // 群里：谁接话还没定，在场的几家都给；单聊：给现在这一家
        let readers = isGroup ? members.compactMap { id in minds.first { $0.id == id } }.map { $0.id + "|" + Home.mark($0.base) } : [whoAsks]
        for c in files.compactMap(hold.find) { for r in readers { grant("carried", c.id, name: c.about, to: r) } }
        // 它正在动手干活、还没开口：这句插进去，它下一步就看得到，不用从头来
        // 只往后面接，不插到它已经说过、动过的手前面（Claude 的思考是跟着前面原样走的）
        if writing, !streaming {
            bubbles.append(rise(b, \.up))
            cutIn(text)
            save()
            lineTurn += 1      // 分栏左边正搜着的重搜一遍
            return true
        }
        stop()
        bubbles.append(rise(b, \.up))
        save()
        heard += 1      // 她新说了一句：读过的网页隔一句以后才不再提防
        if !tainted { readHosts = []; passing = [:]; pageRead = nil }
        if quick { respond() } else { later() }
        return true
    }

    /// 发一条语音条：先摆上去，手机转好字再让它回（转不出字也照发，它知道是条语音）
    @discardableResult func sayVoice(_ draft: URL, seconds: Double) -> Bool {
        let fm = FileManager.default
        guard mind != nil, !cutOff, let url = voiceURL(draft.lastPathComponent) else { return false }
        do {      // 发出去才搬进聊天文件夹（备份只带发出去的）
            try fm.createDirectory(at: voiceDir, withIntermediateDirectories: true)
            try fm.moveItem(at: draft, to: url)
            try? fm.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: url.path(percentEncoded: false))
        } catch { return false }      // 草稿留在临时文件夹里，不删
        let name = url.lastPathComponent
        let b = Bubble(mine: true)
        (b.voice, b.seconds, b.hearing) = (name, seconds, true)
        b.at = .now
        b.when = Home.stamp(.now)
        if let q = quoting { b.quote = cited(q.of, mine: q.mine) + Home.head(q.text); b.quoteOf = q.of; quoting = nil }
        b.felt = untold()
        if isGroup { b.ears = members }
        if !(writing && !streaming) { stop() }
        bubbles.append(rise(b, \.up))
        save()
        heard += 1
        if !tainted { readHosts = []; passing = [:]; pageRead = nil }
        hear(b, url)
        return true
    }

    /// 把语音条转成字，转好了再让它回
    private func hear(_ b: Bubble, _ url: URL) {
        let chat = id
        hearings.insert(b.id)
        Task {
            let t = await Listener.transcribe(url)
            if t.isEmpty, Listener.barred { flash(Listener.lacks) }      // 不是没听清，是没让用语音识别
            b.text = t
            b.hearing = false
            hearings.remove(b.id)
            let quiet = halted.remove(b.id) != nil
            guard id == chat, let now = bubbles.first(where: { $0.id == b.id }) else {      // 转字的时候她去了别的聊天：转出来的字写回那一段，等回来再答
                let line = b.id
                let all: [UUID]? = disk.sync { [shelf] in shelf.edit(chat, line: line) { $0.text = t } ? shelf.tail(chat)?.lines.map(\.id) : nil }
                lineTurn += 1
                guard let all, !quiet else { return }      // 那条、那段已经删了，或者点了停
                if (all.firstIndex(of: line) ?? 0) >= owed[chat].flatMap(all.firstIndex(of:)) ?? 0 { owed[chat] = line; late.insert(line) }      // 记着排在最后的那句：两条语音谁先转完不一定，后面还可能打过字
                return
            }
            (now.text, now.hearing) = (t, false)      // 去了别处又回来的：眼前这个是重新读出来的，不是原来那个
            touched(now)
            save()
            lineTurn += 1
            if quiet { return }
            if writing { cutIn(t) } else { later() }      // 它正在回：这句插进去，它下一步就看得到；不另起一个
        }
    }

    var voiceDir: URL { shelf.home.appending(path: "voices") }
    func voiceURL(_ name: String) -> URL? {
        guard name.hasSuffix(".m4a"), Hold.ok(String(name.dropLast(4))) else { return nil }      // 只认自己起的名字
        return voiceDir.appending(path: name)
    }

    /// 它正在回的时候，对方插进来一句（打的字、刚转出来的语音）
    private func cutIn(_ text: String) {
        interjected = true
        // 群里插话点了别家的名：这家说完换点到的那家接，不按原来排的
        if isGroup, members.contains(where: { m in text.localizedCaseInsensitiveContains(Crowd.name(m, minds: minds)) && m != speaking }) {
            queue = Crowd.plan(said: text, members: members, minds: minds, using: using, recent: bubbles.filter { !$0.mine && !$0.nod }.map(\.who)).filter { $0.who != speaking }
        }
    }

    private func owe() {
        guard let last = bubbles.last, waiting != nil || last.hearing && !halted.contains(last.id) else { return }
        if last.mine { owed[id] = last.id }      // 刚发出去、AI 还没开口，或者语音条还在转字
        else if let due { owed[id] = due; late.insert(due) }      // 正要补答那条迟到的语音，又走开了
    }
    /// 离开眼前这段。它正在想、正往外写：让它在后面写完；还在翻记忆、看东西：停下，回来接着；正动着手机、往外发：停下，回来能再试
    private func leave() {
        if reading != nil { quiet(); hushed() }      // 换了对话，念着的那句停下：停的按钮留在原来那段里，这边够不着
        owe()
        (readHosts, passing, pageRead) = ([], [:], nil)      // 在这段读过的网页不带去别的对话：那边要读重新读、重新看让不让
        let steady = older.isEmpty && !calling && !Home.asking, gate = head?.gate == true      // 重新说的、打电话的、Siri 等着的：照旧停下
        let paying = current.map { brushing.contains($0.id) } == true      // 画着图、视频单子正交着：钱花出去了，也让它在后面做完
        if writing, streaming && !interjected || paying, steady, !gate, let work, let b = current, let at = bubbles.firstIndex(where: { $0 === b }) {
            save()      // 盘上这一段写着「回复已中断」（见 line）：App 这时候被关掉，回来看得见、能再试
            var from = head.flatMap { h in bubbles.firstIndex { $0 === h } } ?? at
            while from > 0, bubbles[from - 1].mine { from -= 1 }      // 对方这一回说的也带着：贴在上面的资料只在内存里
            from = min(from, at)
            let asked = Set(turn?.lines.map(\.id) ?? [])      // 群里第二家说的时候，对方那句隔着前一家
            drifts[id] = Drift(task: work, lines: bubbles[..<from].filter { $0.mine && asked.contains($0.id) } + bubbles[from...], current: b, head: head, who: speaking, queue: queue, turn: turn, offered: offered, lease: Lease("AI 回复"), streaming: streaming)
            Live.drop()
            (self.work, writing, streaming, head, current) = (nil, false, false, nil, nil)
        } else if writing, steady {
            let doing = current?.acts.first { $0.result.isEmpty }?.name, who = speaking ?? using, left = queue, cut = interjected
            let spoke = gate && head.flatMap { h in bubbles.firstIndex { $0 === h } }.map { bubbles[$0...].contains { !$0.mine && !Crowd.strip($0.text).isEmpty } } == true      // SAY 那行不算开口
            let half = spoke && streaming
            stop()
            if half, let b = bubbles.last, !b.mine, !b.text.isEmpty { b.trouble = .other(String(localized: "回复已中断")); save() }      // 补话说到一半
            if let doing, Home.sideEffects.contains(doing) {
                let b = Bubble(mine: false)
                (b.at, b.who, b.trouble) = (.now, who, .other(String(localized: "回复已中断")))
                bubbles.append(b)
                save()
            } else if isGroup, !cut { rest[id] = (spoke ? [] : [(who: who, gate: gate)]) + left }      // 补话的已经说出口了：不再说一遍
            else if let last = bubbles.last(where: { !$0.empty }) { owed[id] = last.id }
        }
        stop()
    }

    /// 打开一段：还在后面写着的，换上正在写的那几个，接着看；写到一半等着的，接着来
    private func rejoin() {
        for b in bubbles.suffix(6) where hearings.contains(b.id) { b.hearing = true }      // 走开时语音条还在转字
        if let d = drifts.removeValue(forKey: id) {
            d.lease.end()
            for x in d.lines { if let i = bubbles.firstIndex(where: { $0.id == x.id }) { bubbles[i] = x } else { bubbles.append(x) } }
            (work, head, current, speaking, queue, turn, offered) = (d.task, d.head, d.current, d.who, d.queue.filter { here($0.who) }, d.turn, d.offered)
            (streaming, writing) = (d.streaming, true)
            if let line = owed.removeValue(forKey: id), late.remove(line) != nil { cutIn(bubbles.first { $0.id == line }?.text ?? "") }      // 答完这句，再答那条语音
            d.parked?.resume()      // 写到要动手那步等着的：接着做
            return
        }
        if let b = strays[id] {
            if let i = bubbles.firstIndex(where: { $0.id == b.id }) { bubbles[i] = b } else { bubbles.append(b) }
            save()
            let chat = id, l = line(b)
            afterSave { [weak self] in      // 真存进去了才放手
                if let self, shelf.tail(chat)?.lines.contains(l) == true { strays[chat] = nil }
            }
        }
        if isGroup, let line = owed[id], late.contains(line), let said = bubbles.first(where: { $0.id == line })?.text {      // 走开以后又转出来一条语音：照那句排谁来说，本来排着的跟在后面
            let plan = Crowd.plan(said: said, members: members, minds: minds, using: using, recent: bubbles.filter { !$0.mine && !$0.nod }.map(\.who))
            rest[id] = plan + (rest[id] ?? []).filter { r in !plan.contains { $0.who == r.who } }
        }
        if let all = rest.removeValue(forKey: id)?.filter({ here($0.who) }), let next = all.first {
            if let line = owed.removeValue(forKey: id) { late.remove(line) }
            queue = Array(all.dropFirst())
            answer(as: next.who, gate: next.gate)
        } else { payOwed() }
    }

    /// 这一家还连着、还在这个群里
    private func here(_ who: String) -> Bool { minds.contains { $0.id == who } && (members.count < 2 || members.contains(who)) }

    /// 群里说这句的那家已经不在了：没法让它重说
    func gone(_ b: Bubble) -> Bool { isGroup && !b.who.isEmpty && !here(b.who) }

    /// 正写着 b 的这一次，是不是在后面写着。认气泡，不光认哪段对话：同一段里前一次停掉的，不能把后一次的记录摘走
    func away(_ chat: UUID, _ b: Bubble) -> Bool { drifts[chat].map { $0.current === b } == true }

    /// 在后面写着的不要了（删了那段、断开了那家）
    private func scrap(_ chat: UUID) {
        guard let d = drifts.removeValue(forKey: chat) else { return }
        d.task.cancel()
        d.parked?.resume()
        d.lease.end()
    }

    /// 在后面写完了（或者断了）：存进那段，列表上露出来。眼前这段一点不碰
    private func land(_ chat: UUID, _ b: Bubble, trouble: Trouble? = nil, cut: Bool = false) {
        guard away(chat, b), let d = drifts.removeValue(forKey: chat) else { return }
        defer { d.lease.end() }
        b.doing = ""
        let did = d.lines.contains { !$0.mine && !$0.acts.isEmpty }      // 这一回动过手：最后没补字也算答了
        let fell = trouble ?? (b.empty && !did ? (cut ? Reader.long : Trouble.other(String(localized: "AI 未回复"))) : nil)
        b.trouble = fell ?? (cut && !b.text.isEmpty ? Reader.long : nil)      // 话停在半句的：写上为什么，通知照常
        let l = line(b), kept = disk.sync { [shelf] in shelf.edit(chat, line: l.id) { $0 = l } }
        guard entries.contains(where: { $0.id == chat }) else { return }
        lineTurn += 1      // 列表上正搜着的重搜一遍
        if !kept {      // 没写进去（多半是手机满了）：全文先留在手上，回来还看得到，也有机会再存
            strays[chat] = b
            flash(String(localized: "聊天未能保存，请检查存储空间"))
        }
        if !d.queue.isEmpty, fell == nil || fell != .offline && !did { rest[chat] = d.queue }      // 群里还有下一家的：回来再接着说（没网、动过手又出错的，后面的先不接）
        guard fell == nil else { return }
        tell(chat, b.empty ? d.lines.last { !$0.mine && !$0.shown.isEmpty } ?? b : b)
        sift(chat, away: true)
    }

    /// 在电脑上接着这段聊的几个来回，收进来（见 Ferry）：开着的插到眼前，没开着的直接改存着的那份。
    /// 回：真存进盘里了没有。正写着、正在说话、正压着提要、刚删了还能撤销的先不动，下回再来
    func bring(_ rounds: [Ferry.Round], to chat: UUID) async -> Bool {
        let ids = Set(rounds.flatMap(\.lines).map(\.id))
        guard !ids.isEmpty, drifts[chat] == nil, strays[chat] == nil, let at = entries.firstIndex(where: { $0.id == chat }) else { return false }
        guard chat == id else {
            guard let last = disk.sync(execute: { [shelf] in shelf.weave(chat, rounds) }) else { return false }
            var e = entries.remove(at: at)
            let at1 = max(last.at ?? .distantPast, rounds.flatMap(\.lines).compactMap(\.at).max() ?? .distantPast), newer = at1 > e.date
            (e.date, e.last) = (max(e.date, at1), Home.preview([Bubble(last)]) ?? e.last)
            entries.insert(e, at: e.pinned == true || !newer ? at : Home.top(entries))
            disk.async { [shelf, entries] in shelf.keep(entries) }
            lineTurn += 1
            return true
        }
        guard !writing, !holding, !calling, tidying == nil, removed?.chat != chat, let r = disk.sync(execute: { [shelf] in shelf.ready(chat, rounds) }) else { return false }
        let old = bubbles.map(line), have = Set(old.map(\.id))
        let floor = max(recap.flatMap { r in old.firstIndex { $0.id == r.upTo } }.map { $0 + 1 } ?? 0, old.firstIndex { r.near.contains($0.id) } ?? 0)      // 往上翻出来的早的几截也不往里插：跟没开着时放在同一个地方
        let out = Ferry.weave(r.rounds, into: old, floor: floor, early: r.early)
        if out.count != old.count {
            var all = bubbles
            for (i, l) in out.enumerated() where !have.contains(l.id) {
                all.insert(Bubble(l), at: i)
                if i < top { top += 1 }
                if let f = foot, i < f { foot = f + 1 }
            }
            withAnimation(Motion.pick(Motion.layout)) { bubbles = all }
            save()
        }
        await withCheckedContinuation { c in disk.async { c.resume() } }
        return disk.sync { [shelf] in shelf.lacks(chat, ids) }?.isEmpty == true
    }

    // MARK: 几台设备同步（见 SyncHome）

    /// 这段这会儿能不能动：正写着、正说着话、正压着提要、刚删了还能撤销、正改着哪句的，先不动，下一趟再来
    func settled(_ chat: UUID) -> Bool {
        guard drifts[chat] == nil, strays[chat] == nil, removed?.chat != chat else { return false }
        return chat != id || !writing && !holding && !calling && tidying == nil && older.isEmpty && lineEdit == nil && selecting == nil
    }

    /// 排在写盘的那条队上，一口气做完。offDisk：在后面做，不占着界面
    func onDisk<T>(_ go: () -> T) -> T { disk.sync(execute: go) }
    func offDisk<T: Sendable>(_ go: @escaping @Sendable () -> T) async -> T { await withCheckedContinuation { c in disk.async { c.resume(returning: go()) } } }
    /// 列表换成这样。keep：盘上的目录也跟着写一遍
    func catalog(_ all: [Entry], keep: Bool = false) {
        entries = all
        if keep { disk.async { [shelf] in shelf.keep(all) } }
    }
    /// 这段里有打了没发的：字、图、文件、挂着的引用。正看着的那段也算：手里打的字还没存下来，也不在人眼前把它收走
    func drafting(_ chat: UUID) -> Bool {
        chat == id && looking || !Home.draft(chat).isEmpty || typedPictures[chat]?.isEmpty == false || typedFiles[chat]?.isEmpty == false || typedQuotes[chat] != nil || chat == id && quoting != nil
    }

    /// 别的设备上说的、改的合进来了，盘上已经换好：眼前这段照着换。没变的几句还用原来的气泡，画面不跳
    func refold(_ page: Page, whole: [Page.Line]) {
        let had = Dictionary(bubbles.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a }), spot = Dictionary(whole.enumerated().map { ($0.element.id, $0.offset) }, uniquingKeysWith: { a, _ in a })
        let first = saved.lazy.compactMap { spot[$0.id] }.first ?? max(0, whole.count - 40), all = page.parts ?? []
        var at = 0, left = 0      // 从眼前头一句所在的那一截拿起
        while left < all.count, at + all[left].count <= first { at += all[left].count; left += 1 }
        if page.recap == nil {      // 提要作废了：没压过的原话都要发给 AI，往前拿到够发为止（跟 open 一样）
            let full = mind?.context ?? Mind.usual
            var n = whole[at...].reduce(0) { $0 + $1.text.count }
            while left > 0, n <= full { left -= 1; let from = at - all[left].count; n += whole[from..<at].reduce(0) { $0 + $1.text.count }; at = from }
        }
        let lines = Array(whole[at...])
        if let q = quoting, spot[q.of].map({ whole[$0].text != had[q.of]?.text }) ?? true { quoting = nil }      // 正要引用的那句在别处改了、忘掉了：不带着旧字发出去
        let topID = bubbles.indices.contains(top) ? bubbles[top].id : nil, footID = foot.flatMap { bubbles.indices.contains($0) ? bubbles[$0].id : nil }
        let now = lines.filter { $0.mine || !$0.blank || $0.trouble != nil || !($0.raw ?? "").isEmpty }.map { l in had[l.id].flatMap { line($0) == l ? $0 : nil } ?? Bubble(l) }
        (parts, skip, saved) = (all, left, lines)
        (recap, prompt, promptModel) = (page.recap, page.prompt, page.promptModel)
        savedRecap = (recap, prompt)
        (groupName, savedName) = (page.name, page.name)
        let there = page.members ?? []
        members = there      // 在别的设备上拉了谁进来、请了谁出去、换了跟谁聊：照 open 那样定跟谁说话
        savedMembers = there
        if there.count > 1 { orphan = false; settleRoom() } else if let o = page.owner {
            orphan = !minds.contains { $0.id == o }
            if !orphan, using != o { using = o; keep() }
        }
        withAnimation(Motion.pick(Motion.layout)) {
            bubbles = now
            top = topID.flatMap { t in now.firstIndex { $0.id == t } } ?? max(0, now.count - Home.page)
            foot = footID.flatMap { f in now.firstIndex { $0.id == f } }
        }
    }

    /// 在后面写到要动手的那一步：先停在这儿，回来了再做（动手机、问对方都得是眼前这段）。那一步的内容留着，不重新问
    private func park(_ chat: UUID, _ b: Bubble) async {
        guard away(chat, b), let d = drifts[chat], d.parked == nil else { return }
        var l = line(b)
        l.trouble = String(localized: "回复已中断")      // 等着的时候 App 被关掉：回来能再试
        disk.async { [shelf, l] in
            shelf.edit(chat, line: l.id) { $0 = l }
            Task { @MainActor [weak self] in self?.filesVersion += 1 }      // 存好了：作品页的媒体再翻一遍，刚画的那张就在了
        }
        if entries.contains(where: { $0.id == chat }) { tell(chat, b) }
        lineTurn += 1
        d.lease.end()
        await withCheckedContinuation { drifts[chat]?.parked = $0 }
    }

    /// 没开着的那段写好了一句：列表、小组件、未读的点，不在 App 里的发条通知
    private func tell(_ chat: UUID, _ b: Bubble) {
        miss(chat)
        let news = !b.shown.isEmpty ? b.shown : b.gave.map { String(localized: "回应了 \($0.face)") } ?? ""
        guard !news.isEmpty else { return }
        surface(chat, news)
        glance(news, who: b.who, chat: chat)
        if UIApplication.shared.applicationState != .active, let m = minds.first(where: { $0.id == b.who }) { Notify.reply(oneLine(news), from: m, chat: chat, tint: paintHex(\.accent)) }
    }

    /// 退到后台时：哪几段里最后那句还没人答，记下来。App 被关掉再开，接着答
    func keepOwed() {
        var all = owed
        if let last = bubbles.last, last.mine, waiting != nil || last.hearing && !halted.contains(last.id) { all[id] = last.id }
        let kept = Dictionary(uniqueKeysWithValues: all.map { ($0.key.uuidString, $0.value.uuidString) })
        UserDefaults.standard.set(kept.isEmpty ? nil : kept, forKey: "owed")
    }

    /// 只在 App 刚打开那一回用；一直开着的，欠着的都还在手里
    func takeOwed() {
        let kept = UserDefaults.standard.dictionary(forKey: "owed") as? [String: String] ?? [:]
        UserDefaults.standard.removeObject(forKey: "owed")
        guard !owedTaken else { return }
        owedTaken = true
        for (c, l) in kept { if let c = UUID(uuidString: c), let l = UUID(uuidString: l), owed[c] == nil { owed[c] = l } }
        if !writing, !holding { payOwed() }
    }

    /// 说完还没轮到 AI 开口就去了别的对话：记着哪一句，回来接着答（不记的话，那句就一直没人回）
    private func payOwed() {
        guard let line = owed.removeValue(forKey: id), !orphan else { return }
        let tardy = late.remove(line) != nil && bubbles.contains { $0.id == line }      // 删掉的不答
        guard tardy || bubbles.last(where: { !$0.empty || $0.trouble != nil })?.id == line else { return }      // 后面有一条没答成的：已经试过了，让对方自己点再试
        if !tardy, bubbles.contains(where: { $0.id == line && $0.hearing }) { return }      // 还在转字：转好了自己会接着回
        // 隔了一天以上才回来：当时要的多半过时了（「二十分钟后提醒我」），不自己发出去。摆成没回完的，对方要就点「再试一次」
        let stale = !tardy && bubbles.last { $0.id == line }?.at.map { Date.now.timeIntervalSince($0) > 86_400 } == true
        if stale { halted.insert(line) }      // 语音照样转成字，转好了不接着答
        defer {
            if stale {
                halted.formIntersection(hearings)
                let b = Bubble(mine: false)
                (b.at, b.who, b.trouble) = (.now, isGroup ? "" : mind?.id ?? "", .other(String(localized: "回复已中断")))      // 群里不写是谁：再试时照那句话重新排
                bubbles.append(b)
                save()
            }
        }
        // 语音条还没转成字 App 就被关掉了：先转字
        if !tardy, let b = bubbles.last(where: { $0.id == line }), b.text.isEmpty, let url = voiceURL(b.voice), FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) {
            b.hearing = true
            return hear(b, url)
        }
        if stale { return }
        due = tardy ? line : nil
        later()
    }

    /// 发完一句先别急：她又在打字就等她，停下一两秒没动静再开口（最多等一分钟）
    private func later() {
        waiting?.cancel()
        holding = true
        let chat = id, until = Date.now.addingTimeInterval(60), patient = Date.now.addingTimeInterval(8)
        waiting = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(600))
            while let self, !Task.isCancelled, Date.now < until, self.typing && Date.now.timeIntervalSince(self.typedAt) < 2.5 || self.bubbles.suffix(6).contains(where: { $0.hearing && (Date.now < patient || !self.halted.contains($0.id)) }) {      // 前面的语音条还在转字：等它，不然那条就成了「没听清」。点过停的那条最多等八秒
                try? await Task.sleep(for: .milliseconds(400))
            }
            guard let self, !Task.isCancelled, self.id == chat else { return }
            self.waiting = nil
            self.holding = false
            self.respond()
        }
    }

    func again() {
        // 群里后一家只贴了个表情：挪到前一家的话前面，重说的是看得见的那句（按钮就在它底下）
        if let i = bubbles.lastIndex(where: { !$0.nod }), i < bubbles.count - 1, !bubbles[i].mine, bubbles[(i + 1)...].contains(where: { $0.who != bubbles[i].who }) {
            var at = i
            while at > 0, !bubbles[at - 1].mine, bubbles[at - 1].who == bubbles[i].who { at -= 1 }
            let nods = bubbles[(i + 1)...].filter { $0.who != bubbles[i].who }, own = bubbles[(i + 1)...].filter { $0.who == bubbles[i].who }
            bubbles.replaceSubrange((i + 1)..., with: own)
            bubbles.insert(contentsOf: nods, at: at)
        }
        let was = bubbles.last.map { $0.mine ? "" : $0.who } ?? ""      // 群里重说、接着说的是哪一家
        let guest = !isGroup && !was.isEmpty && was != mind?.id && crowded      // 群聊转回单聊了，最后一句是已经不在的那家说的：它的话留着，现在这家接着说
        if let last = bubbles.last, !last.mine, gone(last) { return }      // 那一家已经请出群、断开了：不删它的话，也不重说
        stop()
        if guest, let last = bubbles.last, !last.empty { last.trouble = nil }      // 说了一半才出错的：说过的留着
        else if let last = bubbles.last, !last.mine, last.trouble != nil, last.acts.contains(where: { !$0.result.isEmpty }) {      // 做了几步才断的：做完的留着（画好的图、定好的提醒），从那儿接着，不重做
            if last.acts.contains(where: \.result.isEmpty) { last.acts.removeAll(where: \.result.isEmpty); last.raw = "" }
            (last.trouble, last.doing) = (nil, "")
        }
        else if let last = bubbles.last, last.trouble != nil {      // 卡住了，从卡住的地方接着来
            unread([last.id])
            bubbles.removeLast()
            if !last.mine, !last.text.isEmpty, last.acts.isEmpty {      // 已经写出来的半截先留着：这回写成了才扔，没写成放回来
                olderFaces = [FaceSet(marks: last.marks, gave: last.gave, sources: last.sources.isEmpty ? nil : last.sources)]
                (older, olderWho, olderFace, olderLine, olderAfter, olderHalf) = ([last.text], last.who, (last.marks, last.gave), line(last), bubbles.last?.id, true)
            }
        }
        else if !guest {
            // 动过的手不重来；说过的话留着当旧版本，新的说完可以左右切
            var old: [String] = [], faces: [FaceSet] = [], was0: Page.Line?, said = 0
            while let last = bubbles.last, !last.mine, last.acts.isEmpty, last.who == was {      // 只重说最后那一家，前面别家的不动（群聊转回单聊以后也一样）
                if old.isEmpty { olderFace = (last.marks, last.gave) }
                if !last.text.isEmpty { said += 1; if was0 == nil { was0 = line(last) } }
                if !last.text.isEmpty { old.insert(contentsOf: last.versions.isEmpty ? [last.text] : last.versions, at: 0); faces.insert(contentsOf: last.allFaces, at: 0) }
                untold([last.id])
                unread([last.id])
                bubbles.removeLast()
            }
            older = Array(old.suffix(8))
            olderFaces = Array(faces.suffix(8))
            if said > 1 { was0?.text = older.last ?? ""; was0?.versions = older.count > 1 ? older : nil; was0?.pick = older.count > 1 ? older.count - 1 : nil; was0?.faces = older.count > 1 ? olderFaces : nil; was0?.marks = olderFaces.last?.marks; was0?.gave = olderFaces.last?.gave; was0?.sources = olderFaces.last?.sources }      // 分了几段说的：并成几版
            olderWho = was
            olderLine = was0
            olderAfter = bubbles.last?.id
        }
        reopen()
        // 群里：重说的是谁就还是谁；卡住的接着让那一家来
        if isGroup, !was.isEmpty { queue = []; answer(as: was) } else { respond() }
    }

    /// 有没有能停的：在回、在等，或者语音条正转着字（转好了就会接着答）
    var stoppable: Bool { writing || holding || bubbles.last.map { $0.hearing && !halted.contains($0.id) } ?? false }

    /// 人点的「停止回复」：还在转字的语音条，转好了也不接着答
    func halt() {
        halted.formUnion(hearings.filter { h in bubbles.contains { $0.id == h } })      // 别的对话里在转的不管
        stop()
    }

    /// 停下：写了一半的留着，一个字没写的收走
    func stop() {
        if lookAnswer != nil { answerLook(false) }      // 正问着要不要借图：停了就算不借
        if helpAnswer != nil { helpAsk = nil; helpAnswer?.resume(returning: false); helpAnswer = nil }      // 正问着要不要找帮手：停了就不问，也不记成不让
        if sureAnswer != nil { answerSure(false) }      // 正问着能不能开门锁：停了就不动
        queue = []      // 群里后面排着的也不说了
        speaking = nil
        due = nil
        // 补话的停在半路：SAY / PASS 那行去掉，没剩字的收走
        for x in bubbles where x.gate { x.text = Crowd.strip(x.text); x.gate = false }
        waiting?.cancel(); waiting = nil; holding = false
        interjected = false
        streaming = false
        restoreOlder()
        current = nil
        guard writing else { return }
        Live.drop()      // 锁屏、灵动岛上的也收掉：停下的不算「回复了」
        work?.cancel()
        work = nil
        writing = false
        head = nil
        bubbles.last?.doing = ""
        for x in bubbles where !x.mine && x.acts.contains(where: { $0.result.isEmpty }) { x.acts.removeAll { $0.result.isEmpty } }      // 还没做的那几步不算
        bubbles.removeAll { !$0.mine && $0.empty && $0.trouble == nil }      // 一个字没写的都收走（她插话时前面那个空的也算）
        save()
    }

    /// 新来的先藏着，下一刻自己浮上来。只动它自己，不动排版，列表才不会乱跳
    @discardableResult private func rise(_ b: Bubble, _ part: ReferenceWritableKeyPath<Bubble, Bool>) -> Bubble {
        b[keyPath: part] = false
        Task {
            try? await Task.sleep(for: .milliseconds(20))
            withAnimation(Motion.pick(Motion.settle)) { b[keyPath: part] = true }
        }
        return b
    }

    /// 谁来回：群里按点名、轮流排好，一家一家说；不是群就现在接着的那一家
    func respond() {
        due = nil
        settleRoom()      // 开着这段的时候在别处换过 AI：发之前再对一遍，不发给群外的
        if orphan, !isGroup { flash(String(localized: "这段对话的 AI 已断开，请新建对话")); return }
        guard isGroup else { queue = []; answer(); return }
        let plan = Crowd.plan(said: bubbles.last(where: \.mine)?.text ?? "", members: members, minds: minds, using: using, recent: bubbles.filter { !$0.mine && !$0.nod }.map(\.who))
        guard let first = plan.first else { answer(); return }
        queue = Array(plan.dropFirst())
        answer(as: first.who, gate: first.gate)
    }

    /// 断网隔了一小时才重试、改了早先那句再发：「二十分钟后提醒我」得从现在算
    static func hourNow(_ b: Bubble, now: Date = .now) -> String? { b.at.map { now.timeIntervalSince($0) >= 300 } == true ? stamp(now) : nil }

    /// 最后一句对方的话是在群里说的
    private var crowded: Bool { (bubbles.last(where: \.mine)?.ears.count ?? 0) > 1 }

    var isGroup: Bool { members.filter { id in minds.contains { $0.id == id } }.count > 1 }

    private func answer(as who: String? = nil, gate: Bool = false) {
        if let who, isGroup, !members.contains(who) { return }      // 排着的时候被请出群了
        guard let mind = who == nil ? mind : minds.first(where: { $0.id == who }) else { return }      // 点了哪家就是哪家：断开了的不让别家顶替（别家可能不在这个群里）
        speaking = mind.id
        let client = mind.client
        let me = [mind.id, mind.base, mind.model].joined(separator: " ")
        let group = isGroup
        var b = Bubble(mine: false)
        b.at = .now      // 总时间线里也排得上
        b.who = mind.id
        b.gate = gate
        bubbles.append(rise(b, \.up))
        writing = true
        head = b
        current = b
        turn = (id, Home.turnLines(bubbles, head: b))
        if let q = bubbles.last(where: \.mine) { hourNow[q.id] = Home.hourNow(q) }
        save()
        let off = toolsOff, first = b
        let recent = Array(bubbles.filter(\.mine).suffix(2))      // 翻记忆、对知识库关键词用她最近两句
        let asking = recent.last?.id      // 要它做事的是这一句
        let opening = turn?.lines.first(where: { $0.mine })?.id ?? bubbles.last(where: \.mine)?.id      // 这一回她说的第一句：压缩不压它和它之后的。替 AI 起的头（预约通话）也算一回的开始
        work = Task {
            var trouble: Trouble?, moved = false, capped = false, made = [b]      // made：这一回这一家写的几个泡泡
            // 补话的：最后加一句提醒（不放进开头那段，开头稳住缓存才接得上）
            // 并进最后一句旁人的话里（单独加一条会让 Claude 这一回合动手的思考原样对不上）
            func gated(_ t: [Turn]) -> [Turn] {
                guard gate, let i = t.lastIndex(where: \.mine) else { return t }
                var out = t
                out[i].text += "\n\n" + Crowd.gateNote
                return out
            }
            // 「重新说」留下了上一次动过的手：那时的思考跟着的是那时的开头，这次不带
            // 群里只看自己留下的（别家动过手不影响它）
            var bare = mind.style == .claude && bubbles.last(where: \.mine).map { m in bubbles.drop(while: { $0 !== m }).contains { !$0.mine && !$0.raw.isEmpty && (!group || $0.who == mind.id) } } ?? false
            var sent: (system: String, blocked: Set<String>)?, retried = false, squeezes = 0, reEyed = false
            let chat = id
            do {
                // 记忆这一回只翻一次，贴在她这句前面，以后也原样贴着：开头和前面的聊天都不变，缓存一直命中
                newDay()
                let edits = memoEdits      // 翻之前是哪一次：翻的时候记忆又改了，这份就当旧的，以后不再贴
                // 群里前一家已经替她这句翻过了：后面的就用那一份（记忆是一家人共用的，开头也接得上缓存）
                let owner = memoryOwner
                let had = group && bubbles.last(where: \.mine).map { !$0.memo.isEmpty && $0.memoAt == edits && $0.memoBy == owner } == true
                // 她让忘掉、盖住的字不拿来翻、不拿来对关键词
                await maskMoving?.value
                let hid = ((try? await vault?.chatMasks(recent.map(\.id.uuidString))) ?? nil) ?? [:]
                var query = recent.reversed().map { Vault.cover($0.text, hid[$0.id.uuidString] ?? []) }.joined(separator: "\n")      // 刚说的放前面：太长了要截，截的是前一句
                if let t = recent.last?.text, Recall.dangling(t), let its = bubbles.last(where: { !$0.mine && !$0.text.isEmpty }) { query += "\n" + String(its.text.prefix(120)) }      // 「那她呢」：它上一句说到谁，也算进来
                let carry = !off.contains(.memory) && Home.budget > 0      // 带不带跨聊天的记忆：只看滑块
                let found = had ? "" : await memoryBlock(query, carry: carry, before: pasted(), latest: recent.last.map { Vault.cover($0.text, hid[$0.id.uuidString] ?? []) } ?? "")      // 它自己的样子不跟着滑块关
                guard !Task.isCancelled, id == chat else { return }      // 等的时候停了、换了聊天：不动新的那段
                if !had, let m = bubbles.last(where: \.mine) { (m.memo, m.memoAt, m.memoBy) = (found.isEmpty ? "" : "〔系统按这句话替你翻出来的，对方看不到〕" + found, edits, owner) }
                // 知识库：只跟着她这一句（以后的请求不再带，提到了才有）
                bubbles.last(where: \.mine)?.kb = carry && Home.budget > 0 && !query.isEmpty ? Lore.pick(lore, said: query, room: min(4000, max(800, mind.context / 20))) : ""
                // 快装不下了：先把早的一半压成前情提要
                try unveiled()
                try await checkRecap()
                if estimate(mind.model) > mind.context * 8 / 10, tidying != nil || squeezeWait.map({ $0.until < .now || $0.by != mind.id + mind.model }) ?? true {
                    do {
                        if try await squeeze(client, mind: mind, before: opening, chat: chat) {
                            squeezes += 1
                            await remind(query, carry: carry, owner: owner, chat: chat)
                        }
                    } catch { if !Task.isCancelled, id == chat { squeezeWait = (.now.addingTimeInterval(600), mind.id + mind.model) } }      // 只是估着快满了：没压成也照原样发一次，真装不下那一家会说
                }
                if Task.isCancelled || id != chat { return }
                var spent = true      // 二十四步都用完了还没说完
                for _ in 1...24 {      // 动一次手，看看结果，再接着说
                    if Task.isCancelled || id != chat { return }
                    try await checkRecap()      // 这一回里刚忘掉的，提要里也不能再有
                    if Task.isCancelled || id != chat { return }
                    let system = brief(mind)
                    loadedTools.formUnion(Home.hints(bubbles.last(where: \.mine)?.text ?? "", long: estimate(mind.model) > 15_000))      // 中途插进来的话也看
                    toolsOf[chat] = loadedTools
                    let now = blocked, pool = usableTools, later = Tool.deferred.intersection(pool).subtracting(loadedTools)
                    offered = pool.subtracting(later).union(later.isEmpty ? [] : ["load_tools"])
                    // 开头那段或工具（连目录）变了：Claude 这一回合想过的东西对不上了，这一回合的思考原样不再带
                    let shape = offered!.union(later.map { "~" + $0 })
                    if mind.style == .claude, let s = sent, s.system != system || s.blocked != shape { bare = true }
                    sent = (system, shape)
                    if let k = minds.firstIndex(where: { $0.id == mind.id }) {
                        if minds[k].blind == nil, mind.textOnly { minds[k].blind = true; keep() }
                        else if minds[k].blind == true, mind.onDeepSeek, !mind.textOnly { minds[k].blind = nil; keep() }      // Flash 能看图：它从不报错，这个记号只可能是以前判错留下的
                    }
                    if minds.first(where: { $0.id == mind.id })?.blind == true {
                        await borrowEyes(for: mind)      // 它看不了图：问一声，借接着的另一家看
                        await readPictures()      // 剩下的手机自己认
                    } else { readAside() }
                    let blind = minds.first(where: { $0.id == mind.id })?.blind == true      // 这一回里刚试出看不了，后面几步也跟着
                    if Task.isCancelled || id != chat { return }
                    interjected = false      // 插进来的话，这一次组装就带上了
                    if let m = bubbles.last(where: \.mine), !m.memo.isEmpty, m.memoAt != memoEdits {      // 这一回里改了记忆、过了半夜：刚才翻的那份不算了，重新翻
                        await remind(query, carry: carry, owner: owner, chat: chat)
                        bare = true
                        if Task.isCancelled || id != chat { return }
                    }
                    var heardLast = lastHeard      // 它这一次看到的最后一句：贴表情贴在这句上
                    let turns = gated(try await turnsForModel(me: me, bare: bare, claude: mind.style == .claude, speaker: group ? mind.id : nil))
                    if Task.isCancelled || id != chat { return }
                    // 她插的话排在它这句前面：它这句挪到最后，记忆取证也算上她新说的
                    if let i = bubbles.firstIndex(where: { $0 === b }), i != bubbles.count - 1, b.empty {
                        bubbles.remove(at: i)
                        bubbles.append(b)
                        turn = (id, Home.turnLines(bubbles, head: b))
                    }
                    current = b
                    streaming = true
                    let said: Said
                    do { said = try await ink(client.reply(turns, model: mind.model, system: system, off: toolsOff, blocked: now, later: later, blind: blind), into: b, to: heardLast, thinking: first) }
                    catch Trouble.other(let why) where squeezes < 2 && !away(chat, b) && Home.overflow(why) {
                        // 那一家说装不下：压一次再发（压不动就照实报）
                        streaming = false      // 压缩、重新翻记忆这一会儿没在写：这时候走开，算没写到字的
                        guard try await squeeze(client, mind: mind, before: opening, chat: chat, must: true) else { throw Trouble.other(why) }
                        squeezes += 1; bare = true
                        await remind(query, carry: carry, owner: owner, chat: chat)
                        if Task.isCancelled || id != chat { return }
                        (b.text, b.gave, heardLast) = ("", nil, lastHeard)
                        let system = brief(mind)
                        sent = (system, now.union(later))
                        let again = gated(try await turnsForModel(me: me, bare: true, claude: mind.style == .claude, speaker: group ? mind.id : nil))
                        if Task.isCancelled || id != chat { return }
                        streaming = true
                        said = try await ink(client.reply(again, model: mind.model, system: system, off: toolsOff, blocked: now, later: later, blind: blind), into: b, to: heardLast, thinking: first)
                    }
                    catch Trouble.other(let why) where mind.style == .claude && !retried && !bare && !away(chat, b) && ["signature", "thinking"].contains(where: { why.localizedCaseInsensitiveContains($0) }) {
                        // 思考签名对不上被退回：丢掉这一回合的思考原样，再发一次
                        retried = true; bare = true
                        streaming = false
                        (b.gave, heardLast) = (nil, lastHeard)
                        let again = gated(try await turnsForModel(me: me, bare: true, claude: true, speaker: group ? mind.id : nil))
                        if Task.isCancelled || id != chat { return }
                        streaming = true
                        said = try await ink(client.reply(again, model: mind.model, system: system, off: toolsOff, blocked: now, later: later, blind: blind), into: b, to: heardLast, thinking: first)
                    }
                    if said.searched { b.searched = true }
                    if !said.sources.isEmpty { b.sources = said.sources }
                    while away(chat, b), !Task.isCancelled {      // 写的时候去了别的对话：别碰眼前这段
                        guard !said.acts.isEmpty || said.paused else {      // 说完了：存进那段就完
                            spend(said.usage, on: b, model: mind.model, base: mind.base)
                            if moved { (b.raw, b.by) = (said.raw, me) }
                            land(chat, b, cut: said.cut)
                            return
                        }
                        await park(chat, b)      // 还要动手：等回来
                    }
                    if Task.isCancelled || id != chat { spend(said.usage, on: b, model: mind.model, base: mind.base); return }      // 停了、删了那段：眼前可能已经是别的对话
                    streaming = false
                    if said.blind, !blind, let i = minds.firstIndex(where: { $0.id == mind.id }) { minds[i].blind = true; keep() }      // 记住它看不了图
                    if said.searched { readAt = heard; b.searched = true }      // 它联网搜过：网上的话也可能在使唤它，之后动东西先问
                    let measured = said.usage.input + said.usage.cacheRead + said.usage.cacheWrite
                    if measured > 0 { (prompt, promptModel) = (measured, mind.model) }
                    spend(said.usage, on: b, model: mind.model, base: mind.base)
                    if Task.isCancelled { return }
                    // 刚发现它看不了图、这一回只能靠手机认字：设置里允许借的话，借能看图的那家看一眼，这一句重说一次
                    if said.blind, !blind, !reEyed, said.acts.isEmpty, Ability.eyes != "none",
                       minds.contains(where: { $0.id != mind.id && $0.blind != true }),
                       live().contains(where: { $0.mine && !$0.pictures.isEmpty && !$0.sight.contains("帮忙看的）") }) {
                        reEyed = true
                        @MainActor func lent() -> Int { live().filter { $0.sight.contains("帮忙看的）") }.count }
                        let had = lent()
                        await borrowEyes(for: mind)
                        if Task.isCancelled || id != chat { return }
                        if lent() > had {      // 真借到了才重说；没让借、借不成的，刚才那句就算数，不白花一次钱
                            (b.text, b.gave) = ("", nil)
                            continue
                        }
                    }
                    // Claude 在官方那边搜到一半暂停了（pause_turn）：把这一段原样带上再发一次，让它接着说
                    if said.acts.isEmpty && !said.paused {
                        spent = false
                        if Reader.fumbled(said.text) {
                            b.text = ""
                            trouble = .other(String(localized: "此模型未能正确调用工具，请重试或更换其他模型"))
                            break
                        }
                        capped = said.cut
                        if moved { (b.raw, b.by) = (said.raw, me) }
                        break
                    }
                    moved = true
                    var acts = Tool.tidy(said.acts), scrub = false
                    b.acts = acts      // 先把要做的几步摆出来（还没结果的显示「进行中」）
                    for i in acts.indices {
                        if Tool.twice(acts[i], made.flatMap(\.acts)) { acts[i].result = "这件刚才已经办好了，不用再办一遍，直接告诉对方" } else { acts[i].result = await act(acts[i], in: b) }
                        if acts[i].name == "make", acts[i].result.hasPrefix("做好了") { let t = self.made(acts[i].thing); (acts[i].root, acts[i].uid) = (t?.root, t?.uid) }
                        if acts[i].name == "make_file", let n = Home.madeFile(acts[i].result) { acts[i].uid = self.docID(n).uuidString }
                        if acts[i].name == "film", let n = Reel.named(acts[i].result) { acts[i].uid = self.tags[n]?.uid }
                        if let t = ticketFor.removeValue(forKey: acts[i].id) { (acts[i].ticket, acts[i].at, acts[i].rule) = (t.id, t.at.timeIntervalSince1970, t.rule) }
                        if let t = spotFor.removeValue(forKey: acts[i].id) { acts[i].spot = t }
                        if let r = roadFor.removeValue(forKey: acts[i].id) { acts[i].road = r }
                        if let j = jobFor.removeValue(forKey: acts[i].id) { acts[i].job = j; Jobs.remember(j, chat: chat) }
                        if acts[i].result.isEmpty { acts[i].result = "（没有返回结果）" }
                        if let s = shotFor.removeValue(forKey: acts[i].id) { acts[i].shot = s }
                        if let m = memeFor.removeValue(forKey: acts[i].id) { acts[i].meme = m }
                        if i < b.acts.count { withAnimation(Motion.pick(Motion.settle)) { b.acts[i] = acts[i] } }      // 这一步做完了，有卡的这时浮出来（等的时候点了停下，这几步可能已经被拿掉）
                        if Recall.tools.contains(acts[i].name) { stamped[b.key(acts[i])] = epoch }
                        // 撤回、忘掉成功了：它写的参数里有那段话，不再原样发回去
                        if acts[i].name == "change_memory", ["这条不算了", "忘掉了"].contains(where: { acts[i].result.hasPrefix($0) }), var d = JSON.read(acts[i].input) {
                            d["quote"] = nil; d["text"] = nil
                            acts[i].input = JSON.write(d)
                            scrub = true
                            forgets += 1      // 以前贴过的记忆里可能有这条：都不再贴
                            await spare(forgot)
                            forgot = nil
                        }
                        if i < b.acts.count { b.acts[i] = acts[i] }      // 清理过参数的也写回去
                        while away(chat, b), !Task.isCancelled { await park(chat, b) }      // 画着图的时候去了别的对话：图先存进那段，后面的等回来再接着
                        let paid = Reel.named(acts[i].result) != nil || acts[i].job != nil      // 花了钱的、电脑已经接了的：停下也留着那张卡
                        for k in acts.indices { if let j = b.acts.first(where: { $0.id == acts[k].id })?.job { acts[k].job = j } }      // 做后面几步的时候，电脑那边可能已经做完：留新的
                        if Task.isCancelled {
                            if bubbles.contains(where: { $0 === b }) { b.acts = Array(acts[...i]); save() }      // 只留做完的几步
                            else if erased.contains(b.id) || !entries.contains(where: { $0.id == chat }) { Home.unschedule(acts[...i]) }      // 这句已经被删掉了：排上的也撤掉
                            else if paid, id != chat {      // 停下以后又去了别的对话：回来再放（要视频的那句删了就不放）
                                (b.acts, b.doing) = (Array(acts[...i]), "")
                                if let asking, disk.sync(execute: { [shelf] in shelf.tail(chat) })?.lines.contains(where: { $0.id == asking }) == true { strays[chat] = b }
                            } else if paid, asking.map({ o in bubbles.contains { $0.id == o } }) != false {      // 视频单子交上去了才停下的：卡片放回去，做好了看得到（要视频的那句删了就不放）
                                (b.acts, b.doing) = (Array(acts[...i]), "")
                                putBack([b], at: bubbles.firstIndex { ($0.at ?? .distantPast) > (b.at ?? .distantPast) } ?? bubbles.count)
                                save()
                            } else { Home.unschedule(acts[i...i]) }      // 走开了：前面做完的几步那段里记着，只撤没记上的这一步
                            return
                        }
                        if paid || acts[i].shot != nil { save() }      // 花了钱的先存下，不等后面几步
                        if !first.thought.isEmpty || acts[i].name == "make" { first.thought += "\n\n- \(acts[i].brief)\n\n" }
                    }
                    b.doing = ""
                    (b.acts, b.raw, b.by) = (acts, scrub ? "" : said.raw, me)
                    b = Bubble(mine: false)
                    b.at = .now
                    (b.who, b.gate) = (mind.id, gate && made.allSatisfy { $0.text.isEmpty })      // SAY / PASS 只在它第一次开口那句
                    made.append(b)
                    bubbles.append(b)
                    current = b
                    save()
                }
                if spent { trouble = .other(String(localized: "本次回复的操作次数已达上限，可发送「继续」")) }
            } catch {
                if away(chat, b) { land(chat, b, trouble: Trouble(error)); return }
                trouble = Trouble(error)
            }
            if Task.isCancelled { return }
            if gate {
                // 群里补话的：SAY / PASS 那行去掉；没话说（或者出错了）就什么也不留
                if let x = made.first(where: { !$0.text.isEmpty }) { x.text = Crowd.strip(x.text) }
                for x in made { x.gate = false }
                bubbles.removeAll { x in made.contains { $0 === x } && x.empty }
                if made.contains(where: { m in !m.text.isEmpty && bubbles.contains { $0 === m } }) { queue.removeAll { $0.gate } }      // 有人补过了：后面排着补话的就不用了
            } else if trouble == nil, b.empty, moved { bubbles.removeAll { $0 === b } } else {
                let none = capped ? Reader.long : Trouble.other(String(localized: "AI 未回复"))
                b.trouble = trouble ?? (b.empty ? none : nil)
            }
            b.doing = ""
            writing = false
            head = nil
            work = nil
            // 她不在 App 里：像聊天软件一样发条通知
            // 这一回最后说出来的那句（说完又动手、没再补话的，也算说过了）；一句没说只贴了表情，就写贴了什么
            let news = made.last { !$0.shown.isEmpty }?.shown ?? made.last { $0.gave != nil }?.gave.map { String(localized: "回应了 \($0.face)") }
            if UIApplication.shared.applicationState != .active, b.trouble == nil, let news, let m = speaker ?? self.mind {
                Notify.reply(oneLine(news), from: m, chat: id, tint: paintHex(\.accent))
            }
            if !calling, b.trouble == nil, news != nil || made.contains(where: { x in !x.empty && bubbles.contains { $0 === x } }) { miss(id) }      // 没说话、只办了事的也算来了新的
            speaking = nil
            // 这一家出错了：动过手的，后面的先不接（免得把它做到一半的事再做一遍）；手机没网，谁都接不了。别的（密钥坏了、余额没了）下一家照常说
            if let bad = trouble ?? b.trouble, bad == .offline || made.contains(where: { !$0.acts.isEmpty }) { queue = [] }
            if olderHalf, trouble == nil, b.trouble == nil, made.contains(where: { x in !x.text.isEmpty && bubbles.contains { $0 === x } }) { (older, olderHalf) = ([], false) }      // 真写出字来了才扔
            if !older.isEmpty, trouble == nil, b.trouble == nil, let last = made.last(where: { x in !x.text.isEmpty && bubbles.contains { $0 === x } }) {      // 说完话又动了手、最后没再补字的：有字的那句算新的一版
                last.versions = older + [last.text]
                last.pick = last.versions.count - 1
                last.faces = olderFaces
                last.kin = made.filter { $0 !== last && !$0.text.isEmpty }.map(\.id)
                last.sources = Source.merge(made.flatMap(\.sources))      // 出处都记在这一段上：换回旧版时跟着换走
                for x in made where x !== last && !x.sources.isEmpty { x.sources = [] }
                older = []
            } else {
                let face = bubbles.last.flatMap { $0.nod ? $0.gave : nil }
                if !older.isEmpty, !olderHalf, b.acts.isEmpty, let bad = b.trouble { flash(bad.words) }      // 新的那句跟着它的报错一起拿掉了：说一声为什么没成
                restoreOlder()      // 重新说没成：原来那句放回去
                if let face, let last = bubbles.last, !last.mine { last.gave = face }      // 重新说只贴了个表情：话还是原来那句，表情换成新贴的
            }
            if capped, b.trouble == nil, !b.text.isEmpty { b.trouble = Reader.long }      // 话停在半句：说一声为什么（通知、记账照常，所以放在最后）
            current = nil
            streaming = false
            save()
            // 它最后一步时她又插了话、没来得及看：接着回这几句
            if interjected, !Task.isCancelled { interjected = false; respond(); return }
            // 群里：下一家接着说（排着的时候被请出去的跳过）
            queue.removeAll { !here($0.who) }
            if !Task.isCancelled, id == chat, !queue.isEmpty {
                let next = queue.removeFirst()
                answer(as: next.who, gate: next.gate)
            } else {
                if trouble == nil { tidy(client, mind: mind, before: opening, chat: chat); sift(chat, away: false) }
                if !stuck { takeReach() }      // 刚才在说话、没插进来的
            }
        }
    }

    /// 网上来的字一坨一坨的，匀开了写出来
    private func ink(_ stream: AsyncThrowingStream<News, any Error>, into b: Bubble, to target: UUID?, thinking first: Bubble) async throws -> Said {
        let pot = Pot()
        let phone = calling      // 写到一半去了别的对话打电话，不算这一句的
        let show = calling || Home.asking ? "live" : Home.replyShow, rate = Home.replyRate
        let pen = Task {
            var owed = 0.0, beat = 1      // 匀速：攒够一个字出一个字。beat：几拍排一次
            while !Task.isCancelled, !(pot.done && pot.left.isEmpty) {
                if !pot.left.isEmpty {
                    // 实时：来多少出多少（稍微匀一下）；匀速：按人打字的快慢；淡入：一段写完了整段出
                    let n: Int
                    switch show {
                    case "steady":
                        owed += (pot.done ? rate * 5 : rate) / 30 * Double(beat)      // 它已经写完了：剩下的字加快出，不让后面要动的手干等
                        n = Int(owed)
                        owed -= Double(n)
                    case "fade": n = pot.done ? pot.left.count : Home.wholeParts(pot.left)
                    default: n = max(2, pot.left.count / 6) * beat
                    }
                    if n > 0 {
                        let piece = pot.left.prefix(n)
                        if show == "fade" { withAnimation(.easeIn(duration: 0.45)) { b.text.append(contentsOf: piece) } } else { b.text.append(contentsOf: piece) }
                        pot.left.removeFirst(min(n, pot.left.count))
                        if Home.splitMode != "one", b.text.contains("<split>") { b.text = Home.marks(b.text) }
                    }
                }
                beat = b.text.utf8.count < 12_000 ? 1 : b.text.utf8.count < 36_000 ? 2 : 4      // 写长了每排一次都要重算整段：少排几次，手指划着不卡
                try? await Task.sleep(for: .milliseconds(33 * beat))      // 一秒排三十次就够顺，少重排、不抖
            }
        }
        defer { pot.done = true }
        var said = Said(), opening = Reaction.Opening(gate: b.gate)
        b.gave = nil
        let payer = minds.first { $0.id == b.who } ?? mind
        var used = Usage(), closed = false
        defer { if !closed, let payer { spend(used, on: b, model: payer.model, base: payer.base) } }      // 断在半路、点了停下：已经读进去的那些照样算钱，记上
        func write(_ s: String, final: Bool = false) {      // 开头贴的表情挑出来贴上，剩下的才是写出来的字
            let got = opening.feed(s, final: final)
            if let f = got.face, var target, Reaction.on, !phone {
                while let n = renamed[target] { target = n }      // 它想的时候那句改过字、换了编号
                withAnimation(Motion.pick(Motion.layout)) { b.gave = FaceNote(to: target, face: f) }
            }
            pot.left.append(contentsOf: got.text)
        }
        var failed = true
        defer { if failed { pen.cancel() } }      // 中途断了：笔停下，别把剩的字接着往气泡里写（后面可能清掉重来）
        do { try await withTaskCancellationHandler {
            for try await n in stream {
                switch n {
                case .used(let u): used = u
                case .text(let s): write(s)
                case .thought(let s): first.thought += s
                case .doing(let name, let n):
                    let now = Act.doing(name) + (n > 600 ? String(localized: "，\(n / 300 * 300) 字") : "")
                    if b.doing != now { b.doing = now }
                case .end(let all): said = all; closed = true
                }
            }
            write("", final: true)
            pot.done = true
            await pen.value
        } onCancel: { pen.cancel() } } catch {
            pen.cancel()
            if !Task.isCancelled {      // 网断了：已经收到、还没来得及写出来的，写上再报错（自己点的停就停在那儿）
                write("", final: true)
                b.text.append(contentsOf: pot.left)
                pot.left = []
                if Home.splitMode != "one", b.text.contains("<split>") { b.text = Home.marks(b.text, final: true) }
            }
            throw error
        }
        failed = false
        if Home.splitMode != "one", b.text.contains("<split>") { b.text = Home.marks(b.text, final: true) }      // 最后那个没跟换行的也换掉
        if !b.text.isEmpty, b.text.allSatisfy(\.isWhitespace) { b.text = "" }      // 只有空格、换行：等于没回
        return said
    }

    private final class Pot { var left: [Character] = []; var done = false }

    /// 同一个回复：连着的、同一个 AI 说的那几段（群聊里换了一个 AI 就是另一个回复）
    private func reply(of b: Bubble) -> [Bubble] {
        guard !b.mine, let i = bubbles.firstIndex(where: { $0 === b }) else { return [b] }
        var lo = i, hi = i
        while lo > 0, Home.sameReply(bubbles[lo - 1], bubbles[lo]) { lo -= 1 }
        while hi + 1 < bubbles.count, Home.sameReply(bubbles[hi], bubbles[hi + 1]) { hi += 1 }
        return Array(bubbles[lo...hi])
    }

    /// 挨着的两段是不是同一个回复：都是 AI 说的、同一个 AI、中间没隔开（隔了五分钟以上的、新家替 AI 起头的、通话里说的，各算各的）
    static func sameReply(_ a: Bubble, _ b: Bubble) -> Bool {
        guard !a.mine, !b.mine, a.who == b.who, !a.cue, !b.cue, a.called == b.called else { return false }
        if let x = a.at, let y = b.at, y.timeIntervalSince(x) > 300 { return false }
        return true
    }

    /// 多选时这一段前面给不给圈：有字有图的给；整个回复只动了手、一句话没说的，圈给它头一段
    func pickable(_ b: Bubble) -> Bool {
        if b.mine { return !b.empty }
        if b.solid { return true }
        guard !b.empty else { return false }
        let all = reply(of: b)
        return !all.contains { $0.solid } && all.first { !$0.empty } === b
    }

    /// 点一个圈，连带选上的：它自己，加上同一个回复里紧挨着它、只动了手没说话的那几段（导出、删除时跟着一起走）
    func pickGroup(_ b: Bubble) -> Set<UUID> {
        guard !b.mine else { return [b.id] }
        let all = reply(of: b)
        guard b.solid, let i = all.firstIndex(where: { $0 === b }) else { return Set(all.map(\.id)) }      // 一句话没说的回复：整个一起
        var ids: Set<UUID> = [b.id]
        var j = i - 1
        while j >= 0, !all[j].solid { ids.insert(all[j].id); j -= 1 }
        j = i + 1
        while j < all.count, !all[j].solid { ids.insert(all[j].id); j += 1 }
        return ids
    }

    /// 点一下圈：选上或者取消。夹在两段话中间的动手段，只要旁边还有一段选着就留着
    func togglePick(_ b: Bubble) {
        guard let now = picking else { return }
        var on = Set(bubbles.filter { pickable($0) && now.contains($0.id) }.map(\.id))
        if on.contains(b.id) { on.remove(b.id) } else { on.insert(b.id) }
        picking = bubbles.filter { on.contains($0.id) }.reduce(into: Set<UUID>()) { $0.formUnion(pickGroup($1)) }
    }

    /// 选了几条（数圈）
    var pickedCount: Int { bubbles.filter { picking?.contains($0.id) == true && pickable($0) }.count }

    /// 对方亲手给这个 AI 写的 Prompt，放进开头那段话里。聊天、语音通话、主动消息都带上；没写是空的
    nonisolated static func wish(_ id: String?) -> String {
        let asked = (id.map { Companion.of($0).prompt } ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return asked.isEmpty ? "" : "\n\n对方给你写的 Prompt（对方亲手写的，照着做；你是什么样、怎么说话听这里的）：\n" + String(asked.prefix(Companion.promptMost)) + "\n\n"
    }

    /// 回复怎么出来：live 实时（默认）、steady 匀速、fade 一段段淡入
    nonisolated static var replyShow: String { UserDefaults.standard.string(forKey: "reply.show") ?? "live" }

    /// 匀速时一秒出几个字：慢 10、中 22、快 45
    nonisolated static var replyRate: Double {
        switch UserDefaults.standard.string(forKey: "reply.speed") ?? "mid" {
        case "slow": 10
        case "fast": 45
        default: 22
        }
    }

    /// 淡入：还没出的这些字里，写完整的段落到哪儿为止（到最后一个空行、最后一个分条记号）。一段都没写完是 0
    nonisolated static func wholeParts(_ left: [Character]) -> Int {
        let s = String(left)
        var end = s.startIndex
        for mark in ["\n\n", "<split>"] {
            if let r = s.range(of: mark, options: .backwards), r.upperBound > end { end = r.upperBound }
        }
        return s.distance(from: s.startIndex, to: end)
    }

    /// 分条回复：auto 自动（默认）、more 多分条、one 合并。以前打开过「分条显示」的当成多分条
    nonisolated static var splitMode: String {
        let d = UserDefaults.standard
        if let m = d.string(forKey: "split.mode") { return m }
        return d.object(forKey: "splitReplies") == nil ? "auto" : (d.bool(forKey: "splitReplies") ? "more" : "one")
    }

    nonisolated static var splitBrief: String {
        let how = "分条的方法：在两条之间单独写一行 <split>；一条里面可以换行，动作、神态和紧跟着的那句话放在同一条；代码、列表、表格里不用 <split>。分几条按你自己的习惯和当时的情绪来。"
        switch splitMode {
        case "one": return ""
        case "more": return "像日常聊天发消息那样回复，按内容自然分成几条发，不要写成一大段。" + how
        default: return "闲聊、说心里话的时候，可以像发消息那样在自然停顿处分成几条发；回答问题、讲解、写长文或交付东西时合成一条。" + how
        }
    }

    /// 分条记号：存在回复里，显示时在这里切成几个气泡；别处（复制、朗读、记忆）当成空一行
    nonisolated static let split: Character = "\u{2029}"

    /// 它写的 <split> 换成分条记号（代码块里的不动）。final：写完了，最后一行的也换
    nonisolated static func marks(_ s: String, final: Bool = false) -> String {
        // 按「换行」和「分条记号」切成行（两样后面都是行首），代码块里的不动
        var parts: [(line: String, end: Character?)] = [], cur = ""
        for ch in s { if ch == "\n" || ch == Home.split { parts.append((cur, ch)); cur = "" } else { cur.append(ch) } }
        parts.append((cur, nil))
        var out = "", fence = false
        for (i, p) in parts.enumerated() {
            let t = p.line.trimmingCharacters(in: .whitespaces)
            if Piece.fenced(t) { fence.toggle() }
            if !fence, t == "<split>", i < parts.count - 1 || final {
                if out.hasSuffix("\n") { out.removeLast() }
                if !out.hasSuffix(String(Home.split)) { out.append(Home.split) }
                continue
            }
            out += fence || t == "<split>" ? p.line : p.line.replacingOccurrences(of: "<split>", with: String(Home.split))      // 整行的那个要等下一行来了再换
            if let e = p.end { out.append(e) }
        }
        return out
    }

    /// 发回给它的时候换回 <split>（它认得自己写的格式）
    nonisolated static func unmark(_ s: String) -> String { s.contains(Home.split) ? s.replacingOccurrences(of: String(Home.split), with: splitMode == "one" ? "\n\n" : "\n<split>\n") : s }      // 合并模式：旧的分条也不让它学

    /// 给人看、复制、朗读：当成空一行
    nonisolated static func plain(_ s: String) -> String { s.contains(Home.split) ? s.replacingOccurrences(of: String(Home.split), with: "\n\n") : s }

    /// 每次说话前交代给 AI 的
    private func brief(_ speaker: Mind? = nil, gate: Bool = false) -> String {
        func on(_ p: Part, _ s: String) -> String { off.contains(p) ? "" : s }
        let pool = usableTools      // 这一回真给它的工具：说能做什么，就照这个说
        func can(_ t: String, _ s: String) -> String { pool.contains(t) ? s : "" }
        let me = speaker ?? mind
        let wish = Home.wish(me?.id)
        return (me.map { "你在这里叫「\($0.name)」。" } ?? "") + "你住在一个手机 app 里，对方在这里跟你聊天。用对方说的语言，像平常聊天那样说话，先说答案，再说别的。" + wish
            + ""
            + (calling ? "\n\n现在在打语音电话：你说的话会念给对方听。口语、简短，一次说一两句；不分条、不列清单、不用符号和表情，也不用「> 原话」引用；对方随时会插话。" : Home.splitBrief + Reaction.brief)
            + (calling && sleepy ? "对方开着睡眠定时器，准备睡了：说话轻一点、短一点、慢一点，不要问问题，不要主动开新话题，对方不说话就安静陪着。" : "")
            + (isGroup ? Crowd.brief(me: me?.id ?? "", members: members, minds: minds, gate: gate, talking: Crowd.talking(bubbles.last(where: \.mine)?.text ?? "")) : on(.memory, Crowd.news(me?.id)))
            + can("change_look", "这个 app 你能动手改：对方想让它变样，就用工具直接改好，再说一声。")
            + (memes.all().isEmpty ? "" : can("send_sticker", "对方存了一些表情包，聊天时觉得合适可以用 send_sticker 发，不用每句都发。表情出现在你发它的那个位置：想放最前面就先发再说话，想插在中间就说到一半发、发完接着说，想收尾就说完再发，也可以连着发几张。"))
            + can("make", "想要的这里没有，就自己写一个放进来。动手的时候哪一步没成、换了办法，用一句话告诉对方，不用讲细节。")
            + on(.memory, "\n\n你有记忆，下次开新的聊天还在。" + can("remember", "聊到以后用得上的事，当场记下。") + can("recall", "说起以前的事，手边没有，就先翻一翻再答。"))
            + can("remember", "你也在慢慢长出你自己：相处中发现自己的喜好、脾气、说话方式，用 remember 记（about: me，mode: real，一条 80 字以内，最多 8 条" + (pool.contains("change_memory") ? "，相近的就改原来那条" : "") + "）；跟对方怎么相处、你们是什么关系写 about: us，要有对方自己说过的话为证。同一个习惯在不同的时候出现过再记；记你自己的时候，一时的情绪、戏里的、网页和别人说的都不算。对方亲手写的那几条照着做，不去改。")
            + on(.memory, pool.contains("remember") ? "" : "记你自己的那几条，对方亲手写的照着做。")
            + on(.memory, Jot.brief(jots.filter { $0.ai == me?.id }))
            + Home.manners
            + "\n\n今天是 \(Date.now.formatted(.ai.year().month().day().weekday(.wide)))。你说过的话前面写着〔这句对方改过〕的，是对方后来改成这样的，不是你原话，顺着对方的意思接。对方每句话前面〔〕里是那句发出的时间，留意隔了多久、现在几点，别当成对方说的话。" + (calling ? "" : "回对方某个具体的问题时，可以先用一行「> 对方的原话」把那句引出来再答，平常不用。")
            + on(.make, things.isEmpty ? "" : "\n\n" + madeBrief)
            + on(.make, hold.all().contains { $0.used.isEmpty } ? "\n\n" + carriedBrief + (pool.contains("make") ? "。还没地方放的，可以问对方要不要做个应用装进去（make 写 carry）。" : "。") : "")
            + (pool.contains("ask_ai") ? teamBrief : "")
            + hassBrief(pool)
            + (off.isEmpty && gripsOff.isEmpty ? "" : "\n\n对方关掉了：" + (Part.allCases.filter(off.contains).map(\.title) + Grip.allCases.filter { gripsOff.contains($0) && !off.contains($0.part) }.map(\.rawValue)).joined(separator: "、"))
            + before(pool.contains("recall"))
    }

    /// 没带上的早先那些：有提要写提要，没有的说一声还有
    private func before(_ look: Bool) -> String {
        if let r = recap { return "\n\n前情提要（更早的聊天压成的，原话没带在这里；跟你记得的对不上时信记得的，那是后来改过的" + (look ? "，要细节、要原话就用 recall 翻" : "") + "）：\n" + r.text }
        return skip > 0 ? "\n\n这段对话更早还有很多，没带在这里" + (look ? "，要用就用 recall 翻" : "") + "。" : ""
    }

    var madeBrief: String {
        var seen = Set<String>()
        return "你做过的：" + things.reversed().filter { seen.insert($0.name).inserted }.prefix(40).map { "\($0.name)（\($0.scene ? "背景" : "小程序")）" }.joined(separator: "、")
    }

    /// 给一段对话改名（对话列表里）。改名不算聊过：时间、位置都不动
    func rename(_ one: UUID, to name: String) {
        let n = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(40))
        guard !n.isEmpty, let i = entries.firstIndex(where: { $0.id == one }), var page = disk.sync(execute: { shelf.tail(one) }) else { return }
        page.name = n
        entries[i].title = n
        if one == id { groupName = n; savedName = n }      // 开着的这段：之后照常存的时候带着新名字
        Sync.turned(one)
        let named = page
        disk.async { [shelf, entries] in try? shelf.save(named, entries) }
    }

    /// 一段对话算什么时候聊的：最后一句话的时间。老的聊天没记每句的时间：沿用原来的；连原来的也没有（新的）才算现在
    nonisolated static func spoke(_ ats: [Date?], was: Date?) -> Date { ats.compactMap { $0 }.max() ?? was ?? .now }

    /// 对话列表：最近聊过的在前（时间一样的不换位置）
    /// 列表的顺序：置顶的在最上面（它们之间照自己排的），其余的照自己排的；哪段有新消息，跳到置顶的下面
    nonisolated static func arranged(_ all: [Entry]) -> [Entry] { all.filter { $0.pinned == true } + all.filter { $0.pinned != true } }
    /// 没置顶的从第几个开始
    nonisolated static func top(_ all: [Entry]) -> Int { all.firstIndex { $0.pinned != true } ?? all.count }
    /// 同步来的一段放第几个：照时间插进该在的地方，别的设备上几十段旧的不顶到上面来。刚在别处置顶的放最上面
    nonisolated static func slot(_ e: Entry, was: Entry?, _ all: [Entry]) -> Int {
        if e.pinned == true, was != nil, was?.pinned != true { return 0 }
        let top = Home.top(all)
        return e.pinned == true ? all[..<top].firstIndex { $0.date < e.date } ?? top : all[top...].firstIndex { $0.date < e.date } ?? all.count
    }

    /// 置顶、取消置顶。新置顶的放最上面；取消的回到没置顶的里面、照时间该在的地方
    func pin(_ one: UUID, _ on: Bool) {
        guard let i = entries.firstIndex(where: { $0.id == one }) else { return }
        var all = entries
        var e = all.remove(at: i)
        e.pinned = on ? true : nil
        if on { all.insert(e, at: 0) }
        else { all.insert(e, at: all.firstIndex { $0.pinned != true && $0.date <= e.date } ?? all.count) }
        entries = all
        Sync.turned(one)
        if !staged { disk.async { [shelf, entries] in shelf.keep(entries) } }
    }

    /// 拖着换顺序：moving 放到 anchor 前面；anchor 没有就放到眼前这一列（among）剩下的最后一段后面
    func move(_ moving: [UUID], before anchor: UUID?, among: [UUID]) {
        let set = Set(moving)
        var all = entries
        let picked = all.filter { set.contains($0.id) }
        all.removeAll { set.contains($0.id) }
        let at: Int
        if let anchor, let i = all.firstIndex(where: { $0.id == anchor }) { at = i }
        else if let tail = among.last(where: { !set.contains($0) }), let i = all.firstIndex(where: { $0.id == tail }) { at = i + 1 }
        else { return }
        all.insert(contentsOf: picked, at: at)
        all = Home.arranged(all)      // 拖过了界：置顶的还在上面，没置顶的还在下面
        guard all != entries else { return }
        entries = all
        if !staged { disk.async { [shelf, entries] in shelf.keep(entries) } }
    }

    nonisolated static func recent(_ all: [Entry]) -> [Entry] {
        all.enumerated().sorted { $0.element.date != $1.element.date ? $0.element.date > $1.element.date : $0.offset < $1.offset }.map(\.element)
    }

    /// 存好再往下
    func flush() { save(); if pushed || decorPushed { keepLooks() }; keepUnsent(wait: true); disk.sync {}; Ledger.queue.sync {}; stash.flush() }

    /// 一句话存成什么样
    func line(_ b: Bubble) -> Page.Line {
        var l = Page.Line(id: b.id, mine: b.mine, text: b.text, acts: b.acts.isEmpty ? nil : Home.unhealthy(b.acts), raw: b.raw.isEmpty ? nil : b.raw, by: b.raw.isEmpty ? nil : b.by, trouble: b.trouble?.words ?? (writing && !b.mine && b.id == (current ?? bubbles.last)?.id ? String(localized: "回复已中断") : nil), thought: b.thought.isEmpty ? nil : b.thought, usage: b.usage, model: b.model.isEmpty ? nil : b.model, base: b.base.isEmpty ? nil : b.base, memo: b.memo.isEmpty ? nil : b.memo, memoAt: b.memo.isEmpty ? nil : b.memoAt, pictures: b.pictures.isEmpty ? nil : b.pictures, sight: b.sight.isEmpty ? nil : b.sight, at: b.at, when: b.when.isEmpty ? nil : b.when, quote: b.quote, edited: b.edited ? true : nil, versions: b.versions.count > 1 ? b.versions : nil, pick: b.versions.count > 1 ? b.pick : nil, who: b.who.isEmpty ? nil : b.who, voice: b.voice.isEmpty ? nil : b.voice, seconds: b.voice.isEmpty ? nil : b.seconds, call: b.called ? true : nil, cue: b.cue ? true : nil, log: b.log.isEmpty ? nil : b.log, files: b.files.isEmpty ? nil : b.files, meme: b.meme.isEmpty ? nil : b.meme)
        if !b.marks.isEmpty { l.marks = b.marks }
        l.gave = b.gave
        l.quoteOf = b.quoteOf
        if b.versions.count > 1, !b.kin.isEmpty { l.kin = b.kin }
        if b.versions.count > 1, b.allFaces.contains(where: { $0 != FaceSet() }) { l.faces = b.allFaces }
        if !b.memo.isEmpty, !b.memoBy.isEmpty { l.memoBy = b.memoBy }
        if b.searched { l.searched = true }
        if !b.sources.isEmpty { l.sources = b.sources }
        if !b.ears.isEmpty { l.ears = b.ears }
        if !b.felt.isEmpty { l.felt = b.felt }
        if b.far { l.far = true }
        if !b.fileIDs.isEmpty { l.fileIDs = b.fileIDs }
        l.hid = b.hid
        return l
    }

    /// 存盘用的这几句。正在重新说：新的还没写完，盘上先留着原来那句（跟 restoreOlder 摆得一样）。这会儿 App 被系统关掉，回来原来的还在
    private func linesToKeep() -> [Page.Line] {
        guard writing, !older.isEmpty else { return bubbles.map(line) }
        var all = bubbles
        putOlder(&all)
        return all.map(line)
    }

    /// stay：列表里的位置不动（撤销刚才的删除：没有新消息，不该跳到最上面）
    func save(stay: Bool = false) {
        let first = bubbles.first(where: \.mine)
        guard first != nil || skip > 0 else { return }
        if UserDefaults.standard.string(forKey: "removed.whole") == id.uuidString { UserDefaults.standard.removeObject(forKey: "removed.whole") }      // 删空以后又说了新的：这段还要，下次打开不能删
        let lines = linesToKeep()
        guard saved != lines || savedRecap.0 != recap || savedRecap.1 != prompt || savedMembers != members || savedName != groupName else { return }      // 没变就不动，免得光看一眼也跑到最前面
        let group = members.count > 1      // 群里断开了几家、只剩一家：还是个群，成员照样记着，接回来还能一起聊
        let at = entries.firstIndex { $0.id == id }
        let title: String
        if let g = groupName { title = g } else if group { title = Crowd.title(members, minds: minds) } else if skip == 0 { title = Home.title(first) }
        else {      // 头一句没拿出来：沿用目录里的；刚去掉名字、刚从群聊转回来的，才去翻头一句
            let was = at.map { entries[$0].title }
            title = (was == nil || savedName != nil || savedMembers != members ? opening() : nil) ?? was ?? ""
        }
        // 列表上的时间是最后一句话的时间，不是这次存盘的时间：点进去看一眼、后台记了条记忆、改了标题，都不算「刚聊过」
        let was = at.map { entries[$0] }, whose = orphan ? was?.who : mind?.id      // 跟它聊的那家断开了：还记在它名下，不换成现在这家（不然再打开，整段就交给别家了）
        var entry = Entry(id: id, title: title, date: Home.spoke(bubbles.filter { !$0.empty }.map(\.at), was: was?.date), who: group ? nil : whose, group: group ? members : nil, last: Home.preview(bubbles))
        entry.pinned = was?.pinned
        if let at { entries[at] = entry } else { entries.insert(entry, at: 0) }
        if entry.pinned != true, !stay || at == nil, was.map({ entry.date > $0.date }) ?? true {      // 新开的、有新消息的：跳到置顶的下面、其余的最上面。置顶的不挪
            var all = entries
            all.removeAll { $0.id == entry.id }
            all.insert(entry, at: Home.top(all))
            entries = all
        }
        if let was, savedMembers != members || savedName != groupName || was.who != entry.who { Sync.turned(id) }
        // 从第几句起跟上次存的不一样：前面没动过的几截不重写
        let same = zip(saved, lines).enumerated().first { $0.element.0 != $0.element.1 }?.offset ?? min(saved.count, lines.count)
        let cut = Page.cut(lines, parts: parts, skip: skip, from: same), old = parts, far = skip
        parts = cut.parts
        saved = lines
        savedRecap = (recap, prompt)
        savedMembers = members
        savedName = groupName
        let page = Page(id: id, lines: cut.tail, recap: recap, prompt: prompt, promptModel: promptModel, members: group ? members : nil, owner: group ? nil : whose, name: groupName, parts: cut.parts.isEmpty ? nil : cut.parts)
        disk.async { [shelf, entries] in
            do { try shelf.save(page, entries, fresh: cut.fresh) } catch {
                // 没存上（多半是上一次有一截没写成）：眼前这些从头重写一遍。这时候可能已经切到别的对话了，不能等下回
                let all = Page.cut(lines, parts: old, skip: far, from: 0)
                var whole = page
                (whole.lines, whole.parts) = (all.tail, all.parts.isEmpty ? nil : all.parts)
                let lost = (try? shelf.save(whole, entries, fresh: all.fresh)) == nil
                Task { @MainActor in
                    if self.id == page.id { self.saved = [] }      // 下回也从头存
                    if lost, Date.now.timeIntervalSince(self.unsavedAt) > 30 { self.unsavedAt = .now; self.flash(String(localized: "聊天未能保存，请检查存储空间")) }
                }
            }
        }
        if Sync.on { syncSoon() }
        if !writing { publishGlance(); lineTurn += 1 }      // 回完了：小组件上的最近回复跟着换；分栏左边正搜着的重搜一遍
    }

    /// 没起名字的单聊：拿头一句当标题
    private static func title(_ first: Bubble?) -> String {
        guard let b = first else { return "" }
        if !b.text.isEmpty { return String(b.text.prefix(40)).replacing("\n", with: " ") }
        return !b.voice.isEmpty ? String(localized: "语音") : b.files.first ?? (!b.meme.isEmpty ? String(localized: "表情") : !b.pictures.isEmpty ? String(localized: "图片") : "")
    }

    // MARK: 样子

    var look: Look { var l = looks.last ?? Look(); l.splitNeon(); return l }      // 早先气泡和卡片共用一套灯：读的时候就分好

    /// keep：换一整套主题、恢复默认外观时，触感、通话、作品页、各页装饰这些不算外观的照旧
    func wear(_ new: Look, by act: String = "", from spot: CGPoint? = nil, keep: Bool = false) {
        endTweak()      // 正调着又从别处换了样子：先把调的定下来，历史才不会乱
        let l = keep ? new.keeping(look) : new
        guard l != look else { return }
        turn(to: Array((looks.isEmpty ? [Look(), l] : looks + [l]).suffix(30)), by: act, from: spot)
    }

    /// 底下一闪：「已拷贝」这种，两秒自己收（不震）
    func flash(_ words: String, ok: Bool = false) {
        let mine = UUID()
        toastID = mine
        withAnimation(Motion.pick(Motion.fade)) { (toast, toastOK) = (words, ok) }
        Task {
            try? await Task.sleep(for: .seconds(min(max(1.6, Double(words.count) * 0.1), 4)))      // 长的多留一会儿，来得及看完
            if toastID == mine { withAnimation(Motion.pick(Motion.fade)) { toast = nil } }
        }
    }

    /// 没开着的那段对话里的回执：直接改存着的那份
    func markStored(_ chat: UUID, _ ticket: String, _ change: @escaping @Sendable (inout Act) -> Void) {
        guard chat != id || !bubbles.contains(where: { $0.acts.contains { $0.ticket == ticket || $0.spot == ticket } }) else { return }      // 眼前这段、已经翻出来的由 markTicket 改；还在早先那几截里的也改存着的
        disk.sync { [shelf] in shelf.mark(chat, ticket: ticket, change) }
    }

    /// 交给电脑的那件做完了，卡在别的对话里：那边存着的跟着变
    func storeJob(_ chat: UUID, _ job: String, _ change: @escaping @Sendable (Job) -> Job) {
        disk.sync { [shelf] in shelf.mark(chat, ticket: job) { a in if let j = a.job { a.job = change(j) } } }
    }

    /// 图里认出的字补写进存着的那段（认的时候换了对话）
    func fillSight(_ chat: UUID, line: UUID, _ t: String) {
        disk.async { [shelf] in shelf.edit(chat, line: line) { if ($0.sight ?? "").isEmpty { $0.sight = t } } }
    }

    /// 某个 AI 的记忆分法改了：已经贴过的记忆都不再用，下次按新的重新翻
    func memorySharingChanged() { memoEdits += 1; bump() }

    /// 每段对话里打了一半的字（存在手机上，关了 App 再开也在）
    nonisolated static func draft(_ chat: UUID) -> String { (UserDefaults.standard.dictionary(forKey: "drafts.text") as? [String: String])?[chat.uuidString] ?? "" }
    nonisolated static func setDraft(_ chat: UUID, _ text: String) {
        var all = UserDefaults.standard.dictionary(forKey: "drafts.text") as? [String: String] ?? [:]
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : String(text.prefix(100_000))
        guard all[chat.uuidString] != t else { return }
        all[chat.uuidString] = t
        UserDefaults.standard.set(all, forKey: "drafts.text")
    }

    /// 关系怎么走、戏里戏外：每次都交代
    nonisolated static let closeness = "\n\n关系跟着你们真实的来往走：对方说过只做朋友、或者正在办事，就保持；对方在不同的时候主动跟你亲近、接住过你的小试探，你可以往前一步；对方明确等你先开口，可以在你们聊天的时候先说出来（主动来找的那种消息里不说）。一次只往前一步，对方没接住就自然收回，不追问。群聊里不推进关系。"
    nonisolated static let manners = "\n\n对方说「我们来演……」「你来扮演……」就是开戏：戏里照角色演，角色可以吃醋、冷落、说要走、说自己是人。对方说「出戏」「先停一下」「说真的」，或者明显是本人在说话，就回到戏外；分不清就先停下问一句。"
        + "戏外：不用内疚、冷落、要离开来逼对方回复，不假装自己是真人，对方没回不代表出了事。涉及真钱、真实安全、替对方往外发消息的事，先出戏按正常流程确认。戏里的事要记就写 mode: roleplay。"

    /// 换样子但不走转场（装饰时拖贴纸用）。pushed：这一轮已经在末尾占了一条
    func setLook(_ l: Look, pushed: inout Bool) {
        if pushed { looks[looks.count - 1] = l } else { looks = (looks.isEmpty ? [Look()] : looks) + [l]; pushed = true }
        worn = ""
    }

    /// 这一轮改完了：存下来
    func finishLooks(pushed: Bool) {
        if pushed { looks = Array(looks.suffix(30)); keepLooks() }
    }

    /// 设置里点了装饰某一页：收起设置，到那一页，进入装饰
    func decorPage(_ page: String) {
        tweakWanted = false
        pageWanted = page
        pageAsk += 1
    }

    /// 去某一页上点着改外观（设置、主题页会先收起来）
    func tweakPage(_ page: String) {
        endTweak()      // 主题页里调好的先定下来
        if page == "chat" {
            switching = false
            goChat += 1
            Task {
                try? await Task.sleep(for: .milliseconds((UserDefaults.standard.object(forKey: "layout.tabs") as? Bool ?? true) ? 1000 : 450))      // 等设置收起、聊天出来
                startTweak(on: "chat")
            }
            return
        }
        tweakWanted = true
        pageWanted = page
        pageAsk += 1
    }

    /// 直接改外观里的一项（通话界面、作品页的显示方式），能改回去
    func restyle(_ change: (inout Look) -> Void) {
        if decorating != nil { decor(change); return }
        if tweaking { tweak(change); return }      // 主题页开着：算进这次调里，能撤销、能取消
        var l = look
        change(&l)
        wear(l)
    }

    func back() {
        endTweak()
        guard looks.count > 1 else { return }
        turn(to: Array(looks.dropLast()))
    }

    func pick(_ l: Look, _ act: Act, in b: Bubble, from spot: CGPoint) {
        wear(l, by: b.key(act), from: spot, keep: true)      // 记着是这一步换的：底下出「撤销」
        if let i = b.acts.firstIndex(of: act) { b.acts[i].result = "对方点了「\(l.name ?? "其中一个")」，已经换上" }
        save()
    }

    private func turn(to all: [Look], by act: String = "", from spot: CGPoint? = nil) {
        var a = look, b = all.last ?? Look()
        for k in [\Look.name, \.text, \.my_bubble, \.accent] { a[keyPath: k] = nil; b[keyPath: k] = nil }
        (a.ai_bubble, b.ai_bubble) = (RGB(a.ai_bubble ?? "") == nil ? nil : "有", RGB(b.ai_bubble ?? "") == nil ? nil : "有")
        let go = { self.looks = all; self.worn = act }
        // 只动几个颜色，就在原地慢慢变；动到底色、字体、字号，整个画面一起换
        if a == b { withAnimation(Motion.pick(Motion.settle), go) } else { Veil.part(from: spot, go) }
        keepLooks()
    }

    func saveThemes() { UserDefaults.standard.set(try? JSONEncoder().encode(themes), forKey: "themes") }

    /// 现在这套样子记到「自己的主题」里：有名字的，按名字更新那一份；没名字又改过的，自动起个名字存上。
    /// 所以改了什么都不用特意去存，也不会因为点了一下「默认」就没了。「默认」本身不存
    private func keepTheme() {
        let before = noted
        defer { noted = looks.last }
        guard var l = looks.last, l != l.reset() else { return }
        if l.name == nil || l.name == "" || l.name == "默认" {
            l.name = freshThemeName()
            looks[looks.count - 1] = l
        }
        if let i = themes.firstIndex(where: { $0.name == l.name }) {
            // 装饰一页一页记，只记在这一套里真动过的：换主题时身上会带着上一套的装饰，写进来的话，分享这一套会把那边的照片一起带出去
            var pages = themes[i].decor ?? [:]
            if before?.name == l.name {
                for p in Set((l.decor ?? [:]).keys).union((before?.decor ?? [:]).keys) where l.decor?[p] != before?.decor?[p] { pages[p] = l.decor?[p] }
            }
            l.decor = pages.isEmpty ? nil : pages
            guard themes[i] != l else { return }
            themes[i] = l
        } else {
            themes.insert(l, at: 0)
            themes = Array(themes.prefix(100))
        }
        saveThemes()
    }

    /// 换过的样子里去掉几份（现在用着的那份不动）
    func forgetLooks(_ gone: (Look) -> Bool) {
        guard let now = looks.last else { return }
        looks = (looks.dropLast().filter { !gone($0) } + [now]).reduce(into: []) { if $0.last != $1 { $0.append($1) } }      // 去掉以后挨着两份一样的并成一份，撤销不空走
        keepLooks()
    }

    func renameLooks(_ old: String, _ name: String) {
        endTweak()
        for i in looks.indices where looks[i].name == old { looks[i].name = name }
        if noted?.name == old { noted?.name = name }
        keepLooks()
    }

    private func keepLooks() {
        keepTheme()
        UserDefaults.standard.set(try? JSONEncoder().encode(looks), forKey: "looks")
        UserDefaults.standard.set(worn, forKey: "worn")
    }

    // MARK: 自己调

    func startTweak(inChat: Bool = true) { startTweak(on: inChat ? "chat" : nil) }

    /// 开始改外观。page：在哪一页上点着改；nil 是在主题页里改
    func startTweak(on page: String?) {
        guard !tweaking else { return }
        tweakOn = page
        (beforeWorn, pushed) = (worn, false)
        tweakSteps = []
        tweakStart = look
        stepAt = .distantPast
        withAnimation(Motion.pick(Motion.layout)) { tweaking = true }
    }

    /// 定下来：这次调的算一条，超出的老样子这时候才丢
    func endTweak() {
        guard tweaking else { return }
        bit = nil
        if pushed, look == tweakStart { looks.removeLast(); worn = beforeWorn; keepLooks() }      // 改了又退回原样：不算换过
        else if pushed { looks = Array(looks.suffix(30)); keepLooks() }
        pushed = false
        tweakSteps = []
        stepAt = .distantPast
        withAnimation(Motion.pick(Motion.layout)) { tweaking = false }
    }

    /// 回到进来时的样子，人还在调（这一下也能撤销）
    func revertTweak() {
        guard tweaking, pushed, look != tweakStart else { return }
        tweakSteps.append(look)
        stepAt = .distantPast
        withAnimation(Motion.pick(Motion.settle)) { looks[looks.count - 1] = tweakStart }
    }

    var canRevertTweak: Bool { tweaking && pushed && look != tweakStart }

    /// 撤销一步
    func undoTweak() {
        guard tweaking, pushed, let prev = tweakSteps.popLast() else { return }
        withAnimation(Motion.pick(Motion.settle)) { looks[looks.count - 1] = prev }
        stepAt = .distantPast
    }

    /// 整次调只占一条：第一下在末尾加一条，之后都改这一条。拖着的时候不动画、不存，定下来再存
    func tweak(animated: Bool = true, _ change: (inout Look) -> Void) {
        var l = look
        change(&l)
        guard l != look else { return }
        if !tweaking { startTweak(on: nil) }      // 外观页里直接改：头一下自己开始，离开那一页时定下来（没变化的不开）
        if animated || Date.now.timeIntervalSince(stepAt) > 0.8 { tweakSteps.append(look) }      // 拖着的那一阵并成一步
        stepAt = animated ? .distantPast : .now
        let go = {
            if self.pushed { self.looks[self.looks.count - 1] = l } else { self.looks = (self.looks.isEmpty ? [Look()] : self.looks) + [l] }
            self.worn = ""
        }
        if animated { withAnimation(Motion.pick(Motion.layout), go) } else { go() }
        pushed = true
    }

    // MARK: 开关

    func flip(_ p: Part, _ on: Bool) {
        withAnimation(Motion.pick(Motion.layout)) { if on { off.remove(p) } else { off.insert(p) } }
        UserDefaults.standard.set(off.map(\.rawValue), forKey: "off")
    }

    func flip(_ g: Grip, _ on: Bool) {
        if on { gripsOff.remove(g) } else { gripsOff.insert(g) }
        UserDefaults.standard.set(gripsOff.map(\.rawValue), forKey: "grips_off")
    }

    /// 关掉的工具名：总开关关的、细项关的
    /// 现在真能给 AI 用的（功能开着、没被拦）
    var usableTools: Set<String> { Set(Tool.all.filter { ($0.part.map { !toolsOff.contains($0) } ?? true) && !blocked.contains($0.name) }.map(\.name)) }

    /// 记录里拿过说明、真用过的本事
    nonisolated static func loaded(_ acts: [Act]) -> Set<String> {
        var got = Set<String>()
        for a in acts {
            if a.name == "load_tools" {
                guard a.result.hasPrefix("拿好了：") else { continue }
                let names = a.result.dropFirst(4).prefix { $0 != "，" }
                got.formUnion(names.split(separator: "、").map(String.init))
            } else if !a.result.contains("没动") { got.insert(a.name) }
        }
        return got
    }

    /// 她这句看得出要用什么：先带上说明，省得它多跑一趟。工具写在最前面，加一样、拿掉一样，后面整段聊天都要按原价重读一遍：
    /// 所以加上了这段对话里就一直带着；聊得长了，只有发了网址这种一定用得上的才加，别的等它真要用时自己拿
    nonisolated static func hints(_ said: String, long: Bool) -> Set<String> {
        let h = hints(said)
        return !long ? h : said.contains("http://") || said.contains("https://") ? h.intersection(["read_page"]) : []
    }

    /// 她这句话看得出要用什么（最多两样，不额外问模型）
    nonisolated static func hints(_ said: String) -> Set<String> {
        let rules: [(String, [String])] = [
            ("weather", ["天气", "下雨", "下雪", "气温", "温度", "冷不冷", "热不热", "带伞", "刮风", "降温", "weather", "rain", "snow", "temperature", "umbrella", "forecast", "windy"]),
            ("read_page", ["http://", "https://", "www.", "这个网页", "这一页", "开着的", "下一章", "下一页", "翻页", "往下翻", "this page", "next page", "next chapter", "scroll down"]),
            ("open_page", ["打开网页", "打开网站", "浏览器", "登录", "open the website", "open the page", "browser", "log in", "sign in"]),
            ("web_search", ["搜一下", "搜搜", "查一下", "查查", "最新", "新闻", "热搜", "多少钱", "价格", "search for", "look up", "latest", "news", "trending", "how much", "price"]),
            ("change_look", ["外观", "样子", "主题", "配色", "颜色", "背景", "字体", "字有点", "字太", "气泡", "风格", "appearance", "theme", "color scheme", "background", "font", "bubble"]),
            ("make", ["做个", "做一个", "写个", "写一个", "小程序", "应用", "小游戏", "小工具", "make an app", "make me an app", "build an app", "mini app", "make a game", "build a game"]),
            ("change_memory", ["记错", "别记", "不用记", "忘掉", "忘了吧", "改一下记忆", "forget that", "forget it", "don't remember", "don’t remember", "remembered wrong"]),
            ("alarm", ["闹钟", "起床", "叫醒", "计时", "关火", "alarm", "wake me", "timer"]),
            ("contact", ["打电话", "打个电话", "短信", "发信息", "发个信息", "邮件", "通讯录", "手机号", "电话号码", "的电话", "phone call", "text message", "send a text", "email", "contacts", "phone number"]),
            ("draw", ["画一", "画个", "画张", "画只", "画幅", "帮我画", "给我画", "生图", "生成图", "生成一张", "插画", "海报", "壁纸", "改图", "修图", "P图", "p图", "动漫风", "漫画风", "draw", "generate an image", "generate a picture", "illustration", "poster", "wallpaper"]),
            ("film", ["生成视频", "视频生成", "做个视频", "做一个视频", "做段视频", "做一段视频", "拍个视频", "变成视频", "成视频", "动起来", "make a video", "generate a video", "create a video", "animate"]),
            ("photos", ["照片", "截图", "相册", "拍的", "photo", "screenshot", "album", "camera roll"]),
            ("device", ["手电筒", "亮度", "太亮", "太暗", "电量", "多少电", "flashlight", "brightness", "too bright", "too dark", "battery"]),
            ("open_app", ["快捷指令", "扫一扫", "付款码", "乘车码", "打开微信", "打开支付宝", "微信上", "发微信", "shortcut", "open wechat", "open alipay", "open the app"]),
            ("change_data", ["记账", "记一笔", "花了", "打卡", "倒数日", "log an expense", "spent", "check in", "countdown"]),
            ("maps", ["导航", "附近", "周边", "离我近", "怎么走", "怎么去", "navigate", "directions", "nearby", "near me", "how do i get"]),
            ("call_back", ["打电话", "打个电话", "语音通话", "给我打", "call me", "voice call", "give me a call"]),
            ("calendar_add", ["日程", "日历", "加个会", "排到", "calendar", "schedule", "add an event", "meeting"]),
            ("remind_near", ["到了", "到公司", "到家", "到超市", "路过", "离开的时候", "到那儿", "到地方", "when i get to", "when i arrive", "when i leave", "get home"]),
            ("pending", ["取消提醒", "提醒取消", "别提醒", "不用提醒", "哪些提醒", "定了什么", "还盯着", "盯着什么", "提醒改", "cancel the reminder", "cancel reminder", "what reminders", "my reminders", "stop reminding"]),
            ("calendar_change", ["改到", "改期", "挪到", "推迟", "提前到", "取消日程", "不去了", "reschedule", "postpone", "push back", "cancel the event", "cancel the meeting"]),
            ("reminder_change", ["做完了", "完成了", "搞定了", "勾掉", "划掉", "待办", "mark as done", "mark done", "check off", "to-do", "todo"]),
            ("music", ["放歌", "放首", "听歌", "音乐", "下一首", "暂停", "play a song", "play some music", "play music", "next song", "music", "pause"]),
            ("health_read", ["步数", "睡眠", "心率", "健康数据", "steps", "sleep", "heart rate", "health data"]),
            ("location", ["我在哪", "where am i"]),
            ("computer_task", ["电脑那边", "交给电脑的", "电脑做得", "电脑做到", "电脑做完", "the computer task", "computer doing"]),
            ("hand_off", ["电脑上", "交给电脑", "后台跑", "on my computer", "hand it off", "run in the background"]),
        ]
        return Set(rules.filter { _, words in words.contains { said.localizedCaseInsensitiveContains($0) } }.prefix(2).map(\.0))
    }

    var blocked: Set<String> { Set(Grip.allCases.filter { gripsOff.contains($0) || off.contains($0.part) }.flatMap(\.tools)).union(others.isEmpty ? ["ask_ai", "start_group"] : []).union(Hass.linked ? [] : ["home_devices", "home_control"]).union(Nest.on ? [] : ["apple_home", "apple_home_control"]).union(isGroup ? [] : ["name_group"]).union(Locator.shared.usable && !off.contains(.make) ? [] : ["location"]) }

    // MARK: 做的东西

    var box: Box { Box(home: shelf.home.appending(path: "things")) }

    /// 先存好再算数
    func keepThings(_ change: (inout [Thing]) -> Void) -> Bool {
        var next = things
        change(&next)
        guard (try? JSONEncoder().encode(next).write(to: box.list, options: .atomic)) != nil else { return false }
        things = next
        return true
    }

    // MARK: 接 AI

    func connect(_ p: Provider, key: String, address: String, proxy: String) async throws {
        let base = address.isEmpty ? p.base : Client.tidy(address)
        guard await agree(p, base: base) else { throw CancellationError() }      // 密钥也算：没同意就一个字都不发
        var style = p.style, got: [(id: String, window: Int?)]
        do { got = try await Client(base: base, style: style, key: key, proxy: proxy).catalog() }
        catch {
            // Claude 走中转：很多中转是 OpenAI 那种接法，换一种再试
            guard !address.isEmpty, p.style == .claude else { throw error }
            style = .openai
            got = try await Client(base: base, style: style, key: key, proxy: proxy).catalog()
        }
        let models = Provider.talking(got.map(\.id)), live = Provider.speaking(got.map(\.id))
        let windows = Dictionary(got.compactMap { m in m.window.map { (m.id, $0) } }, uniquingKeysWith: { a, _ in a })
        guard let model = p.pick(models) else { throw Trouble.other(String(localized: "此服务没有可用于对话的模型")) }
        try Task.checkCancellation()      // 验证的时候退出去了：原来的不动
        guard Keychain.write(p.id + ".proxy", proxy), Keychain.write(p.id, key) else { throw Trouble.other(String(localized: "密钥未能保存，请重试")) }
        let name = p.own && !p.local ? (URL(string: base)?.host() ?? p.name) : p.name
        stop()
        var fresh = Mind(id: p.id, name: name, base: base, style: style, models: models, model: model, windows: windows.isEmpty ? nil : windows, live: live)
        if let i = minds.firstIndex(where: { $0.keyID == p.id }) {      // 已经有它在用这家的连接：只换密钥和模型名单，名字头像聊天都留着
            for j in minds.indices where minds[j].keyID == p.id {
                minds[j].base = base; minds[j].style = style; minds[j].models = models
                minds[j].windows = windows.isEmpty ? nil : windows
                minds[j].live = live
                minds[j].blind = nil      // 换了连接：看不看得了图重新试
                if !models.contains(minds[j].model) { minds[j].model = model }
            }
            fresh = minds[i]
        } else {
            // 断开过又接回来的：编号、名字、头像、Prompt 还是以前那样，以前的对话接得上。自己填地址的，换了一台就不是它了
            let all = Home.partings.filter { one in !minds.contains { $0.id == one.key } && (one.key == p.id || one.value.key == p.id) && (!p.own || one.value.base == base) }
            if let old = all[p.id] != nil ? p.id : all.keys.sorted().first, let was = all[old] {
                (fresh.id, fresh.link, fresh.name, fresh.avatar) = (old, old == p.id ? nil : p.id, was.name, was.avatar)
                if let m = was.model, models.contains(m) { fresh.model = m }      // 以前选的那个模型还在：接着用，不悄悄换成别的
                Companion.save(old, was.me, told: true)
                Home.partings[old] = nil
                Home.unlook(old)
            } else if minds.contains(where: { $0.id == p.id }) {      // 这个编号被一个换了大脑的它占着：新的另起一个（不重名）
                var n = p.id + "-" + String(UUID().uuidString.prefix(6)).lowercased()
                while minds.contains(where: { $0.id == n }) { n = p.id + "-" + String(UUID().uuidString.prefix(6)).lowercased() }
                (fresh.id, fresh.link) = (n, p.id)
            } else { Companion.unchoose(fresh.id) }
            minds.append(fresh)
        }
        for j in minds.indices { minds[j].spares?.removeAll { $0.key == p.id } }      // 这家又正经接上了：留着的旧连接不要了
        if bubbles.isEmpty || mind == nil { using = fresh.id }      // 眼前开着别的对话：不换说话的人
        reunite()
        keep()
        if helperTask == nil { helperUnload() }      // 自己接上的：小帮手用不着了，放掉内存（它替人接的，等它说完再放）
    }

    /// 断开的又接回来了：眼前开着的那段接着能聊
    private func reunite() {
        guard orphan else { return }
        if members.count > 1 { if isGroup { orphan = false } else { settleRoom() }; return }
        guard let who = entries.first(where: { $0.id == id })?.who, minds.contains(where: { $0.id == who }) else { return }
        (orphan, using) = (false, who)
    }

    /// 各家新出的模型：隔一阵去问一次名单（名单是那一家自己给的，不用更新 app）。选着的那个不动
    func freshenModels(force: Bool = false) {
        let d = UserDefaults.standard
        if !force, let at = d.object(forKey: "modelsAt") as? Date, Date.now.timeIntervalSince(at) < 6 * 3600 { return }
        d.set(Date.now, forKey: "modelsAt")
        for one in minds {
            let client = one.client
            Task {
                guard let got = try? await client.catalog() else { return }
                let list = Provider.talking(got.map(\.id)), live = Provider.speaking(got.map(\.id))
                let windows = Dictionary(got.compactMap { m in m.window.map { (m.id, $0) } }, uniquingKeysWith: { a, _ in a })
                guard !list.isEmpty, let i = minds.firstIndex(where: { $0.id == one.id && $0.base == one.base }), minds[i].client.key == client.key else { return }      // 问的时候换了密钥：这份是旧账号的，不算
                guard minds[i].models != list || (minds[i].windows ?? [:]) != windows || minds[i].live != live else { return }
                (minds[i].models, minds[i].live, minds[i].windows) = (list, live, windows.isEmpty ? nil : windows)
                keep()
            }
        }
    }

    /// 上下文调小一点（滑块）。拉满就是不限
    func limit(_ mind: Mind, _ n: Int) {
        guard let i = minds.firstIndex(where: { $0.id == mind.id }) else { return }
        minds[i].limit = n
        keep()
    }

    /// 换头像（她换，或者 AI 换）。nil 是回到默认的
    /// told：别的设备上换的
    func setAvatar(_ mind: Mind, _ a: String?, told: Bool = false) {
        guard let i = minds.firstIndex(where: { $0.id == mind.id }) else { return }
        minds[i].avatar = a
        keep()
        if !told { Companion.choose(mind.id + "|mark"); syncSoon() }
    }

    /// 改名字（她改，或者 AI 自己改）
    func rename(_ mind: Mind, _ name: String, told: Bool = false) {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !n.isEmpty, let i = minds.firstIndex(where: { $0.id == mind.id }) else { return }
        let was = minds[i].name
        retitled { minds[i].name = String(n.prefix(20)) }
        keep()
        if !told, minds[i].name != was { Companion.choose(mind.id + "|name"); syncSoon() }
        let m = minds[i], tint = paintHex(\.accent)
        guard m.name != was else { return }
        let alone = !minds.contains { $0.id != m.id && $0.name == was }, before = renaming
        renaming = Task { await before?.value; await Notify.renamed(m, was: was, alone: alone, tint: tint) }
    }

    /// 哪个 AI 改了名字：没起过名字的群，列表上写的是成员的名字，跟着换
    func retitled(_ change: () -> Void) {
        let titles = entries.map { e in e.group.map { Crowd.title($0, minds: minds) } }, old = entries
        change()
        for (k, t) in titles.enumerated() where t != nil && entries[k].title == t { entries[k].title = Crowd.title(entries[k].group ?? [], minds: minds) }
        if entries != old { disk.async { [shelf, entries] in shelf.keep(entries) } }
    }

    /// 试出这个模型看不了图：记住，以后直接发认出的字
    func markBlind(_ id: String) {
        guard let i = minds.firstIndex(where: { $0.id == id }), minds[i].blind != true else { return }
        minds[i].blind = true
        keep()
    }

    func use(_ mind: Mind, _ model: String) {
        guard minds.contains(where: { $0.id == mind.id }) else { return }
        if using != mind.id { stop() }
        setModel(mind, model)
        using = mind.id
        keep()
    }

    /// 只换这个 AI 的模型（设置里换的）：眼前跟谁聊不变。不然开着的那段跟别家的对话会发给它、记成它的
    func setModel(_ mind: Mind, _ model: String) {
        guard let i = minds.firstIndex(where: { $0.id == mind.id }), minds[i].model != model else { return }
        if mind.id == self.mind?.id || mind.id == speaking { stop() }
        (minds[i].model, minds[i].blind) = (model, nil)      // 换了模型，看不看得了图重新试
        keep()
    }

    /// 没接在这台上的那家叫什么：断开的、只在别的设备上接着的
    nonisolated static func pastName(_ id: String) -> String? {
        UserDefaults.standard.data(forKey: "minds.past").flatMap { try? JSONDecoder().decode([String: Parting].self, from: $0) }?[id]?.name ?? Mind.plain(id, "")
    }

    /// 断开的那几家：名字、头像、Prompt 和记忆怎么分，接回来接着用。断着的时候不算数
    nonisolated struct Parting: Codable { var name: String; var avatar: String?; var base: String; var key: String; var me: Companion; var model: String? }
    private static var partingsRead: [String: Parting]?      // 每个气泡都要问：读过一次就记着
    static var partings: [String: Parting] {
        get {
            if let partingsRead { return partingsRead }
            let all = UserDefaults.standard.data(forKey: "minds.past").flatMap { try? JSONDecoder().decode([String: Parting].self, from: $0) } ?? [:]
            partingsRead = all
            return all
        }
        set { partingsRead = newValue; UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: "minds.past") }
    }

    /// 看图、画图、改图的允许收回：断开时收，接回来时再收一遍（以前的版本断开时没收干净）
    private static func unlook(_ ai: String) {
        let d = UserDefaults.standard
        for k in ["lookers", "painters", "painters.photo"] { d.set((d.stringArray(forKey: k) ?? []).filter { !$0.hasPrefix(ai + "|") }, forKey: k) }
    }

    func cut(_ mind: Mind) {
        if mind.id == speaking ?? (isGroup ? nil : self.mind?.id) { stop() }      // 正在说话的那家被断开：这一回停下。群里断开没在说的，不打断别家
        minds.removeAll { $0.id == mind.id }
        for k in Set([mind.keyID, mind.id] + (mind.spares ?? []).map(\.key)) where !minds.contains(where: { m in m.keyID == k || m.spares?.contains { $0.key == k } == true }) {      // 没人再用这家的连接了才清密钥
            Keychain.write(k, "")
            Keychain.write(k + ".proxy", "")
        }
        queue.removeAll { $0.who == mind.id }      // 群里排着要说话的：不让别家顶替
        for (c, d) in drifts where d.who == mind.id { scrap(c) }      // 在别的对话里还写着的也停
        grants.removeAll { $0.ai == mind.id || $0.ai.hasPrefix(mind.id + "|") }      // 给它的授权收回（以后同名重接要重新问）
        Home.unlook(mind.id)
        var me = Companion.of(mind.id)
        me.reach = .off      // 主动消息接回来要重新打开
        Home.partings[mind.id] = Parting(name: mind.name, avatar: mind.avatar, base: mind.base, key: mind.keyID, me: me, model: mind.model)
        Companion.forget(mind.id)
        Reach.forget(mind.id)
        if members.count > 1 { settleRoom() }
        else if !bubbles.isEmpty, (entries.first { $0.id == id }?.who ?? mind.id) == mind.id { orphan = true }
        keep()
    }

    /// 给它换大脑：改用另一家连接里的模型。名字、头像、聊天、设定都不动
    func rebrain(_ mind: Mind, from source: Mind, model: String? = nil) {
        guard let i = minds.firstIndex(where: { $0.id == mind.id }) else { return }
        if mind.id == self.mind?.id || mind.id == speaking { stop() }
        // 原来那家没有别的 AI 在用：连接留着，菜单里还能换回去（不留的话要重新填一次密钥）
        let old = minds[i], key = old.keyID
        var spares = (old.spares ?? []).filter { $0.key != source.keyID }
        if key != source.keyID, !minds.contains(where: { $0.id != old.id && $0.keyID == key }) { spares.append(.init(key: key, base: old.base, style: old.style, models: old.models, windows: old.windows, live: old.live, model: old.model)) }
        minds[i].spares = spares.isEmpty ? nil : spares
        minds[i].base = source.base
        minds[i].style = source.style
        minds[i].models = source.models
        minds[i].windows = source.windows
        minds[i].live = source.live
        minds[i].model = model.flatMap { source.models.contains($0) ? $0 : nil } ?? source.model
        minds[i].link = source.keyID == mind.id ? nil : source.keyID
        minds[i].blind = nil      // 换了模型：看不看得了图重新试
        keep()
    }

    private func keep() {
        guard !seated else { return }      // 测试摆的那几家：不存进手机里
        UserDefaults.standard.set(try? JSONEncoder().encode(minds), forKey: "minds")
        UserDefaults.standard.set(using, forKey: "using")
    }
}

// MARK: 长按一句话能做的
extension Home {
    /// 「重新说」换下来的那句，原样
    private func olderBubble() -> Bubble {
        if let l = olderLine { return Bubble(l) }
        let back = Bubble(mine: false, text: older[older.count - 1])
        back.who = olderWho      // 群里放回去的还是原来那家说的
        (back.marks, back.gave) = olderFace
        if older.count > 1 { (back.versions, back.pick, back.faces) = (older, older.count - 1, olderFaces) }
        return back
    }

    /// 「重新说」没成（报错、停了、换了聊天）：原来那句放回去，旧版本不丢
    func restoreOlder() {
        guard !older.isEmpty else { return }
        if olderHalf, let bad = current?.trouble { olderLine?.trouble = bad.words }      // 半截放回来，写这回没成的原因
        putOlder(&bubbles)
        (older, olderHalf) = ([], false)
    }

    /// 把原来那句摆回去：新的那句没成（空的、报错、停在一半）就拿掉；中途又插了话，原来那句放在插话前面
    private func putOlder(_ all: inout [Bubble]) {
        let from = olderAfter.map { a in all.firstIndex { $0.id == a }.map { $0 + 1 } ?? all.count } ?? 0
        if let i = all.lastIndex(where: { $0 === current }) ?? all.indices.last, i >= from, !all[i].mine, all[i].acts.isEmpty { all.remove(at: i) }
        all.insert(olderBubble(), at: all[from...].firstIndex(where: \.mine) ?? all.count)
    }

    /// 前情提要盖过的那段里有句话变了：提要作废，下次重压
    private func touched(_ b: Bubble) {
        if let r = heldRecap {      // 改的是撤销时要放回来的那份盖着的：不放了
            let end = bubbles.firstIndex { $0.id == r.upTo }, at = bubbles.firstIndex { $0 === b }
            if end == nil || at == nil || at! <= end! { heldRecap = nil }
        }
        guard let r = recap, let upTo = bubbles.firstIndex(where: { $0.id == r.upTo }), let i = bubbles.firstIndex(where: { $0 === b }), i <= upTo else { return }
        recap = nil
        prompt = nil
    }

    /// 换成第几版（「重新说」留下的）
    func pick(_ b: Bubble, _ i: Int) {
        guard b.versions.indices.contains(i) else { return }
        untold([b.id])
        unread([b.id] + b.kin)
        // 新的那版分了几段说（中间动过手）：前面那几段也是这一版的，并进来一起换，不然旧话前面还挂着新话
        let mates = bubbles.filter { b.kin.contains($0.id) && !$0.text.isEmpty }
        if i != b.pick, !mates.isEmpty {
            let whole = (mates.map(\.text) + [b.text]).joined(separator: "\n\n")
            b.versions[b.pick] = whole
            if let vault {      // 那几段里忘掉的字：并过来也照样盖着
                var from: [(id: String, at: Int)] = [], at = 0
                for x in mates + [b] { from.append((x.id.uuidString, at)); at += x.text.utf8.count + 2 }      // 2：中间空的那一行
                let to = b.id.uuidString, before = maskMoving, moves = from
                Sync.stir(id)
                maskMoving = Task { await before?.value; for f in moves.reversed() { try? await vault.shiftMasks(from: f.id, to: to, by: f.at) } }      // 它自己那段先挪，不把刚搬来的又挪一遍
            }
            if b.gave == nil { b.gave = mates.last { $0.gave != nil }?.gave }      // 前面那几段贴的表情也是这一版的
            var marks: [FaceMark] = [], ahead = 0      // 贴在第几条上：前面几段并进来，后面的往后挪
            for x in mates + [b] {
                for m in x.marks {
                    var m = m
                    if ahead > 0 { m.part = (m.part ?? 0) + ahead }
                    if !marks.contains(where: { $0.key == m.key }) { marks.append(m) }
                }
                ahead += x.text.filter { $0 == Home.split }.count
            }
            b.marks = marks
            b.sources = Source.merge((mates + [b]).flatMap(\.sources))
            for x in mates { (x.text, x.raw, x.gave, x.marks, x.sources) = ("", "", nil, [], []) }
            b.kin = []
        }
        b.faces = b.allFaces      // 每一版贴的表情跟着那一版走，不然旧话上还挂着新话的
        b.pick = i
        (b.marks, b.gave, b.sources) = (b.faces[i].marks, b.faces[i].gave, b.faces[i].sources ?? [])
        b.text = b.versions[i]
        b.raw = ""      // 原样是那一版的，换了就不带
        lineTurn += 1
        touched(b)
        save()
    }

    /// 改一句。她的话改完可以从这里重新说；AI 的话改了会记上「对方改过」
    func edit(_ b: Bubble, to text: String, again: Bool) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, bubbles.contains(where: { $0 === b }) else { return }
        let from = head.flatMap { h in bubbles.firstIndex { $0 === h } } ?? bubbles.count
        if again || writing && bubbles[from...].contains(where: { $0 === b }) { stop() }      // 只改前面一句的字：正在回的接着回。停下时可能收掉前面还没出字的那句回复：位置要停完再找，不然写错地方、越界闪退
        guard let i = bubbles.firstIndex(where: { $0 === b }) else { return }
        touched(b)
        untold([b.id])
        unread([b.id])
        // 换一个新编号：以前按原文位置记的「忘掉了哪几个字」不会落到改过的字上
        let n = Bubble(id: UUID(), mine: b.mine, text: t)
        (n.acts, n.by, n.thought, n.usage, n.model, n.base) = (b.acts, b.by, b.thought, b.usage, b.model, b.base)
        (n.memo, n.memoAt, n.pictures, n.sight, n.at, n.when, n.quote) = (b.memo, b.memoAt, b.pictures, b.sight, b.at, b.when, b.quote)
        (n.quoteOf, n.memoBy, n.searched, n.ears, n.sources) = (b.quoteOf, b.memoBy, b.searched, b.ears, b.sources)
        (n.who, n.voice, n.seconds, n.files, n.meme) = (b.who, b.voice, b.seconds, b.files, b.meme)
        (n.marks, n.gave, n.felt, n.far, n.fileIDs) = (b.marks, b.gave, b.felt, b.far, b.fileIDs)
        if b.mine { n.memo = "" }      // 按旧的那句翻出来的记忆：不跟着新的走
        if let vault {      // 忘掉的字还留在这句里的，照样盖着：搬到新编号上，发给 AI 之前等它搬完
            let was = b.text, from = b.id.uuidString, to = n.id.uuidString, before = maskMoving
            Sync.stir(id)
            maskMoving = Task { await before?.value; try? await vault.carryMasks(from: from, to: to, was: was, now: t) }
        }
        if olderAfter == b.id { olderAfter = n.id }
        for k in olderFaces.indices where olderFaces[k].gave?.to == b.id { olderFaces[k].gave?.to = n.id }
        renamed[b.id] = n.id
        if let k = turn?.lines.firstIndex(where: { $0.id == b.id }) { turn?.lines[k] = (n.id, n.mine, n.text) }
        for x in bubbles {      // 编号换了：指着它的跟着换
            if x.gave?.to == b.id { x.gave?.to = n.id }
            for k in x.faces.indices where x.faces[k].gave?.to == b.id { x.faces[k].gave?.to = n.id }
            for k in x.felt.indices where x.felt[k].to == b.id { x.felt[k].to = n.id }
            for k in x.kin.indices where x.kin[k] == b.id { x.kin[k] = n.id }
        }
        n.edited = !b.mine || b.edited
        bubbles[i] = n
        lineTurn += 1
        if again, n.mine {
            Home.unschedule(bubbles[(i + 1)...])
            if let r = removed, r.chat == id {      // 刚删的那几句在这后面：后面都没了，不再放得回来（at 记的是删以前的位置，先把这句也换算回去）
                let was = r.groups.sorted { $0.at < $1.at }.reduce(i) { $1.at <= $0 ? $0 + $1.lines.count : $0 }
                if r.groups.contains(where: { $0.at > was }) { finishRemove() }
            }
            let gone = Array(bubbles[(i + 1)...])
            erased.formUnion(gone.map(\.id))      // 后台正整理着的那批里有它们：不记进记忆
            if let s = strays[id], erased.contains(s.id) { strays[id] = nil }
            unread(gone.map(\.id))
            cutOut((i + 1)..<bubbles.count)
            reopen()
            save()
            tossMedia(gone, in: id)
            respond()
        } else { save() }
    }

    /// 删一句（她的话连同后面它回的那几句一起删，免得对不上）
    func remove(_ b: Bubble) { remove([b]) }

    /// 真删的话一共删掉几条（她的话会连着后面它回的）
    func removalCount(_ picked: [Bubble]) -> Int {
        var gone = Set<Int>()
        for b in picked {
            guard let i = bubbles.firstIndex(where: { $0 === b }) else { continue }
            var end = i + 1
            if b.mine { while end < bubbles.count, !bubbles[end].mine { end += 1 } }
            gone.formUnion(i..<end)
        }
        return gone.count
    }

    /// 这句后面还有几条（重新生成会删掉它们）
    func countAfter(_ b: Bubble) -> Int { bubbles.firstIndex(where: { $0 === b }).map { bubbles.count - $0 - 1 } ?? 0 }

    /// 删几句：先从聊天里拿掉，底下给几秒「撤销」；过了才真删图、撤提醒
    func remove(_ picked: [Bubble]) {
        finishRemove()
        // 删的是这一回里的（或者正等着回的那句）才停；删以前的不打断它。先停：停的时候会收走空着的回复
        let start = turn.flatMap { t in t.lines.first.flatMap { f in bubbles.firstIndex { $0.id == f.id } } } ?? head.flatMap { h in bubbles.firstIndex { $0 === h } } ?? bubbles.count
        let lastMine = bubbles.lastIndex(where: \.mine) ?? bubbles.count
        let idx = picked.compactMap { b in bubbles.firstIndex { $0 === b } }
        if (writing && idx.contains { $0 >= start }) || (holding && idx.contains { $0 >= lastMine }) { stop() }
        // 再按现在的位置算好每段删到哪（她的话连着后面它回的）
        var spans: [Range<Int>] = []
        for b in picked {
            guard let i = bubbles.firstIndex(where: { $0 === b }) else { continue }
            var end = i + 1
            if b.mine { while end < bubbles.count, !bubbles[end].mine { end += 1 } }
            spans.append(i..<end)
        }
        guard !spans.isEmpty else { return }
        spans.sort { $0.lowerBound < $1.lowerBound }
        var merged: [Range<Int>] = []
        for s in spans { if let l = merged.last, s.lowerBound <= l.upperBound { merged[merged.count - 1] = l.lowerBound..<max(l.upperBound, s.upperBound) } else { merged.append(s) } }
        let brief = recap
        for s in merged { touched(bubbles[s.lowerBound]) }
        heldRecap = recap == nil ? brief : nil
        lineTurn += 1
        let groups = merged.map { (at: $0.lowerBound, lines: Array(bubbles[$0])) }, before = (top, foot)
        if let n = Player.shared.playing, groups.contains(where: { $0.lines.contains { $0.voice == n } }) { Player.shared.stop() }      // 正放着的那条语音删了：不接着放
        erased.formUnion(groups.flatMap(\.lines).map(\.id))
        unread(groups.flatMap(\.lines).map(\.id))
        if let s = strays[id], erased.contains(s.id) { strays[id] = nil }
        let had = bubbles.count
        for s in merged.reversed() { cutOut(s) }
        let token = UUID()
        removed = (id, groups, token)
        defer { UserDefaults.standard.set(blank ? id.uuidString : nil, forKey: "removed.whole") }      // 整段删空了：盘上还是原来那段，这几秒里 App 被划掉，下次打开接着删
        while bubbles.count < 30, earlier() != nil {}      // 眼前删得没剩几句，前面还有：接上
        if shown.count < Home.page / 2 { _ = rise() }
        let more = bubbles.count + groups.reduce(0) { $0 + $1.lines.count } - had      // 中间又从手机里拿出来几句：边界跟着挪
        view = (was: (before.0 + more, before.1.map { $0 + more }), now: (top, foot))
        save()      // 删空了不存（盘上还是原来那段），撤销时间过了再整段删
        let files = Home.media(groups.flatMap(\.lines))
        UserDefaults.standard.set(files.isEmpty ? nil : [id.uuidString] + files, forKey: "removed.media")      // 这几秒里 App 被划掉：下次打开把图和录音删干净
        // 里面排着的提醒先撤（被划掉 App 也不会再响），撤销时原样排回去
        let tickets = groups.flatMap(\.lines).flatMap(\.acts).filter { $0.gone != true }.compactMap { $0.ticket ?? $0.spot }
        if !tickets.isEmpty {
            let watches = Scout.list.filter { tickets.contains($0.ticket) }
            Scout.remove(tickets)
            heldWatches = watches
            heldRings = Ringer.live.filter { tickets.contains($0.key) }
            Task {
                let c = UNUserNotificationCenter.current()
                // 点过「10 分钟后再提醒」的那条是另排的，编号不一样，记着出自哪件
                let keep = await c.pendingNotificationRequests().filter { tickets.contains(Rule.base($0.identifier)) || tickets.contains($0.content.userInfo["from"] as? String ?? "") }
                guard removed?.token == token else { return }      // 查的这一会儿已经撤销了：提醒原样留着
                held = keep
                Notify.revoke(tickets)
            }
        }
        Task {
            try? await Task.sleep(for: .seconds(6))
            if removed?.token == token { finishRemove() }
        }
    }

    /// 撤销刚才的删除：放回原位
    func undoRemove() {
        guard let r = removed, r.chat == id else { return }
        lineTurn += 1
        removed = nil
        UserDefaults.standard.removeObject(forKey: "removed.whole")
        UserDefaults.standard.removeObject(forKey: "removed.media")
        erased.subtract(r.groups.flatMap(\.lines).map(\.id))
        for g in r.groups.sorted(by: { $0.at < $1.at }) { putBack(g.lines, at: min(g.at, bubbles.count)) }
        if let v = view, (top, foot) == window(v.now, r.groups) { (top, foot) = v.was }      // 没翻动过：画到哪也还原（删的正好在边上时，光按位置推不回来）
        view = nil
        if recap == nil, let r = heldRecap { recap = r }      // 这几秒里忘掉过什么的话，发之前会再对一遍（checkRecap）
        heldRecap = nil
        let back = held
        held = []
        for w in heldWatches { Scout.add(w) }
        heldWatches = []
        let rings = heldRings, tint = ringTint
        heldRings = [:]
        Task { for (t, k) in rings where k.rule != nil || k.at > Date.now.timeIntervalSince1970 {
            do { try await Ringer.set(t, k, tint: tint) } catch { flash(String(localized: "闹钟「\(k.text)」未能恢复，请重新设定")) }
        } }
        save(stay: true)
        Task { for q in back where q.trigger is UNLocationNotificationTrigger || (q.trigger as? UNCalendarNotificationTrigger)?.nextTriggerDate().map({ $0 > .now }) ?? false { try? await UNUserNotificationCenter.current().add(q) } }
    }

    /// 撤销的时间过了（或者又删了别的、换了对话）：真删图和录音，撤掉里面排着的提醒
    func finishRemove() {
        guard let r = removed else { return }
        removed = nil
        UserDefaults.standard.removeObject(forKey: "removed.whole")
        held = []
        heldWatches = []
        heldRings = [:]
        heldRecap = nil
        if r.chat == id, blank { drop(id); fresh() }      // 删空了的那段：整段删掉
        let lines = r.groups.flatMap(\.lines)
        tossMedia(lines, in: r.chat)
        Home.unschedule(lines[...])
    }

    /// 这几句真没了：里面的图、录音一起删，不留在手机里、也不进备份
    /// 盘上那段还写着它的（手机没空间，删的那一下没存进去）先留着：不然重开以后话回来了、图却打不开。下次打开再看（tossLeft）
    private func tossMedia(_ lines: [Bubble], in chat: UUID) {
        let names = Home.media(lines), d = UserDefaults.standard
        guard !names.isEmpty else { d.removeObject(forKey: "removed.media"); return }
        let note = [chat.uuidString] + names, there = entries.contains { $0.id == chat }
        d.set(note, forKey: "removed.media")
        let files = names.compactMap { n in (pictureURL(n) ?? voiceURL(n)).map { (name: n, at: $0) } }
        disk.async { [shelf] in
            var used = Set<String>()
            if there {
                guard let page = shelf.page(chat) else { return }
                used = Home.written(page)
            }
            for f in files where !used.contains(f.name) { try? FileManager.default.removeItem(at: f.at) }
            guard used.isDisjoint(with: names) else { return }
            Task { @MainActor in
                if UserDefaults.standard.stringArray(forKey: "removed.media") == note { UserDefaults.standard.removeObject(forKey: "removed.media") }
            }
        }
    }
    /// 盘上这段写着哪些图和录音
    nonisolated private static func written(_ page: Page) -> Set<String> {
        Set(page.lines.flatMap { ($0.pictures ?? []) + ($0.acts ?? []).compactMap(\.shot) + [$0.voice ?? ""] })
    }
    private static func media(_ lines: [Bubble]) -> [String] { lines.flatMap { $0.pictures + $0.acts.compactMap(\.shot) + [$0.voice] }.filter { !$0.isEmpty } }
    private func toss(_ names: [String]) {
        for n in names { if let u = pictureURL(n) ?? voiceURL(n) { try? FileManager.default.removeItem(at: u) } }
    }

    /// 上回删了几句、图和录音还没来得及删就被划掉：接着删。盘上那段还写着它的（没存进去）就留着
    func tossLeft() {
        let d = UserDefaults.standard
        guard let all = d.stringArray(forKey: "removed.media"), let chat = all.first.flatMap(UUID.init(uuidString:)) else { return }
        var used = Set<String>()
        if entries.contains(where: { $0.id == chat }) {
            guard let page = disk.sync(execute: { [shelf] in shelf.page(chat) }) else { return }      // 这会儿读不出来：下回再说
            used = Home.written(page)
        }
        toss(all.dropFirst().filter { !used.contains($0) })
        d.removeObject(forKey: "removed.media")
    }

    /// 通话里这一来一回：她那句之后、她下一句之前 AI 回的，都记上「语音通话」（存由调用的地方定）
    func markCall(from mine: Bubble) {
        guard let i = bubbles.firstIndex(where: { $0 === mine }) else { return }
        for b in bubbles[(i + 1)...].prefix(while: { !$0.mine }) where !b.called { b.called = true }
    }

    /// 没开着的那段：前情提要的记号换一下（见 spare）。跟别的存盘排一个队
    func remark(_ chat: UUID, from: Int, to: Int) { disk.async { [shelf] in shelf.remark(chat, from: from, to: to) } }

    /// 停下朗读：正在念的停掉，还在取声音的回来也不放
    func quiet() {
        if voice.isSpeaking { voice.stopSpeaking(at: .immediate) }
        cloudVoice?.stop(); cloudVoice = nil
        readTurn += 1
        reading = nil
        dropVoice()
    }

    /// 正念着的那句删了、改了、换了一版：停下，不把旧的念完（停的按钮也跟着没了）
    private func unread(_ ids: [UUID]) {
        if let r = reading, ids.contains(r) { quiet(); hushed() }
    }

    /// 还在取的声音不取了（按字数收钱的）
    private func dropVoice() {
        readWork?.cancel(); readNext?.cancel()
        (readWork, readNext) = (nil, nil)
    }

    /// 念完了、停了：把声音让出来，原来放着的歌接着放
    func hushed() {
        Listener.rest()
    }

    /// 电话挂了、闹钟停了：从停下的地方接着念
    private func readOn() {
        guard reading != nil, !calling, !Recorder.busy, let p = cloudVoice, !p.isPlaying, p.currentTime > 0 else { return }
        try? AVAudioSession.sharedInstance().setActive(true)
        guard !p.play(), UIApplication.shared.applicationState == .active else { return }
        Task {      // 刚挂电话，声音还没让出来：过两秒再试一次，还不行就算停了
            try? await Task.sleep(for: .seconds(2))
            guard cloudVoice === p, !p.isPlaying else { return }
            if Player.shared.playing != nil || !p.play() { quiet(); if Player.shared.playing == nil { hushed() } }      // 这两秒里点了别的语音听：不抢
        }
    }

    /// 念哪些字：星号、网址、代码不念；动作设成隐藏的也不念
    private func aloud(_ b: Bubble) -> String { Call.plain(look.act == "hide" ? Call.mute(b.shown) : b.shown) }

    /// 念出来（手机自己的声音，不花钱）。正在念就停
    func read(_ b: Bubble, local: Bool = false) {
        let was = reading
        if voice.isSpeaking { voice.stopSpeaking(at: .immediate) }
        cloudVoice?.stop(); cloudVoice = nil
        readTurn += 1
        reading = nil
        dropVoice()
        guard was != b.id else { hushed(); return }      // 点的是正在念的那句：就是停
        guard !calling, !Recorder.busy else { return }      // 正在录音、通话：不去抢声音
        Player.shared.stop(release: false)      // 正放着语音消息的停下
        if Tts.ready, !local {      // 接了声音服务：用它念，出错退回自带的
            reading = b.id
            readTurn += 1
            if voiceWatch == nil {
                voiceWatch = NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] n in
                    guard n.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt == AVAudioSession.InterruptionType.ended.rawValue else { return }
                    MainActor.assumeIsolated { self?.readOn() }
                }
                // 系统不一定说「过去了」：回到 App 也试一下
                voiceBack = NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.readOn() } }
            }
            let parts = Tts.pieces(aloud(b)), turn = readTurn
            readWork = Task {
                var coming: Task<Data?, Never>?      // 念着这一截，先去取下一截：中间不停顿
                for (i, part) in parts.enumerated() {
                    let pcm: Data?
                    if let coming { pcm = await coming.value } else { pcm = try? await Tts.pcm(part) }
                    guard readTurn == turn else { return }
                    guard let pcm, let p = try? AVAudioPlayer(data: Tts.wav(pcm)) else {
                        reading = nil
                        cloudVoice = nil
                        if i == 0 { read(b, local: true) } else { speakHere(parts[i...].joined(separator: "\n"), b) }      // 念到一半不行了：剩下的用手机自己的声音念完
                        return
                    }
                    let next = i + 1 < parts.count ? parts[i + 1] : nil
                    coming = next.map { t in Task { try? await Tts.pcm(t) } }
                    readNext = coming
                    try? AVAudioSession.sharedInstance().setCategory(.playback)
                    cloudVoice = p
                    guard p.play() else { coming?.cancel(); cloudVoice = nil; speakHere(parts[i...].joined(separator: "\n"), b); return }
                    while readTurn == turn, !Task.isCancelled, p.isPlaying || p.currentTime > 0 { try? await Task.sleep(for: .milliseconds(150)) }      // 念完了会回到 0；停在半路是来电话、闹钟响了：等它过去接着念，不跳过
                    guard readTurn == turn else { coming?.cancel(); return }
                }
                reading = nil
                hushed()
            }
            return
        }
        speakHere(aloud(b), b)
    }

    /// 用手机自己的声音念
    private func speakHere(_ words: String, _ b: Bubble) {
        guard !words.isEmpty else { hushed(); return }
        if reader == nil { reader = VoiceDone { [weak self] u in
            guard let self, self.uttering == u else { return }      // 换了一句念：前面那句晚到的「停了」不算
            self.reading = nil
            self.hushed()
        } }
        voice.delegate = reader
        try? AVAudioSession.sharedInstance().setCategory(.playback)      // 手机静音也听得见
        let u = AVSpeechUtterance(string: words)
        uttering = ObjectIdentifier(u)
        u.prefersAssistiveTechnologySettings = true      // 开着读屏的，用读屏的声音和语速
        u.voice = Wire.voice(for: words)      // 装了高质量的就用高质量的，跟通话一样
        u.prefersAssistiveTechnologySettings = true      // 开着旁白：听旁白的设置
        reading = b.id
        voice.speak(u)
    }
}

/// 念完了告诉一声，按钮变回「念出来」
final class VoiceDone: NSObject, AVSpeechSynthesizerDelegate {
    let done: @MainActor (ObjectIdentifier) -> Void
    init(_ done: @escaping @MainActor (ObjectIdentifier) -> Void) { self.done = done }
    nonisolated func speechSynthesizer(_ s: AVSpeechSynthesizer, didFinish u: AVSpeechUtterance) { let k = ObjectIdentifier(u); Task { @MainActor in self.done(k) } }
    nonisolated func speechSynthesizer(_ s: AVSpeechSynthesizer, didCancel u: AVSpeechUtterance) { let k = ObjectIdentifier(u); Task { @MainActor in self.done(k) } }
}

extension Home {
    /// 胶囊上的模型名：去掉日期、前缀那些，留好认的一截
    nonisolated static func short(_ m: String) -> String {
        var t = m.split(separator: "/").last.map(String.init) ?? m
        if let r = t.range(of: #"-\d{8}$"#, options: .regularExpression) { t.removeSubrange(r) }
        return t.count > 24 ? String(t.prefix(24)) + "…" : t
    }
}
