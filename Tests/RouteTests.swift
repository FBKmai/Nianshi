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
}
