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
        func capture(_ name: String) {
            Thread.sleep(forTimeInterval: 2)
            let screen = app.windows.firstMatch
            for _ in 0..<12 {
                let w = screen.frame.width
                if name.hasPrefix("22-") ? (w > 300 && w < 540) : w > 630 { break }
                Thread.sleep(forTimeInterval: 0.4)
            }
            let frame = screen.frame
            print("Screen: \(name) hinge=\(hinge.angle) bounds=\(frame)")
            let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = name; shot.lifetime = .keepAlways; add(shot)
        }
        XCTAssertTrue(app.buttons["tab-ideas"].waitForExistence(timeout: 12))
        app.buttons["tab-ideas"].tap()
        hinge.angle = .pi
        capture("19-InnerLandscape")
        XCTAssertGreaterThan(app.windows.firstMatch.frame.width, 630)
        device.orientation = .landscapeLeft
        capture("20-InnerPortrait")
        XCTAssertGreaterThan(app.windows.firstMatch.frame.width, 630)
        let edit = app.buttons["detailEdit"].firstMatch
        XCTAssertTrue(edit.waitForExistence(timeout: 4))
        do {
            edit.tap()
            let title = app.descendants(matching: .any)["titleField"].firstMatch
            XCTAssertTrue(title.waitForExistence(timeout: 5)); title.tap(); title.typeText("Verify")
            capture("21-EditInner")
            device.orientation = .portrait; hinge.angle = 0
            capture("22-EditOuter")
            XCTAssertTrue(title.waitForExistence(timeout: 6)); XCTAssertTrue((title.value as? String)?.contains("Verify") == true)
            XCTAssertLessThan(app.windows.firstMatch.frame.width, 540)
        }
    }
}
