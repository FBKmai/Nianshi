import XCTest

final class HingeTests: XCTestCase {
    @MainActor func testFoldUnfoldContinuity() throws {
        continueAfterFailure = false
        let device = XCUIDevice.shared
        guard ProcessInfo.processInfo.isOperatingSystemAtLeast(OperatingSystemVersion(majorVersion: 27, minorVersion: 3, patchVersion: 0)) else {
            throw XCTSkip("iOS 27.2 Duo simulator rejects XCUIHinge.angle; test on a newer Duo runtime")
        }
        guard let hinge = device.hinge else { throw XCTSkip("Duo hinge not available in this runtime") }
        let app = XCUIApplication()
        app.launchArguments = ["-UITest", "-sample", "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        defer { device.orientation = .portrait; hinge.angle = 0 }
        let window = app.windows.firstMatch
        let listRow = app.buttons["openRow"].firstMatch
        let edit = app.buttons["detailEdit"].firstMatch
        func showsSideBySidePanes() -> Bool {
            guard listRow.isHittable, edit.isHittable else { return false }
            return listRow.frame.maxX <= edit.frame.minX
        }
        func capture(_ name: String, until ready: (CGRect) -> Bool = { _ in true }) {
            Thread.sleep(forTimeInterval: 2)
            for _ in 0..<12 {
                let frame = window.frame
                let w = frame.width
                let expectedWidth = name.hasPrefix("22-") ? (w > 300 && w < 540) : w > 630
                if expectedWidth && ready(frame) { break }
                Thread.sleep(forTimeInterval: 0.4)
            }
            let frame = window.frame
            print("Screen: \(name) hinge=\(hinge.angle) bounds=\(frame)")
            let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot()); shot.name = name; shot.lifetime = .keepAlways; add(shot)
        }
        XCTAssertTrue(app.buttons["tab-ideas"].waitForExistence(timeout: 12))
        app.buttons["tab-ideas"].tap()
        hinge.angle = .pi
        capture("19-InnerLandscape") { $0.width > $0.height && showsSideBySidePanes() }
        let innerFrame = window.frame
        XCTAssertGreaterThan(innerFrame.width, 630)
        XCTAssertGreaterThan(innerFrame.width, innerFrame.height, "First unfold should show the inner display in landscape")
        XCTAssertTrue(showsSideBySidePanes(), "The list row and detail edit button should be visible side by side")
        device.orientation = .landscapeLeft
        capture("20-InnerPortrait")
        XCTAssertGreaterThan(window.frame.width, 630)
        XCTAssertTrue(edit.waitForExistence(timeout: 4))
        do {
            edit.tap()
            let title = app.descendants(matching: .any)["titleField"].firstMatch
            XCTAssertTrue(title.waitForExistence(timeout: 5)); title.tap(); title.typeText("Verify")
            capture("21-EditInner")
            device.orientation = .portrait; hinge.angle = 0
            capture("22-EditOuter")
            XCTAssertTrue(title.waitForExistence(timeout: 6)); XCTAssertTrue((title.value as? String)?.contains("Verify") == true)
            XCTAssertLessThan(window.frame.width, 540)
        }
    }
}
