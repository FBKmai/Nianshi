import XCTest

final class DisplayTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }
    private func launch(_ options: String...) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-UITest", "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"] + options
        if #available(iOS 27.3, *) { XCUIDevice.shared.hinge?.angle = 0 }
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
    func testMenuAndSwipe() {
        let app = launch("-sample")
        app.buttons["tab-tasks"].tap()
        let row = app.buttons["openRow"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 6))
        let before = row.label
        let cell = app.cells.containing(.button, identifier: "openRow").firstMatch
        XCTAssertTrue(cell.waitForExistence(timeout: 5))
        let from = cell.coordinate(withNormalizedOffset: CGVector(dx: 0.81, dy: 0.5))
        let to = cell.coordinate(withNormalizedOffset: CGVector(dx: 0.12, dy: 0.5))
        from.press(forDuration: 0.07, thenDragTo: to)
        shot("29-Swipe", app)
        let later = app.buttons.matching(NSPredicate(format: "identifier == 'swipePostpone' OR label CONTAINS '延期一天'")).firstMatch
        XCTAssertTrue(later.waitForExistence(timeout: 5)); later.tap()
        Thread.sleep(forTimeInterval: 0.9)
        XCTAssertNotEqual(before, row.label)
        app.buttons["add"].tap(); shot("30-NewMenu", app, dock: false)
    }
    func testSearchAndGuide() {
        let app = launch("-sample")
        app.buttons["search"].tap(); shot("31-Search", app)
        app.buttons["settings"].tap()
        let entry = app.descendants(matching: .any)["shortcutGuide"].firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: 4)); entry.tap(); shot("32-ShortcutGuide", app, dock: false)
    }
    func testReplayWithRecovery() throws {
        let url = try XCTUnwrap(Bundle(for: DisplayTests.self).url(forResource: "Scenario", withExtension: "json"))
        let raw = try Data(contentsOf: url)
        let fixture = try XCTUnwrap(JSONSerialization.jsonObject(with: raw) as? [String: Any])
        var proposals = try XCTUnwrap(fixture["response"] as? [[String: Any]])
        // Use relative dates so the test remains valid after the recorded dates pass.
        let fmt = DateFormatter(); fmt.locale = Locale(identifier: "en_US_POSIX"); fmt.dateFormat = "yyyy-MM-dd"
        proposals[0]["dueDate"] = fmt.string(from: Date().addingTimeInterval(86400))
        proposals[2]["dueDate"] = fmt.string(from: Date().addingTimeInterval(604800))
        let reply = try JSONSerialization.data(withJSONObject: ["proposals":proposals])
        let app = XCUIApplication()
        app.launchArguments = ["-UITest", "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launchEnvironment = ["NS_SCENARIO_TEXT":try XCTUnwrap(fixture["input"] as? String),
                                 "NS_SCENARIO_REPLY":String(decoding: reply, as: UTF8.self), "NS_FAIL_FIRST":"1"]
        app.launch()
        let draft = app.buttons["draft"].firstMatch
        XCTAssertTrue(draft.waitForExistence(timeout: 12)); draft.tap()
        let hide = app.buttons["hideKeyboard"].firstMatch
        if hide.waitForExistence(timeout: 4) { hide.tap() }
        let parse = app.buttons["organize"].firstMatch
        XCTAssertTrue(parse.waitForExistence(timeout: 6))
        if !parse.isHittable { app.swipeUp() }; parse.tap()
        Thread.sleep(forTimeInterval: 1.6)
        if !parse.isHittable { app.swipeUp() }; shot("33-Retry", app, dock: false)
        parse.tap()
        // No calendar authorization in this preference profile: only the contract needs review.
        let confirm = app.buttons["saveBatch"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 8)); shot("34-PartialReview", app, dock: false)
        confirm.tap()
        let undo = app.buttons["undoBatch"].firstMatch
        XCTAssertTrue(undo.waitForExistence(timeout: 6)); shot("35-Batch", app)
        undo.tap(); XCTAssertTrue(draft.waitForExistence(timeout: 6))
        XCTAssertFalse(app.buttons["openRow"].firstMatch.exists)
    }
    func testCollections() {
        for (target, label) in [("archiveList", "38-Archive"), ("savedList", "39-Saved")] {
            let app = launch("-many")
            app.buttons["settings"].tap()
            let link = app.descendants(matching: .any)[target].firstMatch
            XCTAssertTrue(link.waitForExistence(timeout: 4)); if !link.isHittable { app.swipeUp() }
            link.tap(); shot(label, app, dock: false); app.terminate()
        }
    }
    func testStressListAndItemActions() {
        let app = launch("-many", "-narrow")
        app.buttons["tab-tasks"].tap(); shot("41-Many", app)
        app.buttons["openRow"].firstMatch.tap()
        let more = app.buttons["detailOptions"].firstMatch
        XCTAssertTrue(more.waitForExistence(timeout: 6)); more.tap(); shot("42-Options", app, dock: false)
    }
    func testProviderModels() {
        let app = launch("-night")
        app.buttons["settings"].tap()
        let link = app.descendants(matching: .any)["aiSettings"].firstMatch
        XCTAssertTrue(link.waitForExistence(timeout: 5)); link.tap()
        let provider = app.buttons["provider-s2a"].firstMatch
        XCTAssertTrue(provider.waitForExistence(timeout: 5)); provider.tap()
        Thread.sleep(forTimeInterval: 0.7); app.swipeUp(velocity: .slow)
        shot("40-Models", app, dock: false)
    }
    func testPermissionAndTrash() {
        let app = launch("-sample")
        app.buttons["record"].tap()
        XCTAssertTrue(app.buttons["voiceToggle"].firstMatch.waitForExistence(timeout: 7))
        Thread.sleep(forTimeInterval: 1)
        shot("36-VoiceDenied", app, dock: false)
        app.buttons["关闭"].firstMatch.tap()
        app.buttons["settings"].firstMatch.tap()
        let link = app.descendants(matching: .any)["trashList"].firstMatch
        XCTAssertTrue(link.waitForExistence(timeout: 4))
        if !link.isHittable { app.swipeUp() }; link.tap(); shot("37-Trash", app, dock: false)
    }
    func testDisplay() {
        let app = launch("-sample")
        shot("01-Today", app)
        app.buttons["tab-ideas"].tap(); shot("02-Ideas", app)
        app.buttons["tab-calendar"].tap(); shot("03-Calendar", app)
        let heading = app.buttons["monthHeading"].firstMatch
        XCTAssertTrue(heading.waitForExistence(timeout: 4))
        let initial = heading.label
        app.buttons["monthForward"].tap(); XCTAssertNotEqual(heading.label, initial)
        app.buttons["monthBack"].tap(); XCTAssertEqual(heading.label, initial)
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
        let complete = app.buttons["detailComplete"].firstMatch
        XCTAssertTrue(complete.waitForExistence(timeout: 6)); XCTAssertTrue(complete.isHittable)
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
    @MainActor func testBatchTrashIdeasUsesOnlyCurrentSearchResults() {
        XCUIDevice.shared.orientation = .portrait
        let app = launch("-batchIdeas", "-narrow")
        app.buttons["tab-ideas"].tap()
        let start = app.buttons["batchSelectIdeas"]
        let all = app.buttons["batchSelectAllIdeas"]
        let cancel = app.buttons["batchCancelIdeas"]
        let trash = app.buttons["batchTrashIdeas"]
        let count = app.staticTexts["batchIdeaCount"]
        let ideaRows = app.buttons.matching(identifier: "batchIdeaRow")
        XCTAssertTrue(start.waitForExistence(timeout: 5)); start.tap()
        XCTAssertFalse(trash.isEnabled)
        all.tap(); XCTAssertEqual(count.label, "已选 3 条")

        app.buttons["search"].tap()
        let field = app.textFields["searchQuery"]
        XCTAssertTrue(field.waitForExistence(timeout: 5)); field.tap(); field.typeText("Sketch\n")
        XCTAssertEqual(count.label, "已选 2 条")
        XCTAssertEqual(ideaRows.count, 2)
        XCTAssertTrue(app.descendants(matching: .any)["batchExcludedRow"].firstMatch.exists)
        all.tap(); XCTAssertEqual(count.label, "已选 0 条")
        ideaRows.firstMatch.tap(); XCTAssertEqual(count.label, "已选 1 条")
        cancel.tap()
        XCTAssertTrue(start.waitForExistence(timeout: 5))
        start.tap(); XCTAssertEqual(count.label, "已选 0 条")
        all.tap(); trash.tap()
        let title = app.staticTexts["将 2 条灵感移到回收站？"]
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        let cancelDialog = app.buttons.matching(NSPredicate(format: "label == %@ AND identifier != %@", "取消", "batchCancelIdeas")).firstMatch
        if cancelDialog.exists {
            cancelDialog.tap()
            XCTAssertEqual(count.label, "已选 2 条")
            trash.tap()
            XCTAssertTrue(title.waitForExistence(timeout: 5))
        }
        let confirm = app.buttons.matching(NSPredicate(format: "label == %@ AND identifier != %@", "移到回收站", "batchTrashIdeas")).firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 5)); confirm.tap()
        XCTAssertTrue(app.buttons["tab-ideas"].waitForExistence(timeout: 5))
        XCTAssertFalse(start.exists)
        let normalRows = app.buttons.matching(identifier: "openRow")
        XCTAssertEqual(normalRows.count, 1)
        XCTAssertTrue(normalRows.firstMatch.label.contains("Sketch task"))
        app.buttons["search"].tap()
        XCTAssertEqual(normalRows.count, 1)
        XCTAssertTrue(normalRows.firstMatch.label.contains("Outdoor idea"))
        app.buttons["completed"].tap()
        XCTAssertEqual(normalRows.count, 2)
    }

    @MainActor func testBatchIdeasKeepsSelectionSeparateFromWideDetail() throws {
        let device = XCUIDevice.shared
        let app = launch("-batchIdeas")
        defer {
            device.orientation = .portrait
            if #available(iOS 27.3, *) { device.hinge?.angle = 0 }
        }
        device.orientation = .landscapeLeft
        if #available(iOS 27.3, *) { device.hinge?.angle = .pi }
        app.buttons["tab-ideas"].tap()
        let detail = app.buttons["detailEdit"].firstMatch
        guard detail.waitForExistence(timeout: 5) else { throw XCTSkip("A wide app window is required") }
        app.buttons["batchSelectIdeas"].tap()
        let row = app.buttons["batchIdeaRow"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5)); row.tap()
        XCTAssertEqual(app.staticTexts["batchIdeaCount"].label, "已选 1 条")
        XCTAssertFalse(detail.exists)
        XCTAssertTrue(app.staticTexts["在左侧选择灵感"].exists)
        app.buttons["batchCancelIdeas"].tap()
        XCTAssertTrue(detail.waitForExistence(timeout: 5))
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

