import XCTest

/// 像人一样从头走一遍：接上、聊、停、翻以前的。对面是 fake.py 演的服务商。
final class WalkTests: XCTestCase {
    @MainActor private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    /// 点了没动静的话再点一下，记下来。12-30 那趟全套，测试机慢得找个按钮要半分钟，模拟的点击丢了两回；
    /// 再点还是没动静才是真坏了。记录里搜「点丢了」：机器不慢也丢，就要当 App 的毛病查
    @MainActor private func again(_ what: XCUIElement, _ name: String, _ done: () -> Bool) -> Bool {
        if done() { return true }
        shot("点丢了-\(name)")
        print("点丢了：\(name)")
        if what.exists, what.isHittable { what.tap() }
        return done()
    }

    /// 点「连接」。头一次连这个地址会先问能不能把内容发过去：点「允许」
    @MainActor private func tapConnect(_ app: XCUIApplication) {
        app.navigationBars.buttons["连接"].tap()
        let ok = app.alerts.buttons["允许"].firstMatch
        if ok.waitForExistence(timeout: 4) { ok.tap() }
    }

    /// 打开 App。全套连着跑时，模拟器偶尔把启动参数丢了：开起来是英文、落在首页（12-23）。关掉重开
    @MainActor private func start(_ app: XCUIApplication) {
        app.launch()
        for _ in 0..<2 where app.launchArguments.contains("(zh-Hans)") && app.buttons["Settings"].waitForExistence(timeout: 1.5) {
            app.terminate()
            sleep(2)
            app.launch()
        }
    }

    /// 点「分享」，看系统的分享面板真出来没有（里面有「拷贝」「存储到文件」那一排）
    @MainActor private func shares(_ app: XCUIApplication, _ button: XCUIElement) -> Bool {
        let row = app.descendants(matching: .any).matching(NSPredicate(format: "label IN {'拷贝', 'Copy', 'Save to Files', '存储到“文件”', '存储到文件'}")).firstMatch
        button.tap()
        let ok = row.waitForExistence(timeout: 12)
        sleep(1)
        return ok
    }

