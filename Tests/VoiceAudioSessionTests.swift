import AVFoundation
import XCTest
@testable import Nianshi

final class VoiceAudioSessionTests: XCTestCase {
    @MainActor
    func testBackgroundPlaybackConflictTriesMixingOnlyOnce() throws {
        var attempts = 0
        var choices: [AVAudioSession.CategoryOptions] = []
        try VoiceAudioSession.start(fromWidget: true, configure: { category, options in
            XCTAssertEqual(category, .playAndRecord)
            choices.append(options)
        }, activate: {
            attempts += 1
            if attempts == 1 { throw Self.error(.cannotInterruptOthers) }
        })
        XCTAssertEqual(attempts, 2)
        XCTAssertEqual(choices, [.allowBluetoothHFP, [.allowBluetoothHFP, .mixWithOthers]])
    }

    @MainActor
    func testCallAndForegroundConflictsDoNotForceMixing() {
        for widget in [true, false] {
            var attempts = 0
            XCTAssertThrowsError(try VoiceAudioSession.start(fromWidget: widget, configure: { category, options in
                XCTAssertEqual(category, widget ? .playAndRecord : .record)
                XCTAssertEqual(options, .allowBluetoothHFP)
            }, activate: {
                attempts += 1
                throw Self.error(widget ? .insufficientPriority : .cannotInterruptOthers)
            })) { error in
                let audio = error as? VoiceAudioError
                XCTAssertEqual(audio?.stage, .activation)
                XCTAssertEqual(audio?.retryAfterActivityStart, false)
                XCTAssertFalse(audio?.message.contains("sensitive") ?? true)
            }
            XCTAssertEqual(attempts, 1)
        }
    }

    @MainActor
    func testActivationRetryIsLimitedToTheInitialSessionAndKnownCode() {
        let error = Self.error(.cannotStartRecording)
        XCTAssertTrue(VoiceAudioError(.activation, error).retryAfterActivityStart)
        for stage in [VoiceAudioError.Stage.category, .mixing, .engine] {
            XCTAssertFalse(VoiceAudioError(stage, error).retryAfterActivityStart)
        }
        let unrelated = NSError(domain: "different", code: error.code)
        XCTAssertFalse(VoiceAudioError(.activation, unrelated).retryAfterActivityStart)
        XCTAssertThrowsError(try VoiceAudioSession.start(fromWidget: true, configure: { _, _ in throw error },
                                                        activate: { XCTFail("must not activate") })) { failure in
            XCTAssertEqual((failure as? VoiceAudioError)?.stage, .category)
        }
    }

    private static func error(_ code: AVAudioSession.ErrorCode) -> NSError {
        NSError(domain: NSOSStatusErrorDomain, code: Int(code.rawValue), userInfo: [NSLocalizedDescriptionKey: "sensitive"])
    }
}
