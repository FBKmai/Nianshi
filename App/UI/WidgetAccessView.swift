import ActivityKit
import AVFoundation
import Foundation
import Speech
import SwiftUI
import UIKit

@MainActor
struct WidgetAccessSection: View {
    @EnvironmentObject private var store: Notebook
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    @State private var status = Status()
    @State private var isRequesting = false

    private var isInteractiveRun: Bool {
        let process = ProcessInfo.processInfo
        return process.environment["XCODE_RUNNING_FOR_PREVIEWS"] != "1"
            && !process.arguments.contains("-UITest")
    }

    var body: some View {
        Section {
            LabeledContent("麦克风", value: status.microphoneLabel)
            LabeledContent("语音识别", value: status.speechLabel)
            LabeledContent("实时活动", value: status.liveActivities ? "已开启" : "未开启")
            LabeledContent("App Group（本端）", value: status.appGroup ? "可用" : "不可用")

            if status.canRequest {
                Button(isRequesting ? "正在申请…" : "申请麦克风与语音识别权限", action: requestPermissions)
                    .disabled(!isInteractiveRun || isRequesting || scenePhase != .active)
            }
            if status.needsSettings {
                Button("打开系统设置") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                }
                .disabled(isRequesting)
            }
        } header: {
            Text("桌面录音权限")
        } footer: {
            Text("首次使用前，请在此手动允许麦克风和语音识别，并在系统设置中确认实时活动已开启。申请权限不会开始录音。")
        }
        .onChange(of: scenePhase, initial: true) {
            if scenePhase == .active, !isRequesting { refresh() }
        }
    }

    private func refresh() {
        status = Status()
        if isInteractiveRun { store.refreshWidgetAccess() }
    }

    private func requestPermissions() {
        guard isInteractiveRun, scenePhase == .active, !isRequesting else { return }
        isRequesting = true
        Task { @MainActor in
            defer {
                isRequesting = false
                refresh()
            }
            guard UIApplication.shared.applicationState != .background else { return }
            if AVAudioApplication.shared.recordPermission == .undetermined {
                _ = await AVAudioApplication.requestRecordPermission()
            }
            if UIApplication.shared.applicationState != .background,
               SFSpeechRecognizer.authorizationStatus() == .notDetermined {
                await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                    SFSpeechRecognizer.requestAuthorization { @Sendable _ in continuation.resume() }
                }
            }
        }
    }

    private struct Status {
        let microphone = AVAudioApplication.shared.recordPermission
        let speech = SFSpeechRecognizer.authorizationStatus()
        let liveActivities = ActivityAuthorizationInfo().areActivitiesEnabled
        let appGroup = CaptureSnapshotStore.isAvailable

        var canRequest: Bool { microphone == .undetermined || speech == .notDetermined }
        var needsSettings: Bool { microphone == .denied || speech == .denied || !liveActivities }

        var microphoneLabel: String {
            switch microphone {
            case .undetermined: "未申请"
            case .denied: "已拒绝"
            case .granted: "已允许"
            @unknown default: "未知"
            }
        }

        var speechLabel: String {
            switch speech {
            case .notDetermined: "未申请"
            case .denied: "已拒绝"
            case .restricted: "受系统限制"
            case .authorized: "已允许"
            @unknown default: "未知"
            }
        }
    }
}
