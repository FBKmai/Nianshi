import XCTest
@testable import Nianshi

final class RouteTests: XCTestCase {
    @MainActor func testColdStartRouteIsConsumedOnce() async throws {
        _ = QuickCaptureInbox.takePendingURL()
        let url = try XCTUnwrap(URL(string: "nianshi://voice"))
        QuickCaptureInbox.receive(url)
        XCTAssertEqual(QuickCaptureInbox.takePendingURL(), url)
        XCTAssertNil(QuickCaptureInbox.takePendingURL())
        let typed = try XCTUnwrap(URL(string: "nianshi://text"))
        QuickCaptureInbox.receive(typed)
        XCTAssertEqual(QuickCaptureInbox.takePendingURL(), typed)
    }
    @MainActor func testURLCannotSupplyTextKeysOrInstructions() async throws {
        _ = QuickCaptureInbox.takePendingURL()
        for value in ["https://voice", "nianshi://voice?message=hello", "nianshi://voice/extra", "nianshi://settings", "nianshi://test@voice"] {
            QuickCaptureInbox.receive(try XCTUnwrap(URL(string: value)))
            XCTAssertNil(QuickCaptureInbox.takePendingURL())
        }
    }
}
