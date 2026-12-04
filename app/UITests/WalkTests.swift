import XCTest

/// 像人一样从头走一遍：接上、聊、停、翻以前的。对面是 fake.py 演的服务商。
final class WalkTests: XCTestCase {
    @MainActor private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    @MainActor private func fill(_ box: XCUIElement, _ text: String) {
        XCTAssert(box.waitForExistence(timeout: 8), "没有\(box)")
        box.tap()
        box.typeText(text)
    }

    @MainActor func testWalk() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        XCTAssert(app.buttons["接上"].waitForExistence(timeout: 20))
        shot("1-打开")

        // 没接就说话：认出是哪家，直接带过去，话还在
        let say = app.descendants(matching: .any).matching(NSPredicate(format: "placeholderValue == '说点什么'")).firstMatch
        fill(say, "use Claude")
        app.buttons["发送"].tap()
        XCTAssert(app.navigationBars["Claude"].waitForExistence(timeout: 8))
        sleep(1)
        shot("2-接Claude")
        app.navigationBars["Claude"].buttons.firstMatch.tap()

        // 连不上的地址：给别的路
        XCTAssert(app.buttons["接上"].waitForExistence(timeout: 8))
        app.buttons["接上"].firstMatch.tap()
        XCTAssert(app.staticTexts["DeepSeek"].waitForExistence(timeout: 8))
        sleep(1)
        shot("3-接哪一家")
        app.swipeUp()
        app.staticTexts["自己填地址"].tap()
        fill(app.textFields["地址"], "http://127.0.0.1:8098")
        fill(app.secureTextFields["密钥"], "good")
        app.navigationBars.buttons["接上"].tap()
        XCTAssert(app.staticTexts["换条路"].waitForExistence(timeout: 20))
        sleep(1)
        shot("4-连不上")

        // 换成对的
        let box = app.textFields["地址"]
        box.tap()
        box.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 30) + "http://127.0.0.1:8099")
        app.navigationBars.buttons["接上"].tap()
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
        fill(say, "two")
        app.buttons["发送"].tap()
        sleep(2)
        app.buttons["停下"].tap()
        sleep(1)
        shot("8-停下")

        // 重开还在；滑回去是以前的
        app.terminate()
        app.launch()
        XCTAssert(app.staticTexts["two"].waitForExistence(timeout: 15))
        sleep(1)
        shot("9-重开")
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssert(app.navigationBars["聊天"].waitForExistence(timeout: 8))
        sleep(1)
        shot("10-以前的")

        // 深色
        XCUIDevice.shared.appearance = .dark
        app.staticTexts["use Claude"].firstMatch.tap()
        sleep(2)
        shot("11-深色")
        XCUIDevice.shared.appearance = .light
    }
}
