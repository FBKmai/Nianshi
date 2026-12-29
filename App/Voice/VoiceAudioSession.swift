import AVFoundation
import Foundation

/// The code and the operation are useful on-device. Never persist NSError.userInfo,
/// localized error strings, route names, or identifiers supplied by the audio stack.
nonisolated struct VoiceAudioError: Error {
    enum Stage: String {
        case category = "配置录音会话"
        case activation = "激活录音会话"
        case mixing = "激活混音会话"
        case engine = "启动音频引擎"
    }

    let stage: Stage
    let code: Int
    let isOSStatus: Bool

    init(_ stage: Stage, _ error: Error) {
        self.stage = stage
        let ns = error as NSError
        code = ns.code
        isOSStatus = ns.domain == NSOSStatusErrorDomain
    }

    var message: String {
        let prefix = "\(stage.rawValue)失败（\(isOSStatus ? "OSStatus " : "代码 ")\(code)）。"
        if matches(.insufficientPriority) { return prefix + "请结束通话或其他录音后重试。" }
        if matches(.cannotInterruptOthers) { return prefix + "请暂停其他音频后重试。" }
        return prefix + "请重试，或在念时内录音。"
    }

    func matches(_ status: AVAudioSession.ErrorCode) -> Bool {
        isOSStatus && code == Int(status.rawValue)
    }

    var retryAfterActivityStart: Bool {
        stage == .activation && matches(.cannotStartRecording)
    }
}

@MainActor enum VoiceAudioSession {
    static func start(fromWidget: Bool,
                      configure: (AVAudioSession.Category, AVAudioSession.CategoryOptions) throws -> Void,
                      activate: () throws -> Void) throws {
        // .record silences system playback. Desktop recording also has to coexist
        // with the system UI. Retain hands-free input, never pin an input port.
        let category: AVAudioSession.Category = fromWidget ? .playAndRecord : .record
        func setup(_ options: AVAudioSession.CategoryOptions) throws {
            do { try configure(category, options) }
            catch { throw VoiceAudioError(.category, error) }
        }
        try setup(.allowBluetoothHFP)
        do { try activate() }
        catch {
            let failure = VoiceAudioError(.activation, error)
            // Only try mixing when iOS has explicitly rejected interrupting playback.
            // In particular, do not contest another app's microphone or a phone call.
            guard fromWidget && failure.matches(.cannotInterruptOthers) else { throw failure }
            try setup([.allowBluetoothHFP, .mixWithOthers])
            do { try activate() }
            catch { throw VoiceAudioError(.mixing, error) }
        }
    }
}
