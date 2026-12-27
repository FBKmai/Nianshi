import XCTest
@testable import Nianshi

final class LocalVoiceClassifierTests: XCTestCase {
    func testBlankTranscriptHasNoProposal() {
        XCTAssertNil(LocalVoiceClassifier.classify(""))
        XCTAssertNil(LocalVoiceClassifier.classify(" \n\t　 "))
    }

    func testClearIntentProducesOnlyAShortTitleAndKind() throws {
        let examples: [(String, EntryKind, String)] = [
            (" 嗯，帮我记一下，别忘了给妈妈打电话。 ", .task, "给妈妈打电话"),
            ("记得归档", .task, "归档"),
            ("记一下，给小林发邮件。", .task, "给小林发邮件"),
            ("买牛奶", .task, "买牛奶"),
            ("待办：提交周报！", .task, "提交周报"),
            ("呃，我有个想法，做一张能听的地图。", .idea, "做一张能听的地图"),
            ("我想到可以做一个自动整理猫咪照片的软件", .idea, "做一个自动整理猫咪照片的软件"),
            ("灵感：把那个声音做成铃声", .idea, "把那个声音做成铃声")
        ]
        for (text, kind, title) in examples {
            let proposal = try XCTUnwrap(LocalVoiceClassifier.classify(text), text)
            XCTAssertEqual(proposal, Proposal(id: proposal.id, kind: kind, title: title), text)
        }
    }

    func testTimeAndReminderCuesNeverScheduleAnything() throws {
        for text in ["记得明天买牛奶", "待办：周五交报告", "预约三点的牙医", "记得 9:30 开会",
                     "待办：12月28日还书", "记得 2027-01-02 复诊", "记得两个小时后关火",
                     "提醒我取快递", "灵感：做个喝水提醒器"] {
            let proposal = try XCTUnwrap(LocalVoiceClassifier.classify(text), text)
            XCTAssertTrue(proposal.needsReview, text)
            XCTAssertNil(proposal.due, text)
            XCTAssertFalse(proposal.hasTime, text)
            XCTAssertNil(proposal.reminderMinutes, text)
            XCTAssertNil(proposal.secondReminderMinutes, text)
        }
    }

    func testAmbiguityMultipleItemsAndCorrectionsStayTogetherForReview() throws {
        for text in ["嗯，记一下", "灵感：", "这件事", "买牛奶吗？", "记得买菜，还要取快递",
                     "买牛奶然后寄快递", "记得交电费还要买菜", "待办：买牛奶\n给妈妈打电话",
                     "买了牛奶", "记得那个事情", "待办：我想到可以做盏灯",
                     "记得买牛奶不对改成豆浆", "记得不要买牛奶", "灵感：待办买花"] {
            let proposal = try XCTUnwrap(LocalVoiceClassifier.classify(text), text)
            XCTAssertTrue(proposal.needsReview, text)
            XCTAssertFalse(proposal.cleanedTitle.isEmpty, text)
            XCTAssertTrue(proposal.subtasks.isEmpty, text)
            XCTAssertTrue(proposal.note.isEmpty, text)
        }
    }

    func testInternalLineBreaksRequireReviewButOuterWhitespaceDoesNot() throws {
        for separator in ["\n", "\r\n", "\r", "\u{2028}", "\u{2029}"] {
            let text = "待办：买牛奶" + separator + "给妈妈打电话"
            let proposal = try XCTUnwrap(LocalVoiceClassifier.classify(text))
            XCTAssertTrue(proposal.needsReview)
            XCTAssertTrue(proposal.title.contains("给妈妈打电话"))
        }
        let single = try XCTUnwrap(LocalVoiceClassifier.classify("\n待办：买牛奶\r\n"))
        XCTAssertFalse(single.needsReview)
    }

    func testLongInputIsNotSilentlyShortenedAndAccepted() throws {
        let text = "记得" + String(repeating: "整理照片", count: 12)
        let proposal = try XCTUnwrap(LocalVoiceClassifier.classify(text))
        XCTAssertTrue(proposal.needsReview)
        XCTAssertLessThanOrEqual(proposal.title.count, 40)
    }
}