    @MainActor private func fill(_ box: XCUIElement, _ text: String) {
        if !box.waitForExistence(timeout: 6) {      // 全套连着跑时偶尔开起来落在首页：从首页进聊天
            let open = XCUIApplication().buttons["打开对话"].firstMatch
            if open.exists { open.tap() }
        }
        XCTAssert(box.waitForExistence(timeout: 20), "没有\(box)")      // 测试机忙的时候，换一页要十来秒
        focus(box)
        if box.identifier == "聊天.输入框", let old = box.value as? String, !old.isEmpty, old != "输入消息" {      // 上一段测试没发出去的草稿：先删掉
            box.coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: 0.9)).tap()
            box.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: old.count + 2))
        }
        box.typeText(text)
        // 键盘刚从英文换成拼音那一下，模拟器会把打的字整段丢掉：没进去就再打一次（密钥框看不到原文，不查）
        if box.elementType != .secureTextField, XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "value CONTAINS %@", String(text.prefix(4))), object: box)], timeout: 3) != .completed {
            focus(box)
            if let now = box.value as? String, now.isEmpty || now == box.placeholderValue { box.typeText(text) }
        }
    }

    /// 点一下，等键盘真出来、焦点真在它身上再打字；机器慢的时候点一次常常没点上
    @MainActor private func focus(_ box: XCUIElement) {
        for _ in 0..<4 {
            box.tap()
            let on = NSPredicate(format: "hasKeyboardFocus == true")
            if XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: on, object: box)], timeout: 3) == .completed { return }
        }
    }

    @MainActor func testWalk() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", "-chatFirst"]
        start(app)
        XCTAssert(app.buttons["连接"].waitForExistence(timeout: 20))
        shot("1-打开")

        // 没接就说话：认出是哪家，直接带过去，话还在
        let say = app.descendants(matching: .any).matching(NSPredicate(format: "identifier == '聊天.输入框'")).firstMatch
        fill(say, "我想用 Claude")
        app.buttons["发送"].tap()
        XCTAssert(app.navigationBars["Claude"].waitForExistence(timeout: 8))
        sleep(1)
        shot("2-接Claude")
        app.navigationBars["Claude"].buttons.firstMatch.tap()

        // 连不上的地址：给别的路
        XCTAssert(app.buttons["连接"].waitForExistence(timeout: 8))
        app.buttons["连接"].firstMatch.tap()
        XCTAssert(app.staticTexts["DeepSeek"].waitForExistence(timeout: 8))
        sleep(1)
        shot("3-接哪一家")
        app.staticTexts["DeepSeek"].tap()      // 中转地址填在第二格
        fill(app.textFields["地址"], "http://127.0.0.1:8098")
        fill(app.secureTextFields["密钥"], "good")
        app.navigationBars.buttons["连接"].tap()      // 头一次连：先说清楚内容发给谁。不同意就不连，留在这页
        func says(_ place: String) -> XCUIElement { app.alerts.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", place)).firstMatch }
        XCTAssert(says("api.deepseek.com").waitForExistence(timeout: 8), "没说内容会发到哪儿")      // 「主机:端口」先当代理：内容是到官方的
        shot("4-发给谁")
        app.alerts.buttons["取消"].firstMatch.tap()
        XCTAssert(app.secureTextFields["密钥"].waitForExistence(timeout: 5), "不同意以后没留在接入页")
        sleep(1)
        app.navigationBars.buttons["连接"].tap()
        XCTAssert(says("api.deepseek.com").waitForExistence(timeout: 8))
        app.alerts.buttons["允许"].firstMatch.tap()
        XCTAssert(says("127.0.0.1:8098").waitForExistence(timeout: 20), "换成当中转试，没再问一次")      // 当代理不通，再当中转：换了地方，另问
        app.alerts.buttons["允许"].firstMatch.tap()
        XCTAssert(app.staticTexts.matching(NSPredicate(format: "label CONTAINS '连不上' OR label CONTAINS '无法连接'")).firstMatch.waitForExistence(timeout: 20))
        sleep(1)
        shot("4-连不上")

        // 换成对的
        let box = app.textFields["地址"]
        focus(box)
        // 删的次数正好等于原来的字数：多按的退格偶尔会被当成看不见的字留在里面，地址就坏了
        box.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: ((box.value as? String) ?? "").count) + "http://127.0.0.1:8099/v1")
        tapConnect(app)
        if !app.textFields["地址"].waitForNonExistence(timeout: 20) {      // 接入页关了才算接上（聊天页标题也叫 DeepSeek）
                 // 没接上：拍一张，把页上写的原因带出来
            shot("5-没接上")
            XCTFail("没接上：" + app.staticTexts.allElementsBoundByIndex.map { $0.label.replacing("\n", with: " ") }.joined(separator: "｜") + "｜地址：" + ((box.value as? String) ?? "?"))
        }
        XCTAssert(app.buttons["发送"].waitForExistence(timeout: 20), "接上以后话该还在输入框里")
        sleep(1)
        shot("5-接好了")

        app.buttons["发送"].tap()
        sleep(1)
        shot("6-正在写")
        XCTAssert(app.staticTexts["写完了。"].waitForExistence(timeout: 30))
        sleep(1)
        shot("7-写完")

        // 再来几句，看长了还稳不稳；中途停下
        fill(say, "再讲一遍")
        app.buttons["发送"].tap()
        sleep(2)
        app.buttons["停止回复"].tap()
        sleep(1)
        shot("8-停下")

        // 重开还在；滑回去是以前的
        app.terminate()
        start(app)
        XCTAssert(app.staticTexts["再讲一遍"].waitForExistence(timeout: 15))
        sleep(1)
        shot("9-重开")
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssert(app.navigationBars["对话"].waitForExistence(timeout: 8))
        sleep(1)
        shot("10-以前的")

        // 开新的在会话列表右上角（聊天页里没有了）：回到列表再点
        func newChat() {
            if !app.navigationBars["对话"].exists { app.navigationBars.buttons.firstMatch.tap() }
            XCTAssert(app.navigationBars["对话"].waitForExistence(timeout: 8))
            app.navigationBars["对话"].buttons["新建对话"].tap()
        }

        // 让它动手换样子
        newChat()
        func ask(_ line: String, _ name: String) {
            fill(say, line)
            app.buttons["发送"].tap()
            sleep(1)
            XCTAssert(app.buttons["停止回复"].waitForNonExistence(timeout: 60))
            sleep(1)
            shot(name)
        }
        ask("这里好素呀 给我换个好看的样子", "11-摆出来挑")
        XCTAssert(app.staticTexts["挑了四个，喜欢哪个点一下就换上。"].exists, "最后一句漏画了")
        let looks = app.buttons.matching(identifier: "样子")
        XCTAssertEqual(looks.count, 4)
        looks.element(boundBy: 1).tap()
        sleep(1)
        shot("12-点了第二个")
        ask("字有点小", "13-字大了")
        ask("把我说的话换成粉色的", "14-粉色")
        ask("换成晚上下雪的感觉", "15-下雪")
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssert(app.navigationBars["对话"].waitForExistence(timeout: 8))
        sleep(1)
        shot("16-以前的也变了")
        app.staticTexts["这里好素呀 给我换个好看的样子"].firstMatch.tap()
        ask("还是改回去吧", "17-改回去")
        // 定提醒：系统问能不能发通知，点允许；聊天里出现回执，能改时间、能取消
        fill(say, "明天早上八点叫我起床")
        app.buttons["发送"].tap()
        let board = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        for name in ["允许", "Allow"] where board.buttons[name].waitForExistence(timeout: 8) { board.buttons[name].tap(); break }
        XCTAssert(app.buttons["停止回复"].waitForNonExistence(timeout: 60))
        sleep(1)
        XCTAssert(app.buttons["更改时间"].firstMatch.waitForExistence(timeout: 10), "提醒回执没出来")
        shot("18-提醒回执")
        app.buttons["更改时间"].firstMatch.tap()
        XCTAssert(app.navigationBars["更改时间"].waitForExistence(timeout: 8))
        sleep(1)
        shot("18b-更改时间")
        app.navigationBars["更改时间"].buttons["保存"].tap()
        XCTAssert(app.navigationBars["更改时间"].waitForNonExistence(timeout: 10), "改时间没成功")
        app.buttons["取消提醒"].firstMatch.tap()      // 回执上的按钮（标识也是这个）
        let sure = app.buttons.matching(NSPredicate(format: "label == '取消提醒' AND identifier != '取消提醒'")).firstMatch      // 确认框里的那个
        if sure.waitForExistence(timeout: 5) { sure.tap() } else { app.buttons.matching(NSPredicate(format: "label == '取消提醒'")).firstMatch.tap() }
        XCTAssert(app.staticTexts["提醒 · 已取消"].firstMatch.waitForExistence(timeout: 10), "取消后回执没变")
        shot("18c-已取消")

        // 记得住，新开一个聊天也还在
        newChat()
        ask("我叫小树 最怕吃香菜啦", "19-记住")
        ask("我在做一个卖陶瓷杯的小店网站 首页想用米色 你先记着", "20-记项目")
        ask("哎 首页还是浅灰吧", "21-改主意")
        let saved = app.buttons.matching(NSPredicate(format: "label == %@", "已保存到记忆"))   // 点最新的那条（早的已经滚出屏幕）
        let newest = saved.element(boundBy: saved.count - 1)
        // 后面的回复把它顶上去了（压在顶栏下面点不到）：往回翻到屏幕上面两成以下再点。顶栏是浮着的玻璃，报的高度靠不住，用固定的线
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.24)).tap()      // 先点空白处收起键盘：聊天区变高，它就落下来了
        sleep(1)
        let line = max(app.navigationBars.firstMatch.frame.maxY, app.windows.firstMatch.frame.height * 0.2)
        for _ in 0..<6 where !newest.isHittable || newest.frame.minY < line { app.swipeDown(velocity: .slow) }
        shot("21b-点之前")      // 点不开时看得出它在哪
        newest.tap()
        XCTAssert(app.navigationBars["记忆"].waitForExistence(timeout: 8))      // 直接找到刚记的那条
        sleep(1)
        shot("22-记忆")
        app.navigationBars["记忆"].buttons.firstMatch.tap()
        sleep(1)
        newChat()
        ask("晚上想吃牛肉粉 点的时候要备注啥吗", "23-新聊天还记得")
        ask("我那个网站弄到哪了", "24-翻项目")

        // 自己写东西放进来
        newChat()
        fill(say, "我想要晚上下雪的背景 雪要真的会飘 安安静静的那种")
        app.buttons["发送"].tap()
        sleep(3)
        shot("25-正在写代码")
        let snowStart = Date()
        XCTAssert(app.staticTexts["下起来了。远的细，近的大一点，慢慢飘，偶尔有点风。"].waitForExistence(timeout: 120))      // 写、试跑、铺上、再回话：机器慢的时候 40 秒不够
        let snowTook = Int(Date().timeIntervalSince(snowStart)) + 3
        sleep(2)
        shot("26-下雪了-用了\(snowTook)秒")      // 把用了多久记在名字里：看是机器慢还是哪里拖慢了
        ask("帮我做个倒数日 3月8号是我生日", "27-倒数日")
        // 刚发的那句要顶到最上面：它的顶离屏幕顶不能超过半屏（没顶上去的话它在最底下，回复落在屏幕外）
        let mine = app.staticTexts["帮我做个倒数日 3月8号是我生日"].firstMatch
        let lifted = mine.exists && mine.frame.minY < app.frame.height * 0.4
        if !lifted { shot("27x-刚发的没顶上去") }
        // 好几个同名的：点看得见的最后那个。应用卡片高，这一条的「思考过程」可能被顶到屏幕外面：那就不点了（卡片出没出来下面照样查）
        if let thought = app.buttons.matching(identifier: "思考过程").allElementsBoundByIndex.last(where: { $0.isHittable }) {
            thought.tap()
            if app.navigationBars["思考过程"].waitForExistence(timeout: 10) {      // 按钮有时被上面的卡片挡住半边，点了没开：不算挂
                shot("28-思考过程")
                app.navigationBars["思考过程"].buttons.firstMatch.tap()
                sleep(1)
            }
        }
        if !app.buttons["倒数日"].waitForExistence(timeout: 8) {      // 卡片没出来：展开最后那个「调用了几个工具」拍下来，看工具回了什么
            app.buttons.matching(NSPredicate(format: "label BEGINSWITH '工具调用'")).allElementsBoundByIndex.last?.tap()
            sleep(1)
            shot("28b-倒数日没出来")
        }
        app.buttons["倒数日"].firstMatch.tap()
        if !app.navigationBars["倒数日"].waitForExistence(timeout: 6) {      // 刚关掉思考过程，键盘收起、底下的空白正往回收，这时候点会落空：拍下来，再点一次
            shot("28c-卡片第一下没点开")
            // 点它露在外面的那一截：正中间可能被输入框盖着，也可能卷到顶栏底下去了
            let f = app.buttons["倒数日"].firstMatch.frame, bar = app.navigationBars.firstMatch.frame.maxY, box = say.exists ? say.frame.minY : app.frame.height * 0.45
            let up = max(f.minY, bar + 12), down = min(f.maxY, box - 24)
            app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: f.minX + f.width * 0.2, dy: (up + max(up, down)) / 2)).tap()
        }
        XCTAssert(app.navigationBars["倒数日"].waitForExistence(timeout: 8))
        let inside = app.webViews.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS '每年'")).firstMatch
        if !inside.waitForExistence(timeout: 12) {      // 偶尔挂在这儿：先把当时的样子拍下来，看是白屏还是慢
            shot("29-没画出来")
            XCTAssert(inside.waitForExistence(timeout: 20), "小程序没画出来（等了 32 秒）")
        }
        shot("29-点开")
        /// 关掉倒数日。1-1 那趟全套，机器卡得读一次界面要半分钟，点在「关闭」正中间也丢了：字打不进去，看着像输入框坏了
        func shut() {
            let page = app.navigationBars["倒数日"], close = page.buttons.firstMatch
            close.tap()
            XCTAssert(again(close, "关闭倒数日", { page.waitForNonExistence(timeout: 6) }), "倒数日关不掉")
        }
        // 在应用里往下一滑：不能把应用滑没了（放大转场自带下拉收起，要关掉）
        app.webViews.firstMatch.swipeDown()
        sleep(1)
        let stayed = app.navigationBars["倒数日"].exists
        if !stayed {
            shot("29x-一滑就退出了")
            app.buttons["倒数日"].firstMatch.tap()
            XCTAssert(app.navigationBars["倒数日"].waitForExistence(timeout: 8))
        }
        shut()
        sleep(1)
        ask("数字再大一点嘛", "30-改大")
        app.buttons["倒数日"].firstMatch.tap()
        if !app.navigationBars["倒数日"].waitForExistence(timeout: 6) {      // 点的是上面那张旧卡片，要先滚回去；还在滚的时候点下去只是停住滚动：像人一样再点一次
            shot("31a-第一下没点开")
            app.buttons["倒数日"].firstMatch.tap()
            XCTAssert(app.navigationBars["倒数日"].waitForExistence(timeout: 8), "改完点不开")
        }
        if !inside.waitForExistence(timeout: 12) { shot("31-没画出来"); XCTAssert(inside.waitForExistence(timeout: 48), "改完再点开是空的（等了 60 秒）") }
        sleep(1)
        shot("31-改大以后")
        for _ in 0..<4 {
            shut()
            sleep(1)
            // 聊天里有两张同名的卡：挑一张中心露在顶栏和输入框之间的来点（滚到顶栏下面的、被输入框盖着的，点了没反应）
            func seen() -> XCUIElement? {
                let top = app.navigationBars.firstMatch.frame.maxY + 20
                let field = app.textFields["输入消息"].firstMatch
                let bottom = (field.exists ? field.frame.minY : app.frame.maxY) - 20
                return app.buttons.matching(identifier: "倒数日").allElementsBoundByIndex.last { $0.exists && $0.frame.midY > top && $0.frame.midY < bottom }
            }
            var tile = seen()
            for _ in 0..<10 where tile == nil { usleep(300_000); tile = seen() }      // 关的动画还没走完
            for _ in 0..<3 where tile == nil { app.scrollViews.firstMatch.swipeDown(); sleep(1); tile = seen() }
            for _ in 0..<4 where tile == nil { app.scrollViews.firstMatch.swipeUp(); sleep(1); tile = seen() }
            (tile ?? app.buttons["倒数日"].firstMatch).coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            // 页面根本没打开（还停在聊天里）：是这一下没点中，像人一样再点一次；打开了却是空的才算毛病
            if !app.navigationBars["倒数日"].waitForExistence(timeout: 5) {
                shot("32a-第一下没点开")
                (seen() ?? app.buttons["倒数日"].firstMatch).coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            }
            if !inside.waitForExistence(timeout: 12) {
                shot("32-反复开关空了")
                XCTAssert(inside.waitForExistence(timeout: 20), "反复开关会空（等了 32 秒）")
            }
        }
        shut()
        sleep(1)
        app.navigationBars.buttons.firstMatch.tap()
        sleep(1)
        shot("32-以前的里也有")

        // 不喜欢就关掉
        app.staticTexts["我想要晚上下雪的背景 雪要真的会飘 安安静静的那种"].firstMatch.tap()
        ask("思考过程就不用给我看啦", "33-说一句就关")
        XCTAssertFalse(app.buttons["思考过程"].exists)
        app.textFields["输入消息"].firstMatch.tap()      // 点进去打字时，输入框展开，＋旁边是模型胶囊
        _ = app.buttons.matching(NSPredicate(format: "label BEGINSWITH '切换模型'")).firstMatch.waitForExistence(timeout: 3)      // 只有一个模型时不出胶囊（不用选），所以不强求
        sleep(1)
        shot("34-模型胶囊")
        // 往上翻几下，右下角出「回到最新」；点了要真的回到底（到底了按钮自己收起）
        // 在顶栏和输入框之间划：聊天那块一直铺到键盘底下，照它的正中间划会划在键盘上，变成滑行打字
        for _ in 0..<2 {
            let top = app.navigationBars.firstMatch.frame.maxY + 20, low = say.frame.minY - 30, zero = app.coordinate(withNormalizedOffset: .zero)
            zero.withOffset(CGVector(dx: 300, dy: top)).press(forDuration: 0.05, thenDragTo: zero.withOffset(CGVector(dx: 300, dy: max(low, top + 150))), withVelocity: .fast, thenHoldForDuration: 0)
            sleep(1)
        }
        let latest = app.buttons["回到最新"]
        var jumped = true
        if latest.waitForExistence(timeout: 3) {
            shot("34b-往上翻了")
            latest.tap()
            sleep(2)
            if latest.exists {      // 记下里头的数字：是没点上，还是点上了没滚
                shot("34x-第一下没动-" + app.descendants(matching: .any).matching(identifier: "tail.debug").firstMatch.label)
                latest.tap()
                sleep(2)
            }
            // 按钮收起来不算数：最新那句得真露在顶栏和输入框之间（以前滚进底下垫的空白里，一片空也算过了）
            let newest = app.staticTexts["关掉了，想看再跟我说。"].firstMatch
            jumped = !latest.exists && newest.exists && newest.frame.minY > app.navigationBars.firstMatch.frame.maxY - 10 && newest.frame.maxY < say.frame.minY
            shot("34c-点了回到最新")
        }
        // 回到会话列表：作品、记忆在最上面，设置在右上角
        app.navigationBars.buttons.firstMatch.tap()
        // 聊天页自己也有「更多」，要认列表的顶栏才算真回来了
        if !app.navigationBars["对话"].waitForExistence(timeout: 6) { shot("35x-返回第一下没点上"); app.navigationBars.buttons.firstMatch.tap() }
        XCTAssert(app.navigationBars["对话"].waitForExistence(timeout: 8), "从聊天返回不了对话列表")
        XCTAssert(app.buttons["更多"].waitForExistence(timeout: 8))      // 设置、记忆收进「更多」了
        sleep(1)
        shot("35-会话列表")
        // 作品页：从首页进（对话页不再放作品）
        app.navigationBars["对话"].buttons.firstMatch.tap()      // 对话 → 首页
        XCTAssert(app.buttons["作品"].waitForExistence(timeout: 8))      // 首页右上角
        app.buttons["作品"].firstMatch.tap()
        XCTAssert(app.buttons["library.文档"].waitForExistence(timeout: 8))
        sleep(1)
        shot("35a-作品")
        if !app.buttons["library.文档"].isHittable { app.swipeUp() }
        app.buttons["library.文档"].tap()
        XCTAssert(app.navigationBars["文档"].waitForExistence(timeout: 8))
        sleep(1)
        shot("35b-带出去的")
        app.navigationBars["文档"].buttons.firstMatch.tap()      // 文档页 → 作品
        XCTAssert(app.navigationBars["作品"].waitForExistence(timeout: 8))
        app.navigationBars["作品"].buttons.firstMatch.tap()
        XCTAssert(app.buttons["设置"].waitForExistence(timeout: 8))
        app.buttons["设置"].firstMatch.tap()
        XCTAssert(app.navigationBars["设置"].waitForExistence(timeout: 8))
        sleep(1)
        shot("36-设置")
        // 工具点进去：总开关，底下读取、写入两个
        app.staticTexts["工具权限"].firstMatch.tap()
        XCTAssert(app.switches["读取"].waitForExistence(timeout: 8))
        XCTAssert(app.switches["写入"].exists)
        sleep(1)
        shot("37-工具")
        app.navigationBars["工具权限"].buttons.firstMatch.tap()
        XCTAssert(app.navigationBars["设置"].waitForExistence(timeout: 8))
        app.navigationBars["设置"].buttons.firstMatch.tap()
        XCTAssert(app.buttons["设置"].waitForExistence(timeout: 8))
        XCTAssert(lifted, "刚发的那句没顶到最上面")
        XCTAssert(jumped, "「回到最新」点了，最新那句没露出来")
        XCTAssert(stayed, "在应用里往下一滑，应用就退出了")      // 放到最后才算：别挡着后面的步骤
    }

    /// 「家」：打开 App 先看到的那一屏，拍下来看样子
    @MainActor func testDesk() {
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", "-desk"]
        start(app)
        XCTAssert(app.buttons["设置"].waitForExistence(timeout: 20))      // 第一屏只有问候和输入框，应用在下面
        sleep(2)
        shot("家-打开")
        // 编辑首页：长按日期 → 编辑首页；加一张便签、一个倒数日；拖时间线的右下角把它缩成长条
        let date = app.descendants(matching: .any).matching(identifier: "首页.日期").firstMatch
        XCTAssert(date.waitForExistence(timeout: 6), "首页没有日期")
        date.press(forDuration: 1.2)
        if !app.buttons["编辑首页"].waitForExistence(timeout: 4) { date.press(forDuration: 1.5) }      // 测试机慢的时候第一下长按可能没认出来
        if app.buttons["编辑首页"].waitForExistence(timeout: 6) {
            app.buttons["编辑首页"].firstMatch.tap()
            XCTAssert(app.buttons["板子.完成"].waitForExistence(timeout: 6), "没进到编辑首页")
            sleep(1)
            shot("板-编辑")
            app.buttons["板子.添加"].firstMatch.tap()
            XCTAssert(app.buttons["板子.加.便签"].waitForExistence(timeout: 6), "添加那页没出来")
            sleep(1)
            shot("板-添加")
            app.buttons["板子.加.便签"].firstMatch.tap()
            let words = app.descendants(matching: .any).matching(identifier: "便签内容").firstMatch
            if words.waitForExistence(timeout: 8) {
                focus(words)
                words.typeText("买牛奶")
                XCTAssert((words.value as? String ?? "").contains("买牛奶"), "便签里没打上字")
                let lined = app.buttons["便签样式.横线"].firstMatch
                if !lined.isHittable { app.swipeUp() }
                XCTAssert(lined.waitForExistence(timeout: 4), "改便签那页没有样式")
                lined.tap()
                sleep(1)
                shot("板-便签挑样式")
                app.buttons["板子.保存"].firstMatch.tap()
                XCTAssert(app.buttons["板子.保存"].waitForNonExistence(timeout: 6), "便签那页没收起来")
            } else { XCTFail("加了便签，没接着出来改它的那页") }
            XCTAssert(app.buttons["板子.添加"].waitForExistence(timeout: 6))
            sleep(1)
            app.buttons["板子.添加"].firstMatch.tap()
            XCTAssert(app.buttons["板子.加.倒数日"].waitForExistence(timeout: 6), "添加那页里没有倒数日")
            app.buttons["板子.加.倒数日"].firstMatch.tap()
            XCTAssert(app.buttons["板子.保存"].waitForExistence(timeout: 8), "加了倒数日，没接着出来改它的那页")
            app.buttons["板子.保存"].firstMatch.tap()
            XCTAssert(app.buttons["板子.保存"].waitForNonExistence(timeout: 6))
            sleep(1)
            // 贴纸也能当一块放上来
            app.buttons["板子.添加"].firstMatch.tap()
            let sticker = app.buttons["板子.加.贴纸"].firstMatch
            XCTAssert(sticker.waitForExistence(timeout: 6), "添加那页里没有贴纸")
            sticker.tap()
            XCTAssert(app.buttons["Emoji"].waitForExistence(timeout: 4), "点贴纸没出来 Emoji 和抠图")
            pickMenu(app, "Emoji")      // 菜单还在弹出来的时候点，会按下去却不算
            let emoji = app.alerts.textFields.firstMatch
            if !emoji.waitForExistence(timeout: 4), app.buttons["Emoji"].exists { pickMenu(app, "Emoji") }
            XCTAssert(emoji.waitForExistence(timeout: 6), "点了 Emoji，没出来输入框")
            emoji.typeText("🌙")
            app.alerts.buttons["添加"].firstMatch.tap()
            XCTAssert(app.descendants(matching: .any).matching(identifier: "板子.sticker").firstMatch.waitForExistence(timeout: 6), "加了贴纸，板子上没有")
            sleep(1)
            shot("板-加了两块")
            let corner = app.descendants(matching: .any).matching(identifier: "板子.大小.timeline").firstMatch
            if corner.waitForExistence(timeout: 6) {
                let from = corner.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
                from.press(forDuration: 0.2, thenDragTo: from.withOffset(CGVector(dx: 0, dy: -95)))
                sleep(1)
                XCTAssert(corner.label.contains("长条"), "拖了时间线的角，没缩成长条（现在：" + corner.label + "）")
                shot("板-拖角缩小")
            } else { XCTFail("编辑首页时没有拖大小的角") }
            // 今天的日程那块：平常不垫背景（跟原来的首页一样）；点开能打开「卡片背景」、调角度
            let today = app.descendants(matching: .any).matching(identifier: "板子.timeline").firstMatch
            if today.exists {
                today.tap()
                XCTAssert(app.switches["板子.背景"].waitForExistence(timeout: 6), "改今天那块的页面里没有「卡片背景」")
                XCTAssert((app.switches["板子.背景"].value as? String) == "0", "今天的日程平常应该不垫背景")
                sleep(1)
                shot("板-改今天那块")
                app.buttons["取消"].firstMatch.tap()
                _ = app.switches["板子.背景"].waitForNonExistence(timeout: 6)
            }
            // 编辑首页时点日期：改日期怎么写、多大、什么字
            let dateEdit = app.descendants(matching: .any).matching(identifier: "首页.改日期").firstMatch
            if dateEdit.waitForExistence(timeout: 4) {
                dateEdit.tap()
                XCTAssert(app.navigationBars["日期"].waitForExistence(timeout: 6), "点日期没出来改日期的那页")
                sleep(1)
                shot("板-改日期")
                app.navigationBars["日期"].buttons["完成"].firstMatch.tap()
                _ = app.navigationBars["日期"].waitForNonExistence(timeout: 6)
            } else { XCTFail("编辑首页时日期点不了") }
            // 手账排法：换过去块不跳；按住便签挪个地方；两指把倒数日拧歪
            let free = app.segmentedControls.buttons["手账"].firstMatch
            if free.waitForExistence(timeout: 4) {
                free.tap()
                sleep(1)
                shot("板-手账")
                let note = app.descendants(matching: .any).matching(identifier: "板子.note").firstMatch
                if note.exists {
                    let from = note.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
                    from.press(forDuration: 0.5, thenDragTo: from.withOffset(CGVector(dx: 50, dy: 110)))
                    sleep(1)
                    // 按住左上角（减号伸进来的那一截）拖：是挪，不是移除
                    let edge = note.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 6, dy: 6)), was = note.frame
                    edge.press(forDuration: 0.7, thenDragTo: edge.withOffset(CGVector(dx: -20, dy: -30)))
                    sleep(1)
                    XCTAssert(note.exists, "按住左上角拖了一下，便签没了")
                    XCTAssertFalse(app.buttons["移除"].exists, "按住左上角拖，弹出来问要不要移除")
                    if note.exists { XCTAssertNotEqual(note.frame.minY, was.minY, accuracy: 5, "按住左上角拖不动") }
                    XCTAssertFalse(app.sliders["板子.角度"].exists, "按住左上角拖，编辑页弹出来了")
                    // 中间按住挪一点点：也只是挪
                    let mid = note.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
                    mid.press(forDuration: 0.7, thenDragTo: mid.withOffset(CGVector(dx: 12, dy: 18)))
                    sleep(1)
                    XCTAssertFalse(app.sliders["板子.角度"].exists, "挪了一点点，编辑页弹出来了")
                    // 轻点减号：先问一声；不移除，便签还在
                    app.buttons["从首页移除便签"].firstMatch.tap()
                    XCTAssert(app.buttons["移除"].waitForExistence(timeout: 5), "点减号没问就动手，或者点了没反应")
                    sleep(1)
                    shot("板-移除前问")
                    if app.buttons["取消"].firstMatch.exists { app.buttons["取消"].firstMatch.tap() } else { app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.06)).tap() }
                    _ = app.buttons["移除"].waitForNonExistence(timeout: 5)
                    XCTAssert(note.exists, "没点移除，便签也没了")
                }
                let count = app.descendants(matching: .any).matching(identifier: "板子.countdown").firstMatch
                if count.exists { count.rotate(0.3, withVelocity: 1); sleep(1) }
                // 两指压在右下角那个把手上转：只转，大小不变
                let corner = app.descendants(matching: .any).matching(identifier: "板子.大小.countdown").firstMatch
                XCTAssert(corner.exists, "没有改大小的把手")
                if corner.exists {
                    let was = corner.label
                    corner.rotate(-0.5, withVelocity: -1.5)
                    sleep(1)
                    XCTAssertEqual(corner.label, was, "两指转的时候，把大小也改了")
                    XCTAssertFalse(app.sliders["板子.角度"].exists, "两指转完，编辑页自己弹出来了")
                }
                shot("板-手账-挪了拧了")
            } else { XCTFail("编辑首页里没有「网格／手账」") }
            app.buttons["板子.完成"].firstMatch.tap()
            sleep(1)
            shot("板-排好了")
            // 平常点便签：只改字，键盘直接上来；大小、角度这些在「编辑首页」里
            app.staticTexts["买牛奶"].firstMatch.tap()
            let body = app.descendants(matching: .any).matching(identifier: "便签内容").firstMatch
            XCTAssert(body.waitForExistence(timeout: 6), "平常点便签没打开")
            XCTAssertFalse(app.sliders["板子.角度"].exists, "平常点便签，不该出来调角度这些")
            sleep(1)
            shot("板-平常点便签")
            app.buttons["取消"].firstMatch.tap()
            _ = body.waitForNonExistence(timeout: 6)
        } else { XCTFail("长按日期没出「编辑首页」") }
        app.swipeUp()
        sleep(1)
        shot("家-往上划")
        app.buttons["对话"].firstMatch.tap()
        sleep(1)
        shot("家-对话列表")
        // 霓虹材质：日期像灯牌（这一次打开里换，不存）
        app.terminate()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", "-desk", "-neonDemo"]
        start(app)
        XCTAssert(app.buttons["设置"].waitForExistence(timeout: 20))
        sleep(2)
        shot("家-霓虹灯牌")
        // 深色、霓虹、手账：拍立得和白边照片歪着，便签压在倒数日上面（这一次打开里摆的，不存）
        app.terminate()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", "-desk", "-neonDemo", "-boardDemo",
                               "-home.board.free", "YES", "-home.date.size", "large", "-appearance.mode", "dark"]
        start(app)
        XCTAssert(app.buttons["设置"].waitForExistence(timeout: 20))
        sleep(2)
        shot("家-深色霓虹手账")
        for dark in [false, true] {      // 六种便签各一张
            app.terminate()
            app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", "-desk", "-noteDemo", "-home.board.free", "YES", "-appearance.mode", dark ? "dark" : "light"]
            start(app)
            XCTAssert(app.buttons["设置"].waitForExistence(timeout: 20))
            sleep(2)
            shot("板-六种便签\(dark ? "-深色" : "")")
        }
        app.terminate()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", "-desk", "-neonDemo", "-boardDemo",
                               "-home.board.free", "YES", "-home.date.size", "large", "-appearance.mode", "dark"]
        start(app)
        XCTAssert(app.buttons["设置"].waitForExistence(timeout: 20))
        sleep(1)
        // 点开照片：取景框里拖一下，再换一种样式
        let day = app.descendants(matching: .any).matching(identifier: "首页.日期").firstMatch
        day.press(forDuration: 1.2)
        if !app.buttons["编辑首页"].waitForExistence(timeout: 4) { day.press(forDuration: 1.5) }
        XCTAssert(app.buttons["编辑首页"].waitForExistence(timeout: 6), "长按日期没出「编辑首页」")
        app.buttons["编辑首页"].firstMatch.tap()
        let photo = app.descendants(matching: .any).matching(identifier: "板子.photo").firstMatch
        XCTAssert(photo.waitForExistence(timeout: 6), "板子上没有照片")
        photo.tap()
        let aim = app.descendants(matching: .any).matching(identifier: "板子.取景").firstMatch
        XCTAssert(aim.waitForExistence(timeout: 8), "点开照片没有取景框")
        sleep(1)
        shot("板-照片取景")
        let mid = aim.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        mid.press(forDuration: 0.1, thenDragTo: mid.withOffset(CGVector(dx: 70, dy: 0)))
        sleep(1)
        XCTAssert(aim.exists, "在取景框里拖，把这页拖没了")
        shot("板-照片取景-拖过")
        for name in ["胶片", "邮票", "白边", "拍立得"] {
            let one = app.buttons["样式." + name].firstMatch
            XCTAssert(one.waitForExistence(timeout: 4), "样式里没有「" + name + "」")
            one.tap()
            sleep(1)
            shot("板-样式-" + name)
        }
        app.buttons["板子.保存"].firstMatch.tap()
        // 抠图：双指能放大，放大以后一指照样涂，点一下还原
        app.terminate()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", "-desk", "-cutDemo"]
        start(app)
        XCTAssert(app.navigationBars["抠图"].waitForExistence(timeout: 20), "抠图那页没开")
        app.buttons["涂抹"].firstMatch.tap()
        sleep(2)
        let back = app.buttons["抠图.还原大小"].firstMatch
        XCTAssertFalse(back.exists, "还没放大，不该有还原")
        let canvas = app.descendants(matching: .any).matching(NSPredicate(format: "label == '抠图预览'")).firstMatch
        XCTAssert(canvas.waitForExistence(timeout: 8))
        canvas.pinch(withScale: 3, velocity: 2)
        XCTAssert(back.waitForExistence(timeout: 4), "双指捏开，没放大")
        sleep(1)
        shot("抠图-放大了")
        let at = canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.35, dy: 0.5))
        at.press(forDuration: 0.1, thenDragTo: at.withOffset(CGVector(dx: 90, dy: 40)))
        sleep(1)
        XCTAssert(app.buttons["撤销"].isEnabled, "放大以后一指涂不上")
        shot("抠图-放大了涂一笔")
        back.tap()
        XCTAssert(back.waitForNonExistence(timeout: 4), "点了还原，没缩回去")
        sleep(1)
        shot("抠图-还原")
    }

    /// 外观页的「精调」：上面多了东西会被挤到屏幕下面，先划上来再点
    @MainActor private func tapFine(_ app: XCUIApplication) {
        let fine = app.buttons["外观.精调"].firstMatch
        for _ in 0..<3 where !fine.isHittable || fine.frame.maxY > app.frame.maxY - 90 { app.swipeUp(); sleep(1) }      // 露出一半也算看得见，点中间会点空
        fine.tap()
    }

    /// 点菜单里的一项。测试机慢，菜单还在展开时那一下会点空：没收起来就再点
    @MainActor private func pick(_ item: XCUIElement) {
        for _ in 0..<3 where item.exists && item.isHittable { item.tap(); sleep(1) }
    }

    /// 弹出的菜单里点一项（后面页面上可能有同名的按钮：挑点得到的那个）
    @MainActor private func pickMenu(_ app: XCUIApplication, _ name: String) {
        _ = app.buttons[name].waitForExistence(timeout: 4)
        sleep(1)
        let all = app.buttons.matching(NSPredicate(format: "label == %@", name)).allElementsBoundByIndex
        (all.last { $0.isHittable } ?? app.buttons[name].firstMatch).tap()
    }

    /// 底下那一排自己画的标签
    @MainActor private func tabItem(_ app: XCUIApplication, _ name: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: "标签." + name).firstMatch
    }

    /// 标签版：首页、对话、作品三个标签，设置分组
    @MainActor func testTabs() {
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", "-tabs"]
        start(app)
        XCTAssert(app.buttons["设置"].waitForExistence(timeout: 20))      // 第一屏只有问候和输入框，应用在下面
        sleep(2)
        shot("标签-首页")
        // 打字时点加号：输入框还在；点空白的地方能把键盘收掉
        let box = app.descendants(matching: .any).matching(identifier: "首页.输入框").firstMatch
        focus(box)
        app.buttons["添加"].firstMatch.tap()
        XCTAssert(app.buttons["照片"].waitForExistence(timeout: 4), "首页加号的菜单没出来")
        sleep(1)
        shot("标签-首页加号")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.4)).tap()      // 关掉菜单
        sleep(1)
        focus(box)
        shot("标签-首页打字")
        XCTAssertFalse(tabItem(app, "作品").exists, "键盘开着，底下那一排还挤在键盘上面")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.4)).tap()      // 这儿正好压着倒数日那块：只收键盘，不打开它
        sleep(2)
        shot("标签-首页收键盘")
        XCTAssertFalse(app.navigationBars["倒数日"].exists, "打着字点了一下上面，把那一块打开了")
        XCTAssert(tabItem(app, "作品").waitForExistence(timeout: 4), "键盘收了，底下那一排没回来")
        XCTAssert(app.frame.maxY - box.frame.maxY < 200, "首页点空白的地方，键盘收不起来")
        tabItem(app, "对话").tap()
        sleep(1)
        shot("标签-对话")
        tabItem(app, "作品").tap()
        sleep(1)
        shot("标签-作品")
        tabItem(app, "首页").tap()
        XCTAssert(app.buttons["设置"].waitForExistence(timeout: 8))
        // 按住首页那一格，滑到作品再松手：换到作品
        let from = tabItem(app, "首页").coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let to = tabItem(app, "作品").coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        from.press(forDuration: 0.3, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0.3)
        sleep(1)
        XCTAssert(tabItem(app, "作品").isSelected, "按住滑到作品松手，没换过去")
        shot("标签-滑到作品")
        tabItem(app, "首页").tap()
        XCTAssert(app.buttons["设置"].waitForExistence(timeout: 8))
        app.buttons["设置"].firstMatch.tap()
        sleep(1)
        shot("标签-设置")
        // 按着滑到一半的样子：手势进行中截不到，换个启动参数停在那儿
        app.terminate()
        app.launchArguments.append("-scrubDemo")
        start(app)
        XCTAssert(app.buttons["设置"].waitForExistence(timeout: 20))
        sleep(3)
        shot("标签-按着往右滑")
        // 对话列表：照片化进颜色，圆头像分 AI，最后一个虚线加号
        for dark in [false, true] {
            app.terminate()
            app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", "-tabs", "-posterDemo", "-appearance.mode", dark ? "dark" : "light"]
            start(app)
            XCTAssert(app.buttons["设置"].waitForExistence(timeout: 20))
            tabItem(app, "对话").tap()
            XCTAssert(app.buttons["AI.添加"].waitForExistence(timeout: 8), "圆头像那排没有加号")
            sleep(3)
            shot("列表-全部\(dark ? "-深色" : "")")
            if dark { continue }
            // 长按一段拖到别处：顺序跟着变；左滑置顶：跑到最上面，取消了回到照时间该在的地方
            let first = app.staticTexts["周末去哪玩"], third = app.staticTexts["帮我看看这份简历"]
            if first.exists, third.exists {
                for i in 1...2 where first.frame.minY < third.frame.minY {      // 测试机慢的时候壁纸还没画出来就开始拖，头一下没拖起来（12-30）：再拖一回还不动才算坏
                    if i == 2 { shot("点丢了-拖顺序"); print("点丢了：拖顺序"); sleep(4) }
                    let to = third.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).withOffset(CGVector(dx: 0, dy: 30))
                    first.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(forDuration: 1.0, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 1.5)
                    sleep(2)
                }
                shot("列表-拖过顺序")
                XCTAssert(first.frame.minY > third.frame.minY, "长按拖了，顺序没变")
                let dinner = app.staticTexts["晚饭吃什么"], tomato = app.staticTexts["番茄钟为什么不能自己设时间"]
                dinner.swipeLeft()
                let pin = app.buttons["置顶"]
                XCTAssert(pin.waitForExistence(timeout: 4), "左滑没有「置顶」")
                shot("列表-左滑三个")
                if pin.exists { pin.tap(); sleep(2) }
                shot("列表-置顶")
                XCTAssert(dinner.frame.minY < tomato.frame.minY, "置顶了，没跑到最上面")
                XCTAssert(app.images["已置顶"].exists, "置顶的那段没有图钉")
                dinner.swipeLeft()
                let unpin = app.buttons["取消置顶"]
                XCTAssert(unpin.waitForExistence(timeout: 4), "置顶的左滑没有「取消置顶」")
                if unpin.exists { unpin.tap(); sleep(2) }
                XCTAssert(dinner.frame.minY > tomato.frame.minY, "取消置顶以后还在最上面")
                // 左滑删除：先问，没确认之前那一行还在（12-28 她碰到的：没点确认就不见了，再删一段就闪退）
                for row in [dinner, tomato] {
                    row.swipeLeft()
                    let bin = app.buttons["删除"].firstMatch
                    XCTAssert(bin.waitForExistence(timeout: 4), "左滑没有「删除」")
                    bin.tap()
                    let ask = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH '删除「'")).firstMatch
                    XCTAssert(ask.waitForExistence(timeout: 5), "没问就删")
                    sleep(1)
                    XCTAssert(row.exists, "还没确认，那一行就不见了")
                    shot("列表-删除先问")
                    if app.buttons["取消"].exists { app.buttons["取消"].tap() } else { app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.08)).tap() }
                    XCTAssert(ask.waitForNonExistence(timeout: 5))
                    XCTAssert(row.exists, "点了取消，那一行不见了")
                }
                for row in [dinner] {      // 真删一段：只少这一段，不闪退
                    row.swipeLeft()
                    XCTAssert(app.buttons["删除"].firstMatch.waitForExistence(timeout: 4))
                    app.buttons["删除"].firstMatch.tap()
                    XCTAssert(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH '删除「'")).firstMatch.waitForExistence(timeout: 5))
                    sleep(1)
                    let yes = app.buttons.matching(NSPredicate(format: "label == '删除'")).allElementsBoundByIndex.last { $0.isHittable }
                    yes?.tap()
                    XCTAssert(row.waitForNonExistence(timeout: 6), "确认了，没删掉")
                }
                XCTAssert(first.exists && third.exists && tomato.exists, "删了一段，别的也没了")
            } else { XCTFail("演示对话没列出来，拖不了") }
            app.buttons["folder.DeepSeek"].tap()
            sleep(1)
            XCTAssert(app.staticTexts["番茄钟为什么不能自己设时间"].exists)
            XCTAssertFalse(app.staticTexts["周末去哪玩"].exists, "点了 DeepSeek，还列着别家的对话")
            shot("列表-只看一个")
            // 点一段对话要进得去；看着谁就跟谁新建；从「更多」进设置，不该先跳到聊天
            let say = app.descendants(matching: .any).matching(NSPredicate(format: "identifier == '聊天.输入框'")).firstMatch
            func back() {
                if say.exists { app.navigationBars.buttons.firstMatch.tap() }
                _ = app.buttons["folder.DeepSeek"].waitForExistence(timeout: 5)
                sleep(1)
            }
            app.staticTexts["番茄钟为什么不能自己设时间"].tap()
            let mark = app.staticTexts["正文：番茄钟为什么不能自己设时间"]
            let went = say.waitForExistence(timeout: 5), right = mark.waitForExistence(timeout: 3)
            shot("列表-点开一段")
            XCTAssert(went, "对话列表里点一段，没进聊天")
            XCTAssert(right, "进了聊天，不是点的那一段")
            back()
            app.buttons["新建对话"].firstMatch.tap()
            let made = say.waitForExistence(timeout: 5)
            shot("列表-新建")
            XCTAssert(made, "看着 DeepSeek 点新建，没进聊天")
            XCTAssertFalse(mark.exists, "点新建，进的还是原来那段")
            back()
            app.buttons["更多"].firstMatch.tap()
            app.buttons["设置"].firstMatch.tap()
            XCTAssert(app.navigationBars["设置"].waitForExistence(timeout: 5), "从「更多」没打开设置")
            sleep(1)
            shot("列表-从更多进设置")
            app.swipeUp()      // 报告问题在最底下
            app.buttons["报告问题"].firstMatch.tap()
            XCTAssert(app.navigationBars["报告问题"].waitForExistence(timeout: 5), "没打开报告问题")
            XCTAssertFalse(app.navigationBars["报告问题"].buttons["分享"].isEnabled, "什么都没写也能分享")
            shot("设置-反馈")
            app.buttons["查看诊断信息"].firstMatch.tap()
            XCTAssert(app.staticTexts["设备型号"].waitForExistence(timeout: 5), "没打开诊断信息")
            shot("设置-诊断信息")
            app.navigationBars["诊断信息"].buttons.firstMatch.tap()
            XCTAssert(app.navigationBars["报告问题"].waitForExistence(timeout: 5))
            app.navigationBars["报告问题"].buttons.firstMatch.tap()
            XCTAssert(app.navigationBars["设置"].waitForExistence(timeout: 5))
            app.buttons["设置.隐私政策"].firstMatch.tap()
            XCTAssert(app.navigationBars["隐私政策"].waitForExistence(timeout: 5), "没打开隐私政策")
            sleep(1)
            shot("设置-隐私政策")
            app.swipeUp(); app.swipeUp()
            shot("设置-隐私政策往下")
            app.navigationBars["隐私政策"].buttons.firstMatch.tap()
            XCTAssert(app.navigationBars["设置"].waitForExistence(timeout: 5))
            app.navigationBars["设置"].buttons.firstMatch.tap()
            sleep(1)
            XCTAssertFalse(say.exists, "从设置回来，跑到聊天页去了")
            back()
            app.buttons["folder.全部"].tap()
            sleep(1)
            app.swipeUp()
            sleep(1)
            shot("列表-往上滚")
            app.swipeDown()
            sleep(1)
            app.buttons["对话.搜索"].tap()
            let find = app.descendants(matching: .any).matching(identifier: "对话.搜索框").firstMatch
            fill(find, "简历")
            sleep(1)
            XCTAssert(app.staticTexts["帮我看看这份简历"].exists, "没搜到")
            shot("列表-搜索")
            app.buttons["取消"].firstMatch.tap()
            sleep(1)
            app.buttons["AI.添加"].tap()
            XCTAssert(app.navigationBars["添加 AI 连接"].waitForExistence(timeout: 8), "点加号没出来挑服务商那页")
            sleep(1)
            shot("列表-点了加号")
            app.navigationBars["添加 AI 连接"].buttons.firstMatch.tap()
            sleep(1)
            tabItem(app, "首页").tap()
            app.buttons["设置"].firstMatch.tap()
            XCTAssert(app.buttons["AI.DeepSeek"].waitForExistence(timeout: 8), "设置最上面没有那排圆头像")
            sleep(1)
            shot("设置-一排圆头像")
            app.buttons["AI.DeepSeek"].tap()
            XCTAssert(app.navigationBars["DeepSeek"].waitForExistence(timeout: 8))
            sleep(1)
            shot("设置-点进一个 AI")
        }
    }

    /// 放后台被系统关掉，再点开：回到离开时那段对话，没发的字还在。自己划掉的：从首页开始。提交说明里写「看回来」只跑这一段
    /// 真划掉这一步在模拟器上测不准（它不撤排着的任务），用 -tossed 装作划掉过；真机上要亲手试一次
    @MainActor func testZBack() {
        continueAfterFailure = true
        let app = XCUIApplication(), board = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let typed = app.descendants(matching: .any).matching(NSPredicate(format: "identifier == '聊天.输入框'")).firstMatch
        func why() -> String { let w = app.staticTexts["回来.说明"].firstMatch; return w.exists ? w.label : "没有说明" }
        func launch(_ more: [String]) {
            app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", "-tabs", "-keepPlace"] + more
            start(app)
        }
        func away() {      // 放到后台，系统腾内存把它关掉
            XCUIDevice.shared.press(.home)
            XCTAssert(app.wait(for: .notRunning, timeout: 20), "放到后台以后没关掉，这一段没测成")
        }
        func chat() {
            XCTAssert(tabItem(app, "对话").waitForExistence(timeout: 20))
            tabItem(app, "对话").tap()
            XCTAssert(app.buttons["新建对话"].firstMatch.waitForExistence(timeout: 8))
            app.buttons["新建对话"].firstMatch.tap()
            XCTAssert(typed.waitForExistence(timeout: 8))
        }
        launch(["-quitAway"])
        chat()
        fill(typed, "写到一半")
        for n in 1...3 {      // 多来几回：头一回行、后面不行的，以前就漏过
            away()
            launch(n == 3 ? [] : ["-quitAway"])
            let back = typed.waitForExistence(timeout: 20)
            XCTAssert(back, "第 \(n) 回重新打开没回到聊天（\(why())）")
            guard back else { return }
            XCTAssertEqual(typed.value as? String, "写到一半", "第 \(n) 回：回来不是那段对话，或者没发的字丢了")
        }
        shot("回到离开时那页")
        // 从那一页直接上滑、划掉（App 还醒着）：真划，从首页开始；划掉过以后，系统关的照样回得来
        for n in 1...2 {
            func at(_ y: CGFloat) -> XCUICoordinate { board.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: y)) }
            var gone = false
            for _ in 1...3 where !gone {      // 测试机慢的时候那一排还没停稳，划了不算，再来一下
                if app.state == .runningForeground { at(0.998).press(forDuration: 0.05, thenDragTo: at(0.55), withVelocity: .slow, thenHoldForDuration: 1.5) }      // 从底下拉上来停住：出后台那一排
                sleep(2)
                at(0.5).press(forDuration: 0.05, thenDragTo: at(0.03), withVelocity: .fast, thenHoldForDuration: 0)
                gone = app.wait(for: .notRunning, timeout: 10)
            }
            XCTAssert(gone, "没能在后台划掉，这一段没测成")
            launch(["-quitAway"])
            XCTAssert(tabItem(app, "首页").waitForExistence(timeout: 20), "真划掉 \(n)：没从首页开始（\(why())）")
            XCTAssertFalse(typed.exists, "真划掉 \(n)：还在聊天里（\(why())）")
            shot("真划掉以后 \(n)")
            chat()
            sleep(1)
            away()
            launch([])
            XCTAssert(typed.waitForExistence(timeout: 20), "划掉过 \(n) 回以后，系统关的没回到聊天（\(why())）")
        }
        // 睡着以后才划掉的：模拟器划掉时不撤排着的任务，装作撤了
        XCUIDevice.shared.press(.home)
        sleep(3)
        app.terminate()
        launch(["-tossed"])
        XCTAssert(tabItem(app, "首页").waitForExistence(timeout: 20), "划掉以后重开，没从首页开始（\(why())）")
        XCTAssertFalse(typed.exists, "划掉以后重开，还在聊天里（\(why())）")
        // 回到离开时那页以后，返回是对话列表
        tabItem(app, "对话").tap()
        XCTAssert(app.buttons["新建对话"].firstMatch.waitForExistence(timeout: 8), "返回不是对话列表")
    }

    /// 只看滚动：发两句话，刚发的那句要顶到最上面；往上翻了点「回到最新」要回到底。
    /// 每一步把滚动里头的数字记在截图名字里（看不见的标签 tail.debug）。提交说明里写「看滚动」只跑这一段，几分钟
    @MainActor func testZPin() {
        continueAfterFailure = true
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", "-chatFirst"]
        start(app)
        let say = app.descendants(matching: .any).matching(NSPredicate(format: "identifier == '聊天.输入框'")).firstMatch
        func note() -> String {
            let e = app.descendants(matching: .any).matching(identifier: "tail.debug").firstMatch
            return e.exists ? String(e.label.prefix(110)) : "没有标签"
        }
        func top(_ line: String) -> Int {
            let e = app.staticTexts[line].firstMatch
            return e.exists ? Int(e.frame.minY) : -1
        }
        if app.buttons["连接"].waitForExistence(timeout: 8) {      // 单跑这一段：还没接 AI，先接上假的那家
            app.buttons["连接"].firstMatch.tap()
            XCTAssert(app.staticTexts["DeepSeek"].waitForExistence(timeout: 8))
            app.staticTexts["DeepSeek"].tap()
            fill(app.textFields["地址"], "http://127.0.0.1:8099/v1")
            fill(app.secureTextFields["密钥"], "good")
            tapConnect(app)
            XCTAssert(app.textFields["地址"].waitForNonExistence(timeout: 20), "没接上")
        } else if !app.navigationBars["对话"].exists {      // 跟在全套后面跑：已经接着了，开一段新的
            app.navigationBars.buttons.firstMatch.tap()
            if app.navigationBars["对话"].waitForExistence(timeout: 8) { app.navigationBars["对话"].buttons["新建对话"].tap() }
        }
        func send(_ line: String, _ tag: String) -> Int {
            fill(say, line)
            app.buttons["发送"].tap()
            sleep(2)
            let y = top(line)      // 刚发出去那会儿在哪（回完以后键盘要是收着，底下的空白会收掉，它跟着往下落）
            shot("滚\(tag)a-顶\(y)-\(note())")
            _ = app.buttons["停止回复"].waitForNonExistence(timeout: 60)
            sleep(1)
            shot("滚\(tag)b-顶\(top(line))-\(note())")
            return y
        }
        let half = Int(app.frame.height * 0.4)
        let one = send("我想用 Claude", "1")
        let two = send("再讲一遍", "2")
        let three = send("这里好素呀 给我换个好看的样子", "3")
        // 往上翻，点「回到最新」
        let area = app.scrollViews.firstMatch
        area.swipeDown()
        area.swipeDown()
        let latest = app.buttons["回到最新"]
        var jumped = "没出按钮"
        if latest.waitForExistence(timeout: 3) {
            shot("滚4a-往上翻了-\(note())")
            latest.tap()
            sleep(2)
            jumped = latest.exists ? "点了还在" : "回到底了"
        }
        shot("滚4b-\(jumped)-\(note())")
        func blank() { app.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.35)).tap() }      // 不用 area：键盘开着时，头一个能滚的是候选字那一条
        // 回完了收起键盘：底下垫的那片空白也要收掉
        _ = send("我想用 Claude", "6")
        blank()
        sleep(3)
        shot("滚6c-收了键盘-\(note())")
        XCTAssert(!app.keyboards.firstMatch.exists, "点空白的地方，键盘没收起来")
        XCTAssert(note().contains(" s0 "), "回完收了键盘，底下还空着一片：\(note())")
        // 停在最底下时键盘弹起来：最后一句还在输入框上面，不被盖住
        focus(say)
        XCTAssert(app.keyboards.firstMatch.waitForExistence(timeout: 5), "点输入框，键盘没起来")
        sleep(2)
        func covered() -> Bool {      // 最后一句露没露全
            let last = app.staticTexts.matching(identifier: "写完了。").allElementsBoundByIndex.last
            return app.buttons["回到最新"].exists || (last.map { $0.frame.maxY > say.frame.minY } ?? true)
        }
        shot("滚7-键盘又起来-\(note())")
        XCTAssert(!covered(), "停在最底下弹出键盘，最后一句被盖住了：\(note())")
        // 键盘开着，弹出一页再关掉（键盘收起又弹回来）：还是露着
        app.navigationBars.buttons["DeepSeek"].firstMatch.tap()
        sleep(2)
        shot("滚8a-弹出一页")
        let shut = app.navigationBars.buttons["关闭"].firstMatch
        if shut.exists { shut.tap() } else { app.navigationBars.allElementsBoundByIndex.last?.buttons.firstMatch.tap() }
        sleep(3)
        shot("滚8b-关掉以后-\(app.keyboards.firstMatch.exists ? "键盘回来了" : "键盘没回来")-\(note())")
        XCTAssert(!covered(), "弹出来的页关掉以后，最后一句被盖住了：\(note())")
        XCTAssert(one >= 0 && one < half, "第一句没在上面：\(one)")
        XCTAssert(two >= 0 && two < half, "第二句没顶到上面：\(two)")
        XCTAssert(three >= 0 && three < half, "第三句没顶到上面：\(three)")
        XCTAssert(jumped != "点了还在", "「回到最新」点了没回到底")
    }

    /// 表情回应：它给你的话贴一个；长按它的话贴一个、换一个；它只贴表情不说话也算回过了
    @MainActor func testZFace() {
        continueAfterFailure = true
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", "-chatFirst"]
        start(app)
        let say = app.descendants(matching: .any).matching(NSPredicate(format: "identifier == '聊天.输入框'")).firstMatch
        if app.buttons["连接"].waitForExistence(timeout: 8) {
            app.buttons["连接"].firstMatch.tap()
            XCTAssert(app.staticTexts["DeepSeek"].waitForExistence(timeout: 8))
            app.staticTexts["DeepSeek"].tap()
            fill(app.textFields["地址"], "http://127.0.0.1:8099/v1")
            fill(app.secureTextFields["密钥"], "good")
            tapConnect(app)
            XCTAssert(app.textFields["地址"].waitForNonExistence(timeout: 20), "没接上")
        } else if !app.navigationBars["对话"].exists {
            app.navigationBars.buttons.firstMatch.tap()
            if app.navigationBars["对话"].waitForExistence(timeout: 8) { app.navigationBars["对话"].buttons["新建对话"].tap() }
        }
        fill(say, "今天有点累")
        app.buttons["发送"].tap()
        XCTAssert(app.buttons["DeepSeek贴了🫶"].waitForExistence(timeout: 30), "它贴的表情没出来")
        XCTAssert(app.staticTexts["明天的事明天再说。"].waitForExistence(timeout: 20))
        XCTAssert(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'react'")).count == 0, "标签露出来了")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.35)).tap()      // 收起键盘
        _ = app.buttons["停止回复"].waitForNonExistence(timeout: 20)
        sleep(2)
        shot("贴1-它给我贴")
        let its = app.staticTexts["抱抱。今天早点睡。"].firstMatch
        its.press(forDuration: 1.2)
        sleep(1)
        shot("贴2-长按菜单")
        let heart = app.buttons["❤️"].firstMatch
        XCTAssert(heart.waitForExistence(timeout: 5), "菜单上没有那排表情")
        heart.tap()
        XCTAssert(app.buttons["你贴了❤️"].waitForExistence(timeout: 5), "贴上去没出来")
        XCTAssert(app.buttons["引用"].waitForNonExistence(timeout: 5), "点了表情，菜单没收起来")
        sleep(1)
        shot("贴3-我给它贴")
        its.press(forDuration: 1.2)
        XCTAssert(app.buttons["更多表情"].waitForExistence(timeout: 5))
        app.buttons["更多表情"].firstMatch.tap()
        XCTAssert(app.navigationBars["表情回应"].waitForExistence(timeout: 8), "更多表情没出来")
        sleep(1)
        shot("贴4-更多表情")
        app.buttons["🥰"].firstMatch.tap()
        XCTAssert(app.buttons["你贴了🥰"].waitForExistence(timeout: 5) && !app.buttons["你贴了❤️"].exists, "换一个没换掉")
        // 只复制其中几个字：长按 →「选择文字」，双击选中一个词
        its.press(forDuration: 1.2)
        XCTAssert(app.buttons["选择文字"].waitForExistence(timeout: 5), "菜单里没有「选择文字」")
        app.buttons["选择文字"].firstMatch.tap()
        let page = app.textViews["选择文字.正文"].firstMatch
        XCTAssert(page.waitForExistence(timeout: 8), "选字那页没出来")
        XCTAssertEqual(page.value as? String, "抱抱。今天早点睡。", "选字那页的字不对")
        page.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 40, dy: 20)).doubleTap()
        sleep(1)
        shot("贴4b-选择文字")
        for _ in 0..<2 where page.exists { app.navigationBars["选择文字"].buttons.firstMatch.tap(); sleep(1) }      // 头一下可能只收起「拷贝」那条
        XCTAssert(page.waitForNonExistence(timeout: 5), "选字那页关不掉")
        fill(say, "嗯嗯 晚安")
        app.buttons["发送"].tap()
        XCTAssert(app.buttons["DeepSeek贴了🌙"].waitForExistence(timeout: 30), "只贴表情的那一回没贴上")
        sleep(2)
        XCTAssert(!app.staticTexts["AI 未回复"].exists && !app.buttons["停止回复"].exists, "只贴了表情，当成没回")
        shot("贴5-它只贴了个表情")
    }

    /// 重复的提醒：每天一条、每周一件；回执能改时间；设置里「已设定的提醒」看得到、左滑能取消
    @MainActor func testZRoutine() {
        continueAfterFailure = true
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", "-chatFirst"]
        start(app)
        let say = app.descendants(matching: .any).matching(NSPredicate(format: "identifier == '聊天.输入框'")).firstMatch
        if app.buttons["连接"].waitForExistence(timeout: 8) {
            app.buttons["连接"].firstMatch.tap()
            XCTAssert(app.staticTexts["DeepSeek"].waitForExistence(timeout: 8))
            app.staticTexts["DeepSeek"].tap()
            fill(app.textFields["地址"], "http://127.0.0.1:8099/v1")
            fill(app.secureTextFields["密钥"], "good")
            tapConnect(app)
            XCTAssert(app.textFields["地址"].waitForNonExistence(timeout: 20), "没接上")
        } else if !say.waitForExistence(timeout: 6), app.buttons["打开对话"].exists {      // 全套连着跑时偶尔落在首页：从首页进聊天
            shot("重0-开起来在首页")
            app.buttons["打开对话"].firstMatch.tap()
        } else if !app.navigationBars["对话"].exists {
            app.navigationBars.buttons.firstMatch.tap()
            if app.navigationBars["对话"].waitForExistence(timeout: 8) { app.navigationBars["对话"].buttons["新建对话"].tap() }
        }
        fill(say, "每天晚上十点提醒我吃药")
        app.buttons["发送"].tap()
        let board = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        for name in ["允许", "Allow"] where board.buttons[name].waitForExistence(timeout: 8) { board.buttons[name].tap(); break }
        XCTAssert(app.staticTexts["定好了，以后每天晚上十点叫你。"].waitForExistence(timeout: 30))
        let daily = app.staticTexts.matching(NSPredicate(format: "label CONTAINS '每天 22:00'")).firstMatch
        XCTAssert(daily.waitForExistence(timeout: 8), "回执上没写每天几点")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.985, dy: 0.35)).tap()      // 点右边空的地方收键盘：左边那一行工具点了会弹出详情
        sleep(2)
        shot("重1-每天的回执")
        fill(say, "每周五下午六点帮我理一下这周")
        app.buttons["发送"].tap()
        XCTAssert(app.staticTexts["好，每周五下午六点。"].waitForExistence(timeout: 30))
        XCTAssert(app.staticTexts.matching(NSPredicate(format: "label CONTAINS '每周五 18:00'")).firstMatch.waitForExistence(timeout: 8), "回执上没写每周几")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.985, dy: 0.35)).tap()
        sleep(2)
        app.buttons.matching(identifier: "更改时间").allElementsBoundByIndex.last?.tap()
        XCTAssert(app.navigationBars["更改时间"].waitForExistence(timeout: 8))
        sleep(1)
        shot("重2-改每周的")
        let which = app.buttons.matching(NSPredicate(format: "label CONTAINS '每周五' AND NOT label CONTAINS '更改' AND NOT label CONTAINS '取消'")).allElementsBoundByIndex.last { $0.isHittable }
        XCTAssertNotNil(which, "重复的改时间，没给选星期几")
        which?.tap()
        XCTAssert(app.buttons["每周六"].firstMatch.waitForExistence(timeout: 5))
        app.buttons["每周六"].firstMatch.tap()
        sleep(1)
        app.navigationBars["更改时间"].buttons["保存"].tap()
        XCTAssert(app.navigationBars["更改时间"].waitForNonExistence(timeout: 10), "改时间没成功")
        XCTAssert(app.staticTexts.matching(NSPredicate(format: "label CONTAINS '每周六 18:00'")).firstMatch.waitForExistence(timeout: 8), "改成每周六，回执没跟着变")
        app.navigationBars.buttons.firstMatch.tap()      // 设置在对话列表的「更多」里
        XCTAssert(app.navigationBars["对话"].waitForExistence(timeout: 8))
        app.navigationBars["对话"].buttons["更多"].firstMatch.tap()
        XCTAssert(app.buttons["设置"].waitForExistence(timeout: 5))
        app.buttons["设置"].firstMatch.tap()
        XCTAssert(app.navigationBars["设置"].waitForExistence(timeout: 8))
        let chat = app.buttons["聊天设置"].firstMatch
        for _ in 0..<4 where !chat.isHittable { app.swipeUp() }
        chat.tap()
        let door = app.buttons["已设定的提醒"].firstMatch
        for _ in 0..<4 where !door.isHittable { app.swipeUp() }
        sleep(1)
        shot("重3-聊天设置")
        door.tap()
        XCTAssert(app.navigationBars["已设定的提醒"].waitForExistence(timeout: 8))
        sleep(1)
        shot("重4-已设定的提醒")
        let row = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS '该吃药啦' AND label CONTAINS '每天 22:00'")).firstMatch
        XCTAssert(row.exists, "列表里没有每天那条")
        XCTAssert(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS '每周六 18:00'")).firstMatch.exists, "列表里没有每周那件")
        row.tap()      // 点一条：就地改时间，不用翻回原来的对话
        XCTAssert(app.navigationBars["更改时间"].waitForExistence(timeout: 6), "点了提醒，没出来改时间")
        shot("重4b-列表里改时间")
        if app.navigationBars["更改时间"].exists { app.navigationBars["更改时间"].buttons["取消"].tap(); sleep(1) }
        row.swipeLeft()
        app.buttons["取消"].firstMatch.tap()
        sleep(1)
        app.navigationBars["已设定的提醒"].buttons.firstMatch.tap()      // 出去再进来：照系统里真排着的重新列
        sleep(1)
        door.tap()
        XCTAssert(app.navigationBars["已设定的提醒"].waitForExistence(timeout: 8))
        sleep(1)
        XCTAssert(!row.exists, "左滑取消，没拿掉")
        shot("重5-取消了一条")
    }

    /// 内置浏览器：自己登录，让 AI 看正开着的、再让它拿登好的去看；清得掉
    @MainActor func testZWeb() {
        continueAfterFailure = true
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", "-chatFirst"]
        start(app)
        let say = app.descendants(matching: .any).matching(NSPredicate(format: "identifier == '聊天.输入框'")).firstMatch
        if app.buttons["连接"].waitForExistence(timeout: 8) {
            app.buttons["连接"].firstMatch.tap()
            XCTAssert(app.staticTexts["DeepSeek"].waitForExistence(timeout: 8))
            app.staticTexts["DeepSeek"].tap()
            fill(app.textFields["地址"], "http://127.0.0.1:8099/v1")
            fill(app.secureTextFields["密钥"], "good")
            tapConnect(app)
            XCTAssert(app.textFields["地址"].waitForNonExistence(timeout: 20), "没接上")
        } else if !app.navigationBars["对话"].exists {
            app.navigationBars.buttons.firstMatch.tap()
            if app.navigationBars["对话"].waitForExistence(timeout: 8) { app.navigationBars["对话"].buttons["新建对话"].tap() }
        }
        XCTAssert(say.waitForExistence(timeout: 20))
        app.navigationBars.buttons["更多"].firstMatch.tap()
        XCTAssert(app.buttons["浏览器"].waitForExistence(timeout: 5), "更多里没有浏览器")
        app.buttons["浏览器"].firstMatch.tap()
        let box = app.textFields["网址"].firstMatch
        XCTAssert(box.waitForExistence(timeout: 10), "浏览器没出来")
        sleep(1)
        shot("网1-刚打开")
        box.tap()
        box.typeText("http://127.0.0.1:8099/note\n")
        if !app.webViews.staticTexts["周末计划"].waitForExistence(timeout: 6) {      // 上一回测到一半断了的话，登录还在
            XCTAssert(app.webViews.staticTexts["请先登录"].waitForExistence(timeout: 20), "网页没打开")
            shot("网2-没登录")
            app.webViews.links["登录"].firstMatch.tap()
        }
        XCTAssert(app.webViews.staticTexts["周末计划"].waitForExistence(timeout: 20), "没登录上")
        sleep(2)
        shot("网3-登好了")
        app.buttons["关闭"].firstMatch.tap()
        sleep(1)
        func ask(_ words: String, _ answer: String, allow: Bool) {
            fill(say, words)
            app.buttons["发送"].tap()
            let ok = app.alerts.buttons["允许"].firstMatch
            if allow { XCTAssert(ok.waitForExistence(timeout: 20), "用登录看，没先问"); shot("网4-先问"); if ok.exists { ok.tap() } }
            XCTAssert(app.staticTexts[answer].waitForExistence(timeout: 60), "没答：" + words)
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.99, dy: 0.17)).tap()
            sleep(2)
        }
        ask("看看我开着的这一页", "看到了，周六去爬山。", allow: true)
        ask("再看看 http://127.0.0.1:8099/note?x=1", "用你登好的看到了。", allow: false)
        shot("网5-看到了")
        // 看小说：在旁边打开，收起来也能替人翻；点赞这种先问，不让就不点
        fill(say, "打开那本书")
        app.buttons["发送"].tap()
        XCTAssert(app.webViews.staticTexts["第一章"].waitForExistence(timeout: 40), "书没打开")
        sleep(1)
        shot("网51-第一章")
        app.buttons["关闭"].firstMatch.tap()
        sleep(1)
        ask("翻到下一章", "第二章下雪了。", allow: false)
        fill(say, "给它点个赞")
        app.buttons["发送"].tap()
        let no = app.alerts.buttons["不允许"].firstMatch
        XCTAssert(no.waitForExistence(timeout: 20), "点赞没先问")
        shot("网52-点赞先问")
        if no.exists { no.tap() }
        XCTAssert(app.staticTexts["好，没点。"].waitForExistence(timeout: 40), "没让点，没照实回来")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.99, dy: 0.17)).tap()
        sleep(1)
        fill(say, "打开那个笔记")
        app.buttons["发送"].tap()
        XCTAssert(app.webViews.staticTexts["周末计划"].waitForExistence(timeout: 40), "没在旁边打开")
        sleep(2)
        shot("网6-旁边打开")
        app.buttons.matching(NSPredicate(format: "label == '更多'")).allElementsBoundByIndex.last { $0.isHittable }?.tap()      // 浏览器自己的「更多」（聊天的那个在它后面）
        XCTAssert(app.buttons["网站数据"].waitForExistence(timeout: 5))
        shot("网7-更多")
        app.buttons["网站数据"].firstMatch.tap()
        XCTAssert(app.staticTexts["允许 AI 查看"].waitForExistence(timeout: 10), "网站数据里没列出同意过的")
        sleep(1)
        shot("网8-网站数据")
        app.buttons["清除所有网站数据"].firstMatch.tap()
        XCTAssert(app.buttons["清除"].firstMatch.waitForExistence(timeout: 5))
        app.buttons["清除"].firstMatch.tap()
        XCTAssert(app.staticTexts["暂无网站数据"].waitForExistence(timeout: 15), "没清掉")
        shot("网9-清掉了")
        app.buttons["关闭"].firstMatch.tap()      // 收起网站数据那一页
        sleep(1)
        XCTAssert(app.buttons["重新载入"].waitForExistence(timeout: 8))
        app.buttons["重新载入"].firstMatch.tap()
        XCTAssert(app.webViews.staticTexts["请先登录"].waitForExistence(timeout: 20), "清了以后还登着")
    }

    /// 分享进来：浏览器里开一页，点分享选 Yowo，写一句话发出去，App 自己打开、AI 答上
    @MainActor func testZShare() {
        continueAfterFailure = true
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", "-chatFirst"]
        start(app)
        if app.buttons["连接"].waitForExistence(timeout: 8) {
            app.buttons["连接"].firstMatch.tap()
            XCTAssert(app.staticTexts["DeepSeek"].waitForExistence(timeout: 8))
            app.staticTexts["DeepSeek"].tap()
            fill(app.textFields["地址"], "http://127.0.0.1:8099/v1")
            fill(app.secureTextFields["密钥"], "good")
            tapConnect(app)
            XCTAssert(app.textFields["地址"].waitForNonExistence(timeout: 20), "没接上")
        }
        XCUIDevice.shared.press(.home)      // 退到后台：把接着的 AI 记给分享页
        sleep(2)
        let web = XCUIApplication(bundleIdentifier: "com.apple.mobilesafari")
        web.launch()
        sleep(3)
        for n in ["Continue", "继续", "Not Now", "以后"] where web.buttons[n].firstMatch.exists { web.buttons[n].firstMatch.tap(); sleep(1) }
        web.open(URL(string: "http://127.0.0.1:8099/page")!)
        XCTAssert(web.webViews.staticTexts["正文在这里。"].waitForExistence(timeout: 30), "网页没打开")
        shot("享1-网页")
        let share = web.buttons.matching(NSPredicate(format: "identifier == 'ShareButton' OR label IN {'Share', '共享', '分享'}")).firstMatch
        for _ in 0..<3 where !share.waitForExistence(timeout: 4) {      // iOS 26 的浏览器把分享收进了「更多」；头一回打开还盖着一条小提示，第一下只是把它点掉
            let tip = web.buttons["xmark.circle.fill"].firstMatch
            if tip.exists { tip.tap(); sleep(1) }
            let more = web.buttons["MoreMenuButton"].firstMatch
            if more.waitForExistence(timeout: 5) { more.tap(); sleep(2) }
        }
        XCTAssert(share.waitForExistence(timeout: 5), "找不到分享按钮")
        shot("享2-菜单")
        guard share.exists else { return }
        share.tap()
        let mine = web.descendants(matching: .any).matching(NSPredicate(format: "label == 'Yowo'")).firstMatch
        for _ in 0..<3 where !mine.waitForExistence(timeout: 6) {}
        shot("享3-分享面板")
        XCTAssert(mine.exists, "分享面板里没有 Yowo")
        guard mine.exists else { return }
        mine.tap()
        let say = web.descendants(matching: .any).matching(identifier: "分享.说明").firstMatch      // 分享页跟着浏览器的语言走，模拟器是英文，按编号找
        XCTAssert(say.waitForExistence(timeout: 15), "分享页没出来")
        sleep(1)
        shot("享4-分享页")
        guard say.exists else { return }
        say.tap()
        say.typeText("讲讲这篇")
        sleep(1)
        shot("享5-写了话")
        web.buttons["分享.发送"].firstMatch.tap()
        let jumped = app.wait(for: .runningForeground, timeout: 10)
        XCTAssert(jumped, "没自己跳去 Yowo")
        shot(jumped ? "享6-自己跳过来了" : "享6-没跳")
        if !jumped {
            let visit = web.buttons["分享.打开"].firstMatch
            XCTAssert(visit.exists, "没跳成，也没给按钮")
            if visit.exists { visit.tap() }
            if !app.wait(for: .runningForeground, timeout: 8) { app.activate() }
        }
        XCTAssert(app.staticTexts["看到你分享的文章了。"].waitForExistence(timeout: 40), "分享的没发出去")
        sleep(1)
        shot("享7-答了")
        web.activate()      // 回到浏览器：分享页自己收掉了，不挡着
        XCTAssert(web.webViews.staticTexts["正文在这里。"].waitForExistence(timeout: 10))
        sleep(1)
        XCTAssertFalse(web.buttons["分享.打开"].exists, "分享页还挡着")
        shot("享8-回到浏览器")
        // 在别处复制了一段带链接的话，回来输入框上面冒一条，点粘贴就进来
        UIPasteboard.general.string = "周末去哪玩 https://example.com/note/1 复制后打开看看"
        sleep(1)
        app.activate()
        XCTAssert(app.staticTexts["剪贴板中有链接"].waitForExistence(timeout: 12), "复制了链接，没冒出来")
        shot("享9-有链接")
        let paste = app.buttons.matching(NSPredicate(format: "label IN {'粘贴', 'Paste'}")).firstMatch
        XCTAssert(paste.exists, "没有粘贴按钮")
        if paste.exists { paste.tap() }
        let box = app.descendants(matching: .any).matching(NSPredicate(format: "value CONTAINS 'example.com/note/1'")).firstMatch
        XCTAssert(box.waitForExistence(timeout: 8), "点了粘贴，没进输入框")
        XCTAssert(app.staticTexts["剪贴板中有链接"].waitForNonExistence(timeout: 3), "贴完了那条还在")
        sleep(3)      // 晚一步又冒出来的也要抓到
        XCTAssertFalse(app.staticTexts["剪贴板中有链接"].exists, "贴完了那条又冒出来")
        shot("享91-贴好了")
    }

    /// 画图：问一次要不要花钱，画好摆在聊天里，点开能分享；照着刚画的改一张；作品的媒体里也有
    @MainActor func testZDraw() {
        continueAfterFailure = true
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", "-chatFirst"]
        start(app)
        let say = app.descendants(matching: .any).matching(NSPredicate(format: "identifier == '聊天.输入框'")).firstMatch
        if app.buttons["连接"].waitForExistence(timeout: 8) {
            app.buttons["连接"].firstMatch.tap()
            XCTAssert(app.staticTexts["DeepSeek"].waitForExistence(timeout: 8))
            app.staticTexts["DeepSeek"].tap()
            fill(app.textFields["地址"], "http://127.0.0.1:8099/v1")
            fill(app.secureTextFields["密钥"], "good")
            tapConnect(app)
            XCTAssert(app.textFields["地址"].waitForNonExistence(timeout: 20), "没接上")
        } else if !app.navigationBars["对话"].exists {
            app.navigationBars.buttons.firstMatch.tap()
            if app.navigationBars["对话"].waitForExistence(timeout: 8) { app.navigationBars["对话"].buttons["新建对话"].tap() }
        }
        let drawn = app.descendants(matching: .any).matching(NSPredicate(format: "label == '生成的图片'"))
        func ask(_ words: String, _ answer: String) {
            fill(say, words)
            app.buttons["发送"].tap()
            let ok = app.alerts.buttons["允许"].firstMatch
            XCTAssert(ok.waitForExistence(timeout: 20), "没先问一声：" + words)
            shot("画0-先问-" + words.prefix(4))
            if ok.exists { ok.tap() }
            XCTAssert(app.staticTexts[answer].waitForExistence(timeout: 40), "没答：" + words)
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.99, dy: 0.17)).tap()
            sleep(2)
        }
        ask("画一只在窗台上晒太阳的猫", "画好了，喜欢吗？")
        XCTAssert(drawn.firstMatch.exists, "图没摆出来")
        shot("画1-画好了")
        XCTAssert(drawn.firstMatch.isHittable, "图点不到")
        if drawn.firstMatch.isHittable {
            drawn.firstMatch.tap()
            XCTAssert(app.buttons["分享"].waitForExistence(timeout: 6), "看大图里没有分享")
            sleep(1)
            shot("画2-看大图")
            let big = app.images["图片"].firstMatch      // 双击放大，再双击还原
            XCTAssert(big.waitForExistence(timeout: 5), "大图没摆出来")
            let was = big.frame.width
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).doubleTap()
            sleep(1)
            shot("画2b-放大了")
            XCTAssertGreaterThan(big.frame.width, was * 1.5, "双击没放大")
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).doubleTap()
            sleep(1)
            XCTAssertLessThan(big.frame.width, was * 1.2, "再双击没还原")
            app.buttons.matching(NSPredicate(format: "label IN {'关闭', 'Close', 'close'}")).firstMatch.tap()
            sleep(1)
        }
        ask("改成晚上的", "改好了，天黑了。")
        XCTAssert(drawn.count >= 2, "改的那张没摆出来")
        shot("画3-改好了")
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssert(app.navigationBars["对话"].waitForExistence(timeout: 8))
        app.navigationBars["对话"].buttons["更多"].firstMatch.tap()
        XCTAssert(app.buttons["设置"].waitForExistence(timeout: 5))
        app.buttons["设置"].firstMatch.tap()
        XCTAssert(app.navigationBars["设置"].waitForExistence(timeout: 8))
        let door = app.buttons["服务配置"].firstMatch
        for _ in 0..<4 where !door.isHittable { app.swipeUp() }
        door.tap()
        XCTAssert(app.navigationBars["服务配置"].waitForExistence(timeout: 8))
        let head = app.staticTexts["图片生成"].firstMatch
        for _ in 0..<3 where !head.isHittable { app.swipeUp() }
        XCTAssert(head.exists, "服务配置里没有图片生成")
        sleep(1)
        shot("画4-服务配置")
    }

    /// 跑腿：真闹钟、记一笔账、翻相册、查通讯录、找地方、写信息
    @MainActor func testZErrand() {
        continueAfterFailure = true
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", "-chatFirst"]
        start(app)
        let say = app.descendants(matching: .any).matching(NSPredicate(format: "identifier == '聊天.输入框'")).firstMatch
        if app.buttons["连接"].waitForExistence(timeout: 8) {
            app.buttons["连接"].firstMatch.tap()
            XCTAssert(app.staticTexts["DeepSeek"].waitForExistence(timeout: 8))
            app.staticTexts["DeepSeek"].tap()
            fill(app.textFields["地址"], "http://127.0.0.1:8099/v1")
            fill(app.secureTextFields["密钥"], "good")
            tapConnect(app)
            XCTAssert(app.textFields["地址"].waitForNonExistence(timeout: 20), "没接上")
        } else if !app.navigationBars["对话"].exists {
            app.navigationBars.buttons.firstMatch.tap()
            if app.navigationBars["对话"].waitForExistence(timeout: 8) { app.navigationBars["对话"].buttons["新建对话"].tap() }
        }
        let board = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        /// 发一句，系统问权限就点允许，等它答完
        func ask(_ words: String, _ answer: String, allow: [String] = []) {
            fill(say, words)
            app.buttons["发送"].tap()
            for one in allow {
                if one.hasPrefix("@"), let y = Double(one.dropFirst()) {      // 系统另开的一整页，认不到里面的按钮：按位置点
                    let until = Date.now.addingTimeInterval(60)      // 那一页盖住整个 App 的时候，App 里的输入框就认不到了
                    while Date.now < until, !app.staticTexts[answer].exists {
                        app.coordinate(withNormalizedOffset: CGVector(dx: 0.99, dy: 0.17)).tap()      // 先收键盘：那一页还没出来时，下面这一下就不会点到空格
                        sleep(1)
                        board.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: y)).tap()
                        sleep(3)
                    }
                    continue
                }
                let names = one.components(separatedBy: "|")
                let hit = NSPredicate(format: names.map { _ in "label BEGINSWITH %@" }.joined(separator: " OR "), argumentArray: names)
                let until = Date.now.addingTimeInterval(180)      // 平时几秒，测试机忙的时候一分多钟才弹出来：等到它弹，或者已经答完
                while Date.now < until, !app.staticTexts[answer].exists {
                    if let b = [board, app].map({ $0.buttons.matching(hit).firstMatch }).first(where: { $0.exists && $0.isHittable }) {
                        b.tap()
                        sleep(1)
                        if !b.exists { break }      // 弹窗刚升起来时点的那一下不算数：还在就再点
                    }
                    usleep(400_000)
                }
            }
            XCTAssert(app.staticTexts[answer].waitForExistence(timeout: 60), "没答：" + words)
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.99, dy: 0.17)).tap()      // 收键盘：点最右边顶上，中间有做好的应用那张卡，碰到就打开了
            sleep(2)
            let card = app.navigationBars["记账"]      // 真碰着了（12-30）：关掉接着问，不然后面的字打不进去
            if card.exists { print("碰开了记账"); card.buttons.firstMatch.tap(); sleep(2) }
        }
        ask("明早七点叫我起床", "定好了，明早七点，静音也会响。", allow: ["允许|Allow"])
        XCTAssert(app.staticTexts.matching(NSPredicate(format: "label CONTAINS '闹钟' AND label CONTAINS '明天' AND label CONTAINS '7:00'")).firstMatch.waitForExistence(timeout: 8), "闹钟的回执没出来")
        shot("跑1-闹钟")
        ask("中午吃饭花了三十八，记一下", "记好了，午饭三十八。")
        sleep(5)      // 卡片上的图要重拍：该是 38.00，不是空着时的 0.00
        shot("跑2-记账")
        ask("把以前拍的照片找一张出来", "是这张吧。", allow: ["允许完全访问|Allow Full Access"])
        XCTAssert(app.descendants(matching: .any).matching(NSPredicate(format: "label == '图片'")).firstMatch.waitForExistence(timeout: 8), "照片没放出来")
        shot("跑3-相册")
        ask("小李的电话多少", "通讯录里翻到了。", allow: ["继续|允许|Continue|Allow", "@0.92"])
        ask("帮我看几样", "都看过了。")
        shot("跑4-看几样")
        fill(say, "跟 10086 说查话费")
        app.buttons["发送"].tap()
        sleep(8)
        shot("跑5-写信息")
        let off = app.buttons.matching(NSPredicate(format: "label IN {'取消', 'Cancel'}")).firstMatch
        if off.waitForExistence(timeout: 3) { off.tap() }
        let drop = app.buttons.matching(NSPredicate(format: "label IN {'删除草稿', 'Delete Draft'}")).firstMatch
        if drop.waitForExistence(timeout: 2) { drop.tap() }
        XCTAssert(app.staticTexts["写好了，你看着发。"].waitForExistence(timeout: 30), "写信息那页关了以后没接着答")
        let book = app.buttons.matching(NSPredicate(format: "identifier == '记账' OR label CONTAINS '记账'")).allElementsBoundByIndex.first { $0.isHittable }
        if let book {
            book.tap()
            XCTAssert(app.webViews.staticTexts.matching(NSPredicate(format: "label CONTAINS '38.00'")).firstMatch.waitForExistence(timeout: 15), "账本里没有这一笔")
            sleep(1)
            shot("跑6-账本")
        }
    }

    /// 英文界面：设置里一页页点开截图。英文字长，看有没有挤断的
    @MainActor func testZEnglish() {
        continueAfterFailure = true
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-tabs", "-startSettings", "-appearance.mode", "light"]
        start(app)
        XCTAssert(app.navigationBars["Settings"].waitForExistence(timeout: 20), "英文的设置没打开")
        sleep(1)
        shot("英-设置")
        func back() { app.navigationBars.firstMatch.buttons.firstMatch.tap(); sleep(1) }
        func look(_ row: XCUIElement, _ name: String, _ pages: Int) -> Bool {
            for _ in 0..<3 where !(row.exists && row.isHittable) { app.swipeUp(); sleep(1) }
            guard row.exists, row.isHittable else { XCTFail("英文设置里没找到 " + name); return false }
            row.tap()
            sleep(1)
            for i in 1...pages {
                shot("英-\(name)\(i)")
                if i < pages { app.swipeUp(); sleep(1) }
            }
            return true
        }
        func row(_ s: String) -> XCUIElement { app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", s)).firstMatch }
        let ai = app.buttons["AI.DeepSeek"].firstMatch
        if ai.exists, look(ai, "一个 AI", 2) { back() }
        for (s, name, pages) in [("Services", "服务配置", 3), ("External Connections", "外部连接", 2), ("Tool Permissions", "工具权限", 2)] where look(row(s), name, pages) { back() }
        if look(app.buttons["聊天设置"].firstMatch, "聊天", 2) { back() }
        if look(app.buttons["外观设置"].firstMatch, "外观", 1) {
            tapFine(app)
            sleep(1)
            let tabs = app.segmentedControls.buttons
            for i in 0..<min(tabs.count, 4) {
                tabs.element(boundBy: i).tap()
                sleep(1)
                shot("英-精调\(i + 1)")
                app.swipeUp()
                sleep(1)
                shot("英-精调\(i + 1)往下")
                app.swipeDown()
            }
            back()
            back()
        }
        for (s, name) in [("Usage", "用量"), ("Backup", "备份"), ("Report a Problem", "报告问题"), ("Privacy Policy", "隐私政策")] where look(row(s), name, 1) { back() }
        // 设置外面的几页
        app.terminate()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-tabs", "-posterDemo", "-appearance.mode", "light"]
        start(app)
        XCTAssert(tabItem(app, "作品").waitForExistence(timeout: 20))
        shot("英-首页")
        tabItem(app, "作品").tap()
        sleep(1)
        shot("英-作品")
        tabItem(app, "对话").tap()
        sleep(2)
        shot("英-对话")
        app.terminate()
        // 手机是没翻译的语言：看英文，不看中文。繁体的看它落在哪一种
        for (lang, name) in [("fr", "法语"), ("ja", "日语"), ("zh-Hant-TW", "繁体")] {
            app.launchArguments = ["-AppleLanguages", "(\(lang))", "-tabs", "-startSettings", "-appearance.mode", "light"]
            start(app)
            sleep(3)
            shot("英-手机是" + name)
            if name != "繁体" { XCTAssert(app.navigationBars["Settings"].waitForExistence(timeout: 15), name + "手机上不是英文") }
            app.terminate()
        }
    }

    /// 几万字的一条、一整章的回复、一千多行的代码：打开要多久，滚到中间有没有空白
    @MainActor func testZBig() {
        continueAfterFailure = true
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", "-chatFirst", "-bigDemo", "-appearance.mode", "light"]
        let from = Date.now
        start(app)
        XCTAssert(app.staticTexts["收到"].firstMatch.waitForExistence(timeout: 30), "打开没看到最后那句")
        let open = Date.now.timeIntervalSince(from)
        shot("大1-打开-\(Int(open * 10))")
        let area = app.scrollViews.firstMatch
        for i in 2...13 {
            let at = Date.now
            for _ in 0..<(i < 6 ? 3 : 6) { area.swipeDown(velocity: .fast) }
            let took = Date.now.timeIntervalSince(at)
            shot("大\(i)-往上-\(Int(took * 10))")
        }
    }

    /// 一条什么排版都有的回复：深色浅色各看一遍
    @MainActor func testZRich() {
        continueAfterFailure = true
        for dark in [false, true] {
            let app = XCUIApplication()
            app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", "-chatFirst", "-richDemo", "-appearance.mode", dark ? "dark" : "light"]
            start(app)
            func has(_ s: String) -> Bool { app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", s)).firstMatch.waitForExistence(timeout: 5) }
            XCTAssert(app.staticTexts["写完了。"].firstMatch.waitForExistence(timeout: 20), "没打开那段")
            sleep(1)
            if !dark {
                XCTAssert(has("2 1/3"), "带分数粘在一起")
                XCTAssert(has("MnO"), "化学式没排出来")
                XCTAssert(has("H₂O"), "上下标没换成小字")
                XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'frac' OR label CONTAINS '**'")).firstMatch.exists, "露出记号了")
            }
            let area = app.scrollViews.firstMatch, name = dark ? "深" : "浅"
            for i in 1...5 {
                shot("排\(name)\(i)")
                area.swipeUp(velocity: .slow)      // 这一句是「刚发的」，打开时顶在最上面：往下看
                sleep(1)
            }
            app.terminate()
        }
    }

    /// 交给电脑的事摆在聊天里的几张卡（在做、等允许、做完），手机上办的几件并成一张
    @MainActor func testZJobs() {
        continueAfterFailure = true
        for dark in [false, true] {
            let app = XCUIApplication()
            app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", "-chatFirst", "-jobDemo", "-appearance.mode", dark ? "dark" : "light"]
            start(app)
            let area = app.scrollViews.firstMatch, name = dark ? "深" : "浅"
            func has(_ s: String) -> Bool { app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", s)).firstMatch.waitForExistence(timeout: 6) }
            XCTAssert(has("都安排好了"), "没打开那段")
            sleep(1)
            for i in 1...3 { area.swipeDown(velocity: .slow); if i == 3 { sleep(1) } }
            shot("任务卡\(name)1")
            // 点开卡片：升上来的过程连拍几张，看底色有没有先灰一下
            for (title, status, words) in [("整理本周资料", "进行中", "运行中"), ("删除旧资料", "等待允许", "等待批准")] {
                let one = app.buttons.matching(NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@", title, status)).firstMatch
                one.tap()
                for i in 1...4 { shot("任务详情\(name)-\(status)-升\(i)") }
                guard again(one, title, { app.navigationBars[title].waitForExistence(timeout: 6) }) else { XCTFail("点「\(title)」没出来详情"); continue }
                XCTAssert(has(words), "「\(title)」的详情没读出来")
                if status == "进行中" {      // 「运行状态，运行中」那行是连着读的；单独一个「运行中」落在「步骤」下面，就是最近这次的空标题又摆出来了
                    let steps = app.staticTexts["步骤"].firstMatch
                    XCTAssert(steps.waitForExistence(timeout: 6), "详情里没有步骤")
                    let stray = app.staticTexts.matching(NSPredicate(format: "label == '运行中'")).allElementsBoundByIndex.filter { $0.frame.minY > steps.frame.maxY }
                    XCTAssert(stray.isEmpty, "下面又单摆了一个「运行中」的空标题")
                }
                shot("任务详情\(name)-\(status)")
                let close = app.navigationBars[title].buttons["关闭"]
                close.tap()
                XCTAssert(again(close, "关闭\(title)", { app.navigationBars[title].waitForNonExistence(timeout: 6) }), "详情关不掉")
            }
            if !dark {
                XCTAssert(has("读取 14 个文件"), "步骤没并成一行")
                XCTAssert(has("等待允许"), "没写在等点头")
                XCTAssert(app.buttons["不允许"].firstMatch.exists && app.buttons["允许"].firstMatch.exists, "没有点头的按钮")
            }
            area.swipeUp(velocity: .slow)
            sleep(1)
            shot("任务卡\(name)2")
            if !dark { XCTAssert(has("打开 本周资料.docx"), "做完的文件没摆出来") }
            area.swipeUp(velocity: .slow)
            sleep(1)
            shot("任务卡\(name)3")
            if !dark {
                XCTAssert(has("路线：驾车 18 分钟"), "手机上办的没并成一张")
                let ring = app.buttons.matching(NSPredicate(format: "label BEGINSWITH '提醒：'")).firstMatch
                XCTAssert(ring.waitForExistence(timeout: 5), "卡上没有提醒那行")
                ring.tap()
                XCTAssert(app.navigationBars["详情"].waitForExistence(timeout: 6), "点提醒没出来它的回执")      // 这里摆的是假的，系统里没有：不会有「更改时间」
                sleep(1)
                shot("任务卡4-点开提醒")
            }
            app.terminate()
        }
        // 英文字长，标题和状态挤不挤
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en-US)", "-AppleLocale", "en_US", "-chatFirst", "-jobDemo", "-appearance.mode", "light"]
        start(app)
        XCTAssert(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'All set'")).firstMatch.waitForExistence(timeout: 10), "英文那段没打开")
        sleep(1)
        let area = app.scrollViews.firstMatch
        for _ in 1...3 { area.swipeDown(velocity: .slow) }
        sleep(1)
        shot("任务卡英1")
        for i in 2...3 { area.swipeUp(velocity: .slow); sleep(1); shot("任务卡英\(i)") }
        app.terminate()
        // 动起来的：从摆出来到做完。说明里写了录像才看得到过程
        let live = XCUIApplication()
        live.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", "-chatFirst", "-jobLive", "-appearance.mode", "light"]
        start(live)
        XCTAssert(live.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS '打开 本周资料.docx'")).firstMatch.waitForExistence(timeout: 40), "没走到做完")
        XCTAssert(live.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS '路线：驾车 18 分钟'")).firstMatch.waitForExistence(timeout: 20), "手机上办的没并到一张")
        sleep(1)
        shot("任务卡动完")
        live.terminate()
    }

    /// 商店截图：七个画面，中文英文各一遍（内容在 Shop.swift）。iPhone、iPad 各推一趟，图名里写着是哪台
    @MainActor func testZShop() throws {
        let half = ProcessInfo.processInfo.environment["YOWO_SHOP"] ?? ""      // zh、en 各跑一趟：模拟器的系统也要是那种语言
        try XCTSkipIf(half.isEmpty, "平常不跑")
        continueAfterFailure = true
        let pad = UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone"
        for zh in [true, false] where half == (zh ? "zh" : "en") {
            let lang = zh ? ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"] : ["-AppleLanguages", "(en-US)", "-AppleLocale", "en_US"]
            for (page, wait) in [("home", "交初稿|Submit first draft"), ("act", "都安排好了|All set"), ("app", "围巾|Scarf"), ("memory", "海鲜|shellfish"), ("group", "第三天不排|rainy-day"), ("computer", "交给电脑了|Your computer"), ("look", "挑了四种|Here are four")] {
                let app = XCUIApplication()
                app.launchArguments = lang + ["-tabs", "-shop", page, "-home.board.free", "YES", "-appearance.mode", "light"]
                app.launch()
                let word = String(wait.split(separator: "|")[zh ? 0 : 1])
                let seen = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", word)).firstMatch.waitForExistence(timeout: page == "app" ? 100 : 40)
                sleep(2)
                if ["act", "group", "computer", "look"].contains(page) {      // 打开时最后一问顶在最上面：往上翻到头一句
                    let at = app.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.45))
                    for _ in 0..<2 { at.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.85))) }
                }
                sleep(3)
                shot("商-\(pad)-\(zh ? "中" : "英")-\(page)")
                XCTAssert(seen, "「\(page)」没摆出来")
                app.terminate()
            }
        }
    }

    /// 几台设备同步：设置里打开，别的设备上说的那段自己出来；开着它，那头又说一句，也自己出来。连的是假的 iCloud（SyncFake.demo）
    @MainActor func testZSync() throws {
        continueAfterFailure = true
        let zh = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", "-appearance.mode", "light", "-syncFake", "-tabs"], app = XCUIApplication()
        func toPage() {
            app.launchArguments = zh + ["-startSettings"]
            start(app)
            let row = app.buttons["同步设置"].firstMatch
            for _ in 0..<5 where !(row.waitForExistence(timeout: 4) && row.isHittable) { app.swipeUp() }
            row.tap()
        }
        toPage()
        let sw = app.switches["在设备间同步"].firstMatch
        XCTAssert(sw.waitForExistence(timeout: 10), "没有「在设备间同步」")
        XCTAssertEqual(sw.value as? String, "0", "没问过就开着")
        shot("同步1-关着")
        (sw.switches.firstMatch.exists ? sw.switches.firstMatch : sw).tap()
        let done = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS '上次同步'")).firstMatch
        XCTAssert(done.waitForExistence(timeout: 40), "打开了，一直没同步成")
        sleep(1)
        shot("同步2-打开")
        app.terminate()

        app.launchArguments = zh + ["-startTab", "1"]
        start(app)
        let talk = app.staticTexts["周末想去京都，住哪儿方便"].firstMatch
        XCTAssert(talk.waitForExistence(timeout: 30), "别的设备上的那段没出来")
        shot("同步3-列表")
        talk.tap()
        XCTAssert(app.staticTexts.matching(NSPredicate(format: "label CONTAINS '去哪儿都顺路'")).firstMatch.waitForExistence(timeout: 10))
        XCTAssert(app.staticTexts.matching(NSPredicate(format: "label CONTAINS '入住时间'")).firstMatch.waitForExistence(timeout: 90), "开着的时候，那头又说的没出来")
        sleep(1)
        shot("同步4-又说了一句")
        app.terminate()

        // 那台上记着的，这台的记忆页里也有
        start(app)
        XCTAssert(app.buttons["更多"].firstMatch.waitForExistence(timeout: 15))
        app.buttons["更多"].firstMatch.tap()
        XCTAssert(app.buttons["记忆"].firstMatch.waitForExistence(timeout: 6))
        app.buttons["记忆"].firstMatch.tap()
        XCTAssert(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS '住在车站附近'")).firstMatch.waitForExistence(timeout: 30), "别的设备上记着的没过来")
        sleep(1)
        shot("同步5-记忆")
        app.terminate()

        // 关掉：后面几段测试不带着它；本机的那段还在
        toPage()
        XCTAssert(sw.waitForExistence(timeout: 10))
        let knob = sw.switches.firstMatch.exists ? sw.switches.firstMatch : sw
        knob.tap()
        sleep(1)
        XCTAssert(again(knob, "关同步") { sw.value as? String == "0" }, "同步关不掉")
        sleep(1)
        XCTAssertFalse(done.exists)
        app.terminate()
    }

    /// 手机上的对话在电脑上接着聊：旁边开着一个真的电脑后台（check.yml 起的），从扫码一直走到电脑上说的话回到手机
    @MainActor func testZFerry() async throws {
        continueAfterFailure = true
        let env = ProcessInfo.processInfo.environment, host = env["YOWO_HOST"] ?? "", admin = env["YOWO_ADMIN"] ?? ""
        try XCTSkipIf(host.isEmpty, "没开电脑后台")
        func ask(_ op: String, _ body: [String: String] = [:]) async throws -> String {
            var r = URLRequest(url: URL(string: "http://\(host)/admin/\(op)")!)
            (r.httpMethod, r.httpBody) = ("POST", try JSONSerialization.data(withJSONObject: body))
            r.setValue(admin, forHTTPHeaderField: "X-Admin")
            return String(decoding: try await URLSession.shared.data(for: r).0, as: UTF8.self)
        }
        let zh = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", "-appearance.mode", "light"], app = XCUIApplication()
        app.launchArguments = zh + ["-chatFirst", "-docDemo"]
        start(app)
        XCTAssert(app.staticTexts["写好了。"].firstMatch.waitForExistence(timeout: 20))
        let port = host.split(separator: ":").last.map(String.init) ?? "", invite = try await ask("invite", ["port": port]).replacingOccurrences(of: "?a=", with: "?a=\(host.replacingOccurrences(of: ":", with: "%3A"))%2C")
        app.open(try XCTUnwrap(URL(string: invite)))
        let link = app.navigationBars["连接电脑"].buttons["连接"]
        XCTAssert(link.waitForExistence(timeout: 15), "扫码以后没到连接电脑那页")
        sleep(1)
        link.tap()
        XCTAssert(app.navigationBars["连接电脑"].waitForNonExistence(timeout: 20), "没连上")
        app.terminate()
        // 打开开关
        func toPage() {
            app.launchArguments = zh + ["-tabs", "-startSettings"]
            start(app)
            for s in ["外部连接", "Yowo 后台"] {
                let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", s)).firstMatch
                for _ in 0..<4 where !(row.waitForExistence(timeout: 4) && row.isHittable) { app.swipeUp() }
                row.tap()
            }
        }
        toPage()
        let sw = app.switches["在电脑上显示对话"].firstMatch
        XCTAssert(sw.waitForExistence(timeout: 15), "连上了却没有「在电脑上显示对话」")
        shot("接着聊1-关着")
        XCTAssertEqual(sw.value as? String, "0", "没问过就开着")
        (sw.switches.firstMatch.exists ? sw.switches.firstMatch : sw).tap()
        sleep(2)
        shot("接着聊2-打开")
        app.terminate()
        // 开着一段对话，电脑上接着说
        app.launchArguments = zh + ["-chatFirst", "-docDemo"]
        start(app)
        XCTAssert(app.staticTexts["写好了。"].firstMatch.waitForExistence(timeout: 20))
        var chat = ""
        for _ in 0..<40 where chat.isEmpty {
            let d = try JSONSerialization.jsonObject(with: Data(try await ask("isle").utf8)) as? [String: Any]
            chat = (d?["chats"] as? [[String: Any]])?.first { ["文档", "写一份本周小结"].contains($0["title"] as? String ?? "") }?["id"] as? String ?? ""
            if chat.isEmpty { try await Task.sleep(for: .seconds(1)) }
        }
        XCTAssertFalse(chat.isEmpty, "电脑上没出现手机上的对话")
        _ = try await ask("isle_chat_say", ["chat": chat, "text": "现在几点", "provider": "", "key": "k"])
        XCTAssert(app.staticTexts.matching(NSPredicate(format: "label CONTAINS '悉尼是十一点'")).firstMatch.waitForExistence(timeout: 45), "电脑上聊的没回到手机上")
        XCTAssert(app.staticTexts.matching(NSPredicate(format: "label CONTAINS '现在几点'")).firstMatch.exists)
        sleep(1)
        shot("接着聊3-回到手机")
        app.terminate()
        // 断开：电脑上一段不留（也免得后面几段测试带着这台电脑）
        toPage()
        let cut = app.buttons["断开此电脑"].firstMatch
        for _ in 0..<3 where !(cut.waitForExistence(timeout: 5) && cut.isHittable) { app.swipeUp() }
        cut.tap()
        let sure = app.buttons["断开"].firstMatch
        XCTAssert(sure.waitForExistence(timeout: 5))
        sure.tap()
        XCTAssert(app.buttons["连接电脑"].firstMatch.waitForExistence(timeout: 8), "没断开")
        var left = ["还没问"]
        for _ in 0..<15 where !left.isEmpty {
            try await Task.sleep(for: .seconds(1))
            let d = try JSONSerialization.jsonObject(with: Data(try await ask("isle").utf8)) as? [String: Any]
            left = (d?["chats"] as? [[String: Any]] ?? []).compactMap { $0["title"] as? String }
        }
        XCTAssertEqual(left, [], "断开了，电脑上还留着对话")
        app.terminate()
    }

    /// 文档：点开是排好版的，分享只有一个，编辑在里面；列表里能多选
    @MainActor func testZDocs() {
        continueAfterFailure = true
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", "-chatFirst", "-docDemo", "-appearance.mode", "light"]
        start(app)
        let card = app.buttons.matching(NSPredicate(format: "label CONTAINS '周报.md'")).firstMatch
        XCTAssert(card.waitForExistence(timeout: 15), "聊天里没有文件卡片")
        sleep(1)
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH '连接 AI 服务后' OR label BEGINSWITH '想问什么'")).firstMatch.exists, "聊天里有话了，读屏还念得到欢迎页")
        shot("文档1-聊天里")
        card.tap()
        for i in 1...4 { shot("文档2-升\(i)") }
        XCTAssert(app.navigationBars["周报"].waitForExistence(timeout: 8), "点开没有出来")
        XCTAssert(app.staticTexts.matching(NSPredicate(format: "label CONTAINS '看完 14 份资料'")).firstMatch.waitForExistence(timeout: 8), "内容没出来")
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label CONTAINS '## ' OR label CONTAINS '**'")).firstMatch.exists, "露着井号星号")
        XCTAssertEqual(app.navigationBars["周报"].buttons.matching(NSPredicate(format: "label == '分享'")).count, 1, "分享不是只有一个")
        sleep(1)
        shot("文档2-点开")
        // 点开、编辑、取消、关掉，来五回：换了主题以后有一回点了「编辑」没弹（12-28 全套里碰到的）
        for i in 1...5 {
            let edit = app.navigationBars["周报"].buttons["编辑"], save = app.navigationBars["周报.md"].buttons["保存"]
            XCTAssert(edit.waitForExistence(timeout: 8))
            edit.tap()
            if !save.waitForExistence(timeout: 8) {
                shot("文档3-第\(i)回没弹")
                edit.tap()
                let again = save.waitForExistence(timeout: 8)
                XCTFail("第 \(i) 回点「编辑」没弹，再点一下\(again ? "弹了" : "还是没弹")")
                if !again { app.navigationBars["周报"].buttons["关闭"].tap(); if card.waitForExistence(timeout: 8) { card.tap() }; continue }
            }
            if i == 1 { shot("文档3-编辑") }
            app.navigationBars["周报.md"].buttons["取消"].tap()
            XCTAssert(app.navigationBars["周报"].buttons["分享"].waitForExistence(timeout: 8))
            guard i < 5 else { break }
            let close = app.navigationBars["周报"].buttons["关闭"]
            close.tap()
            XCTAssert(again(close, "关闭周报", { app.navigationBars["周报"].waitForNonExistence(timeout: 8) }), "第 \(i) 回关不掉")
            card.tap()
            XCTAssert(again(card, "打开周报", { app.navigationBars["周报"].waitForExistence(timeout: 8) }), "第 \(i) 回关了以后点不开")
        }
        if !app.navigationBars["周报"].exists { card.tap(); _ = app.navigationBars["周报"].waitForExistence(timeout: 8) }
        let panel = shares(app, app.navigationBars["周报"].buttons["分享"])      // 编辑页还在往下退就点：面板照样要出来
        shot("文档4-分享")
        XCTAssert(panel, "点了「分享」，面板没出来")
        app.terminate()
        // 列表：多选
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", "-docDemo", "-appearance.mode", "light"]
        start(app)
        if !app.buttons["作品"].firstMatch.waitForExistence(timeout: 8) {
            for _ in 0..<3 where !app.buttons["作品"].firstMatch.exists { app.navigationBars.buttons.firstMatch.tap(); sleep(1) }
        }
        app.buttons["作品"].firstMatch.tap()
        XCTAssert(app.buttons["library.文档"].waitForExistence(timeout: 8))
        if !app.buttons["library.文档"].isHittable { app.swipeUp() }
        app.buttons["library.文档"].tap()
        XCTAssert(app.navigationBars["文档"].buttons["选择"].waitForExistence(timeout: 8), "没有「选择」")
        app.buttons.matching(NSPredicate(format: "label CONTAINS '预算.csv'")).firstMatch.tap()
        XCTAssert(app.navigationBars["预算"].waitForExistence(timeout: 8))
        XCTAssert(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS '含水电, 不含网'")).firstMatch.waitForExistence(timeout: 5), "表格没画出来")
        shot("文档5-表格")
        app.navigationBars["预算"].buttons.firstMatch.tap()
        app.buttons.matching(NSPredicate(format: "label CONTAINS '邀请.html'")).firstMatch.tap()
        XCTAssert(app.navigationBars["邀请"].waitForExistence(timeout: 8))
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "label == '分享' OR label == 'Share'")).count, 1, "系统画的网页自己又带了一个分享")
        sleep(8)
        shot("文档5b-网页")
        app.navigationBars["邀请"].buttons.firstMatch.tap()
        XCTAssert(app.navigationBars["文档"].buttons["选择"].waitForExistence(timeout: 8))
        app.navigationBars["文档"].buttons["选择"].tap()
        sleep(1)
        for n in ["周报.md", "预算.csv"] { app.cells.containing(NSPredicate(format: "label CONTAINS %@", n)).firstMatch.tap() }
        XCTAssert(app.staticTexts["已选择 2 项"].waitForExistence(timeout: 5), "挑了两份，没记上")
        shot("文档6-多选")
        XCTAssertFalse(app.descendants(matching: .any).matching(NSPredicate(format: "label IN {'拷贝', 'Copy', 'Save to Files'}")).firstMatch.exists, "还没点「分享」就有「拷贝」：下面那句查不准")
        let both = shares(app, app.buttons["分享"].firstMatch)
        shot("文档7-一起分享")
        XCTAssert(both, "挑了两份点「分享」，面板没出来")
        app.terminate()
    }

    /// 一段聊了一千多句：打开只有最近一截，翻到头接上更早的、画面停在原来那句，再能回到最新
    @MainActor func testZLong() {
        continueAfterFailure = true
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", "-chatFirst", "-longDemo"]
        start(app)
        func line(_ i: Int) -> XCUIElement { app.staticTexts["第 \(i) 句"].firstMatch }      // 双数是自己说的，短的那种
        func note() -> String {
            let e = app.descendants(matching: .any).matching(identifier: "tail.debug").firstMatch
            return e.exists ? String(e.label.prefix(110)) : "没有标签"
        }
        XCTAssert(line(1198).waitForExistence(timeout: 20), "打开没看到最后那几句")
        sleep(1)
        shot("长1-打开-\(note())")
        XCTAssertFalse(app.buttons["回到最新"].exists, "打开一段长的，没停在最底下：\(note())")
        let area = app.scrollViews.firstMatch
        var swipes = 0
        while !note().contains("up"), swipes < 60 {
            area.swipeDown(velocity: .fast)
            swipes += 1
            if swipes == 1 { XCTAssertFalse(note().contains("up"), "才翻一下、没到头就接上了") }
        }
        sleep(1)
        let e = app.descendants(matching: .any).matching(identifier: "tail.debug").firstMatch
        let trail = XCTAttachment(string: (e.value as? String) ?? "没有")
        trail.name = "长-滚动记录"
        trail.lifetime = .keepAlways
        add(trail)
        shot("长2-接上更早的-\(swipes)下-\(note())")
        XCTAssert(note().contains("up"), "翻到头没有接上更早的：\(note())")
        XCTAssertEqual(note().components(separatedBy: "up").count, 2, "停一回该只接一截：\(note())")
        // 接上以后屏幕上该还是原来那几句：找出现在最上面是第几句，再往下翻一点，前面的要连着
        func top() -> Int? {      // 整页只拿一次来找。一句句问位置，八十句要问一分多钟
            var got: XCUIElementSnapshot?
            for _ in 0..<3 where got == nil { got = try? app.snapshot(); if got == nil { sleep(1) } }
            guard let root = got else { XCTFail("整页取不到"); return nil }
            let low = root.frame.height * 0.7
            var best: (y: CGFloat, n: Int)?
            func walk(_ s: XCUIElementSnapshot) {
                let y = s.frame.minY, l = s.label
                if s.elementType == .staticText, y > 60, y < low, l.hasPrefix("第 "), l.hasSuffix(" 句"), let n = Int(l.dropFirst(2).dropLast(2)), y < (best?.y ?? low) { best = (y, n) }
                for c in s.children { walk(c) }
            }
            walk(root)
            return best?.n
        }
        func keep(_ name: String) {      // 滚动的先后记下来，出了毛病好看
            let a = XCTAttachment(string: (e.value as? String) ?? "没有")
            a.name = name
            a.lifetime = .keepAlways
            add(a)
        }
        let was = top() ?? -1
        var now = was, tries = 0
        while now == was, tries < 3 {      // 测试机慢的时候，划一下偶尔没收到：最多划三下，划了几下写在名字里
            area.swipeDown(velocity: .slow)
            tries += 1
            sleep(1)
            now = top() ?? -1
            keep("长-再往上记录\(tries)")
        }
        shot("长3-再往上-划了\(tries)下-\(was)到\(now)-\(note())")
        XCTAssert((1150...1166).contains(was), "接上以后画面没停在原来那句（第 1160 句）：第 \(was) 句")
        XCTAssert(was > 0 && now > 0 && now < was && was - now < 30, "接上的地方不连着：\(was) 到 \(now)")
        // 回到最新
        let latest = app.buttons["回到最新"]
        XCTAssert(latest.waitForExistence(timeout: 3))
        latest.tap()
        XCTAssert(line(1198).waitForExistence(timeout: 5), "没回到最新")
        sleep(1)
        shot("长4-回到最新-\(note())")
        XCTAssertFalse(app.buttons["回到最新"].exists, "点了「回到最新」，没到最底下：\(note())")
        // 搜很早的一句，跳过去；往下翻，后面的一截截接得上；再回到最新
        app.buttons["更多"].firstMatch.tap()
        app.buttons["查找"].firstMatch.tap()
        let find = app.searchFields.firstMatch
        XCTAssert(find.waitForExistence(timeout: 8), "没打开查找")
        find.tap()
        find.typeText("第 200 句")
        let hit = app.buttons.matching(NSPredicate(format: "label CONTAINS '第 200 句'")).firstMatch
        XCTAssert(hit.waitForExistence(timeout: 10), "没搜到第 200 句")
        hit.tap()
        XCTAssert(line(200).waitForExistence(timeout: 8), "没跳到第 200 句")
        sleep(2)
        let at = top() ?? -1
        shot("长5-跳到第200句-最上面是\(at)-\(note())")
        XCTAssert((186...206).contains(at), "跳过去停的不是第 200 句附近：\(at)")
        for _ in 0..<6 { area.swipeUp(velocity: .fast) }
        sleep(1)
        var down = top() ?? -1
        if down <= at + 20 { for _ in 0..<6 { area.swipeUp(velocity: .fast) }; sleep(1); down = top() ?? -1 }      // 测试机慢的时候六下划不了多远：再划六下
        shot("长6-往下翻-\(down)-\(note())")
        XCTAssert(down > at + 20, "跳到以前那句以后，往下翻不动：\(at) 到 \(down)")
        XCTAssert(latest.waitForExistence(timeout: 3))
        latest.tap()
        sleep(2)
        XCTAssert(line(1198).exists && !latest.exists, "从很早的地方点「回到最新」，没到最底下：\(note())")
        shot("长7-从早的地方回到最新-\(note())")
    }

    /// 外观：一页设置。顶上固定一小块预览；主题一排（默认、自己的、新建）；壁纸、字号；精调分气泡、颜色、面板、排布四类。
    /// 名字带 Z：排在后面跑，不影响前面几段的样子
    @MainActor func testZLook() {
        continueAfterFailure = true
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", "-desk", "-themeDemo"]
        start(app)
        XCTAssert(app.buttons["设置"].waitForExistence(timeout: 20))
        if tabItem(app, "首页").exists {      // 说了不要标签栏却有：偶尔系统抢先把 App 开起来了，启动参数全没带上。关掉重开
            app.terminate()
            start(app)
            XCTAssert(app.buttons["设置"].waitForExistence(timeout: 20))
        }
        app.buttons["设置"].firstMatch.tap()
        XCTAssert(app.navigationBars["设置"].waitForExistence(timeout: 8))
        app.buttons["外观设置"].firstMatch.tap()
        XCTAssert(app.buttons["主题.新建"].waitForExistence(timeout: 8), "外观页没出来")
        let preview = app.descendants(matching: .any).matching(identifier: "外观预览").firstMatch
        XCTAssert(preview.exists, "顶上没有预览")
        sleep(1)
        shot("37a-外观")
        // 新建一个主题：从默认开始，自动起名、换上
        app.buttons["主题.新建"].firstMatch.tap()
        sleep(1)
        let mine = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH '主题.我的主题'")).firstMatch
        XCTAssert(mine.waitForExistence(timeout: 6), "点了新建，没多出一张自己的主题")
        shot("38-新建了一个")
        // 壁纸：底下一页
        app.buttons["外观.壁纸"].firstMatch.tap()
        XCTAssert(app.navigationBars["壁纸"].waitForExistence(timeout: 8), "壁纸那页没开")
        sleep(1)
        shot("41-壁纸")
        app.navigationBars["壁纸"].buttons.firstMatch.tap()
        // 精调：四类，每类一张
        XCTAssert(app.buttons["外观.精调"].waitForExistence(timeout: 8))
        tapFine(app)
        XCTAssert(app.navigationBars["精调"].waitForExistence(timeout: 8), "精调那页没开")
        sleep(1)
        shot("42-精调-气泡")
        app.swipeUp()
        sleep(1)
        shot("42b-精调-气泡往下")
        for name in ["颜色", "面板", "排布"] {
            let tab = app.segmentedControls.buttons[name].firstMatch
            XCTAssert(tab.waitForExistence(timeout: 6), "精调里没有「" + name + "」")
            for _ in 0..<3 {      // 测试机慢的时候，一下不一定点中：没选上就再点
                tab.tap()
                sleep(1)
                if tab.isSelected { break }
            }
            shot("43-精调-" + name)
            if name == "排布" {      // 动作描写换成斜体：中文也要斜过来
                let act = app.buttons.matching(NSPredicate(format: "label BEGINSWITH '动作描写'")).firstMatch
                if !act.exists { app.swipeUp(); sleep(1) }
                if act.waitForExistence(timeout: 4) {
                    act.tap()
                    let it = app.buttons["斜体"].firstMatch
                    if it.waitForExistence(timeout: 4) { pick(it); shot("43b-动作描写-斜体") }
                }
                // 字体换楷体：第一次要下载，等一会儿，所有字一起换
                let face = app.buttons.matching(NSPredicate(format: "label BEGINSWITH '字体'")).firstMatch
                if face.waitForExistence(timeout: 4) {
                    face.tap()
                    let kai = app.buttons["楷体"].firstMatch
                    if kai.waitForExistence(timeout: 4) { pick(kai); sleep(15); shot("43c-字体-楷体") }
                }
            }
            if name == "面板" {      // 材质四格：一格一张
                for m in ["玻璃", "纸张", "浮雕", "霓虹", "默认"] {
                    let tile = app.buttons[m].firstMatch
                    XCTAssert(tile.waitForExistence(timeout: 6), "没有材质「" + m + "」")
                    for _ in 0..<4 where !(tile.exists && tile.isHittable) { m == "默认" ? app.swipeDown() : app.swipeUp(); sleep(1) }      // 看完霓虹在下面：「默认」要往回翻，一下不一定翻到顶
                    tile.tap()
                    sleep(1)
                    shot("44-材质-" + m)
                    if m == "霓虹" {      // 选了霓虹：下面多出灯光、颜色、流动、亮度
                        app.swipeUp()
                        sleep(1)
                        shot("44b-霓虹-灯光")
                        XCTAssert(app.switches["流动"].exists, "选了霓虹，没出「流动」")
                        app.swipeDown()
                        sleep(1)
                    }
                }
            }
        }
        XCTAssert(preview.exists, "精调里顶上没有预览")
        app.navigationBars["精调"].buttons.firstMatch.tap()
        if !app.buttons["主题.新建"].waitForExistence(timeout: 6), app.navigationBars["精调"].exists { shot("45x-返回第一下没点上"); app.navigationBars["精调"].buttons.firstMatch.tap() }
        XCTAssert(app.buttons["主题.新建"].waitForExistence(timeout: 8), "没回到外观页")
        // 回到默认，换成深色看一眼，再换回来
        app.buttons["主题.默认"].firstMatch.tap()
        sleep(1)
        let darkMode = app.buttons["深色"].firstMatch
        XCTAssert(darkMode.waitForExistence(timeout: 6), "没有外观模式那一栏")
        darkMode.tap()
        sleep(2)
        shot("45-深色-默认")
        tapFine(app)
        if app.navigationBars["精调"].waitForExistence(timeout: 8) {
            app.segmentedControls.buttons["面板"].firstMatch.tap()
            sleep(1)
            shot("45b-深色-面板")
            // 深色里选霓虹、打开流动：隔一秒半拍一张，看灯是不是沿着边在转
            let neon = app.buttons["霓虹"].firstMatch
            if neon.waitForExistence(timeout: 4) {
                if !neon.isHittable { app.swipeUp(); sleep(1) }
                neon.tap()
                sleep(1)
                let flow = app.switches["流动"].firstMatch
                // 顶上的预览是钉住的：一下划太多，开关会滚到预览底下点不着。一小段一小段挪，挪到预览下面、屏幕底上面
                for _ in 0..<10 {
                    let top = preview.frame.maxY + 20, bottom = app.frame.maxY - 140, y = flow.exists ? flow.frame.midY : app.frame.maxY + 100      // 还没排出来：当它在下面
                    if y > top && y < bottom { break }
                    let s = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.65))
                    s.press(forDuration: 0.05, thenDragTo: s.withOffset(CGVector(dx: 0, dy: y < top ? 150 : -150)), withVelocity: .slow, thenHoldForDuration: 0.3)
                    sleep(1)
                }
                if flow.waitForExistence(timeout: 4) {
                    flow.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
                    sleep(1)
                    XCTAssert((flow.value as? String) == "1", "「流动」没打开")
                }
                for i in 0..<4 { shot("45c-霓虹流动-\(i)"); usleep(1_500_000) }      // 顶上的预览就是霓虹卡片（别往下划：精调那页会被划下去收掉）
            }
            app.navigationBars["精调"].buttons.firstMatch.tap()
        }
        XCTAssert(app.buttons["跟随系统"].waitForExistence(timeout: 8))
        app.buttons["跟随系统"].firstMatch.tap()
        sleep(1)
        XCTAssert(preview.exists, "改了一圈，顶上的预览不见了")
        shot("46-改完了")
        // 分享主题：先填名称、作者
        app.buttons["更多操作"].firstMatch.tap()
        XCTAssert(app.buttons["分享当前主题"].waitForExistence(timeout: 6))
        app.buttons["分享当前主题"].firstMatch.tap()
        XCTAssert(app.buttons["主题.分享出去"].waitForExistence(timeout: 6), "分享主题那页没出来")
        sleep(1)
        shot("47-分享主题")
        app.buttons["取消"].firstMatch.tap()
        sleep(1)
        // 导入主题：先摆出来看一眼，点「使用」才换上
        app.buttons["更多操作"].firstMatch.tap()
        XCTAssert(app.buttons["导入主题"].waitForExistence(timeout: 6))
        app.buttons["导入主题"].firstMatch.tap()
        XCTAssert(app.buttons["主题.使用"].waitForExistence(timeout: 8), "导入前没有先摆出来看")
        sleep(1)
        shot("48-导入前先看")
        XCTAssertFalse(app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH '主题.樱花奶油'")).firstMatch.exists, "还没点使用，就已经换上了")
        app.buttons["主题.使用"].firstMatch.tap()
        let got = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH '主题.樱花奶油'")).firstMatch
        XCTAssert(got.waitForExistence(timeout: 8), "点了使用，主题一排里没有它")
        sleep(1)
        shot("49-导入以后")
        // 这套主题带一张照片当壁纸：外观页和精调顶上的东西照样点得动（以前照片会从预览里溢出来，盖住旁边的）
        XCTAssert(app.buttons["外观.壁纸"].firstMatch.isHittable, "放了照片，预览下面的东西点不到")      // 不看主题那一排：主题多了一排会横着滚，「默认」可能在屏幕外
        shot("50a-照片壁纸-外观")      // 设置这一类页面是毛玻璃：后面的照片颜色要透得出来
        tapFine(app)
        XCTAssert(app.navigationBars["精调"].waitForExistence(timeout: 8), "精调那页没开")
        sleep(1)
        shot("50-照片壁纸-精调")
        for name in ["颜色", "面板", "排布", "气泡"] {
            let tab = app.segmentedControls.buttons[name].firstMatch
            XCTAssert(tab.waitForExistence(timeout: 6) && tab.isHittable, "放了照片，精调里「" + name + "」点不到")
            tab.tap()
            sleep(1)
        }
        shot("50b-照片壁纸-点得动")
        app.navigationBars["精调"].buttons.firstMatch.tap()
        // 点「贴纸」以后到底去了哪：两种导航方式各拍一张（先只拍下来看）
        if app.buttons["外观.贴纸"].waitForExistence(timeout: 6) {
            app.buttons["外观.贴纸"].firstMatch.tap()
            pickMenu(app, "聊天")
            XCTAssert(app.navigationBars["装饰此页"].waitForExistence(timeout: 8), "点了贴纸，没到聊天页上摆贴纸（主屏幕版）")
            sleep(1)
            shot("51-点了贴纸-主屏幕版")
        }
        app.terminate()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", "-tabs"]
        start(app)
        if app.buttons["设置"].waitForExistence(timeout: 20) {
            tabItem(app, "对话").tap()
            sleep(5)      // 照片头一回要现做（测试机慢）
            shot("52-对话列表-标签版")
            tabItem(app, "首页").tap()
            app.buttons["设置"].firstMatch.tap()
            if app.buttons["外观设置"].waitForExistence(timeout: 8) {
                app.buttons["外观设置"].firstMatch.tap()
                if app.buttons["外观.贴纸"].waitForExistence(timeout: 8) {
                    app.buttons["外观.贴纸"].firstMatch.tap()
                    pickMenu(app, "首页")
                    XCTAssert(app.navigationBars["装饰此页"].waitForExistence(timeout: 10), "点了贴纸选首页，没到首页上摆贴纸（标签版）")
                    sleep(1)
                    shot("53-点了贴纸-选首页")
                }
            }
        }

        // 气泡每种材质，放在有深有浅的照片上各拍一张：磨砂要看得出后面的颜色，不能跟实色一个样
        app.terminate()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", "-tabs", "-posterDemo"]
        start(app)
        XCTAssert(app.buttons["设置"].waitForExistence(timeout: 20))
        sleep(2)
        app.buttons["设置"].firstMatch.tap()
        let looks = app.buttons["外观设置"].firstMatch
        XCTAssert(looks.waitForExistence(timeout: 8))
        looks.tap()
        tapFine(app)
        XCTAssert(app.navigationBars["精调"].waitForExistence(timeout: 8))
        for name in ["实色", "渐变", "磨砂", "玻璃", "描边", "投影", "浮雕", "霓虹", "尾巴", "便签"] {
            let tile = app.buttons[name].firstMatch
            for _ in 0..<4 where tile.exists && !tile.isHittable { app.buttons["描边"].firstMatch.isHittable ? app.buttons["描边"].firstMatch.swipeLeft() : app.swipeUp() }      // 一排放不下：往左划
            XCTAssert(tile.waitForExistence(timeout: 6), "没有「" + name + "」")
            tile.tap()
            sleep(1)
            shot("52-气泡-" + name)
            if name == "玻璃" {      // 玻璃里面再分：标准、透明、着色
                app.swipeUp()
                let kind = app.buttons.matching(NSPredicate(format: "label CONTAINS '液态玻璃'")).firstMatch
                XCTAssert(kind.waitForExistence(timeout: 5), "选了玻璃，没出来它自己的小选项")
                if kind.exists { kind.tap(); pickMenu(app, "透明"); sleep(1); if !app.buttons["玻璃"].firstMatch.isHittable { app.swipeDown(); sleep(1) }; shot("52-气泡-玻璃-透明") }      // 已经在最上面时再往下划，会把整页设置划掉
            }
        }
        // 思考时的小动画：同一页往下，挑一种、再用自己的 Emoji
        let wave = app.buttons["波浪"].firstMatch
        for _ in 0..<5 where !(wave.exists && wave.isHittable) { app.swipeUp() }
        XCTAssert(wave.exists, "精调里没有思考动画")
        if wave.exists {
            wave.tap()
            sleep(1)
            XCTAssert(wave.isSelected, "点了「波浪」没换上")
            shot("54-思考-波浪")
            app.buttons["呼吸"].firstMatch.swipeLeft()
            sleep(1)
            shot("54-思考-后面几种")
        }
    }
}
