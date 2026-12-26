import XCTest

final class DisplayTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }
    private func launch(_ options: String...) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-UITest", "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"] + options
        app.launch()
        XCTAssertTrue(app.buttons["tab-today"].waitForExistence(timeout: 15))
        return app
    }
    private func shot(_ name: String, _ app: XCUIApplication, dock: Bool = true) {
        Thread.sleep(forTimeInterval: 0.55)
        let screen = app.windows.firstMatch.frame
        print("Screen: \(name) \(screen)")
        let image = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        image.name = name; image.lifetime = .keepAlways; add(image)
        if dock {
            var right = screen.minX
            for id in ["tab-today", "tab-tasks", "record", "tab-ideas", "tab-calendar"] {
                let button = app.buttons[id].firstMatch
                XCTAssertTrue(button.exists, id)
                let frame = button.frame
                XCTAssertTrue(screen.insetBy(dx: -1, dy: -1).contains(frame), "\(id) offscreen: \(frame)")
                XCTAssertGreaterThanOrEqual(frame.minX + 1, right, "\(id) overlap")
                XCTAssertGreaterThanOrEqual(frame.width, 43, id)
                right = frame.maxX
            }
        }
    }
    func testDisplay() {
        let app = launch("-sample")
        shot("01-Today", app)
        app.buttons["tab-ideas"].tap(); shot("02-Ideas", app)
        app.buttons["tab-calendar"].tap(); shot("03-Calendar", app)
        app.buttons["tab-tasks"].tap(); shot("04-List", app)
        app.buttons["settings"].tap(); shot("05-Settings", app, dock: false)
        let link = app.descendants(matching: .any)["aiSettings"].firstMatch
        XCTAssertTrue(link.waitForExistence(timeout: 4)); link.tap(); shot("06-AI", app, dock: false)
        let provider = app.buttons["provider-s2a"].firstMatch
        XCTAssertTrue(provider.waitForExistence(timeout: 4)); provider.tap()
        shot("13-Provider", app, dock: false)
        let field = app.descendants(matching: .any)["ai-基础地址"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 4)); field.tap()
        field.typeText("https://example.org/this-is-a-very-long-api-endpoint-for-testing-layout-only/v1/resource/long-path")
        shot("14-LongURL", app, dock: false)
    }
    func testDetailAndSync() {
        let app = launch("-sample", "-night")
        app.buttons["openRow"].firstMatch.tap()
        shot("15-Detail", app, dock: false)
        let close = app.buttons["关闭"].firstMatch
        if close.waitForExistence(timeout: 2) { close.tap() }
        app.buttons["settings"].tap()
        let link = app.descendants(matching: .any)["calendarSettings"].firstMatch
        XCTAssertTrue(link.waitForExistence(timeout: 4)); link.tap(); shot("16-EventKit", app, dock: false)
    }
    func testCaptureManual() {
        let app = launch()
        app.buttons["hero"].firstMatch.tap()
        let field = app.descendants(matching: .any)["captureText"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 6)); field.tap(); field.typeText("A pocket notebook for hikes")
        shot("17-Capture", app, dock: false)
        app.buttons["hideKeyboard"].tap()
        shot("23-CaptureActions", app, dock: false)
        app.swipeUp()
        let save = app.buttons["manual-idea"].firstMatch
        XCTAssertTrue(save.waitForExistence(timeout: 5)); save.tap()
        let confirm = app.buttons["saveBatch"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 5)); shot("18-Review", app, dock: false)
        confirm.tap(); let ideas = app.buttons["tab-ideas"]
        XCTAssertTrue(ideas.waitForExistence(timeout: 5)); ideas.tap()
        XCTAssertTrue(app.buttons["openRow"].firstMatch.waitForExistence(timeout: 5))
    }
    func testNarrowDark() {
        let app = launch("-sample", "-narrow", "-night")
        shot("07-Narrow-dark", app)
        app.buttons["tab-calendar"].tap(); shot("08-Narrow-calendar", app)
    }
    func testLargeAndRotation() {
        let app = launch("-sample", "-largeText")
        shot("09-Large", app)
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        Thread.sleep(forTimeInterval: 1)
        shot("10-Landscape", app)
    }
    func testAddCompleteRestore() {
        let app = launch()
        shot("11-Empty", app)
        app.buttons["emptyNew"].firstMatch.tap()
        let field = app.descendants(matching: .any)["titleField"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 6))
        field.tap(); field.typeText("Paperwork 123")
        shot("12-Editor", app, dock: false)
        app.buttons["saveItem"].firstMatch.tap()
        let toggle = app.buttons["finishRow"].firstMatch
        XCTAssertTrue(toggle.waitForExistence(timeout: 5)); toggle.tap()
        XCTAssertTrue(app.buttons["completed"].waitForExistence(timeout: 5)); app.buttons["completed"].tap()
        let restore = app.buttons["undoDone"].firstMatch
        XCTAssertTrue(restore.waitForExistence(timeout: 5)); restore.tap()
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
    }
}

