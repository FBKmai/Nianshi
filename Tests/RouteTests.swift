import XCTest
@testable import Nianshi

final class RouteTests: XCTestCase {
    @MainActor func testColdStartRouteIsConsumedOnce() async throws {
        let inbox = QuickCaptureInbox(center: NotificationCenter())
        let url = try XCTUnwrap(URL(string: "nianshi://voice"))
        inbox.receive(url)
        XCTAssertEqual(inbox.takePendingURL(), url)
        XCTAssertNil(inbox.takePendingURL())
        let typed = try XCTUnwrap(URL(string: "nianshi://text"))
        inbox.receive(typed)
        XCTAssertEqual(inbox.takePendingURL(), typed)
    }
    @MainActor func testURLCannotSupplyTextKeysOrInstructions() async throws {
        let inbox = QuickCaptureInbox(center: NotificationCenter())
        for value in ["https://voice", "nianshi://voice?message=hello", "nianshi://voice/extra", "nianshi://settings", "nianshi://test@voice"] {
            inbox.receive(try XCTUnwrap(URL(string: value)))
            XCTAssertNil(inbox.takePendingURL())
        }
    }

    @MainActor func testWidgetDeepLinkRoundTripAndInboxValidation() async throws {
        let id = UUID()
        let recordURL = WidgetDeepLink.record(id)
        let tasksURL = WidgetDeepLink.page(.todo)
        let ideasURL = WidgetDeepLink.page(.idea)

        XCTAssertEqual(recordURL.absoluteString, "nianshi://record/\(id.uuidString)")
        XCTAssertEqual(tasksURL.absoluteString, "nianshi://page/tasks")
        XCTAssertEqual(ideasURL.absoluteString, "nianshi://page/ideas")
        XCTAssertEqual(WidgetDeepLink.parse(recordURL), .record(id))
        XCTAssertEqual(WidgetDeepLink.parse(tasksURL), .page(.todo))
        XCTAssertEqual(WidgetDeepLink.parse(ideasURL), .page(.idea))

        let inbox = QuickCaptureInbox(center: NotificationCenter())
        for valid in [recordURL, tasksURL, ideasURL] {
            inbox.receive(valid)
            XCTAssertEqual(inbox.takePendingURL(), valid)
            XCTAssertNil(inbox.takePendingURL())
        }

        let invalid = [
            "https://record/\(id.uuidString)",
            "nianshi://record/",
            "nianshi://record/not-a-uuid",
            "nianshi://record/\(id.uuidString)/",
            "nianshi://record/\(id.uuidString)/extra",
            "nianshi://record/\(id.uuidString)?tab=ideas",
            "nianshi://record/\(id.uuidString)#section",
            "nianshi://user@record/\(id.uuidString)",
            "nianshi://record:80/\(id.uuidString)",
            "nianshi://page/",
            "nianshi://page/today",
            "nianshi://page/settings",
            "nianshi://page/tasks/",
            "nianshi://page/tasks/extra",
            "nianshi://page/tasks?q=1",
            "nianshi://page/ideas#top"
        ]
        for raw in invalid {
            let url = try XCTUnwrap(URL(string: raw))
            XCTAssertNil(WidgetDeepLink.parse(url), raw)
            inbox.receive(url)
            XCTAssertNil(inbox.takePendingURL(), raw)
        }
    }
}
