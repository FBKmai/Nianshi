import XCTest

final class WideTests: XCTestCase {
    @MainActor func testAdaptiveWindows() throws {
        continueAfterFailure = false
        let device = XCUIDevice.shared
        device.orientation = .portrait
        defer { device.orientation = .portrait }
        let app = XCUIApplication()
        func launch(_ size: String) {
            app.launchArguments = ["-UITest", "-sample", size, "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
            app.launch()
            XCTAssertTrue(app.buttons["tab-ideas"].waitForExistence(timeout: 12))
        }
        func shot(_ name: String) {
            Thread.sleep(forTimeInterval: 1)
            let window = app.windows.firstMatch.frame
            print("Screen: \(name) \(window)")
            let image = XCTAttachment(screenshot: XCUIScreen.main.screenshot()); image.name = name; image.lifetime = .keepAlways; add(image)
            for id in ["tab-today", "tab-tasks", "record", "tab-ideas", "tab-calendar"] {
                let frame = app.buttons[id].firstMatch.frame
                XCTAssertTrue(window.insetBy(dx: -1, dy: -1).contains(frame), id)
            }
        }
        launch("-portraitInner")
        shot("24-InnerWidth")
        app.buttons["tab-ideas"].tap(); shot("25-InnerIdeas")
        XCTAssertTrue(app.buttons["detailEdit"].firstMatch.waitForExistence(timeout: 5))
        app.terminate()
        device.orientation = .landscapeLeft
        launch("-landscapeInner")
        let editor = app.buttons["detailEdit"].firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 5)); shot("26-WideLandscape")
        editor.tap()
        let title = app.descendants(matching: .any)["titleField"].firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 6)); title.tap(); title.typeText(" Verify")
        device.orientation = .portrait; shot("27-RotatedEditor")
        XCTAssertTrue((title.value as? String)?.contains("Verify") == true)
        app.terminate(); launch("-windowResize")
        app.buttons["tab-ideas"].tap(); app.buttons["openRow"].firstMatch.tap()
        XCTAssertTrue(editor.waitForExistence(timeout: 6)); editor.tap()
        XCTAssertTrue(title.waitForExistence(timeout: 6)); title.tap(); title.typeText(" Draft")
        device.orientation = .landscapeLeft; shot("28-ResizeDraft")
        XCTAssertTrue((title.value as? String)?.contains("Draft") == true)
    }
}
